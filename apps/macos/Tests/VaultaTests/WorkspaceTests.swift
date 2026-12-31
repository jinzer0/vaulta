import AppKit
import Darwin
import Testing
import VaultBridge

@testable import Vaulta

@MainActor private func withWorkspace(_ run: (VaultModel, URL) async throws -> Void) async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let model = VaultModel(client: .live(VaultService()), board: board)
    defer { model.lock(all: true) }
    let file = dir.appendingPathComponent("fixture.kdbx")
    try await model.open(path: file.path, password: "fixture", create: true)
    try await run(model, file)
}

@MainActor private func save(_ entry: Entry, in model: VaultModel) async throws -> Entry {
    model.beginEditing(entry)
    await model.save()
    try #require(model.draft == nil && model.message == nil)
    return try #require(model.detail)
}

@Test @MainActor func privateRecordsAndFiltersReopen() async throws {
    try await withWorkspace { model, file in
        var note = try await save(Entry(
            title: "Private note", kind: "note", tags: ["old"], favorite: true, notes: "Original",
            fields: [EntryField(name: "Hint", value: "first", protected: true)]), in: model)
        note.notes = "Revised\n  body"
        note.fields[0].value = "revised hint"
        note.tags = []
        note.favorite = false
        _ = try await save(note, in: model)

        var secret = try await save(Entry(
            title: "Private secret", kind: "secret", password: "original",
            fields: [EntryField(name: "Reference", value: "initial", kind: "concealed", protected: true)]), in: model)
        secret.password = "revised"
        secret.fields[0].value = "revised reference"
        secret.tags = ["team", "private"]
        secret.favorite = true
        _ = try await save(secret, in: model)
        model.lock()
        try await model.open(path: file.path, password: "fixture")
        #expect(model.entries.allSatisfy { $0.password.isEmpty && $0.notes.isEmpty && $0.fields.isEmpty })
        #expect(model.tags == ["private", "team"])
        for filter in [Filter.tag("private"), .tag("team"), .favorites] {
            model.filter = filter
            #expect(model.visible.map(\.id) == [secret.id])
        }
        model.filter = .tag("old")
        #expect(model.visible.isEmpty)
        model.filter = .all
        for original in [note, secret] {
            await model.select(original.id)
            let restored = try #require(model.detail)
            #expect(restored.kind == original.kind && restored.notes == original.notes)
            #expect(restored.password == original.password && restored.fields == original.fields)
            #expect(restored.favorite == original.favorite && restored.tags == original.tags)
            #expect(restored.hidesByDefault("notes") && restored.hidesByDefault("password"))
            #expect(restored.hidesByDefault("custom:" + original.fields[0].name))
            #expect(!restored.hidesByDefault("username"))
        }
    }
}

@Test @MainActor func movedEntryRespectsInheritedPoliciesAfterReopen() async throws {
    try await withWorkspace { model, file in
        _ = try await model.request("setGroup", ["path": "Restricted", "search": false, "autoType": false])
        let item = try await save(Entry(title: "Movable", group: "Parent/Child"), in: model)
        #expect(item.autoType)
        _ = try await model.request("moveGroup", ["from": "Parent", "to": "Restricted/Parent"])
        model.lock()
        try await model.open(path: file.path, password: "fixture")
        model.filter = .group("Restricted")
        #expect(model.visible.map(\.id) == [item.id])
        let matches = try await model.search("Movable")
        #expect(matches.isEmpty)
        await model.select(item.id)
        let moved = try #require(model.detail)
        #expect(moved.group == "Restricted/Parent/Child" && !moved.autoType)
    }
}

@Test @MainActor func recentSelectionAndStableSort() async throws {
    let fixture = [
        Entry(id: "3", title: "A", username: "c", lastUsed: 200),
        Entry(id: "2", title: "B", username: "a", lastUsed: 200),
        Entry(id: "1", title: "A", username: "b", lastUsed: 200),
        Entry(id: "4", title: "C", username: "d", lastUsed: 100),
    ]
    #expect(Order.recent.sorted(fixture).map(\.id) == ["1", "3", "2", "4"])
    #expect(Order.username.sorted(fixture).map(\.id) == ["2", "1", "3", "4"])
    try await withWorkspace { model, _ in
        let result = try await model.request("upsert", ["entry": ["title": "Unopened"]])
        let id = try #require(result["id"] as? String)
        await model.refresh()
        model.filter = .recent
        #expect(model.visible.isEmpty)
        await model.select(id)
        let selected = try #require(model.detail)
        #expect(selected.lastUsed > 0)
        #expect(model.visible.first?.lastUsed == selected.lastUsed)
        #expect(model.visible.first?.id == id)
        let persisted = try await model.search("")
        #expect(persisted.first?.lastUsed == selected.lastUsed)
    }
}

