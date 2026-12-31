import Foundation
import CoreGraphics
import Testing
import VaultBridge
@testable import Vaulta

@Test func featureChecks() throws {
    var entry = Entry()
    entry[feature: "Scope"] = "api.read"
    entry[feature: "Scope"] = "api.write"
    #expect(entry.fields.count == 1 && entry.fields[0].protected && entry[feature: "Scope"] == "api.write")
    entry[feature: "Scope"] = ""
    #expect(entry.fields.isEmpty)
}

@Test func featureChecksAttachments() throws {
    var entry = Entry()
    let txt = Data("문서\n".utf8)
    let pdf = NSMutableData()
    var rect = CGRect(x: 0, y: 0, width: 100, height: 100)
    guard let consumer = CGDataConsumer(data: pdf), let context = CGContext(consumer: consumer, mediaBox: &rect, nil)
    else { throw Failure.invalid }
    context.beginPDFPage(nil)
    context.fill(rect)
    context.endPDFPage()
    context.closePDF()
    entry.attachments = [Attachment(name:"a.txt", data:txt.base64EncodedString()),
                         Attachment(name:"b.pdf", data: (pdf as Data).base64EncodedString())]
    let reopened = try Entry.parse(entry.json())
    let a = try LocalFile.decode(reopened.attachments[0])
    let b = try LocalFile.decode(reopened.attachments[1])
    #expect(a == txt && b == pdf as Data)
    let provider = try #require(CGDataProvider(data: b as CFData))
    let doc = try #require(CGPDFDocument(provider))
    #expect(LocalFile.page(doc, index: 1) != nil)
    #expect((try? LocalFile.decode(Attachment(data: "not base64"))) == nil)
    #expect((try? LocalFile.read(URL(string: "https://example.invalid/no.txt")!)) == nil)
}

@Test func featureChecksRecovery() throws {
    var recovery = Recovery()
    recovery.issue("first\r\nsecond\n")
    recovery.codes[0].used = true
    #expect(recovery.unused == 1)
    recovery.issue("new")
    recovery.phrase = " 한글  日本語\tword  "
    let restored = try JSONDecoder().decode(Recovery.self, from: JSONEncoder().encode(recovery))
    #expect(restored.history[0].codes[0].used && restored.unused == 1)
    #expect(restored.words == ["한글", "日本語", "word"] && restored.phrase == recovery.phrase)
}

@Test func featureChecksQR() throws {
    var otp = OTPSetup()
    otp.secret = "ABC DEF"
    otp.algorithm = "SHA512"
    otp.period = 45
    let uri = otp.uri(label: "a/b?x")
    #expect(uri.contains("secret=ABCDEF") && uri.contains("period=45") && uri.contains("algorithm=SHA512"))
    let qr = try #require(AuthQR.encode(uri))
    let extracted = try AuthQR.decode(qr)
    #expect(extracted == uri)
    var options = GeneratorOptions()
    options.kind = "passphrase"
    #expect(Set(options.payload.keys) == ["kind","words","separator","case"])
}

@Test func generatorOptionsAreIndependentAcrossKinds() {
    var options = GeneratorOptions()
    #expect(options.length == 20)
    options.length = 30
    options.passwordDigits = false
    #expect(options.payload["digits"] as? Bool == false)

    options.kind = "username"
    #expect(options.length == 12)
    options.length = 18
    options.casing = "upper"
    #expect(options.payload["digits"] as? Bool == true)
    options.usernameDigits = false

    options.kind = "passphrase"
    #expect(options.casing == "lower")
    options.casing = "title"
    options.kind = "pin"
    #expect(options.length == 6)
    options.length = 8

    options.kind = "password"
    #expect(options.payload["length"] as? Int == 30)
    options.passwordDigits = true
    #expect(options.payload["digits"] as? Bool == true)

    options.kind = "username"
    #expect(options.payload["length"] as? Int == 18)
    #expect(options.payload["case"] as? String == "upper")
    #expect(options.payload["digits"] as? Bool == false)
    options.kind = "pin"
    #expect(options.payload["length"] as? Int == 8)
    options.kind = "passphrase"
    #expect(options.payload["case"] as? String == "title")
}

@Test func featureChecksActions() throws {
    let values = ["USERNAME": "bob", "PASSWORD": "{TAB}$HOME", "URL": "https://example.test"]
    let sequence = try Substitutions.type("{USERNAME}{TAB}{PASSWORD}", values)
    #expect(sequence == [.text("bob"), .tab, .text("{TAB}$HOME")])
    let args = try Substitutions.command("/bin/echo\n{PASSWORD}\n{URL}/test", values)
    #expect(args == ["/bin/echo", "{TAB}$HOME", "https://example.test/test"])
    #expect((try? Substitutions.command("echo\n{PASSWORD}", values)) == nil)
    #expect((try? Substitutions.type("{UNKNOWN}", values)) == nil)
    #expect((try? Substitutions.type("{PASSWORD}", ["PASSWORD": "x\ny"])) == nil)
    #expect((try? Substitutions.web("file:///tmp", values)) == nil)
}

