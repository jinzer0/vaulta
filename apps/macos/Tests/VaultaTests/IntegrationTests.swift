import AppKit
import Foundation
import Testing
import VaultBridge

@testable import Vaulta

@Test @MainActor func offlineVault() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let first = folder.appendingPathComponent("first.kdbx").path
    let other = folder.appendingPathComponent("other.kdbx").path
    let model = VaultModel(client: .live(VaultService()))
    defer { model.lock(all: true) }
    try await model.open(path: first, password: "synthetic", create: true)
    _ = try await model.request("setGroup", ["path": "Team", "autoType": false])
    let item = Entry(
        title: "Synthetic", username: "alice", group: "Team/Shared", tags: ["test"], favorite: true,
        password: "synthetic-password", urls: ["https://one.invalid", "https://two.invalid"],
        notes: "First synthetic note line\nSecond synthetic note line",
        fields: [EntryField(name: "sample", value: "private", kind: "concealed", protected: true)],
        attachments: [Attachment(name: "sample.txt", mime: "text/plain", data: "YWJj")])
    model.beginEditing(item)
    await model.save()
    let id = try #require(model.detail?.id)
    #expect(model.message == nil)
    try await model.open(path: other, password: "synthetic", create: true)
    #expect(model.entries.isEmpty)
    model.switchTo(model.sessions[0])
    model.lock()
    try await model.open(path: first, password: "synthetic")
    let matches = try await model.search("alice")
    #expect(matches.first?.id == id)
    #expect(matches.first?.password.isEmpty == true)
    await model.select(id)
    let loaded = try #require(model.detail)
    #expect(loaded.urls == item.urls && loaded.notes == item.notes && loaded.password == item.password)
    #expect(loaded.fields == item.fields && loaded.attachments == item.attachments)
    #expect(loaded.favorite && loaded.tags == ["test"])
    await model.change("trash", id: id)
    #expect(model.entries.isEmpty)
    await model.change("delete", id: id)
    let deleted = try await model.search("", trash: true)
    #expect(deleted.count == 1)
    await model.change("restoreEntry", id: id)
    #expect(model.entries.first?.id == id)
    let backups = try await model.request("backups")["paths"] as? [String]
    let backup = try #require(backups?.first)
    let session = model.sessionID
    await model.replaceCredentials("restore", ["path": backup])
    #expect(model.sessionID != session)
    model.switchTo(model.sessions[0])
    await model.refresh()
    #expect(model.active?.path == other && model.entries.isEmpty)
}

@Test @MainActor func clipboardOwnership() async throws {
    // A private pasteboard keeps this test away from the user's clipboard.
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let client = Client { _ in
        ["ok": true, "vault": "unique", "generation": 1, "entries": [Object](), "groups": [Object]()]
    }
    let model = VaultModel(client: client, board: board)
    try await model.open(path: "synthetic", password: "synthetic")
    model.copy("synthetic")
    #expect(board.string(forType: .string) == "synthetic")
    model.lock()
    #expect(board.string(forType: .string) == nil)
    try await model.open(path: "synthetic", password: "synthetic")
    model.copy("synthetic")
    board.clearContents()
    board.setString("another app", forType: .string)
    model.lock()
    #expect(board.string(forType: .string) == "another app")
}

@Test @MainActor func lockAfterRotation() async throws {
    final class Fixture {
        var generation = 1
        var locked = false
        func execute(_ req: Object) -> Object {
            if req["op"] as? String == "lock" {
                locked = (req["generation"] as? NSNumber)?.uint64Value == UInt64(generation)
                return ["ok": locked]
            }
            return [
                "ok": true, "vault": "unique", "generation": generation, "entries": [Object](),
                "groups": [Object](),
            ]
        }
    }
    let fixture = Fixture()
    let model = VaultModel(client: Client(fixture.execute))
    try await model.open(path: "synthetic", password: "synthetic")
    fixture.generation += 1
    model.lock()
    #expect(fixture.locked)
}

@Test @MainActor func externalChangeAndInheritance() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("groups.kdbx")
    let model = VaultModel(client: .live(VaultService()))
    defer { model.lock(all: true) }
    try await model.open(path: file.path, password: "synthetic", create: true)
    _ = try await model.request("setGroup", ["path": "Parent", "search": false, "autoType": false])
    _ = try await model.request("setGroup", ["path": "Incoming/Child"])
    _ = try await model.request("moveGroup", ["from": "Incoming", "to": "Parent/Incoming"])
    await model.refresh()
    let inherited = try #require(model.groups.first { $0.path == "Parent/Incoming/Child" })
    #expect(!inherited.effectiveSearch && !inherited.effectiveAutoType)

    // Simulate an external replacement. The old session may not overwrite it.
    let replacement = Data("different synthetic content".utf8)
    try replacement.write(to: file, options: .atomic)
    let draft = Entry(title: "Unsaved")
    model.beginEditing(draft)
    await model.save()
    #expect(model.message != nil && model.draft == draft && model.panel == .edit)
    let untouched = try Data(contentsOf: file)
    #expect(untouched == replacement)
}

