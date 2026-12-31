import AppKit
import ApplicationServices
import XCTest

struct ConfirmationControls: Equatable {
    let action: CGRect
    let cancel: CGRect

    var hasUsableFrames: Bool {
        action != cancel && [action, cancel].allSatisfy { frame in
            !frame.isEmpty && frame.minX.isFinite && frame.minY.isFinite
                && frame.maxX.isFinite && frame.maxY.isFinite
        }
    }
}

enum ConfirmationSelection: Equatable {
    case notFound, controlsNotReady, ambiguous, target(Int)

    // Candidates are ordered from native modals to outer containers.
    static func resolve(_ candidates: [ConfirmationControls?], actionFrames: () -> [CGRect],
                        cancelFrames: () -> [CGRect]) -> Self {
        guard !candidates.isEmpty else { return .notFound }
        let complete = candidates.compactMap { $0 }
        guard let preferred = candidates.firstIndex(where: { $0 != nil }),
              let controls = candidates[preferred],
              complete.allSatisfy(\.hasUsableFrames) else { return .controlsNotReady }
        if candidates.count > 1 {
            // Coincident frames alone could hide distinct buttons. Require each exact
            // scoped control to have a unique match at its frame in the app-wide query.
            guard complete.allSatisfy({ $0 == controls }),
                  actionFrames().filter({ $0 == controls.action }).count == 1,
                  cancelFrames().filter({ $0 == controls.cancel }).count == 1 else { return .ambiguous }
        }
        return .target(preferred)
    }
}

final class VaultaRecoveryUITests: XCTestCase {
    private typealias ScopedConfirmation = (action: XCUIElement, cancel: XCUIElement, controls: ConfirmationControls)

    // Attribute helper failures to the lookup and leave click attribution to XCTest.
    @MainActor
    private func confirmationButton(in app: XCUIApplication, title: String, action: String, cancel: String,
                                    line: UInt = #line) -> XCUIElement? {
        func exactName(_ name: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@", name, name, name)
        }
        let exactTitle = exactName(title)
        let titleText = NSPredicate(
            format: "elementType == %@ AND (identifier == %@ OR label == %@ OR title == %@ OR value == %@)",
            NSNumber(value: XCUIElement.ElementType.staticText.rawValue), title, title, title, title
        )
        let actionName = exactName(action)
        let cancelName = exactName(cancel)
        let modalScopes = [app.alerts, app.dialogs, app.sheets].flatMap { query in
            [query.matching(exactTitle), query.containing(titleText)]
        }
        let scopes = modalScopes + [app.windows.matching(exactTitle)]
        let trusted = AXIsProcessTrusted() // Checks trust without prompting.
        let clock = ProcessInfo.processInfo
        let deadline = clock.systemUptime + 15
        var failure: String
        while true {
            let expired = clock.systemUptime >= deadline
            if app.state != .runningForeground {
                failure = "confirmation-not-frontmost"
            } else {
                let candidates = scopes.flatMap { query in
                    query.allElementsBoundByAccessibilityElement.map { scope -> ScopedConfirmation? in
                        let actions = scope.buttons.matching(actionName).allElementsBoundByAccessibilityElement
                        let cancels = scope.buttons.matching(cancelName).allElementsBoundByAccessibilityElement
                        guard actions.count == 1, let button = actions.first,
                              cancels.count == 1, let cancelButton = cancels.first else { return nil }
                        let controls = ConfirmationControls(action: button.frame, cancel: cancelButton.frame)
                        return (button, cancelButton, controls)
                    }
                }
                switch ConfirmationSelection.resolve(
                    candidates.map { $0?.controls },
                    actionFrames: { app.buttons.matching(actionName).allElementsBoundByAccessibilityElement.map(\.frame) },
                    cancelFrames: { app.buttons.matching(cancelName).allElementsBoundByAccessibilityElement.map(\.frame) }
                ) {
                case .notFound:
                    failure = "confirmation-modal-not-found"
                case .controlsNotReady:
                    failure = "confirmation-controls-not-ready"
                case .ambiguous:
                    XCTFail("confirmation-modal-ambiguous", line: line)
                    return nil
                case .target(let index):
                    failure = "confirmation-controls-not-ready"
                    guard let (button, cancelButton, controls) = candidates[index],
                          button.exists, button.isEnabled, button.frame == controls.action,
                          cancelButton.exists, cancelButton.frame == controls.cancel else { break }
                    // Native alerts can reject XCTest clicks even when the button is hittable.
                    if trusted, !expired, let result = pressNativeConfirmation(action, at: controls.action) {
                        // An error can follow delivery of AXPress.
                        XCTAssertTrue(result == .success, "confirmation-axpress-rejected", line: line)
                        return nil
                    }
                    failure = "confirmation-not-hittable"
                    if (!trusted || expired), button.isHittable {
                        if app.state == .runningForeground { return button }
                        failure = "confirmation-not-frontmost"
                    }
                }
            }
            if expired { break }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        }
        XCTFail(failure, line: line)
        return nil
    }