@Test func featureChecksRevocation() throws {
    var gate = ReleaseGate(session: UUID())
    let current = gate.session
    #expect(Bool(!gate.permits(current, targetMatches: true)))
    gate.approve()
    #expect(Bool(gate.permits(current, targetMatches: true)))
    #expect(Bool(!gate.permits(current, targetMatches: false)))
    #expect(Bool(!gate.permits(current, targetMatches: true)))
    var locked = ReleaseGate(session: current)
    locked.approve()
    #expect(Bool(!locked.permits(UUID(), targetMatches: true)))
    #expect(Bool(!locked.permits(current, targetMatches: true)))
}

@Test @MainActor func featureChecksKDBX() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("synthetic.kdbx").path
    let model = VaultModel(client: .live(VaultService()))
    defer { model.lock(all: true) }
    try await model.open(path: path, password: "synthetic", create: true)
    var setup = OTPSetup()
    setup.secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
    setup.digits = 8
    let uri = setup.uri(label: "One / two")
    _ = try await model.request("validateOtp", ["uri":uri])
    var item = Entry(title:"Sample", kind:"api", password:"synthetic", otp:uri)
    var recovery = Recovery()
    recovery.issue("ABC\nDEF")
    recovery.codes[1].used = true
    recovery.issue("XYZ")
    recovery.phrase = " 일  이  삼 "
    item[feature:"Recovery"] = String(decoding: try JSONEncoder().encode(recovery), as: UTF8.self)
    item[feature:"Service"] = "Sample"
    item[feature:"Scope"] = "read"
    item[feature:"Expiry"] = "2030-01-01"
    item.attachments = [Attachment(name:"first.txt", mime:"text/plain", data:"YQ=="),
                        Attachment(name:"second.txt", mime:"text/plain", data:"Yg==")]
    model.beginEditing(item)
    await model.save()
    let id = try #require(model.detail?.id)
    model.lock()
    try await model.open(path:path, password:"synthetic")
    await model.select(id)
    let saved = try #require(model.detail)
    #expect(saved.attachments == item.attachments)
    #expect(saved.fields == item.fields)
    #expect(saved.hasOtp)
    let before = try await model.request("otp", ["id":id, "unix":59])
    let after = try await model.request("otp", ["id":id, "unix":60])
    #expect(before["code"] as? String == "94287082")
    #expect(before["remaining"] as? Int == 1 && after["remaining"] as? Int == 30)
    let key = try await model.request("sshGenerate", ["algorithm":"ed25519"])
    let privateKey = try #require(key["privateKey"] as? String)
    let imported = try await model.request("sshImport", ["privateKey":privateKey])
    #expect(key["publicKey"] as? String == imported["publicKey"] as? String)
    #expect(key["fingerprint"] as? String == imported["fingerprint"] as? String)
}

@Test @MainActor func actionApprovalRequiresUnchangedSelectionAndEntry() async throws {
    var current = Entry(id: "1", title: "Synthetic", password: "fixture")
    current[feature: "Command"] = "/synthetic/tool\n{USERNAME}"
    let model = VaultModel(client: Client { request in
        switch request["op"] as? String {
        case "unlock": return ["ok": true, "vault": "a", "generation": 1]
        case "get": return ["ok": true, "entry": try! current.json()]
        case "search": return ["ok": true, "entries": [Object]()]
        case "groups": return ["ok": true, "groups": [Object]()]
        default: return ["ok": true]
        }
    })
    try await model.open(path: "synthetic", password: "fixture")
    await model.select("1")
    let selection = model.selectionToken
    current.lastUsed += 1
    try await model.validateAction(selection: selection)
    current.password = "changed"
    await #expect(throws: Failure.self) { try await model.validateAction(selection: selection) }
    await model.select("1")
    await #expect(throws: Failure.self) { try await model.validateAction(selection: selection) }
    let second = model.selectionToken
    current.trashed = true
    await #expect(throws: Failure.self) { try await model.validateAction(selection: second) }
    model.lock()
    await #expect(throws: Failure.self) { try await model.validateAction(selection: second) }
}

