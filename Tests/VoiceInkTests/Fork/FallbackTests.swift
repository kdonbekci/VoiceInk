import Foundation
import Testing
@testable import VoiceInk

// Fork: fallback enhancement model (VoiceInk/Fork/Fallback). The operation passed to `run` stands in
// for `AIEnhancementService.makeRequest`, so these run without a network or API keys.

struct EnhancementFallbackTests {
    private struct Failure: Error {}

    private let prompt = CustomPrompt(title: "Clean up", promptText: "Fix the transcript.")
    private let haiku = EnhancementFallback.Target(provider: .anthropic, model: "claude-haiku-5-5")

    private func primary(prompt: CustomPrompt? = nil) -> EnhancementRuntimeConfiguration {
        EnhancementRuntimeConfiguration(
            mode: nil, isEnabled: true, prompt: prompt ?? self.prompt, provider: .openRouter, modelName: "x/model")
    }

    private func makeHistory() -> EnhancementRecordStore<FallbackHistory.Record> {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fallback-history-\(UUID().uuidString).json")
        return EnhancementRecordStore(fileURL: url, maxRecords: 10)
    }

    @Test func fallbackKeepsThePromptAndDropsTheMode() throws {
        let fallback = try #require(EnhancementFallback.fallbackConfiguration(for: primary(), target: haiku))
        #expect(fallback.provider == .anthropic)
        #expect(fallback.modelName == "claude-haiku-5-5")
        #expect(fallback.prompt?.id == prompt.id)
        #expect(fallback.mode == nil)
    }

    @Test func noFallbackWithoutTargetPromptOrWhenItIsTheSameModel() {
        #expect(EnhancementFallback.fallbackConfiguration(for: primary(), target: nil) == nil)
        let noPrompt = EnhancementRuntimeConfiguration(
            mode: nil, isEnabled: true, prompt: nil, provider: .voiceInkRefine, modelName: nil)
        #expect(EnhancementFallback.fallbackConfiguration(for: noPrompt, target: haiku) == nil)
        let same = EnhancementFallback.Target(provider: .openRouter, model: "x/model")
        #expect(EnhancementFallback.fallbackConfiguration(for: primary(), target: same) == nil)
        // An unset model means the provider's default.
        let defaultModel = EnhancementRuntimeConfiguration(
            mode: nil, isEnabled: true, prompt: prompt, provider: .anthropic, modelName: nil)
        let sameDefault = EnhancementFallback.Target(provider: .anthropic, model: AIProvider.anthropic.defaultModel)
        #expect(EnhancementFallback.fallbackConfiguration(for: defaultModel, target: sameDefault) == nil)
    }

    @Test func primarySuccessNeverTriesTheFallback() async throws {
        var models: [String?] = []
        let reply = try await EnhancementFallback.run(primary(), target: haiku, history: makeHistory()) { config in
            models.append(config.modelName)
            return ("primary", "system", "user")
        }
        #expect(reply.text == "primary")
        #expect(models == ["x/model"])
    }

    @Test func failureTriesTheFallbackOnceAndRecordsIt() async throws {
        let history = makeHistory()
        var models: [String?] = []
        let reply = try await EnhancementFallback.run(primary(), target: haiku, history: history) { config in
            models.append(config.modelName)
            if config.provider == .openRouter { throw EnhancementError.serverError }
            return ("fallback", "system", "user")
        }
        #expect(reply.text == "fallback")
        #expect(models == ["x/model", "claude-haiku-5-5"])

        let record = try #require(history.record(text: "fallback", systemMessage: "system", userMessage: "user"))
        #expect(record.failedProvider == "OpenRouter")
        #expect(record.failedModel == "x/model")
        #expect(record.provider == "Anthropic")
        #expect(record.model == "claude-haiku-5-5")
        #expect(!record.failure.isEmpty)
        #expect(record.failedDuration != nil)
        #expect(record.duration != nil)
        // No mode, so the failed attempt ran at "Default", and nothing recorded it inside `withThinking`.
        #expect(record.failedThinking == nil)
    }

