// Exercise the app's real connector service in an isolated synthetic vault.
import Darwin
import Foundation

@main enum CrossLockFixture {
    static func emit(_ value: String) {
        FileHandle.standardOutput.write(Data((value + "\n").utf8))
    }

    static func main() throws {
        let service = VaultService()
        func parse(_ json: String) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:]
        }
        func run(_ row: [String: Any]) throws -> [String: Any] {
            let data = try JSONSerialization.data(withJSONObject: row)
            return try parse(service.execute(request: String(decoding: data, as: UTF8.self)))
        }
        let ipc = try parse(service.startConnectors())
        guard ipc["ipc"] as? Bool == true, ipc["ssh"] as? Bool == true else { exit(21) }
        let path = FileManager.default.currentDirectoryPath + "/fixture.kdbx"
        func open(_ op: String) throws -> [String: Any] {
            try run(["op": op, "path": path, "password": "synthetic-cross-lock"])
        }
        var active = try open("create")
        guard active["ok"] as? Bool == true else { exit(22) }
        func save(_ entry: [String: Any]) throws -> [String: Any] {
            try run(["op": "upsert", "vault": active["vault"]!, "generation": active["generation"]!, "entry": entry])
        }
        let login = try save(["kind":"login", "title":"Login fixture", "username":"synthetic-user",
                              "password":"synthetic-hidden", "urls":["https://example.invalid"]])
        let key = try run(["op":"sshGenerate", "algorithm":"ed25519",
                           "vault":active["vault"]!, "generation":active["generation"]!])
        guard let loginID = login["id"] as? String, let publicKey = key["publicKey"] as? String,
              let privateKey = key["privateKey"] as? String else { exit(23) }
        try publicKey.write(toFile: "fixture.pub", atomically: true, encoding: .utf8)
        let saved = try save(["kind":"ssh", "title":"SSH fixture", "password":privateKey,
                              "fields":[["name":"Vaulta.agent", "value":"true"]]])
        guard saved["ok"] as? Bool == true else { exit(24) }
        func handle() { emit("HANDLE \(active["vault"]!) \(loginID)") }
        handle()
        while let command = readLine() {
            if command == "stop" { return }
            let args = command.split(separator: " ", maxSplits: 1)
            guard args.count == 2, ["allow", "cancel"].contains(args[0]) else { exit(25) }
            let deadline = Date().addingTimeInterval(5)
            var raw = service.pendingApproval()
            while raw.isEmpty && Date() < deadline {
                usleep(10_000)
                raw = service.pendingApproval()
            }
            guard !raw.isEmpty else { exit(26) }
            let pending = try parse(raw)
            guard let id = pending["id"] as? String, let label = pending["summary"] as? String,
                  label.contains(args[1]) else { exit(27) }
            if args[0] == "allow" {
                service.resolveApproval(id: id, decision: 1)
                emit("ALLOWED")
            } else {
                let previous = active["vault"] as? String
                let locked = try run(["op":"lockAll"])
                guard locked["ok"] as? Bool == true, service.pendingApproval().isEmpty else { exit(28) }
                active = try open("unlock")
                guard active["ok"] as? Bool == true,
                      active["vault"] as? String != previous else { exit(29) }
                service.resolveApproval(id: id, decision: 1)
                guard service.pendingApproval().isEmpty else { exit(30) }
                handle()
            }
        }
    }
}
