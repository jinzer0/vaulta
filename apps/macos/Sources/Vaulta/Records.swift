import Foundation

typealias Object = [String: Any]

struct EntryField: Codable, Equatable {
    var name = ""
    var value = ""
    var kind = "text"
    var protected = false
}

struct Attachment: Codable, Equatable {
    var name = ""
    var mime = ""
    var data = ""
}

struct Entry: Codable, Equatable, Identifiable {
    var id = ""
    var title = ""
    var username = ""
    var kind = "login"
    var group = ""
    var tags: [String] = []
    var favorite = false
    var trashed = false
    var lastUsed: UInt64 = 0
    var password = ""
    var urls: [String] = []
    var notes = ""
    var otp = ""
    var fields: [EntryField] = []
    var attachments: [Attachment] = []
    var hasOtp = false
    var autoType = true
    var editVersion: String?

    static let kinds = [
        "login", "note", "secret", "otp", "recovery", "api", "token", "database",
        "ssh", "card", "identity", "address", "passkey",
    ]

    static func parse(_ value: Object) throws -> Self {
        let merged = try Entry().json().merging(value) { _, supplied in supplied }
        return try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: merged))
    }

    func json() throws -> Object {
        guard let data = try JSONSerialization.jsonObject(with: JSONEncoder().encode(self)) as? Object
        else { throw Failure.invalid }
        return data
    }

    func hidesByDefault(_ key: String) -> Bool {
        if key == "username" { return false }
        guard key.hasPrefix("custom:") else { return true }
        // The core addresses fields by exact UTF-8 keys, while Swift's
        // String equality also matches canonically equivalent spellings.
        let name = key.dropFirst("custom:".count).utf8
        guard let field = fields.first(where: { $0.name.utf8.elementsEqual(name) }) else { return true }
        return field.protected || field.kind == "concealed"
    }

    var symbol: String {
        switch kind {
        case "note": "note.text"
        case "otp": "timer"
        case "recovery": "lifepreserver"
        case "card": "creditcard"
        case "ssh": "terminal"
        case "database": "cylinder"
        case "identity", "address": "person.text.rectangle"
        case "login": "person.crop.circle"
        default: "key"
        }
    }
}

enum Filter: Hashable {
    case all, favorites, recent, otp, trash
    case group(String)
    case tag(String)
    func includes(_ entry: Entry) -> Bool {
        switch self {
        case .favorites: entry.favorite
        case .recent: entry.lastUsed > 0
        case .otp: entry.hasOtp || entry.kind == "otp"
        case .group(let path): entry.group == path || entry.group.hasPrefix(path + "/")
        case .tag(let name): entry.tags.contains(name)
        default: true
        }
    }
}

enum Order: String, CaseIterable {
    case title = "Title"
    case recent = "Recently used"
    case username = "Username"
    func sorted(_ entries: [Entry]) -> [Entry] {
        entries.sorted {
            if self == .recent && $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
            let lhs = self == .username ? $0.username : $0.title
            let rhs = self == .username ? $1.username : $1.title
            let comparison = lhs.localizedStandardCompare(rhs)
            return comparison == .orderedSame ? $0.id < $1.id : comparison == .orderedAscending
        }
    }
}

struct VaultGroup: Codable, Identifiable {
    var path = ""
    var search: Bool?
    var autoType: Bool?
    var effectiveSearch = true
    var effectiveAutoType = true
    var id: String { path }
}

struct Session: Identifiable, Equatable {
    let id: String
    let generation: UInt64
    let path: String
    let readOnly: Bool
    let canCreateEditableCopy: Bool
    var name: String { URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent }
    var credentials: Object { ["vault": id, "generation": generation] }
    init(_ data: Object, path: String, readOnly: Bool = false) throws {
        guard let vault = data["vault"] as? String, let version = data["generation"] as? NSNumber
        else { throw Failure.invalid }
        id = vault
        generation = version.uint64Value
        self.path = path
        self.readOnly = readOnly || data["readOnly"] as? Bool == true
        canCreateEditableCopy = !readOnly && self.readOnly && data["canCreateEditableCopy"] as? Bool == true
    }
}
