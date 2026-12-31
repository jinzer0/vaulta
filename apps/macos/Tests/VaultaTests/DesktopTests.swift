import Foundation

#if canImport(Testing)
    import Testing
    @testable import Vaulta
    @Test @MainActor func desktopState() async throws { try await verifyDesktop() }
#endif

@MainActor func verifyDesktop() async throws {
    let partial = try Entry.parse(["id": "a", "title": "Meta", "lastUsed": 123, "tags": ["Work"]])
    precondition(partial.password.isEmpty && !partial.favorite)
    var full = Entry(
        id: "b", title: "AAA", password: "test", urls: ["https://example.invalid", "https://localhost"],
        fields: [EntryField(name: "a", value: "test", kind: "concealed", protected: true)])
    full.group = "Parent/Child"
    full.favorite = true
    let roundTrip = try Entry.parse(full.json())
    precondition(roundTrip == full)
    precondition(Filter.group("Parent").includes(full) && !Filter.group("Par").includes(full))
    precondition(Filter.tag("Work").includes(partial) && Filter.favorites.includes(full))
    precondition(Filter.recent.includes(partial) && !Filter.recent.includes(full))
    precondition(Order.recent.sorted([full, partial]).first?.id == "a")
    precondition(Order.title.sorted([partial, full]).first?.id == "b")
    let client = Client { request in
        switch request["op"] as? String {
        case "unlock": return ["ok": true, "vault": request["path"]!, "generation": 1]
        case "search": return ["ok": true, "entries": [["id": request["vault"]!, "title": "Sample"]]]
        case "groups": return ["ok": true, "groups": []]
        case "upsert": return ["ok": false, "error": "conflict"]
        case "get":
            Thread.sleep(forTimeInterval: 0.1)
            return ["ok": true, "entry": ["id": "a", "password": "synthetic"]]
        default: return ["ok": true]
        }
    }
    let model = VaultModel(client: client)
    try await model.open(path: "/a", password: "sample")
    precondition(model.entries.first?.id == "/a")
    model.query = "Sample"
    try await model.open(path: "/b", password: "sample")
    precondition(model.entries.first?.id == "/b" && model.query.isEmpty)
    model.beginEditing(full)
    await model.save()
    precondition(model.draft == full && model.message != nil)
    model.switchTo(model.sessions[0])
    precondition(model.draft == nil && model.message == nil && model.entries.isEmpty)
    let pending = Task { try await model.request("get", ["id": "a"]) }
    try await Task.sleep(nanoseconds: 10_000_000)
    model.lock()
    do {
        _ = try await pending.value
        preconditionFailure("late disclosure")
    } catch {}
    precondition(model.active == nil && model.entries.isEmpty && model.sessions.count == 1)
    model.lock(all: true)
    precondition(model.sessions.isEmpty)
}
