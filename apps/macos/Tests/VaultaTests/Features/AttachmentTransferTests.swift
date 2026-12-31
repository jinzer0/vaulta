import Foundation
import Testing
import VaultBridge
@testable import Vaulta

@Test func attachmentTransferPreflight() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appendingPathComponent("a.txt")
    let b = dir.appendingPathComponent("b.txt")
    try Data("abc".utf8).write(to: a)
    try Data("1234".utf8).write(to: b)
    let link = dir.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: a)
    let cloud = dir.appendingPathComponent("CloudStorage/placeholder.txt")
    for url in [link, dir, cloud, URL(string: "https://example.invalid/file")!, URL(string: "file://example.invalid/a")!] {
        #expect(throws: AttachmentTransfer.Problem.localOnly) {
            try AttachmentTransfer([url]).plan(existing: [])
        }
    }
    for urls in [[a, a], [b]] {
        #expect(throws: AttachmentTransfer.Problem.duplicate) {
            try AttachmentTransfer(urls).plan(existing: ["b.txt"])
        }
    }
    #expect(throws: AttachmentTransfer.Problem.fileLimit) {
        try AttachmentTransfer([a, b], perFile: 3).plan(existing: [])
    }
    #expect(throws: AttachmentTransfer.Problem.budget) {
        try AttachmentTransfer([a, b], budget: 6).plan(existing: [])
    }
    let batch = AttachmentTransfer([a, b], perFile: 4, budget: 7)
    let files = try await batch.read(existing: []) { _, _ in }
    #expect(files.map(\.name) == ["a.txt", "b.txt"])
    #expect(try LocalFile.decode(files[0]) == Data("abc".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["a.txt", "b.txt", "link"])
}

@Test @MainActor func attachmentTransferCancellationAndSession() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("demo.txt")
    try Data(repeating: 42, count: 524288).write(to: url)
    let batch = AttachmentTransfer([url])
    let task = Task {
        try await batch.read(existing: []) { _, _ in
            withUnsafeCurrentTask { $0?.cancel() }
        }
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    let files = try await batch.read(existing: []) { _, _ in }
    let model = VaultModel(client: .live(VaultService()))
    let vault = dir.appendingPathComponent("test.kdbx")
    try await model.open(path: vault.path, password: "synthetic", create: true)
    defer { model.lock(all: true) }
    model.beginEditing(Entry(title: "Demo"))
    let initial = AttachmentDestination(model)
    model.clearSelection()
    #expect(throws: Failure.self) { try initial.append(files, to: model) }
    #expect(model.draft?.attachments.isEmpty == true)
    let current = AttachmentDestination(model)
    try current.append(files, to: model)
    #expect(model.draft?.attachments == files)
    #expect(throws: Failure.self) { try current.append(files, to: model) }
    await model.save()
    let id = try #require(model.detail?.id)
    model.beginEditing(try #require(model.detail))
    let pending = AttachmentDestination(model)
    model.lock()
    #expect(throws: Failure.self) { try pending.append(files, to: model) }
    #expect(model.draft == nil)
    try FileManager.default.removeItem(at: url)
    let encrypted = try Data(contentsOf: vault)
    #expect(encrypted.range(of: Data(repeating: 42, count: 128)) == nil)
    try await model.open(path: vault.path, password: "synthetic")
    await model.select(id)
    #expect(model.detail?.attachments == files)
}

@Test @MainActor func attachmentApprovalsExpireWithTheDraft() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let model = VaultModel(client: Client { _ in
        ["ok": true, "vault": "fixture", "generation": 1, "entries": [Object](), "groups": [Object]()]
    })
    try await model.open(path: "synthetic", password: "fixture")
    defer { model.lock(all: true) }
    let file = Attachment(name: "demo.txt", mime: "text/plain", data: "YQ==")
    model.beginEditing(Entry(title: "First", attachments: [file]))
    let pending = AttachmentDestination(model)
    let exporting = AttachmentExport(file: file, model: model)
    #expect(exporting.accepts(.OK, in: model))
    model.panel = nil
    model.draft = nil
    // New drafts both have empty entry IDs and the sidebar selection is unchanged.
    model.beginEditing(Entry(title: "Second", attachments: [file]))
    #expect(!exporting.accepts(.OK, in: model))
    #expect(throws: Failure.self) { try pending.append([Attachment(name: "other.txt")], to: model) }
    #expect(model.draft?.attachments == [file])
    let target = dir.appendingPathComponent("stale.txt")
    await #expect(throws: Failure.self) { try await exporting.save(to: target, approved: true, model: model) }
    #expect(!FileManager.default.fileExists(atPath: target.path))
}

@Test @MainActor func attachmentSavePanelRejectsCanceledOrStaleResponses() async throws {
    let model = VaultModel(client: Client { _ in
        ["ok": true, "vault": "fixture", "generation": 1, "entries": [Object](), "groups": [Object]()]
    })
    try await model.open(path: "synthetic", password: "fixture")
    let file = Attachment(name: "synthetic.txt", mime: "text/plain", data: "YQ==")
    let entry = Entry(id: "original", attachments: [file])
    model.detail = entry
    let request = AttachmentExport(file: file, model: model)
    #expect(request.accepts(.OK, in: model))
    #expect(!request.accepts(.cancel, in: model))

    model.detail?.attachments = []
    #expect(!request.isCurrent(in: model))
    #expect(!request.accepts(.OK, in: model))
    model.detail = Entry(id: "replacement", attachments: [file])
    #expect(!request.accepts(.OK, in: model))

    model.clearSelection()
    model.detail = entry
    #expect(!request.accepts(.OK, in: model))
    let beforeLock = AttachmentExport(file: file, model: model)
    #expect(beforeLock.accepts(.OK, in: model))
    model.lock()
    #expect(!beforeLock.isCurrent(in: model))
    #expect(!beforeLock.accepts(.OK, in: model))
}

@Test @MainActor func attachmentExportRechecksDetailAfterAsyncRequest() async throws {
    let file = Attachment(name: "synthetic.txt", mime: "text/plain", data: "YQ==")
    weak var selectedModel: VaultModel?
    let model = VaultModel(client: Client { request in
        if request["op"] as? String == "attachment" {
            DispatchQueue.main.sync {
                selectedModel?.detail = Entry(id: "replacement", attachments: [file])
            }
            return ["ok": true, "data": file.data, "mime": file.mime]
        }
        return ["ok": true, "vault": "fixture", "generation": 1, "entries": [Object](), "groups": [Object]()]
    })
    selectedModel = model
    try await model.open(path: "synthetic", password: "fixture")
    model.detail = Entry(id: "original", attachments: [file])
    let request = AttachmentExport(file: file, model: model)
    let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: target) }
    await #expect(throws: Failure.self) { try await request.save(to: target, approved: true, model: model) }
    #expect(model.detail?.id == "replacement")
    #expect(!FileManager.default.fileExists(atPath: target.path))
}

@Test func attachmentRejectsConcurrentSameSizeRewrite() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let size = 512 * 1024
    try Data(repeating: 0, count: size).write(to: url)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 123)], ofItemAtPath: url.path)
    let writer = try FileHandle(forWritingTo: url)
    defer { try? writer.close() }
    await #expect(throws: AttachmentTransfer.Problem.missing) {
        _ = try await AttachmentTransfer([url]).read(existing: []) { completed, total in
            if completed < total {
                do {
                    try writer.seek(toOffset: UInt64(size - 1))
                    try writer.write(contentsOf: Data([1]))
                } catch { Issue.record(error) }
            }
        }
    }
}