@Test @MainActor func recentSortSelectionIsIndependent() {
    let model = VaultModel(client: Client { _ in [:] })
    model.entries = [
        Entry(id: "a", title: "Alpha", username: "c", lastUsed: 200),
        Entry(id: "b", title: "Bravo", username: "a", lastUsed: 100),
        Entry(id: "c", title: "Charlie", username: "b", lastUsed: 300),
        Entry(id: "d", title: "Delta"),
        Entry(id: "e", title: "Echo"),
    ]

    model.filter = .recent
    #expect(model.effectiveOrder == .recent)
    #expect(model.visible.map(\.id) == ["c", "a", "b"])

    model.effectiveOrder = .title
    #expect(model.effectiveOrder == .title)
    #expect(model.visible.map(\.id) == ["a", "b", "c"])
    model.effectiveOrder = .username
    #expect(model.effectiveOrder == .username)
    #expect(model.visible.map(\.id) == ["b", "c", "a"])

    model.filter = .all
    #expect(model.effectiveOrder == .title)
    #expect(model.visible.map(\.id) == ["a", "b", "c", "d", "e"])
    model.effectiveOrder = .recent
    #expect(model.visible.map(\.id) == ["c", "a", "b", "d", "e"])

    model.filter = .recent
    #expect(model.effectiveOrder == .username)
    #expect(model.visible.map(\.id) == ["b", "c", "a"])
}

@Test @MainActor func trashDecisionSurvivesReopen() async throws {
    try await withWorkspace { model, file in
        let item = try await save(Entry(title: "Discard", group: "Space/Group"), in: model)
        await model.change("trash", id: item.id)
        await model.change("delete", id: item.id, confirmed: false)
        model.lock()
        try await model.open(path: file.path, password: "fixture")
        model.filter = .trash
        await model.refresh()
        #expect(model.visible.map(\.id) == [item.id])
        await model.select(item.id)
        #expect(model.detail?.trashed == true)
        await model.change("delete", id: item.id, confirmed: true)
        #expect(model.message == nil && model.visible.isEmpty && model.detail == nil)
        model.lock()
        try await model.open(path: file.path, password: "fixture")
        let trash = try await model.search("", trash: true)
        #expect(trash.isEmpty && model.visible.isEmpty)
        await #expect(throws: Failure.self) { try await model.request("get", ["id": item.id]) }
    }
}

@Test @MainActor func twoVaultFailedSaveAndRecovery() async throws {
    try await withWorkspace { model, first in
        let firstSession = try #require(model.active)
        var item = try await save(Entry(title: "First", password: "backed up"), in: model)
        item.password = "current"
        item = try await save(item, in: model)
        let backups = try await model.request("backups")["paths"] as? [String]
        let backup = try #require(backups?.first)
        let beforeFailure = try Data(contentsOf: first)
        let second = first.deletingLastPathComponent().appendingPathComponent("second.kdbx")
        try await model.open(path: second.path, password: "other", create: true)
        let secondSession = try #require(model.active)
        let other = try await save(Entry(title: "Second", password: "unaffected"), in: model)
        let otherBytes = try Data(contentsOf: second)
        model.switchTo(firstSession)
        await model.refresh()
        #expect(model.visible.map(\.id) == [item.id])

        // Simulate a different writer holding the original inode. Only the
        // synthetic first vault is locked, and its bytes stay undisturbed.
        let handle = try FileHandle(forUpdating: first)
        defer { try? handle.close() }
        try #require(flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0)
        item.password = "unsaved"
        model.beginEditing(item)
        await model.save()
        #expect(model.draft == item && model.message != nil && model.panel == .edit)
        let afterFailure = try Data(contentsOf: first)
        #expect(beforeFailure == afterFailure)
        try #require(flock(handle.fileDescriptor, LOCK_UN) == 0)

        model.draft = nil
        model.panel = .backups
        await model.replaceCredentials("restore", ["path": backup])
        #expect(model.message == nil && model.sessions.count == 2)
        #expect(model.active?.generation != firstSession.generation)
        await model.select(item.id)
        #expect(model.detail?.password == "backed up")
        model.lock()
        #expect(model.sessions == [secondSession])
        model.switchTo(secondSession)
        await model.refresh()
        #expect(model.visible.map(\.id) == [other.id])
        await model.select(other.id)
        #expect(model.detail?.password == other.password)
        let afterRecovery = try Data(contentsOf: second)
        #expect(otherBytes == afterRecovery)
        try await model.open(path: first.path, password: "fixture")
        await model.select(item.id)
        #expect(model.detail?.password == "backed up")
    }
}

