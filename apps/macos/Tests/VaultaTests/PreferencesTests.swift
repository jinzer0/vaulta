import Combine
import ServiceManagement
import SwiftUI
import Testing

@testable import Vaulta

@MainActor struct PreferencesTests {
    @Test func persistedSettings() throws {
        let name = "Vaulta.Tests.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let settings = DesktopSettings(store: store)
        #expect(settings.scheme == nil)
        #expect(settings.locale == .current)
        #expect(settings.showMenuBar)
        settings.theme = .dark
        settings.language = .korean
        settings.showMenuBar = false
        settings.timeout = 600
        settings.clipboard = 10
        #expect(store.synchronize())

        // Read the isolated domain in another process, outside Foundation's cache.
        let reader = Process()
        reader.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        reader.arguments = ["export", name, "-"]
        let output = Pipe()
        reader.standardOutput = output
        try reader.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        reader.waitUntilExit()
        #expect(reader.terminationStatus == 0)
        let values = try #require(
            PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary)
        #expect(
            values == [
                "theme": "Dark", "language": "ko", "showMenuBar": false, "timeout": 600, "clipboard": 10,
            ] as NSDictionary)

        let restored = DesktopSettings(store: try #require(UserDefaults(suiteName: name)))
        #expect(restored.scheme == .dark)
        #expect(restored.locale.label("Settings", "설정") == "설정")
        #expect(!restored.showMenuBar)
        #expect(restored.timeout == 600 && restored.clipboard == 10)
        restored.theme = .light
        restored.language = .english
        #expect(restored.scheme == .light)
        #expect(restored.locale.label("Settings", "설정") == "Settings")
    }

    @Test func menuBarIgnoresEqualAndReentrantWrites() throws {
        let name = "Vaulta.Tests.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let settings = DesktopSettings(store: store)
        var changes = 0
        let subscription = settings.objectWillChange.sink {
            changes += 1
            if changes == 1 { settings.showMenuBar = false }
        }
        defer { subscription.cancel() }

        settings.showMenuBar = true
        #expect(changes == 0)
        settings.showMenuBar = false
        settings.showMenuBar = false
        #expect(changes == 1)
        #expect(!settings.showMenuBar)
        #expect(store.object(forKey: "showMenuBar") as? Bool == false)

        settings.showMenuBar = true
        #expect(changes == 2)
        #expect(settings.showMenuBar)
        #expect(store.object(forKey: "showMenuBar") as? Bool == true)
    }

    @Test func invalidDefaultsAndNextUnlock() async throws {
        let name = "Vaulta.Tests.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set("invalid", forKey: "theme")
        store.set("invalid", forKey: "language")
        store.set(Int.max, forKey: "timeout")
        store.set(-10, forKey: "clipboard")
        let settings = DesktopSettings(store: store)
        #expect(settings.scheme == nil && settings.locale == .current)
        #expect(settings.timeout == 300 && settings.clipboard == 30)
        let client = Client { request in
            if request["op"] as? String == "create" { #expect(request["timeout"] as? Int == 300) }
            if request["op"] as? String == "unlock" { #expect(request["timeout"] as? Int == 60) }
            return [
                "ok": true, "vault": "test", "generation": 1, "entries": [Object](), "groups": [Object](),
            ]
        }
        let model = VaultModel(client: client, settings: settings)
        #expect(model.menuBarIcon == "lock")
        try await model.open(path: "test", password: "fake", create: true)
        #expect(model.menuBarIcon == "lock.open")
        settings.timeout = 60
        model.lock(all: true)
        #expect(model.menuBarIcon == "lock")
        try await model.open(path: "test", password: "fake")
        model.lock(all: true)
    }

    @Test func clipboardExpiresOnlyOwnedValue() async throws {
        let name = "Vaulta.Tests.\(UUID().uuidString)"
        let store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let settings = DesktopSettings(store: store)
        settings.clipboard = 10
        let owned = NSPasteboard.withUniqueName()
        let replaced = NSPasteboard.withUniqueName()
        defer {
            owned.releaseGlobally()
            replaced.releaseGlobally()
        }
        let client = Client { _ in
            ["ok": true, "vault": "test", "generation": 1, "entries": [Object](), "groups": [Object]()]
        }
        let models = [owned, replaced].map { VaultModel(client: client, board: $0, settings: settings) }
        defer { models.forEach { $0.lock(all: true) } }
        for model in models {
            try await model.open(path: "test", password: "fake")
            model.copy("synthetic")
        }
        #expect(owned.string(forType: .string) == "synthetic")
        #expect(replaced.string(forType: .string) == "synthetic")
        replaced.clearContents()
        replaced.setString("replacement", forType: .string)
        settings.clipboard = 120
        try await Task.sleep(for: .seconds(11))
        #expect(owned.string(forType: .string) == nil)
        #expect(replaced.string(forType: .string) == "replacement")
    }

    @Test func loginApprovalAndRevocation() {
        var status = SMAppService.Status.notRegistered
        var changes = [Bool]()
        let login = LoginItem(read: { status }) { enabled in
            changes.append(enabled)
            status = enabled ? .requiresApproval : .notRegistered
        }
        login.setEnabled(true)
        #expect(!login.enabled && login.needsApproval && !login.failed)
        login.setEnabled(true)
        #expect(changes == [true])
        status = .enabled
        login.refresh()
        #expect(login.enabled && !login.needsApproval)
        status = .requiresApproval
        login.refresh()
        #expect(!login.enabled && login.needsApproval)
        login.setEnabled(false)
        #expect(changes == [true, false])
        #expect(!login.enabled && !login.needsApproval && !login.failed)
    }

    @Test func loginFailureRespectsSystemState() {
        var status = SMAppService.Status.enabled
        let login = LoginItem(read: { status }) { _ in throw Failure.invalid }
        login.setEnabled(false)
        #expect(login.enabled && login.failed)
        status = .notRegistered
        login.refresh()
        #expect(!login.enabled && !login.failed)
        let ignored = LoginItem(read: { .notRegistered }) { _ in }
        ignored.setEnabled(true)
        #expect(!ignored.enabled && ignored.failed)
    }
}
