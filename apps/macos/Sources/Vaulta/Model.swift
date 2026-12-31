import AppKit

enum Failure: LocalizedError {
    case invalid, stale
    case core(String)
    var errorDescription: String? {
        switch self {
        case .invalid: "The vault returned an unreadable result."
        case .stale: "This session has ended."
        case .core(let code):
            switch code {
            case "locked": "Vault locked. Unlock to continue."
            case "conflict", "external_change":
                "The file changed. Reopen it and review the latest version before editing."
            case "readOnly": "This vault is read-only."
            case "unlock", "keyfile": "Check the password, key file and database format."
            case "invalidOtp": "The OTP URI is invalid. Review the secret and options."
            case "alreadyOpen": "This vault is already open. Select it in the sidebar."
            case "unsupported": "This file format is unsupported."
            case "verification", "corrupt": "File verification failed. Review the available encrypted backups."
            case "noSpace": "Free disk space, then retry the save."
            default: "Vault operation failed. Check file access, credentials and available space."
            }
        }
    }
}

// Never replay queued work against a different session. Lock bypasses the work queue.
struct Client {
    let execute: (Object) -> Object
    private let queue = DispatchQueue(label: "Vaulta.requests", qos: .userInitiated)
    init(_ execute: @escaping (Object) -> Object) { self.execute = execute }
    func run(_ data: Object) async throws -> Object {
        let reply: Object = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: execute(data)) }
        }
        guard reply["ok"] as? Bool == true else { throw Failure.core(reply["error"] as? String ?? "") }
        return reply
    }
}

enum Panel: Identifiable, Equatable {
    case open, create, rotate, backups, groups, edit, quick, editableCopy
    var id: Self { self }
}

@MainActor final class VaultModel: ObservableObject {
    private let client: Client
    @Published private(set) var sessions: [Session] = []
    @Published private(set) var active: Session?
    @Published private(set) var sessionID = UUID()
    @Published var entries: [Entry] = []
    @Published var detail: Entry?
    @Published var draft: Entry?
    @Published var message: String?
    @Published var panel: Panel?
    @Published var groups: [VaultGroup] = []
    @Published var tags: [String] = []
    @Published var query = "" {
        didSet {
            guard oldValue != query else { return }
            refreshToken = UUID()
            entries = []
            clearSelection()
        }
    }
    @Published var filter = Filter.all
    @Published var order = Order.title
    @Published private var recentOrder = Order.recent
    @Published var busy = false
    @Published var focusDetail = false
    @Published var lastPath = ""
    private(set) var selectionToken = UUID()
    private(set) var draftToken = UUID()
    private var replacing: Session?
    private var refreshToken = UUID()
    private var pasteboardStamp: Int?
    private let privateBoard: NSPasteboard?
    private var board: NSPasteboard { privateBoard ?? .general }

    private let settings: DesktopSettings

    init(client: Client, board: NSPasteboard? = nil, settings: DesktopSettings? = nil) {
        self.settings = settings ?? DesktopSettings()
        self.client = client
        self.privateBoard = board
    }
    var readOnly: Bool { active?.readOnly ?? true }
    var effectiveOrder: Order {
        get { filter == .recent ? recentOrder : order }
        set {
            if filter == .recent { recentOrder = newValue } else { order = newValue }
        }
    }
    var visible: [Entry] { effectiveOrder.sorted(entries.filter(filter.includes)) }

    func report(_ message: String) { self.message = message }

    private func reset() {
        sessionID = UUID()
        clearSelection()
        refreshToken = UUID()
        clearClipboard()
        panel = nil
        active = nil
        draft = nil
        busy = false
        message = nil
        entries = []
        groups = []
        tags = []
        filter = .all
        query = ""
    }

    func switchTo(_ next: Session) {
        guard active != next, sessions.contains(next) else { return }
        reset()
        active = next
        lastPath = next.path
    }

