import Foundation

struct Recovery: Codable {
    struct Code: Codable {
        let value: String
        var used = false
    }
    struct Batch: Codable {
        let retired: Date
        let codes: [Code]
    }
    var history: [Batch] = []
    var codes: [Code] = []
    var phrase = ""
    var key = ""
    var unused: Int { codes.filter { !$0.used }.count }
    var words: [String] { phrase.split(whereSeparator: \.isWhitespace).map(String.init) }

    mutating func issue(_ text: String) {
        let next = text.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        guard !next.isEmpty else { return }
        if !codes.isEmpty { history.insert(Batch(retired: Date(), codes: codes), at: 0) }
        codes = next.map { Code(value: String($0)) }
    }
}

struct OTPSetup {
    var mode = "totp"
    var algorithm = "SHA1"
    var digits = 6
    var period = 30
    var secret = ""
    var pin = ""

    func uri(label: String) -> String {
        let name = label.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        var url = URLComponents()
        url.scheme = mode == "motp" ? "motp" : "otpauth"
        url.host = mode == "motp" ? "Vaulta" : mode
        url.percentEncodedPath = "/" + (name.isEmpty ? "Vaulta" : name)
        var params = [URLQueryItem(name: "secret", value: secret.filter { !$0.isWhitespace })]
        if mode == "motp" { params.append(URLQueryItem(name: "pin", value: pin)) }
        if mode == "totp" {
            params += [URLQueryItem(name: "algorithm", value: algorithm),
                       URLQueryItem(name: "period", value: String(period)),
                       URLQueryItem(name: "digits", value: String(digits))]
        }
        url.queryItems = params
        return url.string ?? ""
    }
}

struct GeneratorOptions: Equatable {
    var kind = "password"
    private var passwordLength = 20, usernameLength = 12, pinLength = 6
    private var passphraseCase = "lower", usernameCase = "lower"
    var lower = true, upper = true, passwordDigits = true, symbols = true, requireEach = true
    var usernameDigits = true
    var exclude = "", separator = "-", prefix = "", suffix = ""
    var words = 6

    var length: Int {
        get {
            switch kind {
            case "username": usernameLength
            case "pin": pinLength
            default: passwordLength
            }
        }
        set {
            switch kind {
            case "username": usernameLength = newValue
            case "pin": pinLength = newValue
            default: passwordLength = newValue
            }
        }
    }

    var casing: String {
        get { kind == "username" ? usernameCase : passphraseCase }
        set {
            if kind == "username" { usernameCase = newValue } else { passphraseCase = newValue }
        }
    }

    var payload: [String: Any] {
        switch kind {
        case "passphrase": return ["kind":kind, "words":words, "separator":separator, "case":casing]
        case "username": return ["kind":kind, "length":length, "case":casing, "digits":usernameDigits,
                                 "prefix":prefix, "suffix":suffix]
        case "pin": return ["kind":kind, "length":length]
        default: return ["kind":kind, "length":length, "lower":lower, "upper":upper, "digits":passwordDigits,
                         "symbols":symbols, "requireEach":requireEach, "exclude":exclude]
        }
    }
}

struct ReleaseGate {
    let session: UUID
    private var approved = false
    private var cancelled = false
    init(session: UUID) { self.session = session }
    mutating func approve() { approved = true }
    mutating func permits(_ current: UUID, targetMatches: Bool) -> Bool {
        if session != current || !targetMatches { cancelled = true }
        return approved && !cancelled
    }
}

enum Substitutions {
    enum Failure: Error { case invalid }
    enum Step: Equatable { case text(String), tab, enter }

    // Tokenize the template only. Inserted values never become new control instructions.
    static func type(_ source: String, _ values: [String:String], controls: Bool = true) throws -> [Step] {
        guard !source.isEmpty, source.utf8.count <= 4096 else { throw Failure.invalid }
        var result = [Step]()
        var rest = source[...]
        while !rest.isEmpty {
            if rest.first == "{" {
                guard let end = rest.firstIndex(of: "}") else { throw Failure.invalid }
                let key = String(rest[rest.index(after: rest.startIndex)..<end])
                rest = rest[rest.index(after: end)...]
                if controls && key == "TAB" { result.append(.tab) }
                else if controls && key == "ENTER" { result.append(.enter) }
                else if let value = values[key], !value.isEmpty { result.append(.text(value)) }
                else { throw Failure.invalid }
            } else {
                let literal = rest.prefix { $0 != "{" }
                guard !literal.contains("}") else { throw Failure.invalid }
                result.append(.text(String(literal)))
                rest = rest.dropFirst(literal.count)
            }
        }
        for case let .text(value) in result {
            guard value.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
                throw Failure.invalid
            }
        }
        return result
    }

    static func expand(_ template: String, _ values: [String:String]) throws -> String {
        try type(template, values, controls: false).map {
            if case let .text(value) = $0 { return value }
            throw Failure.invalid
        }.joined()
    }

    static func command(_ source: String, _ values: [String:String]) throws -> [String] {
        let lines = source.components(separatedBy: "\n")
        guard lines[0].hasPrefix("/"), !lines[0].contains("{") else { throw Failure.invalid }
        return try lines.map { try expand($0, values) }
    }

    static func web(_ template: String, _ values: [String:String]) throws -> URL {
        let resolved = try expand(template, values)
        guard let url = URL(string: resolved), url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil else { throw Failure.invalid }
        return url
    }
}
