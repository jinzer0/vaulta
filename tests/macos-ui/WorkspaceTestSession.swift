import XCTest

@MainActor
final class WorkspaceTestSession {
    let app: XCUIApplication
    private let vaultPath: String
    private let master = "SyntheticWorkspaceMaster48"

    init(test: XCTestCase) throws {
        let files = FileManager.default
        func privateDirectory(_ prefix: String) throws -> URL {
            let name = prefix + UUID().uuidString.prefix(8)
            let directory = files.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
            try files.createDirectory(at: directory, withIntermediateDirectories: false,
                                      attributes: [.posixPermissions: 0o700])
            test.addTeardownBlock { try files.removeItem(at: directory) }
            return directory
        }

        let profile = try privateDirectory("p")
        // Keep the Unix socket within Darwin's limit with a short sibling path.
        let runtime = try privateDirectory("r")
        let application = vaultaTestApplication()
        test.addTeardownBlock { @MainActor () async in application.terminate() }
        application.launchArguments = ["-language", "en", "-ApplePersistenceIgnoreState", "YES"]
        application.launchEnvironment["HOME"] = profile.path
        application.launchEnvironment["CFFIXED_USER_HOME"] = profile.path
        application.launchEnvironment["TMPDIR"] = profile.path + "/"
        application.launchEnvironment["VAULTA_RUNTIME_DIR"] = runtime.path
        app = application
        vaultPath = profile.appendingPathComponent("synthetic.kdbx").path
    }

    func launch(creating: Bool = true) {
        app.launch()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        visible("vault.empty")
        if creating {
            app.typeKey("n", modifierFlags: [.command, .shift])
        } else {
            app.typeKey("o", modifierFlags: .command)
        }
        type(vaultPath, into: visible("vault.path"))
        type(master, into: visible("vault.password"))
        if creating {
            type(master, into: visible("vault.repeat"))
        }
        XCTAssertTrue(visible("vault.submit").isEnabled)
        app.typeKey(.return, modifierFlags: [])
        let search = visible("vault.search")
        wait("The workspace did not become ready after opening the vault") {
            !self.element("vault.submit").exists && !self.app.sheets.firstMatch.exists && search.isHittable
        }
    }

    func reopen() {
        app.terminate()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 15))
        launch(creating: false)
    }

    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    @discardableResult
    func visible(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let result = element(id)
        XCTAssertTrue(result.waitForExistence(timeout: 30), "Expected \(id)", file: file, line: line)
        return result
    }

    func wait(_ message: String, timeout: TimeInterval = 10, file: StaticString = #filePath,
              line: UInt = #line, until condition: () -> Bool) {
        let clock = ProcessInfo.processInfo
        let deadline = clock.systemUptime + timeout
        repeat {
            if condition() { return }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        } while clock.systemUptime < deadline
        XCTFail(message, file: file, line: line)
    }

    func type(_ value: String, into control: XCUIElement, replacing: Bool = false) {
        control.click()
        if replacing { control.typeKey("a", modifierFlags: .command) }
        control.typeText(value)
    }
}
