import SwiftUI

/// Fork: whether a fallback enhancement is running, so the recorder HUD can say so.
/// A count, not a flag, so two enhancements falling back at once (a dictation and an audio import)
/// don't clear each other's state.
@MainActor final class FallbackActivity: ObservableObject {
    static let shared = FallbackActivity()

    @Published private(set) var running = 0

    var isRunning: Bool { running > 0 }

    static func begin() {
        shared.running += 1
    }

    static func end() {
        shared.running = max(0, shared.running - 1)
    }
}

/// Fork: the recorder HUD's status label, which reads "Fallback" instead of "Enhancing" while the mode's
/// fallback model runs (hook in `ProcessingStatusDisplay.body`, used by the mini and notch recorders).
struct FallbackStatusLabel: View {
    private let label: LocalizedStringKey
    private let isEnhancing: Bool

    @ObservedObject private var activity = FallbackActivity.shared

    init(_ label: LocalizedStringKey, isEnhancing: Bool) {
        self.label = label
        self.isEnhancing = isEnhancing
    }

    var body: some View {
        Text(isEnhancing && activity.isRunning ? "Fallback" : label)
    }
}
