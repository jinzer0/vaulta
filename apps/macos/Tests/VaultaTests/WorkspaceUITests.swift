import AppKit
import SwiftUI
import Testing

@testable import Vaulta

// SwiftUI exposes both native controls and virtual accessibility elements.
// Offscreen AppKit tables also host their visible rows in separate cell views.
@MainActor private func elements(in host: NSView) -> [AnyObject] {
    var nodes: [AnyObject] = []
    func visit(_ node: AnyObject) {
        nodes.append(node)
        for child in node.accessibilityChildren?() ?? [] { visit(child as AnyObject) }
    }
    func cells(_ view: NSView) {
        if view is NSTableCellView { visit(view) }
        for child in view.subviews { cells(child) }
    }
    host.layoutSubtreeIfNeeded()
    visit(host)
    cells(host)
    return nodes
}

@MainActor private func contains(_ nodes: [AnyObject], _ text: String) -> Bool {
    nodes.contains { node in
        if node.accessibilityLabel?()?.contains(text) == true { return true }
        // AXValue can also be a number or an attributed string.
        let selector = #selector(NSAccessibilityProtocol.accessibilityValue)
        guard node.responds(to: selector), let value = node.perform(selector)?.takeUnretainedValue()
        else { return false }
        return ((value as? String) ?? (value as? NSAttributedString)?.string)?.contains(text) == true
    }
}

@Suite(.serialized) @MainActor struct WorkspaceUITests {
    @Test(arguments: [DesktopSettings.Theme.light, .dark])
    func accessibility(theme: DesktopSettings.Theme) async throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = DesktopSettings(store: defaults)
        settings.language = .english
        settings.theme = theme
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }

        let item = Entry(id: "42", title: "SyntheticTitle", username: "SyntheticUser", password: "SyntheticSecret")
        let detail = try item.json()
        let client = Client { request in
            switch request["op"] as? String {
            case "unlock": ["ok": true, "vault": "fixture", "generation": 1]
            case "search": ["ok": true, "entries": [["id": item.id, "title": item.title, "username": item.username]]]
            case "get": ["ok": true, "entry": detail]
            case "groups": ["ok": true, "groups": []]
            case "upsert": ["ok": false, "error": "noSpace"]
            default: ["ok": true]
            }
        }
        let model = VaultModel(client: client, board: board, settings: settings)
        defer { model.lock(all: true) }
        let window = NSWindow(
            contentRect: NSRect(x: -5000, y: -5000, width: 1080, height: 720),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        window.contentView = host
        func show(_ view: some View) {
            host.rootView = AnyView(view.environment(\.locale, settings.locale)
                .preferredColorScheme(settings.scheme).environment(\.accessibilityEnabled, true))
        }
        func waitFor(
            _ ready: ([AnyObject]) -> Bool, sourceLocation: SourceLocation = #_sourceLocation
        ) async throws -> [AnyObject] {
            let deadline = ContinuousClock.now + .seconds(5)
            var nodes = elements(in: host)
            while !ready(nodes) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
                nodes = elements(in: host)
            }
            try #require(ready(nodes), sourceLocation: sourceLocation)
            return nodes
        }
        func press(_ id: String, in nodes: [AnyObject]) throws {
            let button = try #require(nodes.first { $0.accessibilityIdentifier?() == id })
            try #require(button.accessibilityPerformPress?() == true)
        }

        show(Workspace(model: model))
        let empty = try await waitFor { $0.contains { $0.accessibilityIdentifier?() == "vault.empty" } }
        #expect(contains(empty, "Open vault…") && contains(empty, "Create vault…"))
        #expect(host.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == (theme == .light ? .aqua : .darkAqua))
        try await model.open(path: "/synthetic.kdbx", password: "fixture")
        let workspace = try await waitFor { contains($0, "Favorites") && contains($0, item.title) }
        #expect(workspace.contains { $0.accessibilityPlaceholderValue?() == "Search" })

        // Host sheets directly to avoid presenting a window or sending keyboard events.
        show(QuickSearch(model: model))
        host.layoutSubtreeIfNeeded()
        model.panel = .quick
        let results = try await waitFor { $0.contains { $0.accessibilityIdentifier?() == "quick.result" } }
        #expect(results.contains { $0.accessibilityPlaceholderValue?() == "Quick Search" })
        #expect(contains(results, item.title) && !contains(results, item.password))
        try press("quick.result", in: results)
        _ = try await waitFor { _ in model.detail?.id == item.id && model.focusDetail }
        #expect(model.panel == nil)
        show(Workspace(model: model))
        let selected = try await waitFor { $0.contains { $0.accessibilityIdentifier?() == "entry.edit" } }
        #expect(contains(selected, item.title) && !contains(selected, item.password))
        model.lock()
        let locked = try await waitFor { $0.contains { $0.accessibilityIdentifier?() == "vault.locked" } }
        #expect(!contains(locked, item.title) && !contains(locked, item.username) && !contains(locked, item.password))
        #expect(!locked.contains { $0.accessibilityRole?() == .textField || $0.accessibilityIdentifier?() == "entry.edit" })

        // The native grouped form omits some offscreen children. Exercise its concealed row directly.
        show(ValueLine(name: "Password", value: item.password, concealed: true, field: "password", copy: {}))
        let hidden = try await waitFor { contains($0, "Hidden") }
        #expect(hidden.contains { $0.accessibilityIdentifier?() == "entry.value.password" })
        #expect(contains(hidden, "Reveal") && !contains(hidden, item.password))
        try press("entry.reveal", in: hidden)
        let revealed = try await waitFor { contains($0, item.password) }
        #expect(contains(revealed, "Hide"))
        try press("entry.reveal", in: revealed)
        let masked = try await waitFor { contains($0, "Hidden") }
        #expect(!contains(masked, item.password))

        try await model.open(path: "/synthetic.kdbx", password: "fixture")
        model.beginEditing(item)
        show(Editor(model: model))
        let editor = try await waitFor { contains($0, "Save") }
        #expect(editor.contains { $0.accessibilitySubrole?() == .secureTextField })
        #expect(!contains(editor, item.password))
        try press("entry.save", in: editor)
        let error = try await waitFor { contains($0, "Free disk space") }
        #expect(contains(error, "Discard draft and review backups…"))
        #expect(model.draft == item && !contains(error, item.password))
        #expect(!window.isVisible)
    }
}
