import Darwin
import Foundation

private typealias Object = [String: Any]

// Fail with the source line only. Never log a request or its payload.
private func check(_ condition: Bool, line: Int = #line) {
    if !condition {
        fputs("Offline verification failed at Offline.swift line \(line)\n", stderr)
        exit(1)
    }
}

// Connecting UDP to loopback does not send a packet. A bind to port zero
// would select an ephemeral loopback port. Both must be denied by the OS.
private func requireNetworkDenial(outbound: Bool) {
    let fd = socket(AF_INET, outbound ? SOCK_DGRAM : SOCK_STREAM, 0)
    if fd == -1 {
        check(errno == EPERM || errno == EACCES)
        return
    }
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
    address.sin_port = outbound ? UInt16(9).bigEndian : 0
    let length = socklen_t(address.sin_len)
    withUnsafePointer(to: &address) { pointer in
        pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            let result = outbound ? Darwin.connect(fd, $0, length) : Darwin.bind(fd, $0, length)
            check(result == -1 && (errno == EPERM || errno == EACCES))
        }
    }
}

@main
private struct Offline {
    static func main() {
        requireNetworkDenial(outbound: false)
        requireNetworkDenial(outbound: true)
        do {
            try run()
        } catch {
            fputs("Offline fixture or bridge data unavailable\n", stderr)
            exit(1)
        }
    }

    static func run() throws {
        let stage = CommandLine.arguments.last
        let directory = FileManager.default.currentDirectoryPath
        check(directory.hasPrefix("/private/tmp/vaulta-offline."))
        let file = URL(fileURLWithPath: directory).appendingPathComponent("fixture.kdbx")
        let service = VaultService()
        var session: Object = [:]
        @discardableResult
        func call(_ op: String, _ args: Object = [:], error: String? = nil,
                  line: Int = #line) throws -> Object {
            var request = session.merging(args) { _, new in new }
            request["op"] = op
            let data = try JSONSerialization.data(withJSONObject: request)
            let result = service.execute(request: String(decoding: data, as: UTF8.self))
            let reply = try JSONSerialization.jsonObject(with: Data(result.utf8)) as? Object ?? [:]
            check(reply["ok"] as? Bool == (error == nil) && reply["error"] as? String == error,
                  line: line)
            return reply
        }

        let creating = stage == "create"
        let updated = stage == "verify"
        let master = "vaulta-synthetic-only"
        let password = "fixture-secret"
        let attachment = Data("Offline synthetic document\u{0}복구".utf8)
        let uri = "otpauth://totp/Test?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8"
        if !creating {
            try call("unlock", ["path": file.path, "password": "wrong"], error: "unlock")
        }
        let handle = try call(creating ? "create" : "unlock", ["path": file.path, "password": master])
        session["vault"] = handle["vault"]
        session["generation"] = handle["generation"]
        let ids: [String]
        if creating {
            let entries: [Object] = [
                ["kind": "login", "title": "Work", "username": "alice", "password": password,
                 "urls": ["https://work.invalid"], "otp": uri,
                 "attachments": [["name": "notes.txt", "mime": "text/plain",
                                   "data": attachment.base64EncodedString()]]],
                ["kind": "login", "title": "Untouched", "password": "secret-fixture"],
                ["kind": "login", "title": "Remove", "password": "synthetic-password"]
            ]
            ids = try entries.map { try call("upsert", ["entry": $0])["id"] as? String ?? "" }
            // The test oracle records only generated IDs outside the vault.
            FileHandle.standardOutput.write(try JSONEncoder().encode(ids))
        } else {
            ids = try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile())
        }
        check(ids.count == 3 && Set(ids).count == 3 && !ids.contains(""))
        func search(_ query: String = "", trash: Bool = false) throws -> [String] {
            let result = try call("search", ["query": query, "trash": trash])
            let entries = result["entries"] as? [Object]
            check(entries != nil)
            return (entries ?? []).map {
                check($0["password"] == nil && $0["otp"] == nil)
                return $0["id"] as? String ?? ""
            }
        }

        check(try search().sorted() == (updated ? Array(ids.prefix(2)) : ids).sorted())
        check(try search(trash: true).isEmpty)
        check(try search("WORK.INVALID") == [ids[0]])
        check(try search(password).isEmpty)
        let work = try call("get", ["id": ids[0]])["entry"] as? Object ?? [:]
        check(work["kind"] as? String == "login" && work["title"] as? String == "Work")
        check(work["username"] as? String == (updated ? "bob" : "alice"))
        check(work["password"] as? String == password)
        check(work["urls"] as? [String] == ["https://work.invalid"])
        check(work["otp"] as? String == uri)
        let files = work["attachments"] as? [Object] ?? []
        check(files.count == 1 && files.first?["name"] as? String == "notes.txt")
        check(files.first?["mime"] as? String == "text/plain")
        check(files.first?["data"] as? String == attachment.base64EncodedString())
        let untouched = try call("get", ["id": ids[1]])["entry"] as? Object ?? [:]
        check(untouched["kind"] as? String == "login")
        check(untouched["title"] as? String == "Untouched")
        check(untouched["password"] as? String == "secret-fixture")
        // RFC 6238 Appendix B, SHA-1 at Unix time 59.
        check(try call("otp", ["id": ids[0], "unix": 59])["code"] as? String == "94287082")
        if stage == "edit" {
            check(try search("Remove") == [ids[2]])
            try call("upsert", ["entry": ["id": ids[0], "username": "bob"]])
            try call("trash", ["id": ids[2]])
            check(try search(trash: true) == [ids[2]])
            try call("delete", ["id": ids[2]], error: "confirmationRequired")
            try call("delete", ["id": ids[2], "confirm": true])
            try call("export", ["path": directory + "/export.kdbx"])
        } else if updated {
            check(!FileManager.default.fileExists(atPath: directory + "/../create"))
            check(!FileManager.default.fileExists(atPath: directory + "/../edit"))
            try call("get", ["id": ids[2]], error: "notFound")
            check(try search("alice").isEmpty)
            check(try search("bob") == [ids[0]])
        }
        try call("lock")
        try call("get", ["id": ids[0]], error: "locked")
        try call("otp", ["id": ids[0], "unix": 59], error: "locked")
        let bytes = try Data(contentsOf: file)
        check(bytes.range(of: attachment) == nil)
        for value in [master, password, uri, "secret-fixture", "synthetic-password"] {
            check(bytes.range(of: Data(value.utf8)) == nil)
        }
    }
}
