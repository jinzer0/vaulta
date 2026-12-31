import AppKit
import Darwin

private func fail(_ message: String, code: Int32) -> Never {
    try? FileHandle.standardError.write(contentsOf: Data("\(message)\n".utf8))
    exit(code)
}

private struct StatusProbe: Sendable {
    enum Observation: Sendable {
        case locked, open, error
    }

    private struct Response: Decodable {
        struct Vault: Decodable {
            let vault: String
            let generation: UInt64
            let readOnly: Bool
        }

        let locked: Bool
        let vaults: [Vault]
    }

    let cli: URL
    let runtimeDirectory: String

    func read() -> Observation {
        let process = Process()
        let output = Pipe()
        process.executableURL = cli
        process.arguments = ["status", "--all"]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "VAULTA_RUNTIME_DIR": runtimeDirectory]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return .error
        }
        // Drain stdout before waiting so a full pipe cannot block the CLI.
        let data = try? output.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        guard process.terminationReason == .exit, process.terminationStatus == 0,
              let data, let response = try? JSONDecoder().decode(Response.self, from: data),
              response.vaults.count <= 1, response.locked == response.vaults.isEmpty else {
            return .error
        }
        guard let vault = response.vaults.first else { return .locked }
        return vault.vault.isEmpty ? .error : .open
    }
}

private final class TargetTextView: NSTextView {
    var onInterference: (() -> Void)?

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        // Input methods can display marked text before proposing a delegate edit.
        guard (string as? String)?.isEmpty != true,
              (string as? NSAttributedString)?.length != 0 else { return }
        onInterference?()
    }
}

@MainActor
private final class Receiver: NSObject, NSApplicationDelegate, NSWindowDelegate, NSTextViewDelegate {
    private struct Target {
        let window: NSWindow
        let view: TargetTextView
        let label: String
        var count = 0
        var approvedDelta = 0
    }

    private var targets: [Target] = []
    private var focus: String?
    private let eventLog: FileHandle
    private let expectedCount: Int
    private let probe: StatusProbe
    private let statusQueue = DispatchQueue(label: "Vaulta Auto-Type receiver status", qos: .utility)
    private var statusPending = false
    private var screenRevision = 0

