import CryptoKit
import XCTest

final class VaultaOTPEnrollmentUITests: XCTestCase {
    private static let period = 31
    private static let digits = 8
    private static let vectorKey = SymmetricKey(data: Data("12345678901234567890123456789012".utf8))

    @MainActor
    func testOTPEnrollmentErrorsAndCountdown() throws {
        continueAfterFailure = false
        let session = try WorkspaceTestSession(test: self)
        let app = session.app
        let title = "Milestone TOTP Fixture"
        let seed = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQGEZA===="
        XCTAssertTrue(Self.referenceCode(at: 59, period: 30) == 46_119_246, "RFC 6238 SHA-256 vector failed")

        session.launch()
        app.typeKey("n", modifierFlags: .command)
        session.type(title, into: session.visible("entry.title"))
        let save = session.element("entry.save")
        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let form = editor.scrollViews.firstMatch
        let setup = editor.buttons["entry.otp.setup"].firstMatch
        for _ in 0..<7 {
            if setup.isHittable || !form.exists { break }
            form.scroll(byDeltaX: 0, deltaY: -120)
        }
        session.wait("Expected the entry's OTP setup button") { setup.isHittable }
        setup.click()

        let enrollmentSheets = app.sheets.containing(.button, identifier: "otp.enrollment.continue")
        session.wait("Expected the OTP enrollment sheet") { enrollmentSheets.firstMatch.exists }
        // AX can expose the enrollment sheet beneath the entry editor sheet.
        let enrollment = try XCTUnwrap(enrollmentSheets.allElementsBoundByIndex.last, "Missing OTP enrollment sheet")
        let manualName = NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@",
                                     "otp.enrollment.manual", "Manual", "Manual")
        let manual = enrollment.descendants(matching: .any).matching(manualName).firstMatch
        session.wait("Expected the Manual enrollment segment") { manual.isHittable }
        manual.click()

        let secret = enrollment.secureTextFields["otp.enrollment.secret"].firstMatch
        let submit = enrollment.buttons["otp.enrollment.continue"].firstMatch
        session.wait("Expected the manual TOTP input and Continue button") { secret.isHittable && submit.isHittable }

        // E06: reject malformed manual Base32 and recover in the same sheet.
        session.type("0" + seed.dropFirst(), into: secret)
        submit.click()
        let error = enrollment.staticTexts["otp.enrollment.error"].firstMatch
        let errorText = "Invalid secret, settings or migration data. Check the format and try again."
        session.wait("Expected a validation error for the malformed manual secret") {
            error.exists && [error.label, error.title, error.value as? String].contains(errorText)
        }

        // E09: Change all three settings before checking the live reference.
        let algorithm = enrollment.popUpButtons["otp.enrollment.algorithm"].firstMatch
        session.wait("Expected the TOTP algorithm picker") { algorithm.isHittable }
        algorithm.click()
        let sha256 = app.menuItems["SHA256"].firstMatch
        session.wait("Expected SHA256 in the algorithm menu") { sha256.exists }
        sha256.click()

