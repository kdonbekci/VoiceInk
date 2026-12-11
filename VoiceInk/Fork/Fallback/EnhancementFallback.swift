import Foundation
import os

/// Fork: a second enhancement model, tried once when a mode's own model fails (an error, a timeout,
/// a rate limit, an empty reply). It uses the same prompt and messages; only the provider and model change.
///
/// Each mode sets its own fallback in the mode form (`ModeFallbackPicker`, stored by `ModeFallback`).
/// A mode without one runs exactly as upstream's.
enum EnhancementFallback {
    struct Target: Equatable, Sendable {
        let provider: AIProvider
        let model: String
        /// The fallback's own thinking level; nil is "Default". The mode's level was chosen for its model.
        var thinkingLevel: ThinkingLevel? = nil
    }

    typealias Reply = (text: String, systemMessage: String?, userMessage: String?)

    private static let logger = Logger(subsystem: "design.wiggle.VoiceInk", category: "EnhancementFallback")

    /// True while the mode's own model runs and a fallback is waiting behind it.
    @TaskLocal private static var isTryingPrimary = false

    /// Hook in `EnhancementRequestSettings.retryOnTimeout`. While a fallback waits, a timed-out request goes
    /// to it at once instead of retrying the same model up to two more times. Nil keeps the user's setting.
    static var retryOnTimeoutOverride: Bool? {
        isTryingPrimary ? false : nil
    }

    /// Runs one enhancement with the mode's model, and with the mode's fallback if that fails
    /// (hook in `AIEnhancementService.enhance`). `operation` makes one request for the configuration it is
    /// given. When the fallback fails too, the mode's model's error is thrown, as without a fallback.
    nonisolated(nonsending) static func run(
        _ configuration: EnhancementRuntimeConfiguration,
        operation: nonisolated(nonsending) (EnhancementRuntimeConfiguration) async throws -> Reply
    ) async throws -> Reply {
        try await run(
            configuration, target: configuration.mode.flatMap { ModeFallback.savedTarget(for: $0.id) },
            history: FallbackHistory.shared, operation: operation)
    }

    nonisolated(nonsending) static func run(
        _ configuration: EnhancementRuntimeConfiguration,
        target: Target?,
        history: EnhancementRecordStore<FallbackHistory.Record>,
        operation: nonisolated(nonsending) (EnhancementRuntimeConfiguration) async throws -> Reply
    ) async throws -> Reply {
        guard let fallback = fallbackConfiguration(for: configuration, target: target) else {
            return try await operation(configuration)
        }

        let clock = ContinuousClock()
        let primaryStart = clock.now
        let primaryThinking = ModeThinking.AttemptObserver()
        do {
            return try await $isTryingPrimary.withValue(true) {
                try await ModeThinking.observing(primaryThinking) {
                    try await operation(configuration)
                }
            }
        } catch {
            let failedDuration = seconds(clock.now - primaryStart)
            // Upstream turns a cancelled chat request into a custom error, so ask the task too.
            guard !(error is CancellationError), !Task.isCancelled else { throw error }

            let failedProvider = configuration.provider?.rawValue ?? ""
            let failedModel = primaryModel(of: configuration) ?? ""
            let failure = EnhancementFailureFormatter.description(for: error)
            logger.notice(
                "Enhancement with \(failedProvider, privacy: .public) \(failedModel, privacy: .public) failed, trying fallback \(fallback.provider?.rawValue ?? "", privacy: .public) \(fallback.modelName ?? "", privacy: .public): \(failure, privacy: .public)"
            )

            do {
                let fallbackStart = clock.now
                let reply = try await showingInHUD {
                    try await ModeThinking.withLevel(target?.thinkingLevel) {
                        try await operation(fallback)
                    }
                }
                let duration = seconds(clock.now - fallbackStart)
                if !reply.text.isEmpty {
                    let record = FallbackHistory.Record(
                        failedProvider: failedProvider, failedModel: failedModel,
                        failure: FallbackHistory.shortened(failure),
                        provider: fallback.provider?.rawValue ?? "", model: fallback.modelName ?? "", date: Date(),
                        failedDuration: failedDuration, failedThinking: primaryThinking.record, duration: duration)
                    history.save(
                        record, text: reply.text, systemMessage: reply.systemMessage, userMessage: reply.userMessage)
                }
                return reply
            } catch let fallbackError {
                guard !(fallbackError is CancellationError), !Task.isCancelled else { throw fallbackError }
                logger.error(
                    "Fallback enhancement failed too: \(EnhancementFailureFormatter.description(for: fallbackError), privacy: .public)"
                )
                throw error
            }
        }
    }

    /// Runs the fallback request with `FallbackActivity` raised, so the recorder HUD reads "Fallback".
    private nonisolated(nonsending) static func showingInHUD<T>(
        _ operation: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> T {
        await FallbackActivity.begin()
        do {
            let result = try await operation()
            await FallbackActivity.end()
            return result
        } catch {
            await FallbackActivity.end()
            throw error
        }
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let (seconds, attoseconds) = duration.components
        return TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18
    }

    /// The request to make when the mode's model fails, or nil when there is nothing to fall back to:
    /// the mode has no fallback, no prompt to send (VoiceInk Refine), or the fallback is the model that just failed.
    /// No mode: the fallback runs at its own thinking level (`run` sets it), not the one chosen for the mode's model.
    static func fallbackConfiguration(
        for configuration: EnhancementRuntimeConfiguration,
        target: Target?
    ) -> EnhancementRuntimeConfiguration? {
        guard let target, let prompt = configuration.prompt else { return nil }
        if target.provider == configuration.provider, target.model == primaryModel(of: configuration) {
            return nil
        }
        return EnhancementRuntimeConfiguration(
            mode: nil, isEnabled: true, prompt: prompt, provider: target.provider, modelName: target.model)
    }

    private static func primaryModel(of configuration: EnhancementRuntimeConfiguration) -> String? {
        if let model = configuration.modelName, !model.isEmpty { return model }
        return configuration.provider?.defaultModel
    }
}
