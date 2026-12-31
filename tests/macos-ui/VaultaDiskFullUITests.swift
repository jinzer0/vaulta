import Darwin
import Foundation
import XCTest

final class VaultaDiskFullUITests: XCTestCase {
    private func mountField<Field>(_ field: Field) -> String {
        withUnsafeBytes(of: field) { bytes in
            String(decoding: bytes.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    @MainActor
    func testRealAPFSSpaceFailureAndRetry() throws {
        continueAfterFailure = false
        // XCTest strips the TEST_RUNNER_ prefix when passing these to the runner.
        let process = ProcessInfo.processInfo
        let environment = process.environment
        guard let run = environment["VAULTA_ENOSPC_RUN"],
              run.range(of: #"\A[A-Za-z0-9]{10}\z"#, options: .regularExpression) != nil,
              let device = environment["VAULTA_ENOSPC_DEVICE"],
              device.range(of: #"\A/dev/disk[0-9]+s[0-9]+\z"#, options: .regularExpression) != nil,
              environment["VAULTA_ENOSPC_FS"] == "APFS" else {
            XCTFail("Invalid APFS disk-full runner environment")
            return
        }

        let root = URL(fileURLWithPath: "/private/tmp/vaulta-enospc.\(run)", isDirectory: true)
        let volume = root.appendingPathComponent("volume", isDirectory: true)
        var backing = stat()
        var mounted = stat()
        var mount = statfs()
        // Match the mountpoint and device reported by hdiutil through the runner contract.
        guard lstat(root.path, &backing) == 0, backing.st_uid == geteuid(),
              backing.st_mode & (S_IFMT | 0o777) == S_IFDIR | 0o700,
              lstat(volume.path, &mounted) == 0, mounted.st_mode & S_IFMT == S_IFDIR,
              backing.st_dev != mounted.st_dev, statfs(volume.path, &mount) == 0,
              mountField(mount.f_fstypename) == "apfs", mountField(mount.f_mntonname) == volume.path,
              mountField(mount.f_mntfromname) == device else {
            XCTFail("Expected the runner's APFS device at its private mountpoint")
            return
        }
        let (capacity, overflow) = mount.f_blocks.multipliedReportingOverflow(by: UInt64(mount.f_bsize))
        XCTAssertTrue(!overflow && (64 * 1024 * 1024...128 * 1024 * 1024).contains(capacity),
                      "Expected the disposable APFS fixture capacity")

        let vault = volume.appendingPathComponent("Fixture.kdbx")
        var existing = stat()
        XCTAssertTrue(lstat(vault.path, &existing) == -1 && errno == ENOENT, "Expected a fresh vault path")

        let files = FileManager.default
        let home = files.temporaryDirectory.appendingPathComponent("vaulta-apfs-\(run)", isDirectory: true)
        // Require a new runner-owned directory so marker files cannot survive from a prior run.
        guard mkdir(home.path, 0o700) == 0 else {
            XCTFail("Could not create the runner's private marker directory")
            return
        }
        addTeardownBlock { try files.removeItem(at: home) }

        let app = vaultaTestApplication()
        addTeardownBlock { @MainActor () async in app.terminate() }
        app.launchArguments = ["-theme", "Light", "-language", "en", "-ApplePersistenceIgnoreState", "YES"]
        app.launchEnvironment["HOME"] = home.path
        app.launchEnvironment["CFFIXED_USER_HOME"] = home.path
        app.launchEnvironment["VAULTA_RUNTIME_DIR"] = home.appendingPathComponent("ipc").path

        let masterPassword = "SyntheticFixture43"
        let draftTitle = "DiskFullSyntheticDraft"

        @discardableResult
        func visible(_ id: String, line: UInt = #line) -> XCUIElement {
            let item = app.descendants(matching: .any).matching(identifier: id).firstMatch
            XCTAssertTrue(item.waitForExistence(timeout: 15), "Expected \(id)", line: line)
            return item
        }

        func write(_ id: String, _ value: String, replace: Bool = false, line: UInt = #line) {
            let input = visible(id, line: line)
            input.click()
            if replace {
                input.typeKey(.leftArrow, modifierFlags: .command)
                input.typeKey(.rightArrow, modifierFlags: [.shift, .command])
            }
            input.typeText(value)
        }

        func coordinate(_ request: String, _ reply: String, line: UInt = #line) throws {
            try Data().write(to: home.appendingPathComponent(request), options: .withoutOverwriting)
            let signal = home.appendingPathComponent(reply)
            let deadline = process.systemUptime + 20
            while !files.fileExists(atPath: signal.path) && process.systemUptime < deadline {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
            }
            XCTAssertTrue(files.fileExists(atPath: signal.path), "Expected the \(reply) marker", line: line)
        }

        app.launch()
        visible("Create vault…").click()
        write("vault.path", vault.path)
        XCTAssertEqual(visible("vault.path").value as? String, vault.path)
        write("vault.password", masterPassword)
        write("vault.repeat", masterPassword)
        visible("vault.submit").click()
        visible("vault.search")

        let original = try Data(contentsOf: vault)
        let originalInode = try XCTUnwrap(files.attributesOfItem(atPath: vault.path)[.systemFileNumber] as? NSNumber)
        visible("New Entry").click()
        write("entry.title", draftTitle)
        write("entry.password", "SyntheticEntry58")

        try coordinate("fill", "filled")
        visible("entry.save").click()
        visible("Free disk space, then retry the save.")
        XCTAssertTrue(try Data(contentsOf: vault) == original, "The failed save changed the encrypted vault")
        XCTAssertEqual(try files.attributesOfItem(atPath: vault.path)[.systemFileNumber] as? NSNumber, originalInode)
        XCTAssertEqual(visible("entry.title").value as? String, draftTitle)

        try coordinate("free", "freed")
        let save = visible("entry.save")
        save.click()
        XCTAssertTrue(save.waitForNonExistence(timeout: 20))
        XCTAssertTrue(try Data(contentsOf: vault) != original, "The retry did not save the encrypted draft")
        visible("entry.edit")

        visible("Lock").click()
        visible("vault.locked")
        visible("Open vault…").click()
        write("vault.path", vault.path, replace: true)
        write("vault.password", masterPassword)
        visible("vault.submit").click()
        visible("vault.search")
        visible("Quick Search").click()
        write("quick.search", draftTitle)
        visible("quick.result")
    }
}
