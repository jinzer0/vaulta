import CoreGraphics

// Standalone so the UI runner still discovers exactly the three application tests.
@main
enum ConfirmationSelectionChecks {
    static func main() {
        let action = CGRect(x: 240, y: 100, width: 80, height: 24)
        let cancel = CGRect(x: 150, y: 100, width: 80, height: 24)
        let otherAction = action.offsetBy(dx: 0, dy: 50)
        let otherCancel = cancel.offsetBy(dx: 0, dy: 50)
        let pair = ConfirmationControls(action: action, cancel: cancel)
        let differentAction = ConfirmationControls(action: otherAction, cancel: cancel)
        let differentCancel = ConfirmationControls(action: action, cancel: otherCancel)

        func resolve(_ candidates: [ConfirmationControls?], actions: [CGRect] = [action],
                     cancels: [CGRect] = [cancel]) -> ConfirmationSelection {
            ConfirmationSelection.resolve(candidates, actionFrames: { actions }, cancelFrames: { cancels })
        }

        precondition(resolve([]) == .notFound, "No exact title")
        precondition(resolve([nil, nil]) == .controlsNotReady, "No scope has both unique controls")
        precondition(resolve([nil, pair, nil]) == .target(1), "Skip incomplete scopes")
        precondition(resolve([nil, pair, pair], actions: [otherAction, action], cancels: [otherCancel, cancel])
                     == .target(1), "Prefer the narrowest verified view of the scoped controls")
        precondition(resolve([pair, differentAction]) == .ambiguous, "Distinct actions")
        precondition(resolve([pair, differentCancel]) == .ambiguous, "Distinct cancels")
        precondition(resolve([pair, pair], actions: [action, action]) == .ambiguous, "Coincident actions")
        precondition(resolve([pair, pair], cancels: [cancel, cancel]) == .ambiguous, "Coincident cancels")
        precondition(resolve([pair, nil], actions: [action, action]) == .ambiguous,
                     "An incomplete scope cannot hide a coincident action")
        precondition(resolve([nil, pair], cancels: [cancel, cancel]) == .ambiguous,
                     "An incomplete scope cannot hide a coincident cancel")
        precondition(resolve([pair, pair], cancels: [otherCancel]) == .ambiguous, "Missing scoped cancel anchor")
        precondition(resolve([ConfirmationControls(action: action, cancel: action)]) == .controlsNotReady,
                     "The action and cancel must identify separate controls")
        precondition(resolve([pair, ConfirmationControls(action: .zero, cancel: cancel)]) == .controlsNotReady,
                     "Wait for unresolved geometry before comparing candidates")
        print("Confirmation selection checks passed.")
    }
}
