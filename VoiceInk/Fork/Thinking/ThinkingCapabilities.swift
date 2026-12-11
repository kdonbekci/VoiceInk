import Foundation
import LLMkit

/// Fork: which thinking levels each enhancement model accepts, so a mode can only pick valid ones.
///
/// Built-in tables come from each provider's docs (checked 2026-12-10; GPT-6.1 to 6.3, Claude Opus 5.5
/// and Fable 5.2 checked 2026-12-11); OpenRouter reads each
/// model's live metadata. Models not listed here (custom model IDs, Custom provider, Mistral,
/// Ollama, Local CLI, VoiceInk Refine) offer only "Default", which leaves upstream's request alone.
/// When upstream adds a model to `AIProvider.availableModels`, add its row here after checking the
/// provider's docs; until then the new model simply offers "Default".
enum ThinkingCapabilities {
    /// The levels a mode may choose for this model, lowest first. Empty: "Default" only.
    static func levels(
        provider: AIProvider,
        model: String,
        openRouterModel: OpenRouterModel? = nil
    ) -> [ThinkingLevel] {
        switch provider {
        case .openAI:
            return openAILevels[model] ?? []
        case .gemini:
            return geminiLevels[model] ?? []
        case .anthropic:
            return anthropicLevels[model]?.levels ?? []
        case .groq:
            return groqLevels[model]?.levels ?? []
        case .cerebras:
            return cerebrasLevels[model]?.levels ?? []
        case .openRouter:
            return openRouterLevels(openRouterModel)
        default:
            return []
        }
    }

    /// What upstream's request does today when the mode leaves the level at "Default", for the picker label.
    static func defaultBehavior(
        provider: AIProvider,
        model: String,
        openRouterModel: OpenRouterModel? = nil
    ) -> ThinkingLevel? {
        switch provider {
        case .openAI:
            if ReasoningConfig.openAINoneReasoningModels.contains(model) { return .off }
            return ThinkingRequests.sendsOpenAIDefault(model: model) ? openAIDefaultLevels[model] : nil
        case .gemini:
            guard geminiLevels[model] != nil else { return nil }
            return ReasoningConfig.geminiThinkingLevel(for: model).flatMap { ThinkingLevel(rawValue: $0.rawValue) }
        case .anthropic:
            return anthropicLevels[model]?.apiDefault
        case .groq:
            return groqLevels[model]?.upstreamDefault
        case .cerebras:
            return cerebrasLevels[model]?.upstreamDefault
        case .openRouter:
            guard let capabilities = openRouterModel?.reasoning,
                openRouterModel?.supportedParameters.contains("reasoning") == true
            else { return nil }
            if capabilities.mandatory {
                return capabilities.supportedEfforts.last.flatMap(level(fromEffort:))
            }
            return .off
        default:
            return nil
        }
    }

    static func isValid(
        _ level: ThinkingLevel,
        provider: AIProvider,
        model: String,
        openRouterModel: OpenRouterModel? = nil
    ) -> Bool {
        levels(provider: provider, model: model, openRouterModel: openRouterModel).contains(level)
    }

    // MARK: - OpenAI (reasoning_effort; temperature only allowed at "none")

    private static let openAILevels: [String: [ThinkingLevel]] = {
        let withMax: [ThinkingLevel] = [.off, .low, .medium, .high, .xhigh, .max]
        let withoutMax: [ThinkingLevel] = [.off, .low, .medium, .high, .xhigh]
        return [
            // GPT-6.2 Sol rejects "none"; GPT-6.3 Astra lists only low to max.
            "gpt-6.3-astra": [.low, .medium, .high, .xhigh, .max],
            "gpt-6.2-sol": [.low, .medium, .high, .xhigh, .max],
            "gpt-6.1-terra": withMax,
            "gpt-6-luna": withMax,
            "gpt-6-sol": withMax,
            "gpt-5.6-luna": withMax,
            "gpt-5.6-terra": withMax,
            "gpt-5.6-sol": withMax,
            "gpt-5.5": withoutMax,
            "gpt-5.4": withoutMax,
            "gpt-5.4-mini": withoutMax,
            "gpt-5.4-nano": withoutMax,
            // gpt-4.1 models don't reason: no row, "Default" only.
        ]
    }()

    /// What "Default" sends for OpenAI models upstream doesn't know (`ThinkingRequests.sendsOpenAIDefault`):
    /// upstream's own choice for its models, the lowest-latency effort the model accepts. A model not listed
    /// here gets no `reasoning_effort` at all, so the API's own default applies.
    static let openAIDefaultLevels: [String: ThinkingLevel] = [
        "gpt-6.3-astra": .low,
        "gpt-6.2-sol": .low,
        "gpt-6.1-terra": .off,
    ]

    // MARK: - Gemini (Interactions API generation_config.thinking_level; no 3.x model turns fully off)

