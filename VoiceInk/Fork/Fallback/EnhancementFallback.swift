import Foundation
import os

/// Fork: fallback enhancement models, tried in order when a mode's own model fails (an error, a timeout,
/// a rate limit, an empty reply). Each uses the same prompt and messages; only the provider and model change.
///
/// Each mode orders its models in the mode form (`ModeModelPriorityList`; the fallbacks are stored by
/// `ModeFallback`). A mode without fallbacks runs exactly as upstream's.
enum EnhancementFallback {
    struct Target: Equatable, Sendable {
        let provider: AIProvider
        let model: String
        /// The fallback's own thinking level; nil is "Default". The mode's level was chosen for its model.
        var thinkingLevel: ThinkingLevel? = nil
    }

    typealias Reply = (text: String, systemMessage: String?, userMessage: String?)

    private static let logger = Logger(subsystem: "design.wiggle.VoiceInk", category: "EnhancementFallback")

    /// True while a model runs with another fallback waiting behind it.
    @TaskLocal private static var hasFallbackWaiting = false

    /// Hook in `EnhancementRequestSettings.retryOnTimeout`. While a fallback waits, a timed-out request goes
    /// to it at once instead of retrying the same model up to two more times. Nil keeps the user's setting.
    static var retryOnTimeoutOverride: Bool? {
        hasFallbackWaiting ? false : nil
    }

    /// Runs one enhancement with the mode's model, then with each of the mode's fallbacks in turn until one
    /// succeeds (hook in `AIEnhancementService.enhance`). `operation` makes one request for the configuration it
    /// is given. When every model fails, the mode's model's error is thrown, as without fallbacks.
    nonisolated(nonsending) static func run(
        _ configuration: EnhancementRuntimeConfiguration,
        operation: nonisolated(nonsending) (EnhancementRuntimeConfiguration) async throws -> Reply
    ) async throws -> Reply {
        try await run(
            configuration, targets: configuration.mode.map { ModeFallback.savedTargets(for: $0.id) } ?? [],
            history: FallbackHistory.shared, operation: operation)
    }

    nonisolated(nonsending) static func run(
        _ configuration: EnhancementRuntimeConfiguration,
        target: Target?,
        history: EnhancementRecordStore<FallbackHistory.Record>,
        operation: nonisolated(nonsending) (EnhancementRuntimeConfiguration) async throws -> Reply
    ) async throws -> Reply {
        try await run(configuration, targets: target.map { [$0] } ?? [], history: history, operation: operation)
    }

    nonisolated(nonsending) static func run(
        _ configuration: EnhancementRuntimeConfiguration,
        targets: [Target],
        history: EnhancementRecordStore<FallbackHistory.Record>,
        operation: nonisolated(nonsending) (EnhancementRuntimeConfiguration) async throws -> Reply
    ) async throws -> Reply {
        let fallbacks = fallbackConfigurations(for: configuration, targets: targets)
        guard !fallbacks.isEmpty else {
            return try await operation(configuration)
        }

        let attempts: [(configuration: EnhancementRuntimeConfiguration, target: Target?)] =
            [(configuration, nil)] + fallbacks.map { ($0.configuration, $0.target) }
        let clock = ContinuousClock()
        var failures: [FallbackHistory.Failure] = []
        var firstError: (any Error)?

        for (index, attempt) in attempts.enumerated() {
            let start = clock.now
            let thinking = ModeThinking.AttemptObserver()
            do {
                let reply = try await $hasFallbackWaiting.withValue(index < attempts.count - 1) {
                    try await ModeThinking.observing(thinking) {
                        guard let target = attempt.target else { return try await operation(attempt.configuration) }
                        return try await showingInHUD {
                            try await ModeThinking.withLevel(target.thinkingLevel) {
                                try await operation(attempt.configuration)
                            }
                        }
                    }
                }
                if index > 0, !reply.text.isEmpty {
                    let record = FallbackHistory.Record(
                        failures: failures, provider: attempt.configuration.provider?.rawValue ?? "",
                        model: attempt.configuration.modelName ?? "", date: Date(), duration: seconds(clock.now - start))
                    history.save(
                        record, text: reply.text, systemMessage: reply.systemMessage, userMessage: reply.userMessage)
                }
                return reply
            } catch {
                // Upstream turns a cancelled chat request into a custom error, so ask the task too.
                guard !(error is CancellationError), !Task.isCancelled else { throw error }
                if firstError == nil { firstError = error }

                let failure = FallbackHistory.Failure(
                    provider: attempt.configuration.provider?.rawValue ?? "",
                    model: model(of: attempt.configuration) ?? "",
                    failure: FallbackHistory.shortened(EnhancementFailureFormatter.description(for: error)),
                    duration: seconds(clock.now - start), thinking: thinking.record)
                failures.append(failure)
                logger.notice(
                    "Enhancement with \(failure.provider, privacy: .public) \(failure.model, privacy: .public) failed (model \(index + 1) of \(attempts.count)): \(failure.failure, privacy: .public)"
                )
            }
        }
        throw firstError ?? EnhancementError.enhancementFailed
    }

    /// Runs a fallback request with `FallbackActivity` raised, so the recorder HUD reads "Fallback".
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

    /// The requests to make, in order, when the mode's model fails. Empty when there is no prompt to send
    /// (VoiceInk Refine). A fallback that repeats the mode's model or an earlier fallback is skipped.
    /// No mode: each fallback runs at its own thinking level (`run` sets it), not the one chosen for the mode's model.
    static func fallbackConfigurations(
        for configuration: EnhancementRuntimeConfiguration,
        targets: [Target]
    ) -> [(configuration: EnhancementRuntimeConfiguration, target: Target)] {
        guard let prompt = configuration.prompt else { return [] }
        var tried: [(AIProvider?, String?)] = [(configuration.provider, model(of: configuration))]
        var result: [(configuration: EnhancementRuntimeConfiguration, target: Target)] = []
        for target in targets where !target.model.isEmpty {
            guard !tried.contains(where: { $0.0 == target.provider && $0.1 == target.model }) else { continue }
            tried.append((target.provider, target.model))
            result.append(
                (
                    EnhancementRuntimeConfiguration(
                        mode: nil, isEnabled: true, prompt: prompt, provider: target.provider, modelName: target.model),
                    target
                ))
        }
        return result
    }

    static func fallbackConfiguration(
        for configuration: EnhancementRuntimeConfiguration,
        target: Target?
    ) -> EnhancementRuntimeConfiguration? {
        fallbackConfigurations(for: configuration, targets: target.map { [$0] } ?? []).first?.configuration
    }

    private static func model(of configuration: EnhancementRuntimeConfiguration) -> String? {
        if let model = configuration.modelName, !model.isEmpty { return model }
        return configuration.provider?.defaultModel
    }
}
