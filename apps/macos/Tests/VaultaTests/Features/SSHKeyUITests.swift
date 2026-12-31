import AppKit
import SwiftUI
import Testing
import VaultBridge

@testable import Vaulta

@Suite(.serialized) @MainActor struct SSHKeyUITests {
    @Test(arguments: [false, true])
    func importMoveAndReopen(expired: Bool) async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        @discardableResult func keygen(_ args: String...) throws -> String {
            let command = Process()
            command.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
            command.currentDirectoryURL = folder
            command.environment = ["TZ": "UTC", "HOME": folder.path]
            command.arguments = args
            command.standardInput = FileHandle.nullDevice
            let output = Pipe()
            command.standardOutput = output
            try command.run()
            command.waitUntilExit()
            try #require(command.terminationStatus == 0)
            return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let start = Date(timeIntervalSince1970: 1577836800) // 2020-01-01 UTC
        let end = Date(timeIntervalSince1970: expired ? 1609459200 : 4102444800)
        for name in ["ca", "identity"] {
            try keygen("-q", "-t", "ed25519", "-N", "", "-C", "fixture", "-f", name)
        }
        try keygen("-q", "-s", "ca", "-I", "fixture", "-n", "fixture", "-V",
                   expired ? "20200101:20210101" : "20200101:21000101", "identity.pub")
        let fingerprint = try #require(try keygen("-lf", "identity.pub").split(separator: " ").dropFirst().first)
        func line(_ file: String) throws -> String {
            try String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
                .trimmingCharacters(in: .newlines)
        }
        let pub = try line("identity.pub")
        let certificate = try line("identity-cert.pub")
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = VaultModel(client: .live(VaultService()), board: board, settings: DesktopSettings(store: defaults))
        defer { model.lock(all: true) }
        let path = folder.appendingPathComponent("fixture.kdbx").path
        try await model.open(path: path, password: "fixture", create: true)
        model.beginEditing(Entry(title: "SSH fixture", kind: "ssh", group: "Incoming"))

        let window = NSWindow(contentRect: NSRect(x: -5000, y: -5000, width: 1100, height: 1100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        window.contentView = host
        func show(_ view: some View) {
            host.rootView = AnyView(view.environment(\.locale, Locale(identifier: "en"))
                .environment(\.accessibilityEnabled, true))
        }
        func read(_ node: AnyObject) -> [String] {
            var strings = [node.accessibilityLabel?() ?? "", node.accessibilityPlaceholderValue?() ?? ""]
            let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
            if node.responds(to: selector), let value = node.perform(selector)?.takeUnretainedValue() {
                strings.append((value as? String) ?? (value as? NSAttributedString)?.string ?? "")
            }
            return strings
        }
        func waitFor(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) async throws -> AnyObject {
            let deadline = ContinuousClock.now + .seconds(5)
            var nodes: [AnyObject] = []
            func visit(_ node: AnyObject) {
                nodes.append(node)
                for child in node.accessibilityChildren?() ?? [] { visit(child as AnyObject) }
            }
            repeat {
                try await Task.sleep(for: .milliseconds(20))
                nodes.removeAll()
                host.layoutSubtreeIfNeeded()
                visit(host)
                if let match = nodes.first(where: { read($0).contains(label) }) {
                    let exposed = nodes.flatMap(read).contains { $0.contains("BEGIN OPENSSH PRIVATE KEY") }
                    #expect(!exposed, sourceLocation: sourceLocation)
                    return match
                }
            } while ContinuousClock.now < deadline
            Issue.record("Missing control: \(label)", sourceLocation: sourceLocation)
            throw Failure.invalid
        }
        let binding = Binding(get: { model.draft ?? Entry() }, set: { model.draft = $0 })
        show(VStack {
            SSHKey(entry: binding, editing: true, model: model,
                   chooseKey: { folder.appendingPathComponent("identity") })
        })
        let field = try await waitFor("OpenSSH certificate (optional)")
        let input = try #require((field as? NSCell)?.controlView as? NSTextField ?? field as? NSTextField)
        input.stringValue = certificate
        input.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: input))
        let button = try await waitFor("Import private key…")
        try #require(button.accessibilityPerformPress?() == true)
        _ = try await waitFor(String(fingerprint))
        try #require(model.draft?[feature: "certificate"] == certificate)
        await model.save()
        let original = try #require(model.detail)
        model.beginEditing(original)
        show(Editor(model: model))
        model.draft?.title = "Team fixture"
        model.draft?.group = "Team/Deploy"
        let save = try await waitFor("Save")
        try #require(save.accessibilityPerformPress?() == true)
        let deadline = ContinuousClock.now + .seconds(5)
        while model.detail?.group != "Team/Deploy" && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(model.detail?.group == "Team/Deploy")
        show(EmptyView())
        model.lock()
        #expect(model.detail == nil && model.draft == nil)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("identity"))
        try await model.open(path: path, password: "fixture")
        await model.select(original.id)
        let loaded = try #require(model.detail)
        #expect(loaded.kind == "ssh" && loaded.title == "Team fixture" && loaded.group == "Team/Deploy")
        let keyPreserved = !loaded.password.isEmpty && loaded.password == original.password
        #expect(keyPreserved)
        #expect(loaded[feature: "certificate"] == certificate)
        #expect(loaded[feature: "validAfter"] == String(Int(start.timeIntervalSince1970)))
        #expect(loaded[feature: "validBefore"] == String(Int(end.timeIntervalSince1970)))
        show(EntryDetail(item: loaded, model: model))
        _ = try await waitFor("Edit")
        // Grouped Form omits offscreen rows from accessibility. Host those rows directly.
        show(VStack {
            ValueLine(name: "Private key", value: loaded.password,
                      concealed: loaded.hidesByDefault("password"), field: "password", copy: {})
            EntryFeatures(entry: .constant(loaded), editing: false, model: model)
        })
        _ = try await waitFor("Hidden")
        _ = try await waitFor(String(fingerprint))
        let copy = try await waitFor("Copy public key")
        try #require(copy.accessibilityPerformPress?() == true)
        #expect(board.string(forType: .string) == pub)
        _ = try await waitFor(start.formatted())
        _ = try await waitFor(end.formatted())
        _ = try await waitFor(expired ? "Certificate expired" : "Within validity period")
        model.lock()
        #expect(board.string(forType: .string) == nil)
        #expect(!window.isVisible)
    }
}
