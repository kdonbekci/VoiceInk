import LLMkit
import SwiftUI

/// Fork: the mode form's "Thinking" row, shown under "AI Model" (hook in `ModeConfigFormView.aiModelPicker`).
/// Lists only the levels the chosen model accepts; hidden for models that have none.
struct ThinkingLevelPicker: View {
    let modeID: UUID
    let provider: AIProvider
    let model: String

    @EnvironmentObject private var aiService: AIService
    @AppStorage(EnhancementRequestSettings.timeoutKey) private var timeoutSeconds =
        EnhancementRequestSettings.defaultTimeoutSeconds

    @ObservedObject private var drafts = ModeThinking.Drafts.shared

    private var openRouterModel: OpenRouterModel? {
        provider == .openRouter ? aiService.openRouterModelMetadata(for: model) : nil
    }

    private var levels: [ThinkingLevel] {
        ThinkingCapabilities.levels(provider: provider, model: model, openRouterModel: openRouterModel)
    }

    /// A level saved for another model shows as Default here, and is dropped once the model changes.
    private var selection: Binding<ThinkingLevel?> {
        Binding(
            get: { drafts.level(for: modeID).flatMap { levels.contains($0) ? $0 : nil } },
            set: { level in ModeThinking.stage(level, for: modeID) }
        )
    }

    var body: some View {
        if !levels.isEmpty {
            SettingsPicker(
                selection: selection,
                options: [nil] + levels.map(Optional.some),
                title: title(for:)
            ) {
                HStack(spacing: 4) {
                    Text("Thinking")
                    InfoTip(
                        "How much the model reasons before rewriting your transcript. Higher levels can help with complex prompts but take longer and cost more. Default keeps VoiceInk's own setting for this model."
                    )
                }
            }
            .onChange(of: model) { _, _ in
                dropLevelIfInvalid()
            }
            .onChange(of: provider) { _, _ in
                dropLevelIfInvalid()
            }

            if let level = selection.wrappedValue, level.isSlow, timeoutSeconds < 20 {
                Text(
                    "Higher thinking levels often take longer than the \(timeoutSeconds)-second request timeout. When a request times out, VoiceInk pastes the original transcript. You can raise it in AI Models → Model Settings → Enhancement."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func title(for level: ThinkingLevel?) -> String {
        guard let level else {
            guard let current = ThinkingCapabilities.defaultBehavior(
                provider: provider, model: model, openRouterModel: openRouterModel)
            else { return String(localized: "Default") }
            return String(format: String(localized: "Default (%@)"), current.title)
        }
        return level.title
    }

    private func dropLevelIfInvalid() {
        guard let level = drafts.level(for: modeID), !levels.contains(level) else { return }
        ModeThinking.stage(nil, for: modeID)
    }
}
