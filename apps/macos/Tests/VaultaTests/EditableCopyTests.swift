import Foundation
import Testing
import VaultBridge

@testable import Vaulta

@Suite @MainActor struct EditableCopyTests {
    // After rebuilding the bridge, run from the repository root:
    // KEEPASSXC_CLI=/Applications/KeePassXC.app/Contents/MacOS/keepassxc-cli swift test --package-path apps/macos --filter EditableCopyTests
    @Test(.enabled(if: ProcessInfo.processInfo.environment["KEEPASSXC_CLI"] != nil))
    func externalCopyThroughBridge() async throws {
        let cli = try #require(ProcessInfo.processInfo.environment["KEEPASSXC_CLI"])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("foreign.kdbx")
        let destination = dir.appendingPathComponent("copy.kdbx")
        let model = VaultModel(client: .live(VaultService()))
        defer { model.lock(all: true) }
        try await model.open(path: source.path, password: "fixture", create: true)
        let attachment = Attachment(name: "raw.bin", mime: "application/octet-stream", data: "AP9AKg==")
        model.beginEditing(Entry(title: "Demo", username: "initial", group: "Team",
                                 password: "example", attachments: [attachment]))
        await model.save()
        try #require(model.message == nil && model.detail != nil)
        model.lock()

        let profile = dir.appendingPathComponent("profile", isDirectory: true)
        let config = profile.appendingPathComponent(".config", isDirectory: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let command = Process()
        command.executableURL = URL(fileURLWithPath: "/usr/bin/sandbox-exec")
        command.arguments = ["-p", "(version 1)(allow default)(deny network*)",
                             URL(fileURLWithPath: cli).path,
                             "edit", "-q", "-u", "external", source.path, "Team/Demo"]
        command.currentDirectoryURL = profile
        command.environment = ["HOME": profile.path, "CFFIXED_USER_HOME": profile.path,
                               "XDG_CONFIG_HOME": config.path, "TMPDIR": profile.path, "PATH": "/usr/bin:/bin"]
        command.standardOutput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        let input = Pipe()
        command.standardInput = input
        try command.run()
        try input.fileHandleForWriting.write(contentsOf: Data("fixture\n".utf8))
        try input.fileHandleForWriting.close()
        command.waitUntilExit()
        try #require(command.terminationStatus == 0)

        let bytes = try Data(contentsOf: source)
        try await model.open(path: source.path, password: "fixture")
        try #require(model.readOnly)
        try #require(model.active?.canCreateEditableCopy == true)
        model.panel = .editableCopy
        await model.createEditableCopy(at: destination, session: model.sessionID)
        try #require(model.panel == nil && model.message == nil && model.readOnly)
        try await model.open(path: destination.path, password: "fixture")
        try #require(!model.readOnly && model.entries.first?.username == "external")
        await model.select(model.entries.first?.id)
        var edited = try #require(model.detail)
        #expect(edited.attachments == [attachment])
        edited.username = "copy-only"
        model.beginEditing(edited)
        await model.save()
        try #require(model.message == nil && model.draft == nil)
        model.lock()
        try await model.open(path: destination.path, password: "fixture")
        #expect(model.entries.first?.username == "copy-only")
        #expect(try Data(contentsOf: source) == bytes)
    }

    @Test func eligibilityRequiresCompatibleSourceAndNoExplicitRestriction() throws {
        var reply: Object = ["vault": "fixture", "generation": 4, "readOnly": true]
        #expect(try !Session(reply, path: "sample").canCreateEditableCopy)
        reply["canCreateEditableCopy"] = true
        #expect(try Session(reply, path: "sample").canCreateEditableCopy)
        #expect(try !Session(reply, path: "sample", readOnly: true).canCreateEditableCopy)
        reply["readOnly"] = false
        #expect(try !Session(reply, path: "sample").canCreateEditableCopy)
    }

    @Test func revocationBeforeReplyDismissesConfirmationAndLocksSource() async throws {
        var revoked = false
        let model = VaultModel(client: Client { request in
            switch request["op"] as? String {
            case "unlock":
                return ["ok": true, "vault": "fixture", "generation": 4, "readOnly": true,
                        "canCreateEditableCopy": true]
            case "search": return ["ok": true, "entries": []]
            case "groups": return ["ok": true, "groups": []]
            case "createEditableCopy": revoked = true
            case "status" where revoked: return ["ok": false, "error": "locked"]
            default: break
            }
            return ["ok": true]
        })
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try await model.open(path: dir.appendingPathComponent("original.kdbx").path, password: "fixture")
        model.panel = .editableCopy
        await model.createEditableCopy(at: dir.appendingPathComponent("copy.kdbx"), session: model.sessionID)
        #expect(revoked && model.active == nil && model.sessions.isEmpty)
        #expect(model.panel == nil && model.message == nil && !model.busy)
    }

    @Test func confirmationIsBoundToTheReadOnlySource() async throws {
        var copies: [Object] = []
        let model = VaultModel(client: Client { request in
            switch request["op"] as? String {
            case "unlock":
                return ["ok": true, "vault": "fixture", "generation": 4, "readOnly": true,
                        "canCreateEditableCopy": true]
            case "search": return ["ok": true, "entries": []]
            case "groups": return ["ok": true, "groups": []]
            case "createEditableCopy": copies.append(request)
            default: break
            }
            return ["ok": true]
        })
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("original.kdbx")
        try Data("fixture".utf8).write(to: source)
        let destination = dir.appendingPathComponent("copy.kdbx")
        try await model.open(path: source.path, password: "fixture")
        let token = model.sessionID
        model.panel = .editableCopy
        await model.createEditableCopy(at: source, session: token)
        #expect(model.message != nil && copies.isEmpty)
        model.panel = nil
        await model.createEditableCopy(at: destination, session: token)
        #expect(copies.isEmpty)
        model.panel = .editableCopy
        await model.createEditableCopy(at: destination, session: token)
        try #require(copies.count == 1)
        let copy = copies[0]
        #expect(copy["path"] as? String == destination.path)
        #expect(copy["vault"] as? String == "fixture")
        #expect(copy["generation"] as? UInt64 == 4)
        #expect(copy.count == 4)
        #expect(model.readOnly && model.active?.path == source.path && model.sessions.count == 1)
        #expect(model.panel == nil && model.message == nil)
        model.panel = .editableCopy
        model.lock()
        #expect(model.panel == nil)
        try await model.open(path: source.path, password: "fixture")
        model.panel = .editableCopy
        await model.createEditableCopy(at: destination, session: token)
        model.lock()
        try await model.open(path: source.path, password: "fixture", readOnly: true)
        model.panel = .editableCopy
        await model.createEditableCopy(at: destination, session: model.sessionID)
        #expect(copies.count == 1)
    }
}
