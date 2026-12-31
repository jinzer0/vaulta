import SwiftUI

@MainActor final class DesktopSettings: ObservableObject {
    enum Theme: String {
        case system = "System"
        case light = "Light"
        case dark = "Dark"
    }
    enum Language: String {
        case system = "System"
        case english = "en"
        case korean = "ko"
    }
    static let lockIntervals = [60, 300, 600, 1800, 3600]
    static let clipboardIntervals = [10, 30, 60, 120]

    private let store: UserDefaults
    @Published var theme: Theme { didSet { store.set(theme.rawValue, forKey: "theme") } }
    @Published var language: Language { didSet { store.set(language.rawValue, forKey: "language") } }
    @Published private var menuBarVisible: Bool
    private var updatingMenuBar = false
    @Published private var lockSeconds: Int
    @Published private var clipboardSeconds: Int

    init(store: UserDefaults = .standard) {
        self.store = store
        theme = Theme(rawValue: store.string(forKey: "theme") ?? "") ?? .system
        language = Language(rawValue: store.string(forKey: "language") ?? "") ?? .system
        menuBarVisible = store.object(forKey: "showMenuBar") as? Bool ?? true
        lockSeconds = store.object(forKey: "timeout") as? Int ?? 300
        clipboardSeconds = store.object(forKey: "clipboard") as? Int ?? 30
    }

    var showMenuBar: Bool {
        get { menuBarVisible }
        set {
            // MenuBarExtra can write back before @Published commits the new value.
            guard !updatingMenuBar, newValue != menuBarVisible else { return }
            updatingMenuBar = true
            defer { updatingMenuBar = false }
            menuBarVisible = newValue
            store.set(newValue, forKey: "showMenuBar")
        }
    }
    var timeout: Int {
        get { Self.lockIntervals.contains(lockSeconds) ? lockSeconds : 300 }
        set {
            lockSeconds = newValue
            store.set(timeout, forKey: "timeout")
        }
    }
    var clipboard: Int {
        get { Self.clipboardIntervals.contains(clipboardSeconds) ? clipboardSeconds : 30 }
        set {
            clipboardSeconds = newValue
            store.set(clipboard, forKey: "clipboard")
        }
    }
    var scheme: ColorScheme? {
        switch theme {
        case .system: nil
        case .dark: .dark
        case .light: .light
        }
    }
    var locale: Locale { language == .system ? .current : Locale(identifier: language.rawValue) }
}
