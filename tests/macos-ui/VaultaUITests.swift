import AppKit
import XCTest

@MainActor
func vaultaTestApplication() -> XCUIApplication {
    guard let path = ProcessInfo.processInfo.environment["VAULTA_XCUITEST_APP_PATH"] else {
        return XCUIApplication()
    }
    return XCUIApplication(url: URL(fileURLWithPath: path, isDirectory: true))
}

final class VaultaUITests: XCTestCase {
    @MainActor
    func testLightWorkspace() throws {
        try exercise(theme: "Light")
    }

    @MainActor
    func testDarkWorkspace() throws {
        try exercise(theme: "Dark")
    }

    @MainActor
    private func exercise(theme: String) throws {
        continueAfterFailure = false
        let app = vaultaTestApplication()
        let files = FileManager.default
        func privateDirectory(_ prefix: String) throws -> URL {
            let name = prefix + UUID().uuidString.prefix(8)
            let directory = files.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            addTeardownBlock { try files.removeItem(at: directory) }
            return directory
        }

        let profile = try privateDirectory("p")
        // Keep app.sock within Darwin's sun_path by using a short sibling directory.
        let runtime = try privateDirectory("r")
        // XCTest runs teardown blocks in reverse order.
        addTeardownBlock { @MainActor () async in app.terminate() }
        app.launchArguments = ["-theme", theme, "-language", "en", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["HOME"] = profile.path
        app.launchEnvironment["CFFIXED_USER_HOME"] = profile.path
        app.launchEnvironment["TMPDIR"] = profile.path + "/"
        app.launchEnvironment["VAULTA_RUNTIME_DIR"] = runtime.path

        let path = profile.appendingPathComponent("synthetic.kdbx").path
        let master = "SyntheticMaster43"
        let secret = "SyntheticSecret91"
        let title = "FixtureLogin"
        let username = "SyntheticUser"

        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }

        @discardableResult
        func visible(_ id: String, line: UInt = #line) -> XCUIElement {
            let control = element(id)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "Expected \(id)", line: line)
            return control
        }

        func enter(_ id: String, _ value: String, line: UInt = #line) {
            let control = visible(id, line: line)
            control.click()
            control.typeText(value)
        }

        func eventually(_ message: String, line: UInt = #line, _ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(10)
            repeat {
                if condition() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            } while Date() < deadline
            XCTFail(message, line: line)
        }

        func waitForEditorDismissal(line: UInt = #line) {
            // The detail can appear while the previous sheet is still dismissing.
            eventually("Editor did not dismiss", line: line) {
                !app.sheets.firstMatch.exists && !element("entry.save").exists && !element("entry.password").exists
            }
        }

        func assertAbsent(_ strings: [String], line: UInt = #line) throws {
            var pending = try app.snapshot().children
            while let node = pending.popLast() {
                for text in strings {
                    if node.label.contains(text) || node.title.contains(text)
                        || (node.value as? String)?.contains(text) == true {
                        XCTFail(text == secret ? "Exposed synthetic password" : "Locked workspace retained entry title",
                                line: line)
                        return
                    }
                }
                pending.append(contentsOf: node.children)
            }
        }

        func assertMasked(line: UInt = #line) throws {
            visible("entry.reveal", line: line)
            XCTAssertTrue(app.staticTexts["Hidden"].waitForExistence(timeout: 5), line: line)
            try assertAbsent([secret], line: line)
        }

        func launch() {
            app.launch()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            visible("vault.empty")
            XCTAssertFalse(element("vault.search").exists)
        }

        func credentials(creating: Bool) {
            if creating {
                app.typeKey("n", modifierFlags: [.command, .shift])
            } else {
                app.typeKey("o", modifierFlags: .command)
            }
            enter("vault.path", path)
            enter("vault.password", master)
            if creating {
                XCTAssertFalse(visible("vault.submit").isEnabled)
                enter("vault.repeat", master)
            }
            XCTAssertTrue(visible("vault.submit").isEnabled)
            app.typeKey(.return, modifierFlags: [])
            visible("vault.search")
        }