    func lock(all: Bool = false) {
        let current = active
        reset()
        if all {
            sessions.removeAll()
            _ = client.execute(["op": "lockAll"])
        } else if let current {
            sessions.removeAll { $0 == current }
            revoke(current)
        }
    }

    private func revoke(_ session: Session) {
        let reply = client.execute(session.credentials.merging(["op": "lock"]) { _, new in new })
        guard reply["ok"] as? Bool != true else { return }
        // Rotation may have advanced the generation before the UI received
        // its reply. Handles are unique per open and never reused.
        let latest = client.execute(["op": "status", "vault": session.id])
        guard let generation = latest["generation"] else { return }
        _ = client.execute(["op": "lock", "vault": session.id, "generation": generation])
    }

    func poll() {
        // Status only takes the registry lock. Never queue this check behind
        // the KDF for another vault or a long attachment save.
        for session in sessions {
            if !isCurrent(session, changingGeneration: replacing == session) {
                if active == session { lock() }
                sessions.removeAll { $0 == session }
            }
        }
    }

    private func isCurrent(_ session: Session, changingGeneration: Bool = false) -> Bool {
        var request: Object = ["op": "status", "vault": session.id]
        // A local restore or rotation advances the generation just before the
        // new credentials arrive. Still check for a lock during that interval.
        if !changingGeneration { request["generation"] = session.generation }
        return client.execute(request)["ok"] as? Bool == true
    }

    func open(path: String, password: String, key: String = "", create: Bool = false, readOnly: Bool = false)
        async throws
    {
        let token = sessionID
        var body: Object = [
            "op": create ? "create" : "unlock", "path": path, "password": password, "readOnly": readOnly,
        ]
        body["timeout"] = settings.timeout
        if !key.isEmpty { body["keyfile"] = key }
        // Opening a vault must not sit behind requests for a previous session.
        let result = try await Client(client.execute).run(body)
        let next = try Session(result, path: path, readOnly: readOnly)
        guard token == sessionID else {
            revoke(next)
            throw Failure.stale
        }
        sessions.append(next)
        switchTo(next)
        await refresh()
    }

    func request(_ op: String, _ data: Object = [:]) async throws -> Object {
        guard let session = active else { throw Failure.stale }
        let token = sessionID
        var body = data
        body["op"] = op
        body.merge(session.credentials) { _, new in new }
        do {
            let reply = try await client.run(body)
            guard sessionID == token else { throw Failure.stale }
            // A connector can revoke or rotate the session while a successful
            // response is waiting for the main actor.
            let next = op == "rotate" || op == "restore"
            if !next && replacing == session { throw Failure.stale }
            let expected = next ? try Session(reply, path: session.path) : session
            guard isCurrent(expected) else { throw Failure.core("locked") }
            return reply
        } catch {
            guard sessionID == token else { throw Failure.stale }
            if case Failure.core("locked") = error,
                replacing != session || op == "rotate" || op == "restore" { lock() }
            throw error
        }
    }

    func perform(_ action: () async throws -> Void) async {
        guard !busy else { return }
        let token = sessionID
        message = nil
        busy = true
        defer { if token == sessionID { busy = false } }
        do { try await action() } catch { if token == sessionID { report(error.localizedDescription) } }
    }

    func replaceCredentials(_ op: String, _ data: Object) async {
        await perform {
            guard let old = active else { throw Failure.stale }
            replacing = old
            defer { if replacing == old { replacing = nil } }
            let result = try await request(op, data)
            let next = try Session(result, path: old.path)
            sessions.removeAll { $0 == old }
            sessions.append(next)
            switchTo(next)
            await refresh()
        }
    }

    func search(_ text: String, trash: Bool = false) async throws -> [Entry] {
        let reply = try await request("search", ["query": text, "trash": trash])
        guard let list = reply["entries"] as? [Object] else { throw Failure.invalid }
        return try list.map(Entry.parse)
    }