    @Test func whenBothFailThePrimaryErrorIsThrown() async {
        await #expect(throws: EnhancementError.self) {
            _ = try await EnhancementFallback.run(primary(), target: haiku, history: makeHistory()) { config in
                if config.provider == .openRouter { throw EnhancementError.rateLimitExceeded }
                throw Failure()
            }
        }
    }

    @Test func cancellationIsNotRetried() async {
        var calls = 0
        await #expect(throws: CancellationError.self) {
            _ = try await EnhancementFallback.run(primary(), target: haiku, history: makeHistory()) { _ in
                calls += 1
                throw CancellationError()
            }
        }
        #expect(calls == 1)
    }

    @Test func noTargetRunsTheModeOnlyAndKeepsItsError() async {
        var calls = 0
        await #expect(throws: Failure.self) {
            _ = try await EnhancementFallback.run(primary(), target: nil, history: makeHistory()) { _ in
                calls += 1
                throw Failure()
            }
        }
        #expect(calls == 1)
    }

    @Test func timeoutsAreNotRetriedOnlyWhileAFallbackWaits() async throws {
        var seen: [Bool?] = []
        _ = try await EnhancementFallback.run(primary(), target: haiku, history: makeHistory()) { config in
            seen.append(EnhancementFallback.retryOnTimeoutOverride)
            if config.provider == .openRouter { throw EnhancementError.timeout }
            return ("fallback", nil, nil)
        }
        #expect(seen == [false, nil])
        #expect(EnhancementFallback.retryOnTimeoutOverride == nil)

        _ = try await EnhancementFallback.run(primary(), target: nil, history: makeHistory()) { _ in
            seen.append(EnhancementFallback.retryOnTimeoutOverride)
            return ("primary", nil, nil)
        }
        #expect(seen.last == .some(nil))
    }
}

@MainActor
struct ModeFallbackTests {
    private let haiku = EnhancementFallback.Target(provider: .anthropic, model: "claude-haiku-5-5")

    private func clear(_ modeID: UUID) {
        ModeFallback.beginEditing(modeID: modeID)
        ModeFallback.stage(nil, for: modeID)
        ModeFallback.commit(modeID: modeID)
    }

    @Test func fallbackIsSavedOnlyOnCommit() {
        let modeID = UUID()
        defer { clear(modeID) }

        ModeFallback.beginEditing(modeID: modeID)
        ModeFallback.stage(haiku, for: modeID)
        #expect(ModeFallback.stagedTarget(for: modeID) == haiku)
        #expect(ModeFallback.savedTarget(for: modeID) == nil)

        ModeFallback.commit(modeID: modeID)
        #expect(ModeFallback.savedTarget(for: modeID) == haiku)

        // Reopening and closing without saving keeps the saved fallback.
        ModeFallback.beginEditing(modeID: modeID)
        ModeFallback.stage(nil, for: modeID)
        ModeFallback.beginEditing(modeID: modeID)
        #expect(ModeFallback.stagedTarget(for: modeID) == haiku)

        // Choosing None removes it.
        ModeFallback.stage(nil, for: modeID)
        ModeFallback.commit(modeID: modeID)
        #expect(ModeFallback.savedTarget(for: modeID) == nil)
    }

    @Test func fallbackThinkingLevelIsSavedWithIt() {
        let modeID = UUID()
        defer { clear(modeID) }
        let thinking = EnhancementFallback.Target(provider: .anthropic, model: "claude-haiku-5-5", thinkingLevel: .low)

        ModeFallback.beginEditing(modeID: modeID)
        ModeFallback.stage(thinking, for: modeID)
        ModeFallback.commit(modeID: modeID)
        #expect(ModeFallback.savedTarget(for: modeID) == thinking)
    }

    @Test func fallbackRunsAtItsOwnThinkingLevel() async throws {
        let mode = ModeConfig(name: "Thinks", isAIEnhancementEnabled: true)
        ModeThinking.beginEditing(modeID: mode.id)
        ModeThinking.stage(.high, for: mode.id)
        ModeThinking.commit(modeID: mode.id)
        defer {
            ModeThinking.beginEditing(modeID: mode.id)
            ModeThinking.stage(nil, for: mode.id)
            ModeThinking.commit(modeID: mode.id)
        }
        let configuration = EnhancementRuntimeConfiguration(
            mode: mode, isEnabled: true, prompt: CustomPrompt(title: "P", promptText: "p"),
            provider: .openRouter, modelName: "x/model")
        let history = EnhancementRecordStore<FallbackHistory.Record>(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("fallback-history-\(UUID().uuidString).json"),
            maxRecords: 10)

        func levels(fallbackLevel: ThinkingLevel?) async throws -> [ThinkingLevel?] {
            var levels: [ThinkingLevel?] = []
            let target = EnhancementFallback.Target(
                provider: .anthropic, model: "claude-haiku-5-5", thinkingLevel: fallbackLevel)
            _ = try await EnhancementFallback.run(configuration, target: target, history: history) { config in
                // As the hook does: each request runs inside `withMode` for its configuration's mode.
                let (level, _) = await ModeThinking.withThinking(config.mode?.id) { ModeThinking.activeLevel }
                levels.append(level)
                if config.provider == .openRouter { throw EnhancementError.serverError }
                return ("fallback", nil, nil)
            }
            return levels
        }

        #expect(try await levels(fallbackLevel: .low) == [.high, .low])
        #expect(try await levels(fallbackLevel: nil) == [.high, nil])
        #expect(ModeThinking.activeLevel == nil)

        // The record keeps the level the failed attempt ran at, for its history step.
        let record = try #require(history.record(text: "fallback", systemMessage: nil, userMessage: nil))
        #expect(record.failedThinking?.level == .high)
    }