@Test @MainActor func externalRotationClearsOnlyRevokedSession() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let client = Client.live(VaultService())
    let model = VaultModel(client: client, board: board)
    defer { model.lock(all: true) }
    try await model.open(path: directory.appendingPathComponent("other.kdbx").path, password: "other", create: true)
    let other = try #require(model.active)
    try await model.open(path: directory.appendingPathComponent("current.kdbx").path, password: "original", create: true)
    let current = try #require(model.active)
    model.beginEditing(Entry(title: "Fixture", password: "synthetic"))
    await model.save()
    let entry = try #require(model.detail)
    model.query = "Fixture"
    model.beginEditing(entry)
    await model.copyField("password", id: entry.id)
    #expect(board.string(forType: .string) == "synthetic")

    // Simulate another authorized client changing credentials in this app's core.
    var rotate = current.credentials
    rotate["op"] = "rotate"
    rotate["password"] = "replacement"
    _ = try await client.run(rotate)
    model.poll()
    #expect(model.sessions == [other])
    #expect(model.active == nil && model.detail == nil && model.draft == nil)
    #expect(model.query.isEmpty && model.entries.isEmpty && model.panel == nil)
    #expect(board.string(forType: .string) == nil)
    model.switchTo(other)
    await model.refresh()
    #expect(model.active == other && model.message == nil)
}

@Test @MainActor func reselectingVaultKeepsItsResults() async throws {
    let model = VaultModel(client: Client { request in
        switch request["op"] as? String {
        case "unlock": return ["ok": true, "vault": "a", "generation": 1]
        case "search": return ["ok": true, "entries": [["id": "1", "title": "Synthetic"]]]
        case "groups": return ["ok": true, "groups": []]
        default: return ["ok": true]
        }
    })
    try await model.open(path: "synthetic", password: "synthetic")
    let current = try #require(model.active)
    let previousToken = model.sessionID
    model.switchTo(current)
    #expect(model.sessionID == previousToken && model.visible.count == 1)
}

@Test @MainActor func revokedBetweenLookupAndDelivery() async throws {
    var revoked = false
    let model = VaultModel(client: Client { request in
        switch request["op"] as? String {
        case "unlock": return ["ok": true, "vault": "a", "generation": 1]
        case "search": return ["ok": true, "entries": [["id": "1", "title": "Synthetic"]]]
        case "groups": return ["ok": true, "groups": []]
        case "get":
            revoked = true
            return ["ok": true, "entry": ["id": "1", "password": "synthetic"]]
        case "status" where revoked: return ["ok": false, "error": "locked"]
        default: return ["ok": true]
        }
    })
    try await model.open(path: "synthetic", password: "synthetic")
    #expect(model.active != nil)
    await model.select("1")
    #expect(model.detail == nil && model.active == nil)
}

@Test @MainActor func pendingQueryCannotOpenPreviousMatch() async throws {
    let model = VaultModel(client: Client { request in
        switch request["op"] as? String {
        case "unlock": return ["ok": true, "vault": "a", "generation": 1]
        case "search":
            let title = request["query"] as? String == "new" ? "new" : "old"
            return ["ok": true, "entries": [["id": title, "title": title]]]
        case "get": return ["ok": true, "entry": ["id": request["id"]!]]
        case "groups": return ["ok": true, "groups": [Object]()]
        default: return ["ok": true]
        }
    })
    try await model.open(path: "synthetic", password: "synthetic")
    await model.select("old")
    model.query = "new"
    #expect(model.visible.isEmpty && model.detail == nil)
    await model.submitSearch()
    #expect(model.detail?.id == "new" && model.focusDetail)
}

@Test func preserveCoreEditVersion() throws {
    let entry = try Entry.parse(["id": "a", "editVersion": "v1"])
    let data = try entry.json()
    #expect(data["editVersion"] as? String == "v1")
}

@Test @MainActor func staleDraftDoesNotOverwriteNewerCredential() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let path = directory.appendingPathComponent("versions.kdbx").path
    let model = VaultModel(client: .live(VaultService()))
    defer { model.lock(all: true) }
    try await model.open(path: path, password: "synthetic", create: true)
    model.beginEditing(Entry(title: "Login", password: "original"))
    await model.save()
    var stale = try #require(model.detail)
    #expect(stale.editVersion != nil)
    stale.notes = "Unsaved notes"
    model.beginEditing(stale)
    _ = try await model.request("upsert", ["entry": ["id": stale.id, "password": "replacement"]])
    await model.save()
    #expect(model.draft == stale && model.message != nil)
    model.lock()
    try await model.open(path: path, password: "synthetic")
    await model.select(stale.id)
    #expect(model.detail?.password == "replacement" && model.detail?.notes.isEmpty == true)
}
