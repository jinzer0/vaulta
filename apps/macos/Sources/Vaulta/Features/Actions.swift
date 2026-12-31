import SwiftUI
import ApplicationServices

private struct Target: Identifiable, AutoTypeTarget {
    let app: NSRunningApplication
    let window: AXUIElement
    let title: String
    let id = UUID()
    var label: String { "\(app.localizedName ?? "Application") (\(app.processIdentifier)) · \(title)" }

    static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    static func available() -> [Target] {
        guard AXIsProcessTrusted() else { return [] }
        return NSWorkspace.shared.runningApplications.flatMap { app -> [Target] in
            guard app.activationPolicy == .regular, app != .current else { return [] }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.15)
            guard let windows = attribute(element, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
            let targets = windows.compactMap { window -> Target? in
                guard let title = attribute(window, kAXTitleAttribute) as? String, !title.isEmpty else { return nil }
                return Target(app: app, window: window, title: title)
            }
            // Identical menu labels cannot identify which window the user intended.
            let grouped = Dictionary(grouping: targets, by: \.title)
            return targets.filter { grouped[$0.title]?.count == 1 }
        }
    }

    var focused: Bool {
        guard !app.isTerminated, app.isActive,
              NSWorkspace.shared.frontmostApplication == app,
              let current = Self.attribute(AXUIElementCreateApplication(app.processIdentifier),
                                           kAXFocusedWindowAttribute),
              CFEqual(current, window),
              Self.attribute(window, kAXTitleAttribute) as? String == title else { return false }
        return true
    }

    func activate() -> Bool {
        guard !app.isTerminated else { return false }
        let frontmost = NSWorkspace.shared.frontmostApplication
        if !app.isActive || frontmost != app {
            guard NSApp.isActive, frontmost == .current else { return false }
            NSApp.yieldActivation(to: app)
            guard app.activate(from: .current, options: []) else { return false }
        }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        return true
    }

    func send(key: CGKeyCode, text: String) throws {
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false) else {
            throw Failure.invalid
        }
        down.flags = []
        up.flags = []
        if !text.isEmpty {
            let units = Array(text.utf16)
            guard units.count <= 20 else { throw Failure.invalid }
            down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
        }
        guard focused else { throw Failure.stale }
        down.postToPid(app.processIdentifier)
        up.postToPid(app.processIdentifier)
    }
}

struct Actions: View {
    @Binding var entry: Entry
    let editing: Bool
    @ObservedObject var model: VaultModel
    @AppStorage("defaultSequence") private var defaultSequence = "{USERNAME}{TAB}{PASSWORD}"
    @FeatureState private var windows = [Target]()
    @FeatureState private var pending: ActionReview?
    @FeatureState private var operation: Task<Void, Never>?
    @FeatureState private var message = ""

    var body: some View {
        Section {
            DisclosureGroup("Auto-Type and actions") {
                if editing {
                    Picker("Global sequence", selection: $defaultSequence) {
                        ForEach(["{USERNAME}{TAB}{PASSWORD}", "{PASSWORD}", "{USERNAME}{TAB}{PASSWORD}{ENTER}"],
                                id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Entry sequence", text: $entry[feature:"Sequence"], prompt: Text("Use global sequence"))
                    Text("Use {TITLE}, {USERNAME}, {PASSWORD} or {URL}. Auto-Type also accepts {TAB} and {ENTER}.")
                        .font(.caption).foregroundStyle(.secondary)
                    TextField("HTTPS rewrite", text: $entry[feature:"Rewrite"], prompt: Text("{URL}/path"))
                    Text("Command · absolute executable path, then one argument per line").font(.caption)
                    TextEditor(text: $entry[feature:"Command"]).font(.body.monospaced()).frame(height: 80)
                        .autocorrectionDisabled()
                } else if operation != nil {
                    Button("Cancel action", role: .cancel) { operation?.cancel() }
                } else {
                    if entry.autoType {
                        Button("Find target windows") {
                            windows = Target.available()
                            message = windows.isEmpty ? "No target windows. Check Accessibility permission and open windows." : ""
                        }
                        if !windows.isEmpty {
                            Menu("Auto-Type into…") {
                                ForEach(windows) { target in
                                    Button(target.label) {
                                        review(.type(target, defaultSequence))
                                    }
                                }
                            }
                        }
                    } else { Text("Auto-Type disabled by group settings.") }
                    if !entry[feature:"Command"].isEmpty {
                        Button("Review command…") {
                            review(.command)
                        }
                    }
                    if !entry[feature:"Rewrite"].isEmpty {
                        Button("Review resolved URL…") {
                            review(.rewrite)
                        }
                    }
                }
                if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary) }
            }
        }.sheet(item: $pending) { approval in
            VStack(alignment: .leading, spacing: 14) {
                Text("Approve this action once?").font(.title2.bold())
                Text("Only approve a trusted destination. Arguments and URLs may appear in other apps, process lists or logs.")
                ScrollView {
                    Text(verbatim: approval.preview).font(.body.monospaced()).privacySensitive()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 170)
                HStack {
                    Button("Cancel") { approval.cancel(); pending = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Approve and run", role: .destructive) {
                        pending = nil
                        operation = Task {
                            defer { operation = nil }
                            do {
                                try await approval.approve()
                                message = "Action sent."
                            } catch { message = "Action stopped. Check the vault, destination and permissions." }
                        }
                    }.disabled(model.sessionID != approval.session || model.selectionToken != approval.selection)
                }
            }.padding(24).frame(width: 460)
        }.onDisappear { cancel() }.onChange(of: model.sessionID) { cancel() }
            .onChange(of: model.selectionToken) { cancel() }
    }

    private func cancel() {
        pending?.cancel()
        pending = nil
        operation?.cancel()
        windows = []
    }

    private func review(_ request: ActionReview.Request) {
        do {
            message = ""
            guard entry == model.detail else { throw Failure.stale }
            pending = try ActionReview(model, request)
        } catch { message = "Invalid action. Check placeholders, required values and destination." }
    }
}
