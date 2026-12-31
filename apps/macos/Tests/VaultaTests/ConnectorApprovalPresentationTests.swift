import AppKit
import Testing

@testable import VaultBridge

@Suite @MainActor struct ConnectorApprovalPresentationTests {
    @Test func presentsWithoutRequestingKeyFocus() {
        _ = NSApplication.shared
        let panel = PresentationSpyPanel(
            contentRect: .zero, styleMask: [.titled, .nonactivatingPanel],
            backing: .buffered, defer: true)
        panel.becomesKeyOnlyIfNeeded = false

        ConnectorApprovals.presentPanel(panel)

        #expect(panel.keyRequests == 0)
        #expect(panel.ordinaryOrderRequests == 0)
        #expect(panel.keyOnlyIfNeededAtForcedPresentation == [true])
    }
}

@MainActor private final class PresentationSpyPanel: NSPanel {
    private(set) var keyRequests = 0
    private(set) var ordinaryOrderRequests = 0
    private(set) var keyOnlyIfNeededAtForcedPresentation: [Bool] = []

    override func makeKey() {
        keyRequests += 1
    }

    override func makeKeyAndOrderFront(_ sender: Any?) {
        keyRequests += 1
    }

    override func orderFront(_ sender: Any?) {
        ordinaryOrderRequests += 1
    }

    override func orderFrontRegardless() {
        keyOnlyIfNeededAtForcedPresentation.append(becomesKeyOnlyIfNeeded)
    }
}
