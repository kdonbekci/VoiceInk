import Foundation

/// Fork: each mode's thinking level, stored apart from upstream's `ModeConfig` so syncing upstream
/// never conflicts with it. No stored level means "Default" (upstream's request, unchanged).
///
/// Not included in upstream's settings backup; a level set here stays on this Mac.
enum ModeThinking {
    private static let keyPrefix = "fork.modeThinkingLevel."

    static func savedLevel(for modeID: UUID) -> ThinkingLevel? {
        UserDefaults.standard.string(forKey: keyPrefix + modeID.uuidString).flatMap(ThinkingLevel.init(rawValue:))
    }

    private static func save(_ level: ThinkingLevel?, for modeID: UUID) {
        let key = keyPrefix + modeID.uuidString
        if let level {
            UserDefaults.standard.set(level.rawValue, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - Editing: the mode form stages a change; Save commits it, closing without saving drops it.

    /// Called when the mode editor opens (hook in `ModeConfigEditorView.prepareView`).
    @MainActor static func beginEditing(modeID: UUID) {
        Drafts.shared.staged[modeID] = .some(savedLevel(for: modeID))
    }

    @MainActor static func stagedLevel(for modeID: UUID) -> ThinkingLevel? {
        Drafts.shared.level(for: modeID)
    }

    @MainActor static func stage(_ level: ThinkingLevel?, for modeID: UUID) {
        Drafts.shared.staged[modeID] = .some(level)
    }

    /// Called after the mode is saved (hook in `ModeConfigEditorView.saveConfiguration`).
    @MainActor static func commit(modeID: UUID) {
        guard let entry = Drafts.shared.staged.removeValue(forKey: modeID) else { return }
        save(entry, for: modeID)
    }

    /// Staged levels, observable so the picker always shows the current one, whichever of the
    /// editor's and the picker's `onAppear` runs first.
    @MainActor final class Drafts: ObservableObject {
        static let shared = Drafts()

        @Published fileprivate var staged: [UUID: ThinkingLevel?] = [:]

        func level(for modeID: UUID) -> ThinkingLevel? {
            if let entry = staged[modeID] {
                return entry
            }
            return ModeThinking.savedLevel(for: modeID)
        }
    }

    // MARK: - Request time

    /// The level of the mode whose enhancement is running. Read by `ThinkingRequests`, which checks
    /// it against the provider and model before using it. Unset outside mode enhancement, so the
    /// Assistant chat and AutoLearn reviewer keep upstream's behavior.
    @TaskLocal static var activeLevel: ThinkingLevel?

    /// Runs one mode enhancement with that mode's level active (hook in `AIEnhancementService.enhance`).
    nonisolated(nonsending) static func withMode<T>(
        _ modeID: UUID?,
        operation: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> T {
        try await $activeLevel.withValue(modeID.flatMap(savedLevel(for:)), operation: operation)
    }
}
