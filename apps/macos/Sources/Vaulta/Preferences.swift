import ServiceManagement
import SwiftUI

@MainActor final class LoginItem: ObservableObject {
    private let read: () -> SMAppService.Status
    private let change: (Bool) throws -> Void
    @Published private(set) var status: SMAppService.Status
    @Published private(set) var failed = false
    var enabled: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }

    init(
        read: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
        change: @escaping (Bool) throws -> Void = { enabled in
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        }
    ) {
        self.read = read
        self.change = change
        status = read()
    }

    func refresh() {
        status = read()
        failed = false
    }

    func setEnabled(_ requested: Bool) {
        refresh()
        // A pending item is registered but cannot run until the user approves it.
        guard requested != (enabled || needsApproval) else { return }
        do {
            try change(requested)
            status = read()
            failed = requested ? !(enabled || needsApproval) : status != .notRegistered
        } catch {
            status = read()
            failed = true
        }
    }
}

struct Preferences: View {
    @ObservedObject var settings: DesktopSettings
    @ObservedObject var events: SystemEvents
    @StateObject private var login = LoginItem()
    private var L: (String, String) -> String { settings.locale.label }

    var body: some View {
        Form {
            Section {
                Picker(L("Appearance", "화면 모드"), selection: $settings.theme) {
                    Text(L("System", "시스템 설정 따르기")).tag(DesktopSettings.Theme.system)
                    Text(L("Light", "라이트 모드")).tag(DesktopSettings.Theme.light)
                    Text(L("Dark", "다크 모드")).tag(DesktopSettings.Theme.dark)
                }
                Picker(L("Workspace language", "작업 공간 언어"), selection: $settings.language) {
                    Text(L("System", "시스템 설정 따르기")).tag(DesktopSettings.Language.system)
                    Text("English").tag(DesktopSettings.Language.english)
                    Text("한국어").tag(DesktopSettings.Language.korean)
                }
                Toggle(L("Show Vaulta in menu bar", "메뉴 막대에 Vaulta 표시"), isOn: $settings.showMenuBar)
                Text(
                    events.shortcutAvailable
                        ? L("Quick Search   ⌃⌥Space", "빠른 검색   ⌃⌥Space")
                        : L(
                            "Global shortcut unavailable. Use ⌘K in Vaulta.",
                            "전역 단축키를 사용할 수 없습니다. Vaulta에서 ⌘K를 누르세요."))
            }
            Section {
                Picker(L("Clear clipboard after", "클립보드 지우기"), selection: $settings.clipboard) {
                    ForEach(DesktopSettings.clipboardIntervals, id: \.self) {
                        Text(L("\($0) seconds", "\($0)초 후"))
                    }
                }
                Picker(L("Lock after inactivity", "사용하지 않을 때 자동 잠금"), selection: $settings.timeout) {
                    ForEach(DesktopSettings.lockIntervals, id: \.self) {
                        Text(L("\($0 / 60) min", "\($0 / 60)분 후"))
                    }
                }
                Text(
                    L("Lock timing takes effect the next time you unlock.", "자동 잠금 시간은 다음에 잠금을 해제할 때 적용됩니다.")
                )
                .foregroundStyle(.secondary)
            }
            Section {
                Toggle(
                    L("Open at login", "로그인 시 열기"),
                    isOn: Binding(get: { login.enabled }, set: login.setEnabled)
                )
                .disabled(login.needsApproval || login.status == .notFound)
                if login.needsApproval {
                    Text(
                        L(
                            "Vaulta won’t open at login until you approve it in System Settings.",
                            "시스템 설정에서 승인해야 로그인 시 Vaulta가 열립니다."))
                    Button(L("Remove Login Item", "로그인 항목에서 제거")) { login.setEnabled(false) }
                }
                if login.failed || login.status == .notFound {
                    Text(
                        L(
                            "Check the installed app in System Settings → Login Items.",
                            "시스템 설정 → 로그인 항목에서 설치된 앱을 확인하세요.")
                    ).foregroundStyle(.orange)
                }
                if login.needsApproval || login.failed || login.status == .notFound {
                    Button(L("Open Login Items…", "로그인 항목 열기…")) {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
            }
        }
        .formStyle(.grouped).frame(width: 480, height: 520)
        .onAppear { login.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in login.refresh()
        }
    }
}
