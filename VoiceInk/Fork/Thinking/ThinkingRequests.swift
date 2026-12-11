import Foundation
import LLMkit

/// Fork: applies a mode's thinking level to enhancement requests.
///
/// Every entry point does nothing unless a mode enhancement is running with a level that is valid
/// for the provider and model (`ModeThinking.activeLevel` + `ThinkingCapabilities`); then upstream's
/// request runs unchanged.
///
/// - Anthropic, OpenAI, Groq, Cerebras: sent here, because LLMkit can't send what these need
///   (Anthropic has no thinking parameter; its OpenAI-compatible client always sends `temperature`,
///   which OpenAI rejects above effort "none").
/// - Gemini and OpenRouter: LLMkit can send the level, so hooks only adjust upstream's values.
enum ThinkingRequests {
    /// Hook at the top of `AIService.performChatCompletion`. Returns nil to let upstream's request run.
    static func chatCompletionIfNeeded(
        provider: AIProvider,
        model: String,
        messages: [ChatMessage],
        systemPrompt: String?,
        timeout: TimeInterval,
        retryOnTimeout: Bool
    ) async throws -> String? {
        guard let level = ModeThinking.activeLevel,
            ThinkingCapabilities.isValid(level, provider: provider, model: model)
        else {
            guard provider == .openAI, sendsOpenAIDefault(model: model) else { return nil }
            // Upstream would send temperature without an effort, which OpenAI's reasoning models reject.
            let level = ThinkingCapabilities.openAIDefaultLevels[model]
            return try await openAICompatible(
                provider: provider, model: model, effort: level.map(ThinkingCapabilities.effort(for:)),
                temperature: level == .off ? 0.3 : nil, extraBody: [:], messages: messages,
                systemPrompt: systemPrompt, timeout: timeout, retryOnTimeout: retryOnTimeout)
        }

        switch provider {
        case .anthropic:
            guard let modelInfo = ThinkingCapabilities.anthropicLevels[model] else { return nil }
            ModeThinking.markApplied()
            return try await anthropic(
                model: model, modelInfo: modelInfo, level: level, messages: messages, systemPrompt: systemPrompt,
                timeout: timeout, retryOnTimeout: retryOnTimeout)
        case .openAI:
            // Temperature only at "none"; OpenAI rejects it at every other effort.
            ModeThinking.markApplied()
            return try await openAICompatible(
                provider: provider, model: model, effort: ThinkingCapabilities.effort(for: level),
                temperature: level == .off ? 0.3 : nil, extraBody: [:], messages: messages,
                systemPrompt: systemPrompt, timeout: timeout, retryOnTimeout: retryOnTimeout)
        case .groq, .cerebras:
            let table = provider == .groq ? ThinkingCapabilities.groqLevels : ThinkingCapabilities.cerebrasLevels
            guard let modelInfo = table[model] else { return nil }
            ModeThinking.markApplied()
            return try await openAICompatible(
                provider: provider, model: model, effort: ThinkingCapabilities.effort(for: level),
                temperature: 0.3, extraBody: modelInfo.hideReasoning(level), messages: messages,
                systemPrompt: systemPrompt, timeout: timeout, retryOnTimeout: retryOnTimeout)
        default:
            return nil
        }
    }

    /// Whether a "Default" request to this OpenAI model goes through the fork rather than upstream: true for
    /// models upstream doesn't list (newer ones, or any picked from the API's model list or typed in), because
    /// upstream's request always sends `temperature` and only knows `reasoning_effort` for its own models.
    static func sendsOpenAIDefault(model: String) -> Bool {
        !AIProvider.openAI.availableModels.contains(model)
    }

    /// Hook in `ReasoningConfig.geminiThinkingLevel(for:)`. Nil: use upstream's level.
    static func geminiThinkingLevel(model: String) -> GeminiThinkingLevel? {
        guard let level = ModeThinking.activeLevel,
            ThinkingCapabilities.isValid(level, provider: .gemini, model: model)
        else { return nil }
        guard let geminiLevel = GeminiThinkingLevel(rawValue: level.rawValue) else { return nil }
        ModeThinking.markApplied()
        return geminiLevel
    }