    @MainActor
    private func pressNativeConfirmation(_ action: String, at frame: CGRect) -> AXError? {
        func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
            return value as? T
        }

        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.vaulta.experimental.uitest")
            .filter { !$0.isTerminated }
        guard running.count == 1, let target = running.first,
              NSWorkspace.shared.frontmostApplication == target, !frame.isEmpty,
              frame.midX.isFinite, frame.midY.isFinite else { return nil }
        let pid = target.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        // Cross-check the Accessibility hit against the same exact XCTest button.
        var hit: AXUIElement?
        var buttonPID: pid_t = 0
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXUIElementCopyElementAtPosition(app, Float(frame.midX), Float(frame.midY), &hit) == .success,
              let button = hit, attribute(button, kAXRoleAttribute) as String? == kAXButtonRole,
              attribute(button, kAXTitleAttribute) as String? == action,
              attribute(button, kAXEnabledAttribute) as Bool? == true,
              let positionValue: AXValue = attribute(button, kAXPositionAttribute),
              let sizeValue: AXValue = attribute(button, kAXSizeAttribute),
              AXValueGetValue(positionValue, .cgPoint, &position), AXValueGetValue(sizeValue, .cgSize, &size),
              CGRect(origin: position, size: size) == frame,
              AXUIElementGetPid(button, &buttonPID) == .success, buttonPID == pid,
              !target.isTerminated, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return nil }
        return AXUIElementPerformAction(button, kAXPressAction as CFString)
    }

    @MainActor
    func testFailedSaveAndBackupRecovery() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let files = FileManager.default
        func privateDirectory(_ prefix: String) throws -> URL {
            let name = prefix + UUID().uuidString.prefix(8)
            let directory = files.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            addTeardownBlock { try files.removeItem(at: directory) }
            return directory
        }

        let home = try privateDirectory("p")
        let runtime = try privateDirectory("r")
        addTeardownBlock { @MainActor () async in app.terminate() }
        app.launchArguments = ["-theme", "Light", "-language", "en", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["HOME"] = home.path
        app.launchEnvironment["CFFIXED_USER_HOME"] = home.path
        app.launchEnvironment["TMPDIR"] = home.path + "/"
        app.launchEnvironment["VAULTA_RUNTIME_DIR"] = runtime.path

        let first = home.appendingPathComponent("First.kdbx")
        let second = home.appendingPathComponent("Second.kdbx")
        let firstMaster = "FixtureFirst43"
        let secondMaster = "FixtureSecond51"

        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }

        @discardableResult
        func visible(_ id: String, line: UInt = #line) -> XCUIElement {
            let control = element(id)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "Expected \(id)", line: line)
            return control
        }

        func lock(all: Bool = false) {
            app.typeKey("l", modifierFlags: all ? [.command, .shift] : .command)
            visible("vault.locked")
        }

        func enter(_ id: String, _ text: String, replacing: Bool = false, line: UInt = #line) {
            let field = visible(id, line: line)
            field.click()
            if replacing {
                // All replaced fields are single-line, including the secure entry password.
                field.typeKey(.leftArrow, modifierFlags: .command)
                field.typeKey(.rightArrow, modifierFlags: [.command, .shift])
            }
            field.typeText(text)
        }

        func launch() {
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            visible("vault.empty")
        }

        func unlock(_ file: URL, master: String, creating: Bool = false) {
            if creating {
                app.typeKey("n", modifierFlags: [.command, .shift])
            } else {
                app.typeKey("o", modifierFlags: .command)
            }
            enter("vault.path", file.path, replacing: true)
            XCTAssertEqual(visible("vault.path").value as? String, file.path)
            enter("vault.password", master)
            if creating { enter("vault.repeat", master) }
            let submit = visible("vault.submit")
            app.typeKey(.return, modifierFlags: [])
            // The previous vault's search field may still exist behind this sheet.
            XCTAssertTrue(submit.waitForNonExistence(timeout: 30))
            visible("vault.search")
        }

        func save(_ title: String, secret: String, editing: Bool = false) {
            if editing {
                visible("entry.edit").click()
            } else {
                app.typeKey("n", modifierFlags: .command)
            }
            enter("entry.title", title, replacing: editing)
            enter("entry.password", secret, replacing: editing)
            let save = visible("entry.save")
            app.typeKey("s", modifierFlags: .command)
            XCTAssertTrue(save.waitForNonExistence(timeout: 30))
            visible("entry.edit")
        }

        func verify(_ title: String, secret: String) {
            app.typeKey("k", modifierFlags: .command)
            enter("quick.search", title)
            visible("quick.result").click()
            XCTAssertTrue(element("quick.search").waitForNonExistence(timeout: 10))
            visible("entry.edit")
            XCTAssertFalse(app.staticTexts[secret].exists)
            visible("entry.reveal").click()
            XCTAssertTrue(app.staticTexts[secret].waitForExistence(timeout: 10))
            // EntryLine combines title and subtitle into one accessibility element.
            visible("entry.edit").click()
            let field = visible("entry.title")
            XCTAssertEqual(field.value as? String, title)
            app.typeKey(.escape, modifierFlags: [])
            XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        }

        launch()
        // Leave the control vault unlocked throughout the failed save and restore.
        unlock(second, master: secondMaster, creating: true)
        save("OtherLogin", secret: "FixtureOther91")
        let untouched = try Data(contentsOf: second)

        unlock(first, master: firstMaster, creating: true)
        save("PriorLogin", secret: "FixturePrior72")
        let prior = try Data(contentsOf: first)
        save("LaterLogin", secret: "FixtureLater73", editing: true)
        let later = try Data(contentsOf: first)
        save("CurrentLogin", secret: "FixtureCurrent74", editing: true)
        let current = try Data(contentsOf: first)

        // Match the exact encrypted versions, independent of timestamps or row order.
        let directory = home.appendingPathComponent(".First.kdbx.vaulta-backups", isDirectory: true)
        let snapshots = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "kdbx" }
        func snapshot(_ bytes: Data) throws -> String {
            let matches = try snapshots.filter { try Data(contentsOf: $0) == bytes }
            XCTAssertEqual(matches.count, 1)
            return try XCTUnwrap(matches.first).lastPathComponent
        }
        let target = try snapshot(prior)
        let newer = try snapshot(later)
        XCTAssertNotEqual(target, newer)
        XCTAssertFalse(prior.contains(Data("FixturePrior72".utf8)))

        visible("entry.edit").click()
        enter("entry.title", "UnsavedLogin", replacing: true)
        enter("entry.username", "UnsavedUser")
        let controls = app.descendants(matching: .any)
        let review = app.sheets.buttons.matching(identifier: "Discard draft and review backups…").firstMatch
        // Deny the store's writable open without replacing the session's inode.
        // Keep the descriptor so cleanup always targets this disposable file.
        do {
            let handle = try FileHandle(forReadingFrom: first)
            defer { try? handle.close() }
            let descriptor = handle.fileDescriptor
            var info = stat()
            XCTAssertEqual(fstat(descriptor, &info), 0)
            XCTAssertEqual(fchmod(descriptor, 0o400), 0)
            defer { XCTAssertEqual(fchmod(descriptor, info.st_mode & 0o777), 0) }
            let saveDraft = app.buttons.matching(identifier: "entry.save").firstMatch
            XCTAssertTrue(saveDraft.waitForExistence(timeout: 30))
            saveDraft.click()
            let error = app.staticTexts.matching(identifier: "This vault is read-only.").firstMatch
            XCTAssertTrue(error.waitForExistence(timeout: 30))
            XCTAssertTrue(review.waitForExistence(timeout: 30))
            let title = controls.matching(identifier: "entry.title").firstMatch
            XCTAssertTrue(title.waitForExistence(timeout: 30))
            XCTAssertEqual(title.value as? String, "UnsavedLogin")
            let username = controls.matching(identifier: "entry.username").firstMatch
            XCTAssertTrue(username.waitForExistence(timeout: 30))
            XCTAssertEqual(username.value as? String, "UnsavedUser")
            XCTAssertTrue(saveDraft.waitForExistence(timeout: 30))
            XCTAssertTrue(saveDraft.isEnabled)
            XCTAssertEqual(try Data(contentsOf: first), current)
            XCTAssertEqual(try Data(contentsOf: second), untouched)
        }

        review.click()
        let discardConfirmation = confirmationButton(in: app, title: "Discard unsaved changes?", action: "Discard", cancel: "Keep editing")
        discardConfirmation?.click()
        XCTAssertTrue(controls.matching(identifier: "Backups & recovery").firstMatch.waitForExistence(timeout: 30))
        XCTAssertTrue(controls.matching(identifier: newer).firstMatch.waitForExistence(timeout: 30))
        let row = controls.matching(identifier: target).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        row.click()
        let restore = app.sheets.buttons.matching(identifier: "Restore…").firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 15))
        XCTAssertTrue(restore.wait(for: \.isEnabled, toEqual: true, timeout: 10))
        restore.click()
        let restoreConfirmation = confirmationButton(in: app, title: "Restore the selected version?", action: "Restore", cancel: "Cancel")
        restoreConfirmation?.click()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 30))
        XCTAssertEqual(try Data(contentsOf: first), prior)
        XCTAssertEqual(try Data(contentsOf: second), untouched)

        lock()
        let secondVault = app.buttons.matching(identifier: "Second").firstMatch
        XCTAssertTrue(secondVault.waitForExistence(timeout: 15))
        secondVault.click()
        XCTAssertTrue(controls.matching(identifier: "vault.search").firstMatch.waitForExistence(timeout: 30))
        verify("OtherLogin", secret: "FixtureOther91")
        lock()
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))

        launch()
        unlock(first, master: firstMaster)
        verify("PriorLogin", secret: "FixturePrior72")
        unlock(second, master: secondMaster)
        verify("OtherLogin", secret: "FixtureOther91")
        XCTAssertEqual(try Data(contentsOf: second), untouched)
        lock(all: true)
    }
}
