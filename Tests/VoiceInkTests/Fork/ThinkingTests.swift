import Foundation
import Testing
@testable import VoiceInk

// Fork: per-mode thinking levels (VoiceInk/Fork/Thinking). The test target doesn't link LLMkit,
// so these exercise the capability tables, request bodies and per-mode storage without its types.

struct ThinkingCapabilityTests {
    @Test func openAIOffersMaxOnlyOnGPT6AndGPT56() {
        #expect(ThinkingCapabilities.levels(provider: .openAI, model: "gpt-6-luna") == [.off, .low, .medium, .high, .xhigh, .max])
        #expect(ThinkingCapabilities.levels(provider: .openAI, model: "gpt-5.6-sol").contains(.max))
        #expect(ThinkingCapabilities.levels(provider: .openAI, model: "gpt-5.5") == [.off, .low, .medium, .high, .xhigh])
        #expect(!ThinkingCapabilities.levels(provider: .openAI, model: "gpt-5.4-nano").contains(.minimal))
    }

    @Test func newestModelsOfferOnlyDocumentedLevels() {
        // GPT-6.2 Sol rejects "none"; GPT-6.3 Astra lists only low to max.
        #expect(ThinkingCapabilities.levels(provider: .openAI, model: "gpt-6.2-sol") == [.low, .medium, .high, .xhigh, .max])
        #expect(!ThinkingCapabilities.isValid(.off, provider: .openAI, model: "gpt-6.3-astra"))
        #expect(ThinkingCapabilities.levels(provider: .openAI, model: "gpt-6.1-terra").first == .off)
        // Claude Opus 5.5 and Fable 5.2 always think.
        #expect(ThinkingCapabilities.levels(provider: .anthropic, model: "claude-opus-5-5") == [.low, .medium, .high, .xhigh, .max])
        #expect(!ThinkingCapabilities.isValid(.off, provider: .anthropic, model: "claude-fable-5-2"))
    }

    @Test func nonReasoningAndUnknownModelsOfferDefaultOnly() {
        #expect(ThinkingCapabilities.levels(provider: .openAI, model: "gpt-4.1").isEmpty)
        #expect(ThinkingCapabilities.levels(provider: .openAI, model: "my-custom-model").isEmpty)
        #expect(ThinkingCapabilities.levels(provider: .gemini, model: "gemini-2.5-flash-lite").isEmpty)
        #expect(ThinkingCapabilities.levels(provider: .mistral, model: "mistral-small-latest").isEmpty)
        #expect(ThinkingCapabilities.levels(provider: .custom, model: "anything").isEmpty)
        #expect(ThinkingCapabilities.levels(provider: .openRouter, model: "x/y", openRouterModel: nil).isEmpty)
    }

    @Test func geminiMinimalOnlyWhereDocumented() {
        #expect(ThinkingCapabilities.levels(provider: .gemini, model: "gemini-3.8-flash") == [.low, .medium, .high])
        #expect(ThinkingCapabilities.levels(provider: .gemini, model: "gemini-3.1-pro-preview") == [.low, .medium, .high])
        #expect(ThinkingCapabilities.levels(provider: .gemini, model: "gemini-3.6-flash") == [.minimal, .low, .medium, .high])
        #expect(!ThinkingCapabilities.isValid(.minimal, provider: .gemini, model: "gemini-3.8-flash"))
    }

    @Test func gptOSSHasNoOff() {
        #expect(ThinkingCapabilities.levels(provider: .groq, model: "openai/gpt-oss-20b") == [.low, .medium, .high])
        #expect(ThinkingCapabilities.levels(provider: .cerebras, model: "gpt-oss-120b") == [.low, .medium, .high])
        #expect(ThinkingCapabilities.levels(provider: .groq, model: "qwen/qwen3.8-27b") == [.off, .low, .medium, .high])
    }

