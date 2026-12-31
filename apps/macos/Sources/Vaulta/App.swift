import Carbon
import SwiftUI
import VaultBridge

extension Client {
    static func live(_ service: VaultService) -> Client {
        Client { input in
            guard let bytes = try? JSONSerialization.data(withJSONObject: input),
                let request = String(data: bytes, encoding: .utf8),
                let reply = try? JSONSerialization.jsonObject(
                    with: Data(service.execute(request: request).utf8))
                    as? Object
            else { return ["ok": false] }
            return reply
        }
    }
}

@main struct VaultaApp: App {
    @StateObject private var model: VaultModel
    @StateObject private var events: SystemEvents
    @StateObject private var settings: DesktopSettings
    private var L: (String, String) -> String { settings.locale.label }

    init() {
        let service = VaultService()
        let client = Client.live(service)
        let preferences = DesktopSettings()
        _settings = StateObject(wrappedValue: preferences)
        let state = VaultModel(client: client, settings: preferences)
        _model = StateObject(wrappedValue: state)
        _events = StateObject(wrappedValue: SystemEvents(model: state, service: service))
    }

    var body: some Scene {
        Window("Vaulta", id: "vault") {
            Workspace(model: model)
                .preferredColorScheme(settings.scheme)
                .environment(\.locale, settings.locale)
                .onAppear {
                    events.install()
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate()
                }
                .onDisappear { events.windowClosed() }
                .onReceive(NotificationCenter.default.publisher(for: .vaultaQuick)) { _ in events.quick() }
        }
        .defaultSize(width: 1080, height: 720)
        .commands {
            VaultCommands(model: model, events: events, locale: settings.locale)
        }
        MenuBarExtra("Vaulta", systemImage: model.menuBarIcon, isInserted: $settings.showMenuBar) {
            Tray(model: model, locale: settings.locale, shortcutAvailable: events.shortcutAvailable)
            Button(L("Quit Vaulta", "Vaulta 종료")) {
                model.lock(all: true)
                NSApp.terminate(nil)
            }
        }
        Settings {
            Preferences(settings: settings, events: events)
                .preferredColorScheme(settings.scheme)
                .environment(\.locale, settings.locale)
        }
    }
}

private struct VaultCommands: Commands {
    let model: VaultModel
    let events: SystemEvents
    let locale: Locale

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            NewItemButtons(model: model, locale: locale)
        }
        CommandMenu(locale.label("Vault", "금고")) {
            VaultMenuItems(model: model, events: events, locale: locale)
        }
    }
}

private struct NewItemButtons: View {
    @ObservedObject var model: VaultModel
    let locale: Locale
    private var L: (String, String) -> String { locale.label }

    var body: some View {
        Button(L("Create Vault…", "금고 생성…")) { model.panel = .create }.keyboardShortcut(
            "n", modifiers: [.shift, .command]
        ).disabled(model.panel != nil)
        Button(L("Open Vault…", "금고 열기…")) { model.panel = .open }.keyboardShortcut("o").disabled(
            model.panel != nil)
        Button(L("New Entry…", "새 항목…")) { model.beginEditing(Entry()) }.keyboardShortcut("n")
            .disabled(model.readOnly || model.panel != nil)
    }
}

private struct VaultMenuItems: View {
    @ObservedObject var model: VaultModel
    let events: SystemEvents
    let locale: Locale
    private var L: (String, String) -> String { locale.label }

    var body: some View {
        Button(L("Lock Vault", "금고 잠그기")) { model.lock() }.keyboardShortcut("l").disabled(
            model.active == nil)
        Button(L("Lock All", "모두 잠그기")) { model.lock(all: true) }.keyboardShortcut(
            "l", modifiers: [.shift, .command])
        Button(L("Quick Search", "빠른 검색")) { events.quick() }.keyboardShortcut("k")
        Divider()
        Text(L(events.connectors.status, events.connectors.koreanStatus))
        Button(L("Disconnect browsers and revoke tool approvals", "브라우저 연결 해제 및 도구 승인 취소")) {
            events.connectors.revokeAll()
        }
    }
}