@Test @MainActor func developerCredentialsReopenMasked() async throws {
    try await withWorkspace { model, file in
        var records = [Entry]()
        for (kind, value) in [("token", "example-token"), ("database", "db://user:sample@db.invalid/name")] {
            var item = Entry(title: kind, kind: kind, password: value)
            item[feature: "Service"] = "Sample"
            item[feature: "Scope"] = "temporary"
            item[feature: "Expiry"] = "2030-01-01"
            item = try await save(item, in: model)
            item[feature: "Scope"] = "read"
            records.append(try await save(item, in: model))
        }
        model.lock()
        try await model.open(path: file.path, password: "fixture")
        #expect(model.entries.allSatisfy { $0.password.isEmpty && $0.fields.isEmpty })
        for item in records {
            await model.select(item.id)
            let loaded = try #require(model.detail)
            #expect(loaded.kind == item.kind && loaded.password == item.password)
            #expect(loaded.fields == item.fields && loaded.fields.allSatisfy(\.protected))
            #expect(loaded.hidesByDefault("password"))
        }
    }
}

@Test @MainActor func loginRecoveryHistoryAndCopy() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let model = VaultModel(client: .live(VaultService()), board: board)
    defer { model.lock(all: true) }
    let path = folder.appendingPathComponent("login.kdbx").path
    try await model.open(path: path, password: "fixture", create: true)
    let source = folder.appendingPathComponent("batch.txt")
    try Data("old first\r\nold second\n".utf8).write(to: source)
    var record = Recovery()
    record.issue(String(decoding: try LocalFile.read(source, limit: 65536), as: UTF8.self))
    record.codes[0].used = true
    record.phrase = "  한글\t   日本語  word  "
    record.key = "synthetic key"
    var entry = Entry(title: "Account")
    entry[feature: "Recovery"] = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
    entry = try await save(entry, in: model)
    record.issue("new first\nnew second")
    record.codes[1].used = true
    entry[feature: "Recovery"] = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
    _ = try await save(entry, in: model)
    model.lock()
    try await model.open(path: path, password: "fixture")
    await model.select(entry.id)
    let restored = try #require(model.detail)
    let raw = restored[feature: "Recovery"]
    let decoded = try JSONDecoder().decode(Recovery.self, from: Data(raw.utf8))
    let archived = try #require(decoded.history.first)
    #expect(archived.codes.map(\.value) == ["old first", "old second"])
    #expect(archived.codes.map(\.used) == [true, false])
    #expect(decoded.unused == 1 && decoded.codes.map(\.used) == [false, true])
    #expect(decoded.words == ["한글", "日本語", "word"])
    #expect(decoded.phrase == record.phrase && decoded.key == record.key)
    #expect(restored.hidesByDefault("custom:Vaulta.Recovery"))
    model.copy(decoded.codes[0].value)
    #expect(board.string(forType: .string) == "new first")
    model.copy(decoded.phrase)
    #expect(board.string(forType: .string) == record.phrase)
    model.lock()
    #expect(board.string(forType: .string) == nil)
}

@Test func customFieldVisibilityRequiresUnambiguousName() {
    var item = Entry(fields: [EntryField(name: "Café")])
    #expect(!item.hidesByDefault("custom:Café"))
    // Swift considers these names equivalent even though their UTF-8 bytes
    // differ. An unprotected sibling must never unmask a protected value.
    item.fields.append(EntryField(name: "Cafe\u{301}", protected: true))
    #expect(item.hidesByDefault("custom:Cafe\u{301}"))
    #expect(item.hidesByDefault("custom:unknown"))
}
