import Foundation

/// Fork: each mode's fallback enhancement models, in the order they are tried, stored apart from upstream's
/// `ModeConfig` so syncing upstream never conflicts with them. The mode's own model (upstream's provider and
/// model fields) comes first; these follow it. No stored fallbacks means none: enhancement runs exactly as upstream's.
///
/// Not included in upstream's settings backup; fallbacks set here stay on this Mac.
enum ModeFallback {
    private static let keyPrefix = "fork.modeFallback."

    /// The mode's own model plus at most this many fallbacks.
    static let maxModels = 4

    /// What is stored: raw values, so the value doesn't depend on `AIProvider` being Codable.
    /// `thinking` is optional, so fallbacks saved before it existed still load (as "Default").
    private struct Stored: Codable {
        let provider: String
        let model: String
        var thinking: String? = nil

        init(_ target: EnhancementFallback.Target) {
            provider = target.provider.rawValue
            model = target.model
            thinking = target.thinkingLevel?.rawValue
        }

        var target: EnhancementFallback.Target? {
            guard let provider = AIProvider(rawValue: provider), !model.isEmpty else { return nil }
            return EnhancementFallback.Target(
                provider: provider, model: model, thinkingLevel: thinking.flatMap(ThinkingLevel.init(rawValue:)))
        }
    }

    static func savedTargets(for modeID: UUID) -> [EnhancementFallback.Target] {
        guard let data = UserDefaults.standard.data(forKey: keyPrefix + modeID.uuidString) else { return [] }
        // A list; before priority lists, a single fallback was stored on its own.
        if let list = try? JSONDecoder().decode([Stored].self, from: data) {
            return list.compactMap(\.target)
        }
        return (try? JSONDecoder().decode(Stored.self, from: data))?.target.map { [$0] } ?? []
    }

    private static func save(_ targets: [EnhancementFallback.Target], for modeID: UUID) {
        let key = keyPrefix + modeID.uuidString
        let stored = targets.filter { !$0.model.isEmpty }.prefix(maxModels - 1).map(Stored.init)
        if !stored.isEmpty, let data = try? JSONEncoder().encode(Array(stored)) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// Gives `destinationID` the fallbacks saved for `sourceID`, as stored (see `ForkModeSettings.copy`).
    static func copySaved(from sourceID: UUID, to destinationID: UUID) {
        let data = UserDefaults.standard.data(forKey: keyPrefix + sourceID.uuidString)
        UserDefaults.standard.set(data, forKey: keyPrefix + destinationID.uuidString)
    }

    // MARK: - Editing: the mode form stages a change; Save commits it, closing without saving drops it.

    /// Called when the mode editor opens (hook in `ModeConfigEditorView.prepareView`).
    @MainActor static func beginEditing(modeID: UUID) {
        Drafts.shared.staged[modeID] = savedTargets(for: modeID)
    }

    @MainActor static func stagedTargets(for modeID: UUID) -> [EnhancementFallback.Target] {
        Drafts.shared.targets(for: modeID)
    }

    @MainActor static func stage(_ targets: [EnhancementFallback.Target], for modeID: UUID) {
        Drafts.shared.staged[modeID] = targets
    }

    /// Called after the mode is saved (hook in `ModeConfigEditorView.saveConfiguration`).
    @MainActor static func commit(modeID: UUID) {
        guard let targets = Drafts.shared.staged.removeValue(forKey: modeID) else { return }
        save(targets, for: modeID)
    }

    /// Staged fallbacks, observable so the form always shows the current ones, whichever of the
    /// editor's and the list's `onAppear` runs first.
    @MainActor final class Drafts: ObservableObject {
        static let shared = Drafts()

        @Published fileprivate var staged: [UUID: [EnhancementFallback.Target]] = [:]

        func targets(for modeID: UUID) -> [EnhancementFallback.Target] {
            staged[modeID] ?? ModeFallback.savedTargets(for: modeID)
        }
    }
}
