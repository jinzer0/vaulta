import AppKit

@MainActor protocol AutoTypeTarget {
    var label: String { get }
    var focused: Bool { get }
    func activate() -> Bool
    func send(key: UInt16, text: String) throws
}

@MainActor private enum Action {
    case type(any AutoTypeTarget, label: String, steps: [Substitutions.Step], sequence: String)
    case launch([String])
    case browse(URL)

    var preview: String {
        switch self {
        case let .type(_, label, _, sequence): return "\(label)\n\(sequence)"
        case let .launch(args): return args.enumerated().map { "[\($0.offset)] \($0.element.debugDescription)" }.joined(separator: "\n")
        case let .browse(url): return url.absoluteString
        }
    }
}

@MainActor final class ActionReview: Identifiable {
    enum Request {
        case type(any AutoTypeTarget, String)
        case command, rewrite
    }

    let id = UUID()
    let session: UUID
    let selection: UUID
    private let model: VaultModel
    private let reviewed: Entry
    private let action: Action
    private var pending = true
    var preview: String { action.preview }

    init(_ model: VaultModel, _ request: Request) throws {
        guard let entry = model.detail, !entry.trashed else { throw Failure.stale }
        self.model = model
        reviewed = entry
        session = model.sessionID
        selection = model.selectionToken
        let values = ["TITLE": entry.title, "USERNAME": entry.username,
                      "PASSWORD": entry.password, "URL": entry.urls.first ?? ""]
        switch request {
        case .command:
            action = .launch(try Substitutions.command(entry[feature: "Command"], values))
        case .rewrite:
            let url = try Substitutions.web(entry[feature: "Rewrite"], values)
            guard url.host?.isEmpty == false else { throw Failure.invalid }
            action = .browse(url)
        case let .type(target, fallback):
            guard entry.autoType else { throw Failure.stale }
            let custom = entry[feature: "Sequence"]
            let sequence = custom.isEmpty ? fallback : custom
            action = .type(target, label: target.label,
                           steps: try Substitutions.type(sequence, values), sequence: sequence)
        }
    }

    func cancel() { pending = false }

    func approve(open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) async throws {
        // Consume before the first suspension, including on failure or cancellation.
        guard pending else { throw Failure.stale }
        pending = false
        try Task.checkCancellation()
        guard model.sessionID == session, model.detail == reviewed else { throw Failure.stale }
        try await model.validateAction(selection: selection)
        var gate = ReleaseGate(session: session)
        gate.approve()
        func check(beforeActivation: Bool = false) async throws {
            try Task.checkCancellation()
            guard model.sessionID == session, model.selectionToken == selection else { throw Failure.stale }
            _ = try await model.request("status")
            try Task.checkCancellation()
            let matches: Bool
            if case let .type(target, label, _, _) = action {
                matches = target.label == label && (beforeActivation || target.focused)
            } else {
                matches = true
            }
            guard gate.permits(model.sessionID, targetMatches: matches),
                  model.selectionToken == selection, model.detail == reviewed else { throw Failure.stale }
        }
        try await check(beforeActivation: true)
        switch action {
        case let .browse(url):
            guard open(url) else { throw Failure.invalid }
        case let .launch(args):
            let child = Process()
            child.executableURL = URL(fileURLWithPath: args[0])
            child.arguments = Array(args.dropFirst())
            child.environment = ["PATH":"/usr/bin:/bin"]
            child.standardInput = FileHandle.nullDevice
            child.standardOutput = FileHandle.nullDevice
            child.standardError = FileHandle.nullDevice
            try child.run()
            defer { if child.isRunning { child.terminate() } }
            while child.isRunning {
                try await Task.sleep(for: .milliseconds(100))
                try await check()
            }
            guard child.terminationStatus == 0 else { throw Failure.invalid }
        case let .type(target, _, steps, _):
            guard reviewed.autoType, target.activate() else { throw Failure.stale }
            try await Task.sleep(for: .milliseconds(350))
            for step in steps {
                switch step {
                case .tab, .enter:
                    try await check()
                    try target.send(key: step == .tab ? 48 : 36, text: "")
                    try await Task.sleep(for: .milliseconds(100))
                case let .text(value):
                    for character in value {
                        try await check()
                        try target.send(key: 0, text: String(character))
                        try await Task.sleep(for: .milliseconds(20))
                    }
                }
            }
        }
    }
}

extension VaultModel {
    // An authorized tool can modify or trash a record while its approval
    // window is on screen. Reconfirm exactly what the user reviewed.
    func validateAction(selection: UUID) async throws {
        guard selection == selectionToken, var reviewed = detail, !reviewed.trashed else { throw Failure.stale }
        let result = try await request("get", ["id": reviewed.id])
        guard selection == selectionToken, let row = result["entry"] as? Object else { throw Failure.stale }
        let latest = try Entry.parse(row)
        reviewed.lastUsed = latest.lastUsed
        guard latest == reviewed else { throw Failure.stale }
    }
}
