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
        try exercise(theme: "Light", checkGlobalQuickSearch: true)
    }

    @MainActor
    func testDarkWorkspace() throws {
        try exercise(theme: "Dark")
    }

    @MainActor
    private func exercise(theme: String, checkGlobalQuickSearch: Bool = false) throws {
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
        let originalSecret = "OriginalSecret91"
        let secret = "SyntheticSecret91"
        let title = "FixtureLogin"
        let username = "SyntheticUser"
        let originalURLs = ["https://old-one.example.invalid/login", "https://old-two.example.invalid/login"]
        let urls = ["https://z.example.invalid/login", "https://a.example.invalid/signin"]
        let noteLines = ["Updated recovery instructions", "Second line for this fixture"]
        let notes = noteLines.joined(separator: "\n")

        func element(_ id: String) -> XCUIElement {
            app.descendants(matching: .any).matching(identifier: id).firstMatch
        }

        @discardableResult
        func visible(_ id: String, line: UInt = #line) -> XCUIElement {
            let control = element(id)
            XCTAssertTrue(control.waitForExistence(timeout: 30), "Expected \(id)", line: line)
            return control
        }

        func type(_ value: String, into control: XCUIElement, replacing: Bool = false) {
            control.click()
            if replacing { control.typeKey("a", modifierFlags: .command) }
            control.typeText(value)
        }

        func enter(_ id: String, _ value: String, line: UInt = #line) {
            type(value, into: visible(id, line: line))
        }

        func labelled(_ label: String) -> NSPredicate {
            NSPredicate(format: "identifier == %@ OR label == %@ OR title == %@ OR placeholderValue == %@",
                        label, label, label, label)
        }

        let editor = app.sheets.containing(.button, identifier: "entry.save").firstMatch
        let addURLButton = editor.buttons.matching(labelled("URLs")).firstMatch

        func scrollToEditorControl(_ condition: () -> Bool) {
            let form = editor.scrollViews.firstMatch
            for _ in 0..<5 {
                if condition() || !form.exists { return }
                form.scroll(byDeltaX: 0, deltaY: -120)
            }
        }

        func urlFields(expected: Int) -> [XCUIElement] {
            let named = editor.textFields.matching(labelled("URLs")).allElementsBoundByIndex
            if named.count == expected { return named }
            let password = editor.secureTextFields["entry.password"]
            guard password.exists && addURLButton.exists else { return named }
            // SwiftUI may expose an empty URL input without its placeholder as an AX label.
            let lower = password.frame.midY
            let upper = addURLButton.frame.midY
            let between = editor.textFields.allElementsBoundByIndex.filter {
                $0.frame.midY > lower && $0.frame.midY < upper
            }.sorted { $0.frame.midY < $1.frame.midY }
            return between.count == expected ? between : named
        }

        func addURL(_ value: String, at index: Int) {
            scrollToEditorControl { addURLButton.isHittable }
            eventually("Missing add URL button") { addURLButton.isHittable }
            addURLButton.click()
            let expected = index + 1
            func newFieldIsVisible() -> Bool {
                let fields = urlFields(expected: expected)
                return fields.count == expected && fields[index].isHittable
            }
            scrollToEditorControl(newFieldIsVisible)
            eventually("Missing new URL field", newFieldIsVisible)
            type(value, into: urlFields(expected: expected)[index])
        }

        func notesField(revealing: Bool = false, line: UInt = #line) -> XCUIElement {
            let reveal = editor.buttons["entry.notes.reveal"]
            let notes = editor.descendants(matching: .any).matching(identifier: "entry.notes").firstMatch
            func input() -> XCUIElement {
                let textView = editor.textViews.matching(identifier: "entry.notes").firstMatch
                if textView.exists { return textView }
                return notes.textViews.firstMatch
            }
            if revealing {
                scrollToEditorControl { reveal.isHittable }
                eventually("Missing note reveal button", line: line) { reveal.isHittable }
                XCTAssertFalse(input().exists, "Saved note was editable before reveal", line: line)
                reveal.click()
            }
            scrollToEditorControl { input().isHittable }
            eventually("Missing editable notes", line: line) { input().isHittable }
            return input()
        }

        func noteValue(_ field: XCUIElement) -> String? {
            let value = field.value
            return (value as? NSAttributedString)?.string ?? (value as? String)
        }

        func noteFailure(_ field: XCUIElement) -> String {
            guard let value = noteValue(field) else { return "note-value-unavailable" }
            return value.contains("\n") ? "note-value-mismatch" : "note-line-break-missing"
        }

        func eventually(_ message: @autoclosure () -> String, line: UInt = #line, _ condition: () -> Bool) {
            let deadline = Date().addingTimeInterval(10)
            repeat {
                if condition() { return }
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            } while Date() < deadline
            XCTFail(message(), line: line)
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
                        let message = [originalSecret, secret].contains(text)
                            ? "Exposed synthetic password" : "Locked workspace retained entry title"
                        XCTFail(message, line: line)
                        return
                    }
                }
                pending.append(contentsOf: node.children)
            }
        }

        func assertMasked(line: UInt = #line) throws {
            visible("entry.reveal", line: line)
            XCTAssertTrue(app.staticTexts["Hidden"].waitForExistence(timeout: 5), line: line)
            try assertAbsent([originalSecret, secret], line: line)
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
        enter("entry.title", "OriginalLogin")
        enter("entry.username", "OriginalUser")
        XCTAssertEqual(visible("entry.password").elementType, .secureTextField)
        enter("entry.password", originalSecret)
        for (index, url) in originalURLs.enumerated() { addURL(url, at: index) }
        type("Original notes", into: notesField())
        app.typeKey("s", modifierFlags: .command)
        waitForEditorDismissal()
        try assertMasked()

        visible("entry.edit").click()
        XCTAssertEqual(visible("entry.title").value as? String, "OriginalLogin")
        type(title, into: visible("entry.title"), replacing: true)
        type(username, into: visible("entry.username"), replacing: true)
        type(secret, into: visible("entry.password"), replacing: true)
        let beforeEdit = urlFields(expected: originalURLs.count)
        XCTAssertEqual(beforeEdit.map { $0.value as? String ?? "" }, originalURLs)
        for (field, url) in zip(beforeEdit, urls) {
            type(url, into: field, replacing: true)
        }
        let editedNotes = notesField(revealing: true)
        type(noteLines[0], into: editedNotes, replacing: true)
        editedNotes.typeKey(.return, modifierFlags: [])
        editedNotes.typeText(noteLines[1])
        eventually(noteFailure(editedNotes)) { noteValue(editedNotes) == notes }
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

        // B26 runs on the GitHub-hosted test desktop.
        let useGlobalQuickSearch = checkGlobalQuickSearch
            && ProcessInfo.processInfo.environment["VAULTA_XCUITEST_DISPOSABLE_DESKTOP"] == "1"
        if useGlobalQuickSearch {
            XCTAssertFalse(element("quick.search").exists, "Quick Search was already open")
            let workspace = NSWorkspace.shared
            XCTAssertEqual(app.state, .runningForeground, "Vaulta must be foreground before switching to Finder")
            let vaultaPID = try XCTUnwrap(workspace.frontmostApplication?.processIdentifier,
                                         "Could not identify the foreground Vaulta process")
            let finderID = "com.apple.finder"
            let finder = XCUIApplication(bundleIdentifier: finderID)
            finder.activate()
            eventually("Finder did not become the foreground app") {
                workspace.frontmostApplication?.bundleIdentifier == finderID
            }

            // Direct XCTest input to Finder so it stays foreground until the Carbon handler fires.
            finder.typeKey(.space, modifierFlags: [.control, .option])
            eventually("Control+Option+Space did not bring Vaulta to the foreground") {
                workspace.frontmostApplication?.processIdentifier == vaultaPID && app.state == .runningForeground
            }
        } else {
            app.typeKey("k", modifierFlags: .command)
        }
        let search = visible("quick.search")
        let results = app.descendants(matching: .any).matching(identifier: "quick.result")
        eventually("Expected both synthetic entries before filtering") { results.count == 2 }
        // Type without clicking the search field to verify its initial keyboard focus.
        func expectMatchingLogin(for query: String, line: UInt = #line) {
            eventually("Expected only the matching login in Quick Search", line: line) {
                guard search.value as? String == query, results.count == 1 else { return false }
                let match = results.firstMatch
                return match.label.contains(title) || match.title.contains(title)
            }
        }
        app.typeText(title)
        if useGlobalQuickSearch {
            eventually("The global shortcut did not open Quick Search with keyboard focus") {
                search.isHittable && search.value as? String == title
            }
        }
        expectMatchingLogin(for: title)
        app.typeKey("a", modifierFlags: .command)
        app.typeText(username)
        expectMatchingLogin(for: username)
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
        XCTAssertEqual(urlFields(expected: urls.count).map { $0.value as? String ?? "" }, urls)
        let reopenedNotes = notesField(revealing: true)
        eventually(noteFailure(reopenedNotes)) { noteValue(reopenedNotes) == notes }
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
        if useGlobalQuickSearch {
            print("Vaulta hosted global shortcut verified")
        }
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
