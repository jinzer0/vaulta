import Foundation
import Testing
import VaultBridge
@testable import Vaulta

@MainActor private final class RecordingWindow: AutoTypeTarget {
    var label = "Synthetic (42) · Login"
    var focused = true
    var events = [String]()
    var afterSend: () -> Void = {}
    func activate() -> Bool { true }
    func send(key: UInt16, text: String) throws {
        events.append(key == 0 ? text : "key-\(key)")
        afterSend()
    }
}

@MainActor private func withActionVault(_ test: (VaultModel, URL) async throws -> Void) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let model = VaultModel(client: .live(VaultService()))
    defer { model.lock(all: true) }
    let database = folder.appendingPathComponent("actions.kdbx")
    try await model.open(path: database.path, password: "synthetic", create: true)
    var entry = Entry(title: "Action", username: "ab", password: "xy", urls: ["https://example.test"])
    entry[feature: "Command"] = "/usr/bin/touch\n\(folder.path)/{USERNAME} $HOME"
    entry[feature: "Rewrite"] = "{URL}/login/{USERNAME}"
    model.beginEditing(entry)
    await model.save()
    try #require(model.detail != nil)
    try await test(model, database)
}

@Test @MainActor func resolvedActionsRequireOneApprovalEach() async throws {
    try await withActionVault { model, database in
        let marker = database.deletingLastPathComponent().appendingPathComponent("ab $HOME")
        let rejected = try ActionReview(model, .command)
        #expect(rejected.preview == "[0] \"/usr/bin/touch\"\n[1] \"\(marker.path)\"")
        rejected.cancel()
        await #expect(throws: Failure.self) { try await rejected.approve() }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        let approved = try ActionReview(model, .command)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        try await approved.approve()
        try FileManager.default.removeItem(at: marker)
        await #expect(throws: Failure.self) { try await approved.approve() }
        #expect(!FileManager.default.fileExists(atPath: marker.path))

        var opened = [String]()
        let url = try ActionReview(model, .rewrite)
        #expect(url.preview == "https://example.test/login/ab")
        try await url.approve { opened.append($0.absoluteString); return true }
        #expect(opened == [url.preview])
        let pending = try ActionReview(model, .command)
        let id = try #require(model.detail?.id)
        model.lock()
        try await model.open(path: database.path, password: "synthetic")
        await model.select(id)
        await #expect(throws: Failure.self) { try await pending.approve() }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }
}

@Test @MainActor func autoTypeStopsOnFocusLossAndVaultLock() async throws {
    try await withActionVault { model, database in
        let global = "{USERNAME}{TAB}{PASSWORD}"
        let window = RecordingWindow()
        let renamed = try ActionReview(model, .type(window, global))
        let original = window.label
        window.label = "Other (42) · Login"
        #expect(renamed.preview == "\(original)\n\(global)")
        await #expect(throws: Failure.self) { try await renamed.approve() }
        #expect(window.events.isEmpty)
        window.label = original
        let review = try ActionReview(model, .type(window, global))
        #expect(review.preview == "\(window.label)\n\(global)")
        try await review.approve()
        #expect(window.events == ["a", "b", "key-48", "x", "y"])
        window.events = []
        window.afterSend = { [unowned window] in if window.events.last == "key-48" { window.focused = false } }
        let changed = try ActionReview(model, .type(window, global))
        await #expect(throws: Failure.self) { try await changed.approve() }
        window.focused = true
        await #expect(throws: Failure.self) { try await changed.approve() }
        #expect(window.events == ["a", "b", "key-48"])

        var entry = try #require(model.detail)
        entry[feature: "Sequence"] = "{PASSWORD}{ENTER}"
        model.beginEditing(entry)
        await model.save()
        window.events = []
        window.afterSend = {}
        let complete = try ActionReview(model, .type(window, global))
        try await complete.approve()
        #expect(window.events == ["x", "y", "key-36"])
        window.events = []
        window.afterSend = { model.lock() }
        let pending = try ActionReview(model, .type(window, global))
        let custom = try ActionReview(model, .type(window, global))
        #expect(custom.preview == "\(window.label)\n{PASSWORD}{ENTER}")
        await #expect(throws: Failure.self) { try await custom.approve() }
        #expect(model.active == nil)
        #expect(window.events == ["x"])
        await #expect(throws: Failure.self) { try await pending.approve() }
        #expect(window.events == ["x"])
        try await model.open(path: database.path, password: "synthetic")
        await model.select(entry.id)
        await #expect(throws: Failure.self) { try await custom.approve() }
        #expect(window.events == ["x"])
    }
}
