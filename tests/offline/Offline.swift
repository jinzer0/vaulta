import Darwin
import Foundation

private typealias Object = [String: Any]
private typealias FixtureAttachment = (name: String, mime: String, bytes: Data)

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
        let creating = stage == "create"
        let verifying = stage == "verify"
        let files = FileManager.default
        let directory = files.currentDirectoryPath
        check(directory.hasPrefix("/private/tmp/vaulta-offline."))
        if verifying {
            check(!files.fileExists(atPath: directory + "/../create"))
            check(!files.fileExists(atPath: directory + "/../edit"))
            check(try files.contentsOfDirectory(atPath: directory) == ["fixture.kdbx"])
        }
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

        let master = "vaulta-synthetic-only"
        let password = "fixture-secret"
        let attachment = Data("Offline synthetic document\u{0}복구".utf8)
        let sharedBytes = Data(0xf0...0xff)
        let workFiles: [FixtureAttachment] = [
            ("notes.txt", "text/plain", attachment)
        ]
        let untouchedFiles: [FixtureAttachment] = [
            ("notes.txt", "text/plain", Data("Untouched synthetic document\n".utf8)),
            ("shared.bin", "application/octet-stream", sharedBytes),
            ("empty.txt", "text/plain", Data())
        ]
        let retainedFiles: [FixtureAttachment] = [
            ("notes.txt", "text/plain", attachment),
            ("공유.bin", "application/x-vaulta-fixture", sharedBytes),
            ("recovery.json", "application/json", Data(#"{"fixture":"retained","revision":1}"#.utf8))
        ]
        func attachmentInputs(_ attachments: [FixtureAttachment]) -> [Object] {
            attachments.map { ["name": $0.name, "mime": $0.mime, "data": $0.bytes.base64EncodedString()] }
        }
        func verifyAttachments(_ entry: Object, id: String, expected: [FixtureAttachment]) throws {
            check(entry["id"] as? String == id)
            let attachments = entry["attachments"] as? [Object] ?? []
            check(attachments.count == expected.count)
            for fixture in expected {
                let attachment = attachments.first { $0["name"] as? String == fixture.name }
                check(attachment?["mime"] as? String == fixture.mime)
                // Canonical Base64 equality checks both the contents and length in the entry.
                check(attachment?["data"] as? String == fixture.bytes.base64EncodedString())
                let reply = try call("attachment", ["id": id, "name": fixture.name])
                check(reply["mime"] as? String == fixture.mime)
                let bytes = (reply["data"] as? String).flatMap { Data(base64Encoded: $0) }
                check(bytes?.count == fixture.bytes.count && bytes == fixture.bytes)
            }
        }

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
                 "attachments": attachmentInputs(workFiles)],
                ["kind": "login", "title": "Untouched", "password": "secret-fixture",
                 "attachments": attachmentInputs(untouchedFiles)],
                ["kind": "login", "title": "Remove", "password": "synthetic-password"],
                ["kind": "login", "title": "Retained", "attachments": attachmentInputs(retainedFiles)]
            ]
            ids = try entries.map { try call("upsert", ["entry": $0])["id"] as? String ?? "" }
            // The test oracle records only generated IDs outside the vault.
            FileHandle.standardOutput.write(try JSONEncoder().encode(ids))
        } else {
            ids = try JSONDecoder().decode([String].self, from: FileHandle.standardInput.readDataToEndOfFile())
        }
        check(ids.count == 4 && Set(ids).count == 4 && !ids.contains(""))
        let (workID, untouchedID, removeID, retainedID) = (ids[0], ids[1], ids[2], ids[3])
        let activeIDs = [workID, untouchedID].sorted()
        func search(_ query: String = "", trash: Bool = false) throws -> [String] {
            let result = try call("search", ["query": query, "trash": trash])
            let entries = result["entries"] as? [Object]
            check(entries != nil)
            return (entries ?? []).map {
                check($0["password"] == nil && $0["otp"] == nil)
                return $0["id"] as? String ?? ""
            }
        }

        check(try search().sorted() == (verifying ? activeIDs : ids.sorted()))
        check(try search(trash: true) == (verifying ? [retainedID] : []))
        check(try search("WORK.INVALID") == [workID])
        check(try search(password).isEmpty)
        let work = try call("get", ["id": workID])["entry"] as? Object ?? [:]
        check(work["kind"] as? String == "login" && work["title"] as? String == "Work")
        check(work["username"] as? String == (verifying ? "bob" : "alice"))
        check(work["password"] as? String == password)
        check(work["urls"] as? [String] == ["https://work.invalid"])
        check(work["otp"] as? String == uri)
        try verifyAttachments(work, id: workID, expected: workFiles)
        let untouched = try call("get", ["id": untouchedID])["entry"] as? Object ?? [:]
        check(untouched["kind"] as? String == "login")
        check(untouched["title"] as? String == "Untouched")
        check(untouched["password"] as? String == "secret-fixture")
        try verifyAttachments(untouched, id: untouchedID, expected: untouchedFiles)
        let retained = try call("get", ["id": retainedID])["entry"] as? Object ?? [:]
        check(retained["kind"] as? String == "login" && retained["title"] as? String == "Retained")
        check(retained["trashed"] as? Bool == verifying)
        try verifyAttachments(retained, id: retainedID, expected: retainedFiles)
        // RFC 6238 Appendix B, SHA-1 at Unix time 59.
        check(try call("otp", ["id": workID, "unix": 59])["code"] as? String == "94287082")
        if stage == "edit" {
            check(try search("Remove") == [removeID])
            try call("upsert", ["entry": ["id": workID, "username": "bob"]])
            try call("trash", ["id": removeID])
            check(try search(trash: true) == [removeID])
            try call("delete", ["id": removeID], error: "confirmationRequired")
            try call("delete", ["id": removeID, "confirm": true])
            try call("trash", ["id": retainedID])
            check(try search().sorted() == activeIDs)
            check(try search(trash: true) == [retainedID])
            check(try (call("backups")["paths"] as? [String])?.isEmpty == false)
            try call("export", ["path": directory + "/export.kdbx"])
        } else if verifying {
            check(try (call("backups")["paths"] as? [String])?.isEmpty == true)
            try call("get", ["id": removeID], error: "notFound")
            check(try search("alice").isEmpty)
            check(try search("bob") == [workID])
        }
        try call("lock")
        try call("get", ["id": workID], error: "locked")
        try call("otp", ["id": workID, "unix": 59], error: "locked")
        let bytes = try Data(contentsOf: file)
        for attachment in workFiles + untouchedFiles + retainedFiles where !attachment.bytes.isEmpty {
            check(bytes.range(of: attachment.bytes) == nil)
        }
        for value in [master, password, uri, "secret-fixture", "synthetic-password"] {
            check(bytes.range(of: Data(value.utf8)) == nil)
        }
    }
}