    /// Hook in `AIService.performChatCompletion`'s OpenRouter case: replaces upstream's lowest-latency
    /// reasoning with the mode's level, and drops temperature when reasoning is on.
    static func openRouterPolicy(
        adjusting policy: OpenRouterRequestPolicy,
        model: String,
        metadata: OpenRouterModel?
    ) -> OpenRouterRequestPolicy {
        guard let level = ModeThinking.activeLevel,
            ThinkingCapabilities.isValid(level, provider: .openRouter, model: model, openRouterModel: metadata)
        else { return policy }
        ModeThinking.markApplied()
        return OpenRouterRequestPolicy(
            model: policy.model,
            temperature: level == .off ? policy.temperature : nil,
            reasoning: OpenRouterReasoning(effort: ThinkingCapabilities.effort(for: level), exclude: true),
            provider: policy.provider
        )
    }

    // MARK: - OpenAI-compatible (OpenAI, Groq, Cerebras)

    private static func openAICompatible(
        provider: AIProvider,
        model: String,
        effort: String?,
        temperature: Double?,
        extraBody: [String: Any],
        messages: [ChatMessage],
        systemPrompt: String?,
        timeout: TimeInterval,
        retryOnTimeout: Bool
    ) async throws -> String {
        guard let url = URL(string: provider.baseURL) else { throw LLMKitError.invalidURL(provider.baseURL) }
        let apiKey = try apiKey(for: provider)
        let body = openAICompatibleBody(
            model: model, effort: effort, temperature: temperature, extraBody: extraBody,
            messages: messages.map { ($0.role, $0.content) }, systemPrompt: systemPrompt)

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = try encode(body)

        let data = try await ThinkingHTTP.send(request, timeout: timeout, retryOnTimeout: retryOnTimeout)
        let reply = try decode(OpenAIReply.self, from: data)
        guard let choice = reply.choices.first else { throw LLMKitError.noResultReturned }
        if choice.finishReason == "length" {
            throw EnhancementError.outputTruncated
        }
        guard let text = choice.message.content, !text.isEmpty else { throw LLMKitError.noResultReturned }
        return text
    }

    static func openAICompatibleBody(
        model: String,
        effort: String?,
        temperature: Double?,
        extraBody: [String: Any],
        messages: [(role: String, content: String)],
        systemPrompt: String?
    ) -> [String: Any] {
        var allMessages = messages.map { ["role": $0.role, "content": $0.content] }
        if let systemPrompt, !systemPrompt.isEmpty {
            allMessages.insert(["role": "system", "content": systemPrompt], at: 0)
        }
        var body: [String: Any] = [
            "model": model,
            "messages": allMessages,
            "stream": false,
        ]
        if let effort {
            body["reasoning_effort"] = effort
        }
        if let temperature {
            body["temperature"] = temperature
        }
        body.merge(extraBody) { _, extra in extra }
        return body
    }

