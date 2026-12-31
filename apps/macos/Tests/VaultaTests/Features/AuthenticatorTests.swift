import AppKit
import Testing
import VaultBridge

@testable import Vaulta

private let seed = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

@Test func desktopOTPLabels() {
    // The core accepts bare Base32 too. A title is visible in the entry list.
    #expect(AuthQR.label(seed).isEmpty)
    #expect(AuthQR.label("steam://" + seed).isEmpty)
    #expect(AuthQR.label(OTPSetup(secret: seed).uri(label: "팀 / A")) == "팀 / A")
}

private func roundTripQR(_ uri: String, type: NSBitmapImageRep.FileType) throws -> String {
    let qr = try #require(AuthQR.encode(uri))
    let data = try #require(NSBitmapImageRep(cgImage: qr).representation(using: type, properties: [:]))
    return try AuthQR.read(data)
}

@Test func desktopOTPDamagedQR() throws {
    #expect(throws: Failure.self) { try AuthQR.read(Data([0x89, 0x50, 0x4e, 0x47])) }
    let context = try #require(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    let blank = try #require(context.makeImage())
    let data = try #require(NSBitmapImageRep(cgImage: blank).representation(using: .png, properties: [:]))
    #expect(throws: Failure.self) { try AuthQR.read(data) }
}

@Test @MainActor func desktopOTPMigrationAndReopen() async throws {
    // Synthetic two-account protobuf from vault-codes migration_is_all_or_nothing.
    let uri = "otpauth-migration://offline?data="
        + "CiYKFDEyMzQ1Njc4OTAxMjM0NTY3ODkwEgNhJmIaA0ErQiABKAIwAgomChQxMjM0"
        + "NTY3ODkwMTIzNDU2Nzg5MBIDQSBCGgNBK0IgASgBMAIQARgBKP8B"
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("otp.kdbx").path
    let model = VaultModel(client: .live(VaultService()), board: board)
    defer { model.lock(all: true) }
    try await model.open(path: path, password: "synthetic", create: true)

    let decoded = try roundTripQR(uri, type: .png)
    #expect(decoded == uri)
    #expect(try roundTripQR(uri, type: .jpeg) == uri)
    let result = try await model.request("migration", ["uri": decoded])
    let accounts = try #require(result["uris"] as? [String])
    try #require(accounts.map(AuthQR.label) == ["a&b", "A B"])
    let invalid = decoded.replacingOccurrences(of: "MAIQ", with: "MAEQ")
    await #expect(throws: Failure.self) { try await model.request("migration", ["uri": invalid]) }
    for bad in ["otpauth://totp/bad", OTPSetup(secret: "?!").uri(label: "bad")] {
        await #expect(throws: Failure.self) { try await model.request("validateOtp", ["uri": bad]) }
    }

    let variants: [(String, Int, String, Int, String)] = [
        (accounts[0], 59, "94287082", 1, "otp"),
        (accounts[1], 59, "287082", 1, "login"),
        (OTPSetup(digits: 7, period: 45, secret: seed).uri(label: "custom"), 45, "4287082", 45, "otp"),
        (OTPSetup(algorithm: "SHA256", digits: 8, secret: seed + "GEZDGNBVGY3TQOJQGEZA====")
            .uri(label: "SHA256"), 59, "46119246", 1, "otp"),
        (OTPSetup(algorithm: "SHA512", digits: 8, secret: String(repeating: seed, count: 3) + "GEZDGNA=")
            .uri(label: "SHA512"), 59, "90693936", 1, "otp"),
        (OTPSetup(mode: "steam", secret: seed).uri(label: "Steam"), 60, "B26KJ", 30, "otp"),
        (OTPSetup(mode: "motp", secret: "7ac61d4736f51a2b", pin: "5555")
            .uri(label: "mOTP"), 60, "c6d343", 10, "otp"),
    ]
    var ids = [String]()
    for (value, _, _, _, kind) in variants {
        let restored = try roundTripQR(value, type: .png)
        #expect(restored == value)
        _ = try await model.request("validateOtp", ["uri": restored])
        var item = Entry(title: AuthQR.label(restored), kind: kind, otp: restored)
        if kind == "login" {
            item.password = "synthetic"
            var recovery = Recovery()
            recovery.issue("first\nsecond")
            item[feature: "Recovery"] = String(decoding: try JSONEncoder().encode(recovery), as: UTF8.self)
        }
        model.beginEditing(item)
        await model.save()
        ids.append(try #require(model.detail?.id))
    }
    model.beginEditing(Entry(title: "plain login"))
    await model.save()
    model.lock()
    try await model.open(path: path, password: "synthetic")
    model.filter = .otp
    #expect(Set(model.visible.map(\.id)) == Set(ids))
    #expect(model.visible.allSatisfy { $0.otp.isEmpty && $0.fields.isEmpty && $0.password.isEmpty })
    for (id, variant) in zip(ids, variants) {
        let (value, unix, code, remaining, kind) = variant
        await model.select(id)
        let detail = try #require(model.detail)
        #expect(detail.kind == kind && detail.otp == value)
        let tick = await model.currentOTP(id: id, now: { unix })
        #expect(tick?.code == code && tick?.remaining == remaining)
        if kind == "login" {
            let recovery = try JSONDecoder().decode(Recovery.self, from: Data(detail[feature: "Recovery"].utf8))
            #expect(recovery.unused == 2 && detail.password == "synthetic")
            // Rotation while the request is queued must not copy the expired code.
            var second = 59
            let next = await model.currentOTP(id: id, copyCode: true) {
                defer { second = 60 }
                return second
            }
            #expect(next?.remaining == 30)
            #expect(board.string(forType: .string) == "359152")
            let stamp = board.changeCount
            var stalled = 59
            let stale = await model.currentOTP(id: id, copyCode: true) {
                defer { stalled += 30 }
                return stalled
            }
            #expect(stale == nil && board.changeCount == stamp)
            model.clearSelection()
            _ = await model.currentOTP(id: id, copyCode: true, now: { 59 })
            #expect(board.changeCount == stamp)
        }
    }
    model.lock()
    #expect(board.string(forType: .string) == nil)
}