    init(args: [String]) {
        guard args.count == 5, args[1...3].allSatisfy({ $0.hasPrefix("/") }),
              let count = Int(args[4]), count > 0 else {
            fail("Usage: AutoTypeReceiver /absolute/cli /absolute/runtime /absolute/new.tsv expected-count", code: 64)
        }
        let fd = Darwin.open(args[3], O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { fail("Receiver could not create a new event log", code: 73) }
        eventLog = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        expectedCount = count
        probe = StatusProbe(cli: URL(fileURLWithPath: args[1]), runtimeDirectory: args[2])
        super.init()
        write("uptime_ns\tevent\twindow\tcount\n")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let notifications = DistributedNotificationCenter.default()
        notifications.addObserver(self, selector: #selector(screenLocked(_:)),
                                  name: .init("com.apple.screenIsLocked"), object: nil,
                                  suspensionBehavior: .deliverImmediately)
        notifications.addObserver(self, selector: #selector(screenUnlocked(_:)),
                                  name: .init("com.apple.screenIsUnlocked"), object: nil,
                                  suspensionBehavior: .deliverImmediately)

        NSWindow.allowsAutomaticWindowTabbing = false
        let area = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        for (index, label) in ["A", "B"].enumerated() {
            let rect = NSRect(x: area.minX + 16 + CGFloat(index) * area.width / 2,
                              y: area.midY - 120, width: area.width / 2 - 32, height: 240)
            let window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Vaulta Auto-Type Target " + label
            window.isReleasedWhenClosed = false
            window.isRestorable = false

            let view = TargetTextView(frame: NSRect(origin: .zero, size: rect.size))
            view.isRichText = false
            view.importsGraphics = false
            view.allowsUndo = false
            view.smartInsertDeleteEnabled = false
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isAutomaticLinkDetectionEnabled = false
            view.isAutomaticTextCompletionEnabled = false
            view.font = .monospacedSystemFont(ofSize: 16, weight: .regular)
            view.delegate = self
            view.onInterference = { [weak self] in self?.interference(in: label) }
            window.contentView = view
            targets.append(Target(window: window, view: view, label: label))
            window.delegate = self
            window.makeFirstResponder(view)
            window.orderFront(nil)
        }

        updateFocus()
        targets[0].window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        tick()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    private func write(_ row: String) {
        do {
            try eventLog.write(contentsOf: Data(row.utf8))
        } catch {
            fail("Receiver event log write failed", code: 74)
        }
    }

    private func record(_ event: String, window: String = "-", count: Int = 0) {
        write("\(DispatchTime.now().uptimeNanoseconds)\t\(event)\t\(window)\t\(count)\n")
    }

    private func setFocus(_ label: String) {
        guard label != focus else { return }
        focus = label
        record("focus", window: label)
    }

    private func updateFocus(excluding resignedWindow: NSWindow? = nil) {
        guard NSApp.isActive, let keyWindow = NSApp.keyWindow, keyWindow.isKeyWindow,
              keyWindow !== resignedWindow else {
            setFocus("-")
            return
        }
        setFocus(targets.first(where: { $0.window === keyWindow })?.label ?? "-")
    }

    private func tick() {
        updateFocus()
        record("heartbeat")
        guard !statusPending else { return }
        statusPending = true
        let revision = screenRevision
        let started = DispatchTime.now().uptimeNanoseconds
        statusQueue.async { [probe] in
            let observation = probe.read()
            DispatchQueue.main.async { self.recordStatus(observation, revision: revision, started: started) }
        }
    }

    private func recordStatus(_ observation: StatusProbe.Observation, revision: Int, started: UInt64) {
        statusPending = false
        // A query begun before the screen changed cannot witness the later state.
        guard revision == screenRevision else { return }
        guard DispatchTime.now().uptimeNanoseconds - started <= 1_000_000_000 else {
            record("status-error")
            return
        }
        switch observation {
        case .locked:
            record("vault-locked")
        case .open:
            record("vault-open")
        case .error:
            record("status-error")
        }
    }

    @objc private func screenLocked(_ notification: Notification) {
        screenRevision += 1
        record("screen-locked")
    }

    @objc private func screenUnlocked(_ notification: Notification) {
        screenRevision += 1
        record("screen-unlocked")
        focus = nil
        updateFocus()
    }

    func applicationDidBecomeActive(_ notification: Notification) { updateFocus() }
    func applicationDidResignActive(_ notification: Notification) { setFocus("-") }
    func windowDidBecomeKey(_ notification: Notification) { updateFocus() }
    func windowDidResignKey(_ notification: Notification) {
        updateFocus(excluding: notification.object as? NSWindow)
    }

    private func interference(in label: String) {
        updateFocus()
        record("interference", window: label)
    }

    func textView(_ textView: NSTextView, shouldChangeTextInRanges affectedRanges: [NSValue],
                  replacementStrings: [String]?) -> Bool {
        guard let index = targets.firstIndex(where: { $0.view === textView }) else { return false }
        targets[index].approvedDelta = 0
        // Bound individual edits while leaving repeats and overruns visible to the validator.
        guard affectedRanges.count == 1, affectedRanges[0].rangeValue.length == 0,
              let replacementStrings, replacementStrings.count == 1, let bytes = replacementStrings.first?.utf8,
              !bytes.isEmpty, bytes.count <= expectedCount, bytes.allSatisfy({ $0 == 0x78 }) else {
            interference(in: targets[index].label)
            return false
        }
        targets[index].approvedDelta = bytes.count
        return true
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let target = targets.first(where: { $0.view === textView }) else { return false }
        interference(in: target.label)
        return true
    }

    func textDidChange(_ notification: Notification) {
        guard let view = notification.object as? TargetTextView,
              let index = targets.firstIndex(where: { $0.view === view }),
              let count = view.textStorage?.length else { return }
        let delta = count - targets[index].count
        let approvedDelta = targets[index].approvedDelta
        targets[index].count = count
        targets[index].approvedDelta = 0
        let label = targets[index].label
        guard delta > 0, delta == approvedDelta else { return interference(in: label) }
        updateFocus()
        record("input", window: label, count: delta)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
private let receiver = Receiver(args: CommandLine.arguments)
app.setActivationPolicy(.regular)
app.delegate = receiver
app.run()
