import Foundation
import Synchronization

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

    /// Gives `destinationID` the level saved for `sourceID` (see `ForkModeSettings.copy`).
    static func copySaved(from sourceID: UUID, to destinationID: UUID) {
        save(savedLevel(for: sourceID), for: destinationID)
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

    /// The mode enhancement that is running, when its mode has a level. Unset outside mode enhancement,
    /// so the Assistant chat and AutoLearn reviewer keep upstream's behavior.
    @TaskLocal private static var current: ActiveEnhancement?

    /// The level of the mode whose enhancement is running. Read by `ThinkingRequests`, which checks
    /// it against the provider and model before using it.
    static var activeLevel: ThinkingLevel? { current?.level }

    /// Called by `ThinkingRequests` when a request carries the active level, so history can show it.
    static func markApplied() {
        current?.applied.store(true, ordering: .relaxed)
    }

    /// Runs one mode enhancement with that mode's level active, then records for the history page
    /// which level it ran with (hook in `AIEnhancementService.enhance`). Typed to `makeRequest`'s reply
    /// on purpose: if upstream changes that reply, the hook stops compiling instead of silently not recording.
    nonisolated(nonsending) static func withMode(
        _ modeID: UUID?,
        operation: nonisolated(nonsending) () async throws -> (text: String, systemMessage: String?, userMessage: String?)
    ) async throws -> (text: String, systemMessage: String?, userMessage: String?) {
        let (reply, record) = try await withThinking(modeID, operation: operation)
        ThinkingHistory.shared.save(
            record, text: reply.text, systemMessage: reply.systemMessage, userMessage: reply.userMessage)
        return reply
    }

    /// Runs `operation` with the mode's level active and returns what it ran with.
    nonisolated(nonsending) static func withThinking<T>(
        _ modeID: UUID?,
        operation: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> (T, ThinkingHistory.Record) {
        let level = if let levelOverride { levelOverride.level } else { modeID.flatMap(savedLevel(for:)) }
        let active = level.map(ActiveEnhancement.init(level:))
        func record() -> ThinkingHistory.Record {
            let record = ThinkingHistory.Record(
                level: level, applied: active?.applied.load(ordering: .relaxed) ?? false, date: Date())
            attemptObserver?.report(record)
            return record
        }
        do {
            let result = try await $current.withValue(active, operation: operation)
            return (result, record())
        } catch {
            _ = record()
            throw error
        }
    }

    // MARK: - Observing an attempt that may fail

    /// Collects what the last request inside `observing` ran with, also when it threw: history saves
    /// only successful requests, and the fallback's history step shows the level its failed attempt used.
    final class AttemptObserver: Sendable {
        private let last = Mutex<ThinkingHistory.Record?>(nil)

        var record: ThinkingHistory.Record? { last.withLock { $0 } }

        fileprivate func report(_ record: ThinkingHistory.Record) {
            last.withLock { $0 = record }
        }
    }

    @TaskLocal private static var attemptObserver: AttemptObserver?

    /// Runs `operation` with `observer` collecting the thinking level its request ran with.
    nonisolated(nonsending) static func observing<T>(
        _ observer: AttemptObserver,
        operation: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> T {
        try await $attemptObserver.withValue(observer, operation: operation)
    }

    /// A level that replaces the mode's saved one, for a request made for another model than the mode's.
    @TaskLocal private static var levelOverride: LevelOverride?

    private struct LevelOverride: Sendable {
        let level: ThinkingLevel?
    }

    /// Runs `operation` with `level` in place of the mode's saved level; nil is "Default".
    /// Used for the mode's fallback model (`EnhancementFallback`), which has its own level.
    nonisolated(nonsending) static func withLevel<T>(
        _ level: ThinkingLevel?,
        operation: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> T {
        try await $levelOverride.withValue(LevelOverride(level: level), operation: operation)
    }

    private final class ActiveEnhancement: Sendable {
        let level: ThinkingLevel
        let applied = Atomic<Bool>(false)

        init(level: ThinkingLevel) {
            self.level = level
        }
    }
}