    @Test func defaultLabelsMatchUpstreamBehavior() {
        #expect(ThinkingCapabilities.defaultBehavior(provider: .openAI, model: "gpt-5.5") == .off)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .gemini, model: "gemini-3.8-flash") == .low)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .gemini, model: "gemini-3.6-flash") == .minimal)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .anthropic, model: "claude-sonnet-5-5") == .high)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .anthropic, model: "claude-haiku-5-5") == .medium)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .anthropic, model: "claude-opus-5-5") == .medium)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .anthropic, model: "claude-fable-5-2") == .high)
        // Models upstream doesn't know: the fork's own Default request.
        #expect(ThinkingCapabilities.defaultBehavior(provider: .openAI, model: "gpt-6.3-astra") == .low)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .openAI, model: "gpt-6.1-terra") == .off)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .openAI, model: "gpt-5.2") == nil)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .openAI, model: "gpt-4.1") == nil)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .groq, model: "openai/gpt-oss-120b") == .low)
        #expect(ThinkingCapabilities.defaultBehavior(provider: .cerebras, model: "qwen-3.8-27b") == .off)
    }
}

struct ThinkingRequestBodyTests {
    private let messages: [(role: String, content: String)] = [("user", "hello")]

    @Test func openAIDropsTemperatureAboveNone() {
        let high = ThinkingRequests.openAICompatibleBody(
            model: "gpt-5.5", effort: "high", temperature: nil, extraBody: [:], messages: messages,
            systemPrompt: "Clean this up.")
        #expect(high["temperature"] == nil)
        #expect(high["reasoning_effort"] as? String == "high")
        #expect(high["stream"] as? Bool == false)

        let sent = high["messages"] as? [[String: String]]
        #expect(sent?.first == ["role": "system", "content": "Clean this up."])
        #expect(sent?.last == ["role": "user", "content": "hello"])
    }

    @Test func openAIDefaultForModelsUpstreamDoesntKnow() {
        #expect(ThinkingRequests.sendsOpenAIDefault(model: "gpt-6.3-astra"))
        #expect(ThinkingRequests.sendsOpenAIDefault(model: "gpt-5.2"))
        #expect(!ThinkingRequests.sendsOpenAIDefault(model: "gpt-5.5"))
        #expect(!ThinkingRequests.sendsOpenAIDefault(model: "gpt-4.1"))

        // An unknown model gets neither field, so the API's defaults apply.
        let unknown = ThinkingRequests.openAICompatibleBody(
            model: "gpt-5.2", effort: nil, temperature: nil, extraBody: [:], messages: messages, systemPrompt: nil)
        #expect(unknown["reasoning_effort"] == nil)
        #expect(unknown["temperature"] == nil)
    }

    @Test func groqQwenHidesReasoningWhenThinking() throws {
        let qwen = try #require(ThinkingCapabilities.groqLevels["qwen/qwen3.8-27b"])
        let high = ThinkingRequests.openAICompatibleBody(
            model: "qwen/qwen3.8-27b", effort: "high", temperature: 0.3, extraBody: qwen.hideReasoning(.high),
            messages: messages, systemPrompt: nil)
        #expect(high["reasoning_format"] as? String == "hidden")
        #expect(high["include_reasoning"] == nil)  // Mutually exclusive with reasoning_format on Groq.
        #expect(qwen.hideReasoning(.off).isEmpty)
    }

    @Test func gptOSSAndCerebrasQwenReasoningFields() throws {
        let groqOSS = try #require(ThinkingCapabilities.groqLevels["openai/gpt-oss-120b"])
        #expect(groqOSS.hideReasoning(.high)["include_reasoning"] as? Bool == false)

        let cerebrasOSS = try #require(ThinkingCapabilities.cerebrasLevels["gpt-oss-120b"])
        #expect(cerebrasOSS.hideReasoning(.medium)["reasoning_format"] as? String == "hidden")

        // Cerebras Qwen rejects reasoning_format "hidden"; it returns reasoning separately anyway.
        let cerebrasQwen = try #require(ThinkingCapabilities.cerebrasLevels["qwen-3.8-27b"])
        #expect(cerebrasQwen.hideReasoning(.high).isEmpty)
    }