    private static let geminiLevels: [String: [ThinkingLevel]] = {
        let withMinimal: [ThinkingLevel] = [.minimal, .low, .medium, .high]
        let fromLow: [ThinkingLevel] = [.low, .medium, .high]
        return [
            "gemini-3.8-flash": fromLow,
            "gemini-3.7-flash": fromLow,  // Deprecated; routes to 3.8 Flash.
            "gemini-3.6-flash": withMinimal,
            "gemini-3.5-flash-lite": withMinimal,
            "gemini-3.5-flash": withMinimal,  // Deprecated; routes to 3.6 Flash.
            "gemini-3.1-pro-preview": fromLow,
            "gemini-3.1-flash-lite": withMinimal,
            // gemini-2.5-flash-lite: docs disagree on its thinking control; "Default" (off) only.
        ]
    }()

    // MARK: - Anthropic (output_config.effort; thinking off via a model-specific type)

    struct AnthropicModel {
        let levels: [ThinkingLevel]
        /// The API's own default effort, which upstream gets because it sends no thinking settings.
        let apiDefault: ThinkingLevel
        /// The `thinking` object that turns thinking off on this model; valid only at effort high or below.
        /// Nil on models whose thinking is always on (no "Off" level).
        let offThinking: [String: Any]?
    }

    static let anthropicLevels: [String: AnthropicModel] = [
        // Adaptive thinking is always on: thinking "disabled" returns a 400 at every effort.
        "claude-fable-5-2": AnthropicModel(
            levels: [.low, .medium, .high, .xhigh, .max],
            apiDefault: .high,
            offThinking: nil
        ),
        "claude-opus-5-5": AnthropicModel(
            levels: [.low, .medium, .high, .xhigh, .max],
            apiDefault: .medium,
            offThinking: nil
        ),
        "claude-sonnet-5-5": AnthropicModel(
            levels: [.off, .low, .medium, .high, .xhigh, .max],
            apiDefault: .high,
            offThinking: ["type": "between_tools"]
        ),
        "claude-haiku-5-5": AnthropicModel(
            levels: [.off, .low, .medium, .high, .xhigh, .max],
            apiDefault: .medium,
            offThinking: ["type": "disabled"]
        ),
    ]

    // MARK: - Groq and Cerebras (OpenAI-compatible reasoning_effort)

    struct CompatibleModel {
        let levels: [ThinkingLevel]
        let upstreamDefault: ThinkingLevel
        /// Body fields that keep reasoning text out of `message.content` at a given level.
        let hideReasoning: (ThinkingLevel) -> [String: Any]
    }

    static let groqLevels: [String: CompatibleModel] = {
        // gpt-oss: reasoning goes to message.reasoning; include_reasoning false drops it. No "none".
        let gptOSS = CompatibleModel(
            levels: [.low, .medium, .high],
            upstreamDefault: .low,
            hideReasoning: { _ in ["include_reasoning": false] }
        )
        // Qwen: reasoning_format defaults to "raw", which puts <think> text in content. Must hide it.
        let qwen = CompatibleModel(
            levels: [.off, .low, .medium, .high],
            upstreamDefault: .off,
            hideReasoning: { level in level == .off ? [:] : ["reasoning_format": "hidden"] }
        )
        return [
            "openai/gpt-oss-120b": gptOSS,
            "openai/gpt-oss-20b": gptOSS,
            "qwen/qwen3.8-27b": qwen,
        ]
    }()

    static let cerebrasLevels: [String: CompatibleModel] = [
        // gpt-oss: "hidden" is supported; never "raw", which merges reasoning into content.
        "gpt-oss-120b": CompatibleModel(
            levels: [.low, .medium, .high],
            upstreamDefault: .low,
            hideReasoning: { _ in ["reasoning_format": "hidden"] }
        ),
        // Qwen: reasoning always comes back separately; "hidden" is not supported here.
        "qwen-3.8-27b": CompatibleModel(
            levels: [.off, .low, .medium, .high],
            upstreamDefault: .off,
            hideReasoning: { _ in [:] }
        ),
    ]

    // MARK: - OpenRouter (live metadata)

    private static func openRouterLevels(_ model: OpenRouterModel?) -> [ThinkingLevel] {
        guard let model,
            model.supportedParameters.contains("reasoning"),
            let capabilities = model.reasoning
        else { return [] }

        var levels = capabilities.supportedEfforts.compactMap(level(fromEffort:))
        if capabilities.mandatory {
            levels.removeAll { $0 == .off }
        }
        return ThinkingLevel.allCases.filter(levels.contains)
    }

    static func level(fromEffort effort: String) -> ThinkingLevel? {
        effort == "none" ? .off : ThinkingLevel(rawValue: effort)
    }

    static func effort(for level: ThinkingLevel) -> String {
        level == .off ? "none" : level.rawValue
    }
}