@Test @MainActor func offlineAttachmentRoundTripAndApproval() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let database = folder.appendingPathComponent("offline.kdbx")
    let model = VaultModel(client: .live(VaultService()))
    defer { model.lock(all: true) }
    try await model.open(path: database.path, password: "synthetic", create: true)
    let pdf = NSMutableData()
    var rect = CGRect(x: 0, y: 0, width: 80, height: 80)
    let consumer = try #require(CGDataConsumer(data: pdf))
    let context = try #require(CGContext(consumer: consumer, mediaBox: &rect, nil))
    context.beginPDFPage(nil)
    context.fill(rect)
    context.endPDFPage()
    context.closePDF()
    let image = try #require(Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
    let originals = [
        ("Recovery.pdf", "application/pdf", pdf as Data),
        ("문서.txt", "text/plain", Data("Local synthetic offline original\n".utf8)),
        ("Image.png", "image/png", image),
        ("Bytes.bin", "application/octet-stream", Data(0...255)),
    ]
    let attachments = try originals.map { name, mime, data in
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        let bytes = try LocalFile.read(url)
        try FileManager.default.removeItem(at: url)
        return Attachment(name: name, mime: mime, data: bytes.base64EncodedString())
    }
    model.beginEditing(Entry(title: "One", kind: "recovery", attachments: attachments))
    await model.save()
    let first = try #require(model.detail?.id)
    let secondFile = Attachment(name: "문서.txt", mime: "text/plain", data: Data("Other".utf8).base64EncodedString())
    let loginFiles = [secondFile, attachments[0]]
    model.beginEditing(Entry(title: "Two", attachments: loginFiles))
    await model.save()
    let second = try #require(model.detail?.id)
    model.lock()

    let ciphertext = try Data(contentsOf: database)
    for (_, _, data) in originals { #expect(!ciphertext.contains(data)) }
    try await model.open(path: database.path, password: "synthetic")
    await model.select(first)
    let files = try #require(model.detail?.attachments)
    #expect(files.count == originals.count)
    for (name, mime, data) in originals {
        let file = try #require(files.first { $0.name == name })
        let bytes = try LocalFile.decode(file)
        #expect(file.mime == mime && bytes.count == data.count && bytes == data)
        if mime == "image/png" { #expect(LocalFile.image(bytes) != nil) }
        let target = folder.appendingPathComponent(name)
        let export = AttachmentExport(file: file, model: model)
        await #expect(throws: Failure.self) { try await export.save(to: target, approved: false, model: model) }
        #expect(!FileManager.default.fileExists(atPath: target.path))
        try await export.save(to: target, approved: true, model: model)
        let written = try LocalFile.read(target)
        #expect(written == data)
        let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        await #expect(throws: (any Error).self) { try await export.save(to: target, approved: true, model: model) }
    }
    let pending = AttachmentExport(file: attachments[1], model: model)
    let stale = folder.appendingPathComponent("stale.txt")
    await model.select(second)
    #expect(model.detail?.attachments == loginFiles)
    await #expect(throws: Failure.self) { try await pending.save(to: stale, approved: true, model: model) }
    let locked = AttachmentExport(file: secondFile, model: model)
    model.lock()
    await #expect(throws: Failure.self) { try await locked.save(to: stale, approved: true, model: model) }
    #expect(!FileManager.default.fileExists(atPath: stale.path))
}

@Test func attachmentLimits() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    #expect(throws: (any Error).self) { try LocalFile.read(file) }
    let oversized = Data(repeating: 0, count: LocalFile.maximum + 1)
    try oversized.write(to: file)
    #expect(throws: Failure.self) { try LocalFile.read(file) }
    #expect(throws: Failure.self) { try LocalFile.decode(Attachment(data: oversized.base64EncodedString())) }
    let remote = try #require(URL(string: "https://example.invalid/file"))
    #expect(throws: Failure.self) { try LocalFile.read(remote) }
}

@Test @MainActor func pendingCredentialBelongsToOriginalDraft() async throws {
    // A reply can arrive after the user closed the editor and created a new, unsaved entry.
    weak var editing: VaultModel?
    let client = Client { request in
        switch request["op"] as? String {
        case "unlock": return ["ok": true, "vault": "synthetic", "generation": 1]
        case "search": return ["ok": true, "entries": [Object]()]
        case "groups": return ["ok": true, "groups": [Object]()]
        case "sshImport", "sshGenerate", "validateOtp", "migration", "generate":
            DispatchQueue.main.sync {
                editing?.beginEditing(Entry(title: "Replacement", kind: editing?.draft?.kind ?? "login"))
            }
            return ["ok": true]
        default: return ["ok": true]
        }
    }
    let model = VaultModel(client: client)
    editing = model
    defer { model.lock(all: true) }
    try await model.open(path: "synthetic", password: "synthetic")
    for op in ["sshImport", "sshGenerate", "validateOtp", "migration", "generate"] {
        model.beginEditing(Entry(title: "Original", kind: op.hasPrefix("ssh") ? "ssh" : "otp"))
        let draft = model.draftToken
        await #expect(throws: Failure.self) { try await model.requestForDraft(op, [:], token: draft) }
        #expect(model.draft?.title == "Replacement")
        let replacement = model.draftToken
        await #expect(throws: Failure.self) { try await model.requestForDraft(op, [:], token: draft) }
        #expect(model.draftToken == replacement)
    }
}