    @Test func anthropicOffUsesModelSpecificType() throws {
        let sonnet = try #require(ThinkingCapabilities.anthropicLevels["claude-sonnet-5-5"])
        let sonnetOff = ThinkingRequests.anthropicBody(
            model: "claude-sonnet-5-5", modelInfo: sonnet, level: .off, messages: messages, systemPrompt: "Fix it.")
        #expect(sonnetOff["thinking"] as? [String: String] == ["type": "between_tools"])
        #expect(sonnetOff["output_config"] as? [String: String] == ["effort": "low"])
        #expect(sonnetOff["system"] as? String == "Fix it.")
        #expect(sonnetOff["temperature"] == nil)

        let haiku = try #require(ThinkingCapabilities.anthropicLevels["claude-haiku-5-5"])
        let haikuOff = ThinkingRequests.anthropicBody(
            model: "claude-haiku-5-5", modelInfo: haiku, level: .off, messages: messages, systemPrompt: nil)
        #expect(haikuOff["thinking"] as? [String: String] == ["type": "disabled"])
        #expect(haikuOff["system"] == nil)
    }

    @Test func anthropicLevelsSetEffortAndRoomForThinking() throws {
        let sonnet = try #require(ThinkingCapabilities.anthropicLevels["claude-sonnet-5-5"])
        let xhigh = ThinkingRequests.anthropicBody(
            model: "claude-sonnet-5-5", modelInfo: sonnet, level: .xhigh, messages: messages, systemPrompt: nil)
        #expect(xhigh["thinking"] == nil)  // Adaptive by default.
        #expect(xhigh["output_config"] as? [String: String] == ["effort": "xhigh"])
        #expect(xhigh["max_tokens"] as? Int == 32000)

        let low = ThinkingRequests.anthropicBody(
            model: "claude-sonnet-5-5", modelInfo: sonnet, level: .low,
            messages: [("system", "Extra rule."), ("user", "hello")], systemPrompt: "Fix it.")
        #expect(low["max_tokens"] as? Int == 16000)
        #expect(low["system"] as? String == "Fix it.\n\nExtra rule.")
        #expect((low["messages"] as? [[String: String]])?.count == 1)
    }
}

@MainActor
struct ModeThinkingTests {
    @Test func levelIsSavedOnlyOnCommit() {
        let modeID = UUID()
        defer {
            ModeThinking.beginEditing(modeID: modeID)
            ModeThinking.stage(nil, for: modeID)
            ModeThinking.commit(modeID: modeID)
        }

        ModeThinking.beginEditing(modeID: modeID)
        ModeThinking.stage(.high, for: modeID)
        #expect(ModeThinking.stagedLevel(for: modeID) == .high)
        #expect(ModeThinking.savedLevel(for: modeID) == nil)

        ModeThinking.commit(modeID: modeID)
        #expect(ModeThinking.savedLevel(for: modeID) == .high)

        // Reopening and closing without saving keeps the saved level.
        ModeThinking.beginEditing(modeID: modeID)
        ModeThinking.stage(.low, for: modeID)
        ModeThinking.beginEditing(modeID: modeID)
        #expect(ModeThinking.stagedLevel(for: modeID) == .high)
    }

    @Test func activeLevelIsScopedToTheModeRequest() async {
        let modeID = UUID()
        ModeThinking.beginEditing(modeID: modeID)
        ModeThinking.stage(.medium, for: modeID)
        ModeThinking.commit(modeID: modeID)
        defer {
            ModeThinking.beginEditing(modeID: modeID)
            ModeThinking.stage(nil, for: modeID)
            ModeThinking.commit(modeID: modeID)
        }

        let (inside, insideRecord) = await ModeThinking.withThinking(modeID) { ModeThinking.activeLevel }
        #expect(inside == .medium)
        #expect(insideRecord.level == .medium)
        #expect(!insideRecord.applied)
        #expect(ModeThinking.activeLevel == nil)
        let (noMode, noModeRecord) = await ModeThinking.withThinking(nil) { ModeThinking.activeLevel }
        #expect(noMode == nil)
        #expect(noModeRecord.level == nil)
    }

