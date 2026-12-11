import Foundation

/// Fork: each mode's fallback enhancement model, stored apart from upstream's `ModeConfig` so syncing
/// upstream never conflicts with it. No stored fallback means none: enhancement runs exactly as upstream's.
///
/// Not included in upstream's settings backup; a fallback set here stays on this Mac.
enum ModeFallback {
    private static let keyPrefix = "fork.modeFallback."

    /// What is stored: raw values, so the value doesn't depend on `AIProvider` being Codable.
    /// `thinking` is optional, so fallbacks saved before it existed still load (as "Default").
    private struct Stored: Codable {
        let provider: String
        let model: String
        var thinking: String? = nil
    }

    static func savedTarget(for modeID: UUID) -> EnhancementFallback.Target? {
        guard let data = UserDefaults.standard.data(forKey: keyPrefix + modeID.uuidString),
            let stored = try? JSONDecoder().decode(Stored.self, from: data),
            let provider = AIProvider(rawValue: stored.provider), !stored.model.isEmpty
        else { return nil }
        return EnhancementFallback.Target(
            provider: provider, model: stored.model,
            thinkingLevel: stored.thinking.flatMap(ThinkingLevel.init(rawValue:)))
    }

    private static func save(_ target: EnhancementFallback.Target?, for modeID: UUID) {
        let key = keyPrefix + modeID.uuidString
        if let target, !target.model.isEmpty,
            let data = try? JSONEncoder().encode(
                Stored(
                    provider: target.provider.rawValue, model: target.model,
                    thinking: target.thinkingLevel?.rawValue))
        {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - Editing: the mode form stages a change; Save commits it, closing without saving drops it.

    /// Called when the mode editor opens (hook in `ModeConfigEditorView.prepareView`).
    @MainActor static func beginEditing(modeID: UUID) {
        Drafts.shared.staged[modeID] = .some(savedTarget(for: modeID))
    }

    @MainActor static func stagedTarget(for modeID: UUID) -> EnhancementFallback.Target? {
        Drafts.shared.target(for: modeID)
    }

    @MainActor static func stage(_ target: EnhancementFallback.Target?, for modeID: UUID) {
        Drafts.shared.staged[modeID] = .some(target)
    }

    /// Called after the mode is saved (hook in `ModeConfigEditorView.saveConfiguration`).
    @MainActor static func commit(modeID: UUID) {
        guard let entry = Drafts.shared.staged.removeValue(forKey: modeID) else { return }
        save(entry, for: modeID)
    }

    /// Staged fallbacks, observable so the picker always shows the current one, whichever of the
    /// editor's and the picker's `onAppear` runs first.
    @MainActor final class Drafts: ObservableObject {
        static let shared = Drafts()

        @Published fileprivate var staged: [UUID: EnhancementFallback.Target?] = [:]

        func target(for modeID: UUID) -> EnhancementFallback.Target? {
            if let entry = staged[modeID] {
                return entry
            }
            return ModeFallback.savedTarget(for: modeID)
        }
    }
}
