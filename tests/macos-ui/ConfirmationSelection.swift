import CoreGraphics

struct ConfirmationControls: Equatable {
    let action: CGRect
    let cancel: CGRect

    var hasUsableFrames: Bool {
        action != cancel && [action, cancel].allSatisfy { frame in
            !frame.isEmpty && frame.minX.isFinite && frame.minY.isFinite
                && frame.maxX.isFinite && frame.maxY.isFinite
        }
    }
}

enum ConfirmationSelection: Equatable {
    case notFound, controlsNotReady, ambiguous, target(Int)

    // Candidates are ordered from native modals to outer containers.
    static func resolve(_ candidates: [ConfirmationControls?], actionFrames: () -> [CGRect],
                        cancelFrames: () -> [CGRect]) -> Self {
        guard !candidates.isEmpty else { return .notFound }
        let complete = candidates.compactMap { $0 }
        guard let preferred = candidates.firstIndex(where: { $0 != nil }),
              let controls = candidates[preferred],
              complete.allSatisfy(\.hasUsableFrames) else { return .controlsNotReady }
        if candidates.count > 1 {
            // Coincident frames alone could hide distinct buttons. Require each exact
            // scoped control to have a unique match at its frame in the app-wide query.
            guard complete.allSatisfy({ $0 == controls }),
                  actionFrames().filter({ $0 == controls.action }).count == 1,
                  cancelFrames().filter({ $0 == controls.cancel }).count == 1 else { return .ambiguous }
        }
        return .target(preferred)
    }
}
