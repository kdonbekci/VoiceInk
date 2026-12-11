import Foundation

/// Fork: the settings the fork keeps per mode, apart from upstream's `ModeConfig` and keyed by mode ID.
/// Upstream's duplicate copies only `ModeConfig`, so a duplicated mode gets these through `copy`.
enum ForkModeSettings {
    /// Gives a duplicated mode the source mode's saved thinking level and fallback models
    /// (hook in `ModeManager.duplicateConfiguration`).
    static func copy(from sourceID: UUID, to destinationID: UUID) {
        ModeThinking.copySaved(from: sourceID, to: destinationID)
        ModeFallback.copySaved(from: sourceID, to: destinationID)
    }
}
