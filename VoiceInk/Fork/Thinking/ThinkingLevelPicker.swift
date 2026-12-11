import LLMkit
import SwiftUI

/// Fork: the mode form's "Thinking" row, shown under "AI Model" (hook in `ModeConfigFormView.aiModelPicker`),
/// and the fallback model's, under "Fallback Model" (`ModeFallbackPicker`).
/// Lists only the levels the chosen model accepts; hidden for models that have none.
struct ThinkingLevelPicker: View {
    let provider: AIProvider
    let model: String
    private let title: LocalizedStringKey
    /// The staged level, which may have been chosen for another model.
    private let staged: Binding<ThinkingLevel?>

    /// The mode's own level, staged in `ModeThinking`.
    init(modeID: UUID, provider: AIProvider, model: String) {
        self.init(
            "Thinking", provider: provider, model: model,
            selection: Binding(
                get: { ModeThinking.stagedLevel(for: modeID) },
                set: { level in ModeThinking.stage(level, for: modeID) }))
    }

    init(_ title: LocalizedStringKey, provider: AIProvider, model: String, selection: Binding<ThinkingLevel?>) {
        self.title = title
        self.provider = provider
        self.model = model
        self.staged = selection
    }

    @EnvironmentObject private var aiService: AIService
    @AppStorage(EnhancementRequestSettings.timeoutKey) private var timeoutSeconds =
        EnhancementRequestSettings.defaultTimeoutSeconds

    /// Observed so the mode's row redraws when its staged level changes; the binding alone wouldn't.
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
            get: { staged.wrappedValue.flatMap { levels.contains($0) ? $0 : nil } },
            set: { level in staged.wrappedValue = level }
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
                    Text(title)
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
        guard let level = staged.wrappedValue, !levels.contains(level) else { return }
        staged.wrappedValue = nil
    }
}