        func lock() throws {
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5), "Vaulta must be foreground before locking")
            let vault = app.menuBars.menuBarItems["Vault"]
            XCTAssertTrue(vault.waitForExistence(timeout: 5), "Missing Vault menu")
            vault.click()
            let lockItem = vault.menuItems["Lock Vault"]
            XCTAssertTrue(lockItem.waitForExistence(timeout: 5), "Missing Vault > Lock Vault")
            XCTAssertTrue(lockItem.isEnabled, "Vault > Lock Vault is disabled with an open vault")
            app.typeKey(.escape, modifierFlags: [])

            app.typeKey("l", modifierFlags: .command)
            visible("vault.locked")
            for id in ["vault.search", "entry.edit", "entry.reveal", "quick.result"] {
                XCTAssertFalse(element(id).exists, "Locked workspace retained \(id)")
            }
            XCTAssertFalse(app.staticTexts[secret].exists)
            try assertAbsent([secret, title])
        }

        launch()
        try checkAppearance(app.windows.firstMatch, dark: theme == "Dark")
        credentials(creating: true)
        XCTAssertTrue(files.fileExists(atPath: path))
        app.typeKey("n", modifierFlags: .command)
        XCTAssertFalse(visible("entry.save").isEnabled)
        enter("entry.title", title)
        enter("entry.username", username)
        XCTAssertEqual(visible("entry.password").elementType, .secureTextField)
        enter("entry.password", secret)
        app.typeKey("s", modifierFlags: .command)
        waitForEditorDismissal()
        visible("entry.edit")
        try assertMasked()
        XCTAssertFalse(try Data(contentsOf: URL(fileURLWithPath: path)).contains(Data(secret.utf8)))
        try lock()
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))

        launch()
        credentials(creating: false)
        // Begin on a different detail so dismissing Quick Search alone cannot pass.
        app.typeKey("n", modifierFlags: .command)
        enter("entry.title", "AnotherLogin")
        enter("entry.username", "OtherUser")
        app.typeKey("s", modifierFlags: .command)
        waitForEditorDismissal()
        visible("entry.edit")
        XCTAssertTrue(app.staticTexts["OtherUser"].waitForExistence(timeout: 5))

        func assertDetail(line: UInt = #line) throws {
            visible("entry.edit", line: line)
            XCTAssertTrue(app.staticTexts[username].waitForExistence(timeout: 5), line: line)
            try assertMasked(line: line)
        }

        app.typeKey("k", modifierFlags: .command)
        let search = visible("quick.search")
        let results = app.descendants(matching: .any).matching(identifier: "quick.result")
        eventually("Expected both synthetic entries before filtering") { results.count == 2 }
        // Type without clicking the search field to verify its initial keyboard focus.
        app.typeText(title)
        eventually("Expected only the matching login in Quick Search") {
            guard search.value as? String == title, results.count == 1 else { return false }
            let match = results.firstMatch
            return match.label.contains(title) || match.title.contains(title)
        }
        app.typeKey(.return, modifierFlags: [])
        eventually("Quick Search remained open") { !search.exists }
        try assertDetail()

        // The next focused control in the selected detail must be Edit.
        app.typeKey(.tab, modifierFlags: [])
        app.typeKey(.space, modifierFlags: [])
        visible("entry.save")
        XCTAssertEqual(visible("entry.title").value as? String, title)
        let password = visible("entry.password")
        XCTAssertEqual(password.elementType, .secureTextField)
        XCTAssertFalse((password.value as? String ?? "").contains(secret))
        app.typeKey(.escape, modifierFlags: [])
        waitForEditorDismissal()
        try assertDetail()
        app.typeKey(.space, modifierFlags: [])
        XCTAssertEqual(visible("entry.title").value as? String, title)
        app.typeKey(.escape, modifierFlags: [])
        waitForEditorDismissal()
        visible("entry.reveal").click()
        XCTAssertTrue(app.staticTexts[secret].waitForExistence(timeout: 5))
        try lock()
    }

    // Sample the blank workspace, before entering any synthetic credentials.
    @MainActor
    private func checkAppearance(_ window: XCUIElement, dark: Bool) throws {
        let image = try XCTUnwrap(NSBitmapImageRep(data: window.screenshot().pngRepresentation))
        var samples: [CGFloat] = []
        for x in 1...9 {
            for y in 1...9 {
                let point = image.colorAt(x: image.pixelsWide * x / 10, y: image.pixelsHigh * y / 10)
                let color = try XCTUnwrap(point?.usingColorSpace(.deviceRGB))
                samples.append((color.redComponent + color.greenComponent + color.blueComponent) / 3)
            }
        }
        XCTAssertEqual(samples.sorted()[samples.count / 2] < 0.5, dark)
    }
}