    private struct OpenAIReply: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String?
            }
            let message: Message
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case message
                case finishReason = "finish_reason"
            }
        }
        let choices: [Choice]
    }

    // MARK: - Anthropic (Messages API)

    private static func anthropic(
        model: String,
        modelInfo: ThinkingCapabilities.AnthropicModel,
        level: ThinkingLevel,
        messages: [ChatMessage],
        systemPrompt: String?,
        timeout: TimeInterval,
        retryOnTimeout: Bool
    ) async throws -> String {
        let apiKey = try apiKey(for: .anthropic)
        let body = anthropicBody(
            model: model, modelInfo: modelInfo, level: level, messages: messages.map { ($0.role, $0.content) },
            systemPrompt: systemPrompt)

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try encode(body)

        let data = try await ThinkingHTTP.send(request, timeout: timeout, retryOnTimeout: retryOnTimeout)
        let reply = try decode(AnthropicReply.self, from: data)
        switch reply.stopReason {
        case "max_tokens":
            throw EnhancementError.outputTruncated
        case "refusal":
            throw EnhancementError.customError(String(localized: "Claude declined to process this text."))
        default:
            break
        }
        // A reply can start with thinking blocks; the answer is in the text blocks.
        let text = reply.content.filter { $0.type == "text" }.compactMap(\.text).joined()
        guard !text.isEmpty else { throw LLMKitError.noResultReturned }
        return text
    }

    static func anthropicBody(
        model: String,
        modelInfo: ThinkingCapabilities.AnthropicModel,
        level: ThinkingLevel,
        messages: [(role: String, content: String)],
        systemPrompt: String?
    ) -> [String: Any] {
        // The Messages API takes system text separately and only user/assistant turns in `messages`.
        let systemParts = [systemPrompt].compactMap { $0 } + messages.filter { $0.role == "system" }.map(\.content)
        let turns = messages.filter { $0.role != "system" }.map { ["role": $0.role, "content": $0.content] }

        var body: [String: Any] = [
            "model": model,
            // Thinking counts toward max_tokens; leave room for it at the higher levels.
            "max_tokens": level == .xhigh || level == .max ? 32000 : 16000,
            "messages": turns,
        ]
        let system = systemParts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        if !system.isEmpty {
            body["system"] = system
        }
        if level == .off {
            // Off is only accepted at effort high or below; low keeps the answer itself quick too.
            body["thinking"] = modelInfo.offThinking
            body["output_config"] = ["effort": "low"]
        } else {
            // Thinking is adaptive by default on these models; effort sets how much.
            body["output_config"] = ["effort": level.rawValue]
        }
        return body
    }

    private struct AnthropicReply: Decodable {
        struct Block: Decodable {
            let type: String
            let text: String?
        }
        let content: [Block]
        let stopReason: String?

        enum CodingKeys: String, CodingKey {
            case content
            case stopReason = "stop_reason"
        }
    }

    // MARK: - Helpers

    private static func apiKey(for provider: AIProvider) throws -> String {
        guard let key = APIKeyManager.shared.getAPIKey(forProvider: provider.rawValue),
            !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw LLMKitError.missingAPIKey }
        return key
    }

    private static func encode(_ body: [String: Any]) throws -> Data {
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { throw LLMKitError.encodingError }
        return data
    }

    private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw LLMKitError.decodingError(error.localizedDescription)
        }
    }
}

/// Fork: LLMkit's retry rules, which its own request helper keeps internal. Each attempt is capped
/// at `timeout`; up to 3 attempts. Rate limits and server errors wait 1 s, then 2 s; timeouts are
/// retried at once, and only when `retryOnTimeout` is on (the "On timeout: Retry" setting).
enum ThinkingHTTP {
    private static let maxAttempts = 3

    static func send(_ request: URLRequest, timeout: TimeInterval, retryOnTimeout: Bool) async throws -> Data {
        var request = request
        request.timeoutInterval = timeout
        var lastError: Error?
        var waitBeforeRetry = true

        for attempt in 0..<maxAttempts {
            try Task.checkCancellation()
            let isLastAttempt = attempt == maxAttempts - 1
            if attempt > 0, waitBeforeRetry {
                try await Task.sleep(nanoseconds: UInt64(pow(2.0, Double(attempt - 1)) * 1_000_000_000))
            }

            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = timeout
            configuration.timeoutIntervalForResource = timeout
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.urlCache = nil
            let session = URLSession(configuration: configuration)
            defer { session.finishTasksAndInvalidate() }

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch let error as URLError where error.code == .timedOut {
                guard retryOnTimeout, !isLastAttempt else { throw LLMKitError.timeout }
                lastError = LLMKitError.timeout
                waitBeforeRetry = false
                continue
            } catch {
                try Task.checkCancellation()
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    throw error
                }
                lastError = LLMKitError.networkError(error.localizedDescription)
                waitBeforeRetry = true
                if isLastAttempt { break }
                continue
            }

            guard let http = response as? HTTPURLResponse else {
                throw LLMKitError.networkError("No HTTP response received.")
            }
            if (200..<300).contains(http.statusCode) {
                return data
            }

            let error = LLMKitError.httpError(
                statusCode: http.statusCode,
                message: String(data: data, encoding: .utf8) ?? ""
            )
            let isTimeout = http.statusCode == 408
            let isRetryable = http.statusCode == 429 || (500...599).contains(http.statusCode)
                || (retryOnTimeout && isTimeout)
            guard isRetryable, !isLastAttempt else { throw error }
            lastError = error
            waitBeforeRetry = !isTimeout
        }

        throw lastError ?? LLMKitError.networkError("Request failed after \(maxAttempts) attempts.")
    }
}
