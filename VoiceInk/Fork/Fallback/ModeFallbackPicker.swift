import LLMkit
import SwiftUI

/// Fork: the mode form's "Fallback" rows, shown above "Prompt" (hook in `ModeConfigFormView.aiEnhancementSection`).
/// Picks the provider and model tried once when the mode's own model fails.
struct ModeFallbackPicker: View {
    let modeID: UUID

    @EnvironmentObject private var aiService: AIService
    @ObservedObject private var drafts = ModeFallback.Drafts.shared

    private var target: EnhancementFallback.Target? {
        drafts.target(for: modeID)
    }

    /// Connected enhancement providers. VoiceInk Refine only cleans up transcripts and ignores the prompt,
    /// so it can't stand in for a mode's model. A saved provider stays listed after it is disconnected,
    /// so the picker still shows what is set.
    private var providerOptions: [AIProvider?] {
        var providers = aiService.connectedProviders.filter { $0 != .voiceInkRefine }
        if let provider = target?.provider, !providers.contains(provider) {
            providers.append(provider)
        }
        return [nil] + providers.map(Optional.some)
    }

    private var providerSelection: Binding<AIProvider?> {
        Binding(
            get: { target?.provider },
            set: { provider in
                ModeFallback.stage(
                    provider.map { .init(provider: $0, model: aiService.selectedModel(for: $0)) }, for: modeID)
            }
        )
    }

    private func modelSelection(for provider: AIProvider) -> Binding<String> {
        Binding(
            get: { target?.model ?? "" },
            set: { model in
                // Keep the fallback's level only if the new model takes it; the thinking row is hidden for
                // models without levels, so it can't drop the level itself there.
                let openRouterModel = provider == .openRouter ? aiService.openRouterModelMetadata(for: model) : nil
                let level = target?.thinkingLevel.flatMap { level in
                    ThinkingCapabilities.levels(provider: provider, model: model, openRouterModel: openRouterModel)
                        .contains(level) ? level : nil
                }
                ModeFallback.stage(.init(provider: provider, model: model, thinkingLevel: level), for: modeID)
            }
        )
    }

    /// The fallback's level as staged; `ThinkingLevelPicker` hides one the model doesn't accept, and drops
    /// it when the model changes.
    private func thinkingSelection(for target: EnhancementFallback.Target) -> Binding<ThinkingLevel?> {
        Binding(
            get: { self.target?.thinkingLevel },
            set: { level in
                guard let current = self.target else { return }
                ModeFallback.stage(
                    .init(provider: current.provider, model: current.model, thinkingLevel: level), for: modeID)
            }
        )
    }

    var body: some View {
        SettingsPicker(selection: providerSelection, options: providerOptions) { provider in
            provider?.rawValue ?? String(localized: "None")
        } label: {
            HStack(spacing: 4) {
                Text("Fallback")
                InfoTip(
                    "If this mode's AI model fails (an error, a timeout or a rate limit), VoiceInk tries this model once with the same prompt before pasting the original transcript. While a fallback is set, a timed-out request goes to it at once instead of retrying. The fallback has its own thinking level, and history shows when it wrote the text."
                )
            }
        }

        if let target {
            modelPicker(for: target.provider)
            if !target.model.isEmpty {
                ThinkingLevelPicker(
                    "Fallback Thinking", provider: target.provider, model: target.model,
                    selection: thinkingSelection(for: target))
            }
        }
    }

    @ViewBuilder
    private func modelPicker(for provider: AIProvider) -> some View {
        let models = modelOptions(for: provider)
        if provider.supportsCustomModelID {
            EnhancementModelPicker(
                title: "Fallback Model",
                provider: provider,
                models: models,
                savedCustomModelID: aiService.customModelID(for: provider),
                draftModel: modelSelection(for: provider)
            )
        } else if models.isEmpty {
            LabeledContent("Fallback Model") {
                Text(provider == .openRouter ? "No models loaded" : "No models available")
                    .foregroundColor(AppTheme.Text.secondary)
                    .italic()
            }
        } else {
            SettingsPicker("Fallback Model", selection: modelSelection(for: provider), options: models, title: { $0 })
        }
    }

    /// The provider's models, with the saved one first when the list doesn't have it (as the mode form does).
    private func modelOptions(for provider: AIProvider) -> [String] {
        var models = aiService.availableModels(for: provider)
        if let model = target?.model, !model.isEmpty, !models.contains(model), !provider.supportsCustomModelID {
            models.insert(model, at: 0)
        }
        return models
    }
}
