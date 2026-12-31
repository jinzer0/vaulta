// macOS test runner only. Use the app's UniFFI bindings and connector service
// with a fresh synthetic vault. Accept only the next expected browser prompt.
import Foundation

@main
struct ServiceFixture {
    static func object(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    static func run() -> Bool {
        let args = CommandLine.arguments.dropFirst()
        let backup = args.elementsEqual(["backup"])
        let reopen = backup || args.elementsEqual(["reopen"])
        guard args.isEmpty || reopen else { return false }
        guard let dir = ProcessInfo.processInfo.environment["VAULTA_RUNTIME_DIR"],
              dir.range(of: #"^/tmp/vaulta-service-[a-zA-Z0-9_-]{6}/ipc$"#, options: .regularExpression) != nil,
              FileManager.default.fileExists(atPath: dir) == reopen else { return false }
        let service = VaultService()
        guard object(service.startConnectors())["ipc"] as? Bool == true else { return false }
        func execute(_ args: [String: Any]) -> [String: Any] {
            guard let data = try? JSONSerialization.data(withJSONObject: args) else { return [:] }
            return object(service.execute(request: String(decoding: data, as: UTF8.self)))
        }
        let exportPath = dir + "/export.kdbx"
        func open(_ op: String) -> [String: Any] {
            execute(["op": op, "path": backup ? exportPath : dir + "/test.kdbx", "password": "synthetic"])
        }
        let vault = open(reopen ? "unlock" : "create")
        guard var id = vault["vault"] as? String,
              var generation = vault["generation"] as? UInt64 else { return false }
        func lock() -> Bool {
            execute(["op": "lockAll"])["ok"] as? Bool == true && service.pendingApproval().isEmpty
        }
        func reopenVault() -> Bool {
            let reopened = open("unlock")
            guard reopened["ok"] as? Bool == true,
                  let newID = reopened["vault"] as? String,
                  let newGeneration = reopened["generation"] as? UInt64,
                  newGeneration != generation else { return false }
            id = newID
            generation = newGeneration
            return true
        }
        if !reopen {
            let now = Int(Date().timeIntervalSince1970)
            guard let period = (300...360).first(where: { $0 - now % $0 > 60 }) else { return false }
            let entry: [String: Any] = [
                "title": "Shop", "username": "fixture", "password": "sample", "kind": "login",
                "urls": ["https://shop.example.org/login"],
                "otp": "otpauth://totp/Shop?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&period=\(period)"
            ]
            guard execute(["op": "upsert", "vault": id, "generation": generation,
                           "entry": entry])["ok"] as? Bool == true else { return false }
        }
        #if FIREFOX
        let ext = "vaulta@vaulta.local"
        #else
        let ext = "nogghgfkkepcmjpkgckkhjnofnnknmpg"
        #endif
        while true {
            FileHandle.standardOutput.write(Data("ready\n".utf8))
            guard let command = readLine() else { return true }
            if command == "export-passkeys" {
                guard execute(["op": "export", "vault": id, "generation": generation,
                               "path": exportPath])["ok"] as? Bool == true else { return false }
                continue
            }
            if command == "delete-passkey" {
                let result = execute(["op": "search", "vault": id, "generation": generation])
                guard let entries = result["entries"] as? [[String: Any]] else { return false }
                let keys = entries.filter { $0["kind"] as? String == "passkey" }
                guard keys.count == 1, let key = keys[0]["id"] as? String else { return false }
                for action in ["trash", "delete"] {
                    guard execute(["op": action, "vault": id, "generation": generation,
                                   "id": key, "confirm": true])["ok"] as? Bool == true else { return false }
                }
                continue
            }
            if command == "seed-mappings" {
                for (kind, value) in [("card", "0000000000000000"), ("identity", "Test Person"),
                                      ("address", "Test City")] {
                    let fields: [[String: Any]] = [
                        ["name": "Selected", "value": value, "kind": "concealed", "protected": true],
                        ["name": "Ignored", "value": "Unmapped", "kind": "text", "protected": false]
                    ]
                    let entry: [String: Any] = [
                        "kind": kind, "title": "Synthetic " + kind,
                        "fields": fields, "urls": ["https://shop.example.org"]
                    ]
                    guard execute(["op": "upsert", "vault": id, "generation": generation,
                                   "entry": entry])["ok"] as? Bool == true else { return false }
                }
                continue
            }
            if command == "idle" {
                guard service.pendingApproval().isEmpty else { return false }
                continue
            }
            if command == "lock-reopen" {
                guard service.pendingApproval().isEmpty, lock(), reopenVault() else { return false }
                continue
            }
            let op: String
            switch command {
            case "lock", "relock:fill", "fill-selected", "hold:fill": op = "fill"
            case "deny:save", "hold:save": op = "save"
            case "pair", "search", "generate", "fill", "save", "passkeyCreate", "passkeyGet": op = command
            default: return false
            }
            let expected = op == "pair"
                ? "Pair browser extension \(ext) with the unlocked vault until lock"
                : "Browser \(op) • https://shop.example.org • extension \(ext)"
            let deadline = Date().addingTimeInterval(6)
            var approval = service.pendingApproval()
            while approval.isEmpty && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
                approval = service.pendingApproval()
            }
            let prompt = object(approval)
            guard let approvalID = prompt["id"] as? String, let summary = prompt["summary"] as? String,
                  summary.contains("\n" + expected) else { return false }
            if command == "fill-selected" {
                guard summary.hasSuffix(#" • disclose ["Selected"]"#) else { return false }
            }
            if command == "hold:save" { continue }
            if command == "hold:fill" {
                FileHandle.standardOutput.write(Data("ready\n".utf8))
                guard readLine() == "cancel" else { return false }
                let canceledBy = Date().addingTimeInterval(6)
                approval = service.pendingApproval()
                while object(approval)["id"] as? String == approvalID && Date() < canceledBy {
                    Thread.sleep(forTimeInterval: 0.01)
                    approval = service.pendingApproval()
                }
                guard approval.isEmpty else { return false }
                service.resolveApproval(id: approvalID, decision: 1)
                guard service.pendingApproval().isEmpty else { return false }
                continue
            }
            if command == "lock" || command == "relock:fill" {
                guard lock(), command != "relock:fill" || reopenVault() else { return false }
                // Try the obsolete approval after unlocking. It must not revive the fill.
            }
            service.resolveApproval(id: approvalID, decision: command == "deny:save" ? 0 : 1)
        }
    }

    static func main() {
        if !run() { exit(1) }
    }
}
