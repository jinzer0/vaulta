import AppKit
import XCTest

final class VaultaRecoveryUITests: XCTestCase {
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

        func click(_ english: String, _ korean: String? = nil, in query: XCUIElementQuery? = nil,
                   line: UInt = #line) {
            let names = [english, korean].compactMap { $0 }
            let control = (query ?? app.buttons).matching(NSPredicate(
                format: "label IN %@ OR title IN %@ OR identifier IN %@", names, names, names
            )).firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 15), "Expected \(english)", line: line)
            XCTAssertTrue(control.wait(for: \.isEnabled, toEqual: true, timeout: 10), line: line)
            control.click()
        }

        func fileCommand(_ english: String, _ korean: String, line: UInt = #line) {
            click("File", "파일", in: app.menuBars.menuBarItems, line: line)
            click(english, korean, in: app.menuBars.menuItems, line: line)
        }

        func lock(all: Bool = false) {
            click("Vault", "금고", in: app.menuBars.menuBarItems)
            let items = app.menuBars.menuItems
            if all {
                click("Lock All", "모두 잠그기", in: items)
            } else {
                click("Lock Vault", "금고 잠그기", in: items)
            }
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
            if element("vault.search").exists {
                if creating {
                    fileCommand("Create Vault…", "금고 생성…")
                } else {
                    fileCommand("Open Vault…", "금고 열기…")
                }
            } else if creating {
                click("Create vault…", "새 금고…")
            } else {
                click("Open vault…", "금고 열기…")
            }
            enter("vault.path", file.path, replacing: true)
            XCTAssertEqual(visible("vault.path").value as? String, file.path)
            enter("vault.password", master)
            if creating { enter("vault.repeat", master) }
            let submit = visible("vault.submit")
            submit.click()
            // The previous vault's search field may still exist behind this sheet.
            XCTAssertTrue(submit.waitForNonExistence(timeout: 30))
            visible("vault.search")
        }

        func save(_ title: String, secret: String, editing: Bool = false) {
            if editing {
                visible("entry.edit").click()
            } else {
                click("New Entry", "새 항목")
            }
            enter("entry.title", title, replacing: editing)
            enter("entry.password", secret, replacing: editing)
            let save = visible("entry.save")
            save.click()
            XCTAssertTrue(save.waitForNonExistence(timeout: 30))
            visible("entry.edit")
        }

        func verify(_ title: String, secret: String) {
            click("Quick Search", "빠른 검색")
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
            click("Cancel", "취소")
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
            visible("entry.save").click()
            let message = "This vault is read-only."
            let error = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", message, message)
            ).firstMatch
            XCTAssertTrue(error.waitForExistence(timeout: 30))
            visible("Discard draft and review backups…")
            XCTAssertEqual(visible("entry.title").value as? String, "UnsavedLogin")
            XCTAssertEqual(visible("entry.username").value as? String, "UnsavedUser")
            XCTAssertTrue(visible("entry.save").isEnabled)
            XCTAssertEqual(try Data(contentsOf: first), current)
            XCTAssertEqual(try Data(contentsOf: second), untouched)
        }

        click("Discard draft and review backups…")
        click("Discard")
        visible("Backups & recovery")
        visible(newer)
        visible(target).click()
        let restore = visible("Restore…")
        click("Restore…")
        click("Restore")
        XCTAssertTrue(restore.waitForNonExistence(timeout: 30))
        XCTAssertEqual(try Data(contentsOf: first), prior)
        XCTAssertEqual(try Data(contentsOf: second), untouched)

        lock()
        click("Second")
        visible("vault.search")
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
