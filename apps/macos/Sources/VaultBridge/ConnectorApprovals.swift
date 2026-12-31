import AppKit

/// Keep prompts nonmodal. Desktop lock and lifecycle events must still run.
@MainActor
public final class ConnectorApprovals: NSObject {
    private let service: VaultService
    private var timer: Timer?
    private var activeID: String?
    private var prompt: NSPanel?
    public private(set) var status = "Connectors stopped"
    public private(set) var koreanStatus = "연결 서비스 중지됨"

    public init(service: VaultService) {
        self.service = service
    }

    public func start() {
        let state = try? JSONDecoder().decode([String: Bool].self, from: Data(service.startConnectors().utf8))
        let tools = state?["ipc"] == true ? "connected" : "unavailable"
        let ssh = state?["ssh"] == true ? "listening" : "unavailable"
        status = "Browser and CLI \(tools) • SSH \(ssh)"
        let toolsKO = state?["ipc"] == true ? "연결됨" : "사용 불가"
        let sshKO = state?["ssh"] == true ? "연결 대기 중" : "사용 불가"
        koreanStatus = "브라우저 및 CLI \(toolsKO) • SSH \(sshKO)"
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.poll()
            }
        }
    }

    public func revokeAll() {
        service.revokeAll()
        dismiss()
    }

    private func dismiss() {
        prompt?.orderOut(nil)
        prompt = nil
        activeID = nil
    }

    private struct Request: Decodable {
        let id: String
        let summary: String
        let ssh: Bool
    }

    private func poll() {
        let json = service.pendingApproval()
        guard !json.isEmpty,
              let request = try? JSONDecoder().decode(Request.self, from: Data(json.utf8)) else {
            if activeID != nil { dismiss() }
            return
        }
        guard activeID != request.id else { return }
        dismiss()
        activeID = request.id

        let window = NSPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Vaulta • Access request"
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        let message = NSTextField(wrappingLabelWithString: request.summary)
        message.preferredMaxLayoutWidth = 460
        message.maximumNumberOfLines = 0
        message.lineBreakMode = .byCharWrapping
        let choices = NSStackView()
        choices.alignment = .centerY
        for (index, label) in ["Deny", "Allow once", "Allow SSH connection for 5 min"].enumerated() {
            if index == 2 && !request.ssh { continue }
            let button = NSButton(title: label, target: self, action: #selector(decide(_:)))
            button.tag = index
            button.identifier = NSUserInterfaceItemIdentifier(request.id)
            if index == 0 { button.keyEquivalent = "\u{1b}" }
            choices.addArrangedSubview(button)
        }
        let heading = NSTextField(labelWithString: "Allow this request?")
        heading.font = .boldSystemFont(ofSize: 17)
        let warning = NSTextField(labelWithString: "Deny requests you did not initiate.")
        warning.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [heading, message, warning, choices])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 15
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        message.widthAnchor.constraint(equalToConstant: 460).isActive = true
        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        window.center()
        prompt = window
        window.level = .floating
        Self.presentPanel(window)
    }

    static func presentPanel(_ panel: NSPanel) {
        // A browser toolbar popup can close as soon as it loses keyboard focus.
        panel.becomesKeyOnlyIfNeeded = true
        panel.orderFrontRegardless()
    }

    @objc private func decide(_ sender: NSButton) {
        guard let id = activeID, id == sender.identifier?.rawValue else { return }
        service.resolveApproval(id: id, decision: UInt32(sender.tag))
        dismiss()
    }
}