        func increment(_ id: String, label: String) {
            let stepper = enrollment.steppers[id].firstMatch
            session.wait("Expected the TOTP \(label) stepper") { stepper.isHittable }
            let increment = stepper.descendants(matching: .incrementArrow).firstMatch
            if increment.exists && increment.isHittable {
                increment.click()
            } else {
                stepper.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: 0.25)).click()
            }
        }
        for _ in 0..<2 { increment("otp.enrollment.digits", label: "digits") }
        increment("otp.enrollment.period", label: "period")
        session.type(seed, into: secret, replacing: true)
        submit.click()
        session.wait("Valid manual enrollment did not return to the editor with OTP configured") {
            !enrollmentSheets.firstMatch.exists && setup.exists
                && [setup.label, setup.title].contains("Replace code…") && save.isHittable && save.isEnabled
        }
        save.click()
        session.wait("The OTP entry editor did not close after saving") { !app.sheets.firstMatch.exists && !save.exists }

        // E07 and E09: check the displayed code and a live countdown on both reads.
        expectLiveOTP(in: session, phase: "after save", checkRollover: true)
        session.reopen()
        app.typeKey("k", modifierFlags: .command)
        let search = session.visible("quick.search")
        session.type(title, into: search)
        let results = app.descendants(matching: .any).matching(identifier: "quick.result")
        session.wait("Expected the saved OTP fixture in Quick Search after reopening") {
            results.count == 1 && [results.firstMatch.label, results.firstMatch.title].contains { $0.contains(title) }
        }
        app.typeKey(.return, modifierFlags: [])
        session.wait("Quick Search did not close after selecting the OTP fixture") {
            !search.exists && !app.sheets.firstMatch.exists
        }
        expectLiveOTP(in: session, phase: "after reopen")
    }

    @MainActor
    private func expectLiveOTP(in session: WorkspaceTestSession, phase: String, checkRollover: Bool = false) {
        let window = session.app.windows.firstMatch
        let edit = session.element("entry.edit")
        var first: (second: Int, remaining: Int)?
        session.wait("Expected a current eight-digit TOTP and countdown \(phase)") {
            guard edit.isHittable else { return false }
            first = displayedTick(in: window)
            return first != nil
        }
        guard let first else { return }
        session.wait("Expected the TOTP countdown to change \(phase)") {
            guard let next = displayedTick(in: window) else { return false }
            return next.second > first.second && next.remaining != first.remaining
        }
        if checkRollover {
            let step = first.second / Self.period
            session.wait("Expected the OTP reference to advance across a period boundary",
                         timeout: TimeInterval(first.remaining + 5)) {
                guard let next = displayedTick(in: window) else { return false }
                return next.second / Self.period == step + 1
            }
        }
    }

    @MainActor
    private func displayedTick(in window: XCUIElement) -> (second: Int, remaining: Int)? {
        let before = Int(Date().timeIntervalSince1970)
        guard let snapshot = try? window.snapshot() else { return nil }
        let after = Int(Date().timeIntervalSince1970)

        // Read both live texts from one snapshot so the fields agree across a tick.
        var codes: [Int] = []
        var countdowns: [Int] = []
        var pending = snapshot.children
        while let node = pending.popLast() {
            pending.append(contentsOf: node.children)
            guard node.elementType == .staticText, node.frame.intersects(snapshot.frame) else { continue }
            let value = (node.value as? NSAttributedString)?.string ?? (node.value as? String) ?? ""
            let text = [value, node.label, node.title].first { !$0.isEmpty } ?? ""
            if node.identifier == "entry.otp.code", text.utf8.count == Self.digits,
               text.utf8.allSatisfy({ (48...57).contains($0) }), let code = Int(text) {
                codes.append(code)
            } else if node.identifier == "entry.otp.remaining", text.hasSuffix("s"),
                      let remaining = Int(text.dropLast()), (1...Self.period).contains(remaining) {
                countdowns.append(remaining)
            }
        }
        guard codes.count == 1, countdowns.count == 1 else { return nil }
        let remaining = countdowns[0]
        // Derive the rendered second from the countdown. Allow two seconds of UI
        // lag at snapshot start, which also permits the adjacent step at rollover.
        let startOfStep = after - after % Self.period
        let currentStepSecond = startOfStep + Self.period - remaining
        let renderedSecond = currentStepSecond <= after ? currentStepSecond : currentStepSecond - Self.period
        guard renderedSecond >= before - 2, codes[0] == Self.referenceCode(at: renderedSecond, period: Self.period)
        else { return nil }
        return (renderedSecond, remaining)
    }

    private static func referenceCode(at unixSecond: Int, period: Int) -> Int {
        var counter = UInt64(unixSecond / period).bigEndian
        let bytes = withUnsafeBytes(of: &counter) { Data($0) }
        let mac = Array(HMAC<SHA256>.authenticationCode(for: bytes, using: vectorKey))
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let truncated = mac[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return Int((truncated & 0x7fff_ffff) % 100_000_000)
    }
}