    // Return can arrive before the debounced search has run. Never open a
    // row from the preceding query or steal focus from a later selection.
    func submitSearch() async {
        let token = selectionToken
        do {
            let rows = try await search(query, trash: filter == .trash)
            guard token == selectionToken, !Task.isCancelled else { return }
            entries = rows
            if let first = visible.first { await select(first.id, focus: true) }
        } catch { if token == selectionToken { report(error.localizedDescription) } }
    }

    func refresh() async {
        guard active != nil else { return }
        let token = UUID()
        refreshToken = token
        let text = query
        let trash = filter == .trash
        do {
            let list = try await search(text, trash: trash)
            guard token == refreshToken && !Task.isCancelled else { return }
            entries = list
            if text.isEmpty && !trash { tags = Set(list.flatMap(\.tags)).sorted() }
            let reply = try await request("groups")
            guard token == refreshToken, let rows = reply["groups"] as? [Object] else { return }
            groups = try JSONDecoder().decode(
                [VaultGroup].self, from: JSONSerialization.data(withJSONObject: rows))
        } catch { if token == refreshToken { report(error.localizedDescription) } }
    }

    func clearSelection() {
        selectionToken = UUID()
        focusDetail = false
        detail = nil
    }

    func select(_ id: String?, focus: Bool = false) async {
        clearSelection()
        let token = selectionToken
        guard let id else { return }
        do {
            let result = try await request("get", ["id": id])
            guard token == selectionToken, let row = result["entry"] as? Object else { return }
            let item = try Entry.parse(row)
            guard item.id == id else { throw Failure.invalid }
            // Keep Recent and the current sort in sync without copying any
            // private detail fields back into the searchable summaries.
            if let index = entries.firstIndex(where: { $0.id == id }) {
                entries[index].lastUsed = item.lastUsed
            }
            detail = item
            focusDetail = focus
        } catch { if token == selectionToken { report(error.localizedDescription) } }
    }

    func beginEditing(_ entry: Entry) {
        guard !readOnly else { return }
        message = nil
        // Consecutive unsaved entries have no ID and may share a sidebar selection.
        draftToken = UUID()
        draft = entry
        panel = .edit
    }

    func save() async {
        guard let item = draft, !readOnly else { return }
        await perform {
            let editingSession = sessionID
            var fields = try item.json()
            for key in ["lastUsed", "autoType", "hasOtp", "trashed"] { fields.removeValue(forKey: key) }
            if item.id.isEmpty { fields.removeValue(forKey: "id") }
            let reply = try await request("upsert", ["entry": fields])
            guard let id = reply["id"] as? String else { throw Failure.invalid }
            draft = nil
            panel = nil
            query = ""
            filter = .all
            await refresh()
            if !Task.isCancelled && editingSession == sessionID { await select(id, focus: true) }
        }
    }

    func change(_ op: String, id: String, confirmed: Bool = false) async {
        guard !readOnly, op != "delete" || confirmed else { return }
        await perform {
            _ = try await request(op, ["id": id, "confirm": confirmed])
            clearSelection()
            await refresh()
        }
    }

    func copyField(_ field: String, id: String) async {
        let token = sessionID
        do {
            let result = try await request("copy", ["field": field, "id": id])
            guard let value = result["value"] as? String else { throw Failure.invalid }
            copy(value)
        } catch { if token == sessionID { report(error.localizedDescription) } }
    }

    func copy(_ value: String) {
        guard let session = active else { return }
        guard replacing != session else { return }
        guard isCurrent(session) else {
            lock()
            return
        }
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(value, forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        guard board.writeObjects([item]) else { return report("Unable to copy.") }
        let stamp = board.changeCount
        pasteboardStamp = stamp
        let interval = settings.clipboard
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(interval))
            if self?.pasteboardStamp == stamp { self?.clearClipboard() }
        }
    }

    private func clearClipboard() {
        guard let stamp = pasteboardStamp else { return }
        if board.changeCount == stamp { board.clearContents() }
        pasteboardStamp = nil
    }
}