extension VaultModel {
    var menuBarIcon: String { sessions.isEmpty ? "lock" : "lock.open" }
}

private struct Tray: View {
    @ObservedObject var model: VaultModel
    let locale: Locale
    let shortcutAvailable: Bool
    private var L: (String, String) -> String { locale.label }
    @Environment(\.openWindow) var openWindow
    var body: some View {
        Button(L("Show Vaulta", "Vaulta 보기")) {
            openWindow(id: "vault")
            NSApp.activate()
        }
        Button(L("Quick Search", "빠른 검색") + (shortcutAvailable ? "  ⌃⌥Space" : "")) {
            openWindow(id: "vault")
            NSApp.activate()
            if model.active != nil && model.panel == nil { model.panel = .quick }
        }
        Button(L("Lock All", "모두 잠그기")) { model.lock(all: true) }
        SettingsLink { Text(L("Settings…", "설정…")) }
    }
}

extension Notification.Name {
    static let vaultaQuick = Self("Vaulta.quick")
}

@MainActor final class SystemEvents: ObservableObject {
    let model: VaultModel
    let connectors: ConnectorApprovals
    private var installed = false
    private var hotKey: EventHotKeyRef?
    @Published var shortcutAvailable = false

    init(model: VaultModel, service: VaultService) {
        self.model = model
        self.connectors = ConnectorApprovals(service: service)
    }

    func quick() {
        NSApp.activate()
        NSApp.windows.first { $0.title == "Vaulta" }?.makeKeyAndOrderFront(nil)
        if model.active != nil && model.panel == nil { model.panel = .quick }
    }

    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var screenNotifications: DistributedNotificationCenter?
    private var pollTimer: Timer?

    deinit {
        pollTimer?.invalidate()
        screenNotifications?.removeObserver(self)
        for (center, token) in observers { center.removeObserver(token) }
    }

    func windowClosed() {
        model.lock(all: true)
    }

    @objc private func screenLocked(_ notification: Notification) {
        model.lock(all: true)
    }

    func observeLocks(
        workspace: NotificationCenter, screen: DistributedNotificationCenter, application: NotificationCenter
    ) {
        guard observers.isEmpty else { return }
        // AppKit suspends ordinary distributed notifications when Vaulta is inactive.
        screenNotifications = screen
        screen.addObserver(self, selector: #selector(screenLocked(_:)), name: .init("com.apple.screenIsLocked"),
                           object: nil, suspensionBehavior: .deliverImmediately)
        let subscriptions: [(NotificationCenter, Notification.Name)] = [
            (workspace, NSWorkspace.willSleepNotification),
            (workspace, NSWorkspace.sessionDidResignActiveNotification),
            (workspace, NSWorkspace.screensDidSleepNotification),
            (application, NSApplication.willTerminateNotification),
        ]
        for (center, name) in subscriptions {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak model] _ in
                MainActor.assumeIsolated { model?.lock(all: true) }
            }
            observers.append((center, token))
        }
        // Keep checking for expired sessions while a menu is tracking.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak model] _ in
            MainActor.assumeIsolated { model?.poll() }
        }
        pollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func install() {
        guard !installed else { return }
        installed = true
        observeLocks(
            workspace: NSWorkspace.shared.notificationCenter,
            screen: DistributedNotificationCenter.default(), application: .default)
        connectors.start()
        var spec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        guard
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, event, _ in
                    var id = EventHotKeyID()
                    guard
                        GetEventParameter(
                            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                            nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                        id.signature == 0x564C_5441
                    else { return OSStatus(eventNotHandledErr) }
                    NotificationCenter.default.post(name: .vaultaQuick, object: nil)
                    return noErr
                }, 1, &spec, nil, nil) == noErr
        else { return }
        shortcutAvailable =
            RegisterEventHotKey(
                UInt32(kVK_Space), UInt32(controlKey | optionKey),
                EventHotKeyID(signature: 0x564C_5441, id: 1),
                GetApplicationEventTarget(), 0, &hotKey) == noErr
    }
}