    @Test func failedAttemptsThinkingIsObservedWhenItThrows() async {
        let observer = ModeThinking.AttemptObserver()
        try? await ModeThinking.observing(observer) {
            try await ModeThinking.withLevel(.medium) {
                _ = try await ModeThinking.withThinking(nil) { () async throws -> Int in throw EnhancementError.timeout }
            }
        }
        #expect(observer.record?.level == .medium)
        #expect(observer.record?.applied == false)
    }

    @Test func hudActivityCountsOverlappingFallbacks() {
        // Synchronous on the main actor, so fallbacks in parallel tests can't interleave.
        let base = FallbackActivity.shared.running
        FallbackActivity.begin()
        FallbackActivity.begin()
        #expect(FallbackActivity.shared.isRunning)
        #expect(FallbackActivity.shared.running == base + 2)
        FallbackActivity.end()
        FallbackActivity.end()
        #expect(FallbackActivity.shared.running == base)
    }

    @Test func hudShowsTheFallbackWhileItRuns() async throws {
        let configuration = EnhancementRuntimeConfiguration(
            mode: nil, isEnabled: true, prompt: CustomPrompt(title: "P", promptText: "p"),
            provider: .openRouter, modelName: "x/model")
        let history = EnhancementRecordStore<FallbackHistory.Record>(
            fileURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("fallback-history-\(UUID().uuidString).json"),
            maxRecords: 10)
        var duringFallback = false
        _ = try await EnhancementFallback.run(configuration, target: haiku, history: history) { config in
            if config.provider == .openRouter { throw EnhancementError.serverError }
            duringFallback = await MainActor.run { FallbackActivity.shared.isRunning }
            return ("fallback", nil, nil)
        }
        #expect(duringFallback)
    }

    @Test func eachModeUsesItsOwnFallback() async {
        let withFallback = ModeConfig(name: "With", isAIEnhancementEnabled: true)
        let without = ModeConfig(name: "Without", isAIEnhancementEnabled: true)
        ModeFallback.beginEditing(modeID: withFallback.id)
        ModeFallback.stage(haiku, for: withFallback.id)
        ModeFallback.commit(modeID: withFallback.id)
        defer { clear(withFallback.id) }

        func models(for mode: ModeConfig) async -> [String?] {
            let configuration = EnhancementRuntimeConfiguration(
                mode: mode, isEnabled: true, prompt: CustomPrompt(title: "P", promptText: "p"),
                provider: .openRouter, modelName: "x/model")
            var models: [String?] = []
            // Both fail, so nothing is recorded in the real fallback history.
            _ = try? await EnhancementFallback.run(configuration) { config in
                models.append(config.modelName)
                throw EnhancementError.serverError
            }
            return models
        }

        #expect(await models(for: withFallback) == ["x/model", "claude-haiku-5-5"])
        #expect(await models(for: without) == ["x/model"])
    }
}

struct FallbackHistoryTests {
    @Test func failureIsShortenedToOneLine() {
        #expect(FallbackHistory.shortened("HTTP 502:\n<html>\nbad gateway") == "HTTP 502: <html> bad gateway")
        let long = String(repeating: "a", count: 500)
        let short = FallbackHistory.shortened(long)
        #expect(short.count == 160)
        #expect(short.hasSuffix("…"))
    }

    @Test func titleNamesBothModels() {
        let record = FallbackHistory.Record(
            failedProvider: "OpenRouter", failedModel: "x/model", failure: "Rate limit exceeded.",
            provider: "Anthropic", model: "claude-haiku-5-5", date: Date())
        #expect(
            FallbackHistory.title(for: record)
                == "claude-haiku-5-5 (Anthropic), after x/model failed: Rate limit exceeded.")
    }

    @Test func failedDetailShowsModelTimeAndThinking() {
        var record = FallbackHistory.Record(
            failedProvider: "OpenRouter", failedModel: "x/model", failure: "Request timed out.",
            provider: "Anthropic", model: "claude-haiku-5-5", date: Date())
        #expect(FallbackHistory.failedDetail(for: record) == "x/model")
        record.failedDuration = 12.34
        record.failedThinking = ThinkingHistory.Record(level: .high, applied: true, date: Date())
        #expect(FallbackHistory.failedDetail(for: record) == "x/model · 12.3s · Thinking: High")
    }

    @Test func olderRecordsWithoutTimesStillDecode() throws {
        let json = #"{"failedProvider":"OpenRouter","failedModel":"x","failure":"f","provider":"Anthropic","model":"m","date":0}"#
        let record = try JSONDecoder().decode(FallbackHistory.Record.self, from: Data(json.utf8))
        #expect(record.duration == nil && record.failedDuration == nil && record.failedThinking == nil)
    }
}
