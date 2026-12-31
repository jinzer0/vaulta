import AppKit
import Testing
import VaultBridge

@testable import Vaulta

// Keep all events in-process. AppKit suspends distributed notifications while inactive.
private final class ScreenNotifications: DistributedNotificationCenter, @unchecked Sendable {
    let local = NotificationCenter()
    var delivery: SuspensionBehavior = .coalesce

    override func addObserver(forName name: Notification.Name?, object obj: Any?, queue: OperationQueue?,
                              using block: @Sendable @escaping (Notification) -> Void) -> NSObjectProtocol {
        local.addObserver(forName: name, object: obj, queue: queue, using: block)
    }
    override func addObserver(_ observer: Any, selector: Selector, name: Notification.Name?, object: String?,
                              suspensionBehavior: SuspensionBehavior) {
        delivery = suspensionBehavior
        local.addObserver(observer, selector: selector, name: name, object: object)
    }
    override func removeObserver(_ observer: Any) { local.removeObserver(observer) }
}

@MainActor private final class ScreenLockTarget: AutoTypeTarget {
    let label = "Synthetic Auto-Type target"
    let focused = true
    private let screen: NotificationCenter
    private(set) var characters = [String]()

    init(screen: NotificationCenter) { self.screen = screen }

    func activate() -> Bool { true }

    func send(key: UInt16, text: String) throws {
        characters.append(text)
        if characters.count == 1 {
            screen.post(name: .init("com.apple.screenIsLocked"), object: nil)
        }
    }
}

enum LockTrigger: CaseIterable {
    case screenLock, sleep, displaySleep, inactiveSession, termination, windowClose, timeout
}

@Test(.serialized, arguments: LockTrigger.allCases)
@MainActor func systemEventRevokesPendingAction(_ trigger: LockTrigger) async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }

    let service = VaultService()
    let live = Client.live(service)
    let path = folder.appendingPathComponent("active.kdbx").path
    let client = Client { request in
        var request = request
        // Shorten just this session's real core timeout without changing desktop preferences.
        if trigger == .timeout, request["path"] as? String == path {
            request["timeout"] = 1
        }
        return live.execute(request)
    }
    let model = VaultModel(client: client, board: board, settings: DesktopSettings(store: defaults))
    defer { model.lock(all: true) }
    let events = SystemEvents(model: model, service: service)
    let workspace = NotificationCenter()
    let screen = ScreenNotifications()
    let app = NotificationCenter()
    events.observeLocks(workspace: workspace, screen: screen, application: app)
    defer { withExtendedLifetime(events) {} }
    #expect(model.menuBarIcon == "lock")

    try await model.open(path: folder.appendingPathComponent("other.kdbx").path,
                         password: "synthetic", create: true)
    let other = try #require(model.active)
    try await model.open(path: path, password: "synthetic", create: true)
    let active = try #require(model.active)
    var entry = Entry(title: "Synthetic", username: "user", password: "private", urls: ["https://example.invalid"])
    entry[feature: "Rewrite"] = "{URL}/login"
    model.beginEditing(entry)
    await model.save()
    let pending = try ActionReview(model, .rewrite)
    model.copy("private")
    try #require(board.string(forType: .string) == "private")
    app.post(name: NSApplication.didResignActiveNotification, object: nil)
    try #require(model.active == active)
    #expect(model.menuBarIcon == "lock.open")

    switch trigger {
    case .screenLock:
        #expect(screen.delivery == .deliverImmediately)
        let target = ScreenLockTarget(screen: screen.local)
        let running = try ActionReview(model, .type(target, "{USERNAME}{TAB}{PASSWORD}"))
        await #expect(throws: Failure.self) { try await running.approve() }
        #expect(target.characters == ["u"])
    case .sleep: workspace.post(name: NSWorkspace.willSleepNotification, object: nil)
    case .displaySleep: workspace.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
    case .inactiveSession: workspace.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
    case .termination: app.post(name: NSApplication.willTerminateNotification, object: nil)
    case .windowClose: events.windowClosed()
    case .timeout:
        let deadline = ContinuousClock.now + .seconds(5)
        while model.active != nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    #expect(model.sessionID != pending.session)
    #expect(model.active == nil && model.detail == nil && model.panel == nil)
    #expect(model.menuBarIcon == (trigger == .timeout ? "lock.open" : "lock"))
    #expect(model.sessions == (trigger == .timeout ? [other] : []))
    #expect(board.string(forType: .string) == nil)
    #expect(live.execute(["op": "status", "vault": active.id])["ok"] as? Bool == false)
    #expect(live.execute(["op": "status", "vault": other.id])["ok"] as? Bool == (trigger == .timeout))
    var opened = false
    await #expect(throws: Failure.self) { try await pending.approve { _ in opened = true; return true } }
    #expect(!opened)
}