    @Test func recordShowsWhetherARequestCarriedTheLevel() async {
        let modeID = UUID()
        ModeThinking.beginEditing(modeID: modeID)
        ModeThinking.stage(.high, for: modeID)
        ModeThinking.commit(modeID: modeID)
        defer {
            ModeThinking.beginEditing(modeID: modeID)
            ModeThinking.stage(nil, for: modeID)
            ModeThinking.commit(modeID: modeID)
        }

        let (_, sent) = await ModeThinking.withThinking(modeID) { ModeThinking.markApplied() }
        #expect(sent == ThinkingHistory.Record(level: .high, applied: true, date: sent.date))

        // Outside a mode enhancement, marking does nothing.
        ModeThinking.markApplied()
        let (_, notSent) = await ModeThinking.withThinking(modeID) {}
        #expect(!notSent.applied)
    }
}

struct ThinkingHistoryTests {
    private func makeHistory() -> (ThinkingHistory, URL) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("thinking-history-\(UUID().uuidString).json")
        return (ThinkingHistory(fileURL: url), url)
    }

    @Test func findsARecordByWhatTheTranscriptionStores() {
        let (history, url) = makeHistory()
        defer { try? FileManager.default.removeItem(at: url) }
        let record = ThinkingHistory.Record(level: .high, applied: true, date: Date())
        history.save(record, text: "Hello.", systemMessage: "Fix it.", userMessage: "hello")

        #expect(history.record(text: "Hello.", systemMessage: "Fix it.", userMessage: "hello") == record)
        #expect(history.record(text: "Hello.", systemMessage: "Fix it.", userMessage: "other") == nil)
        #expect(history.record(text: nil, systemMessage: "Fix it.", userMessage: "hello") == nil)
    }

    @Test func keyKeepsThePartsApart() {
        #expect(
            ThinkingHistory.key(text: "ab", systemMessage: "c", userMessage: nil)
                != ThinkingHistory.key(text: "a", systemMessage: "bc", userMessage: nil))
    }

    @Test func recordsSurviveARelaunch() async throws {
        let (history, url) = makeHistory()
        defer { try? FileManager.default.removeItem(at: url) }
        let record = ThinkingHistory.Record(level: .low, applied: false, date: Date())
        history.save(record, text: "Hi.", systemMessage: nil, userMessage: "hi")

        // Writes are queued; wait for the file to appear.
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: url.path) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let reopened = ThinkingHistory(fileURL: url)
        #expect(reopened.record(text: "Hi.", systemMessage: nil, userMessage: "hi") == record)
    }

    @Test func dropsTheOldestPastTheCap() {
        let (history, url) = makeHistory()
        defer { try? FileManager.default.removeItem(at: url) }
        let start = Date(timeIntervalSince1970: 0)
        for index in 0...ThinkingHistory.maxRecords {
            let record = ThinkingHistory.Record(
                level: nil, applied: false, date: start.addingTimeInterval(TimeInterval(index)))
            history.save(record, text: "\(index)", systemMessage: nil, userMessage: nil)
        }
        #expect(history.record(text: "0", systemMessage: nil, userMessage: nil) == nil)
        #expect(history.record(text: "1", systemMessage: nil, userMessage: nil) != nil)
        #expect(history.record(text: "\(ThinkingHistory.maxRecords)", systemMessage: nil, userMessage: nil) != nil)
    }

    @Test func titles() {
        let date = Date()
        #expect(ThinkingHistory.title(for: .init(level: nil, applied: false, date: date)) == "Default")
        #expect(ThinkingHistory.title(for: .init(level: .high, applied: true, date: date)) == "High")
        #expect(
            ThinkingHistory.title(for: .init(level: .high, applied: false, date: date))
                == "Default (High not supported by this model)")
    }
}
