import SwiftUI
import UniformTypeIdentifiers

/// Fork: the mode form's enhancement models, as large cards in priority order (hook in
/// `ModeConfigFormView.aiEnhancementSection`, in place of upstream's AI Provider, AI Model and Thinking rows).
///
/// The first card is the mode's own model, kept in upstream's `selectedAIProvider`/`selectedAIModel` with its
/// thinking level in `ModeThinking`; the rest are fallbacks, tried in order when the one above fails (`ModeFallback`,
/// run by `EnhancementFallback`). Dragging a card reorders them, so a rate-limited first pick can swap places with
/// the second. Everything is staged until the mode is saved, like the rest of the form.
///
/// Mirrors upstream's provider rules from `ModeConfigFormView.aiModelPicker` and the AI Provider picker's `onChange`
/// (Local CLI has no model, VoiceInk Refine has its own models and no prompt, Ollama refreshes, a new provider
/// starts at its selected model). After an upstream sync that changes them, update `defaultModel` and `modelPicker`.
/// Anthropic and OpenAI cards pick from `CatalogModelPicker` (the provider's current models by price, then every
/// model its API offers) instead of upstream's fixed list.
struct ModeModelPriorityList: View {
    @Binding var draft: ModeConfigDraft
    let snapshot: ModeFormWarmupSnapshot

    @EnvironmentObject private var aiService: AIService

    @State private var slots: [Slot] = []
    @State private var expanded: Slot.ID?
    @State private var dragging: Slot.ID?

    struct Slot: Identifiable, Equatable {
        var id = UUID()
        var provider: AIProvider
        /// Empty for Local CLI, which has no model choice.
        var model: String
        var thinking: ThinkingLevel?
    }

    private var animation: Animation { .snappy(duration: 0.22) }

    var body: some View {
        if primaryProviders.isEmpty {
            LabeledContent("AI Provider") {
                Text("No providers connected")
                    .foregroundColor(AppTheme.Text.secondary)
                    .italic()
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                header

                VStack(spacing: 6) {
                    ForEach($slots) { $slot in
                        card($slot)
                    }
                }

                footer
            }
            .padding(.vertical, 4)
            .onAppear(perform: load)
            .onChange(of: slots) { _, _ in write() }
            // Upstream's AI Enhancement toggle picks a provider and model when it turns on.
            .onChange(of: draft.selectedAIProvider) { _, _ in reloadPrimaryIfChanged() }
            .onChange(of: draft.selectedAIModel) { _, _ in reloadPrimaryIfChanged() }
        }
    }

    // MARK: - Header and footer

    private var header: some View {
        HStack(spacing: 4) {
            Text("Models")
            InfoTip(
                "Tried from the top. When a model fails (an error, a timeout or a rate limit), the next one rewrites the transcript with the same prompt; when every model fails, VoiceInk pastes the original transcript. While a model below waits, a timed-out request goes to it at once instead of retrying. Drag a card to change the order. Each model has its own thinking level, and history shows when a fallback wrote the text."
            )
            Spacer(minLength: 8)
            if canReorder {
                Text("Drag to reorder")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Text.muted)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        if slots.first?.provider == .voiceInkRefine {
            if slots.count > 1 {
                Text("VoiceInk Refine runs alone, so the models below it aren't used.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.Text.secondary)
            }
        } else if slots.first?.provider == .localCLI, slots.count > 1 {
            Text("Local CLI stays first, so the order can't change.")
                .font(.caption)
                .foregroundStyle(AppTheme.Text.secondary)
        }

        if canAddFallback {
            Button {
                addFallback()
            } label: {
                Label("Add Fallback Model", systemImage: "plus")
            }
            .glassSecondaryButton(.small)
            .help("Add a model to try when the ones above fail")
        }
    }

    // MARK: - Card

    private func card(_ slot: Binding<Slot>) -> some View {
        let value = slot.wrappedValue
        let index = slots.firstIndex { $0.id == value.id } ?? 0
        let isExpanded = expanded == value.id
        let isUnused = index > 0 && slots.first?.provider == .voiceInkRefine

        return VStack(alignment: .leading, spacing: 0) {
            cardHeader(value, index: index, isExpanded: isExpanded)

            if isExpanded {
                Divider()
                    .opacity(0.55)
                VStack(alignment: .leading, spacing: 10) {
                    editor(slot, index: index)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: AppTheme.Radius.large, style: .continuous)
                .fill(index == 0 ? AppTheme.Accent.fill : AppTheme.Surface.subtle)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.Radius.large, style: .continuous)
                .strokeBorder(index == 0 ? AppTheme.Accent.border : AppTheme.Border.subtle, lineWidth: 1)
        )
        .opacity(isUnused ? 0.5 : 1)
        .onDrop(
            of: [.text],
            delegate: SlotDropDelegate(
                target: value.id, slots: $slots, dragging: $dragging, isEnabled: canReorder, animation: animation))
    }

    private func cardHeader(_ slot: Slot, index: Int, isExpanded: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.body.weight(.medium))
                .foregroundStyle(canReorder ? AppTheme.Text.secondary : AppTheme.Text.muted.opacity(0.4))
                .frame(width: 16)
                .accessibilityHidden(true)

            Text(verbatim: "\(index + 1)")
                .font(.system(.callout, design: .rounded, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(index == 0 ? Color.white : AppTheme.Text.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(index == 0 ? AppTheme.Accent.primary : AppTheme.Surface.controlActive))

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: modelTitle(slot))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(AppTheme.Text.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(verbatim: subtitle(slot, index: index))
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.Text.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if let level = slot.thinking {
                Text(verbatim: level.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.Text.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(AppTheme.Surface.controlActive))
                    .help("Thinking level")
            }

            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(AppTheme.Text.muted)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(animation) { expanded = isExpanded ? nil : slot.id }
        }
        .onDrag {
            dragging = slot.id
            return NSItemProvider(object: slot.id.uuidString as NSString)
        }
        .contextMenu { contextMenu(slot, index: index) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isExpanded ? "Hides this model's settings" : "Shows this model's settings")
        .accessibilityActions { contextMenu(slot, index: index) }
    }

    @ViewBuilder
    private func contextMenu(_ slot: Slot, index: Int) -> some View {
        if canReorder {
            if index > 0 {
                Button("Move to Top") { move(slot.id, to: 0) }
                Button("Move Up") { move(slot.id, to: index - 1) }
            }
            if index < slots.count - 1 {
                Button("Move Down") { move(slot.id, to: index + 1) }
            }
        }
        if slots.count > 1 {
            Divider()
            Button("Remove", role: .destructive) { remove(slot.id) }
        }
    }

    // MARK: - Editor

    @ViewBuilder
    private func editor(_ slot: Binding<Slot>, index: Int) -> some View {
        let value = slot.wrappedValue
        SettingsPicker(
            "Provider",
            selection: Binding(
                get: { slot.wrappedValue.provider },
                set: { provider in setProvider(provider, of: value.id) }
            ),
            options: providerOptions(index: index, current: value.provider),
            title: { $0.rawValue }
        )

        modelPicker(slot)

        if !value.model.isEmpty {
            ThinkingLevelPicker("Thinking", provider: value.provider, model: value.model, selection: slot.thinking)
        }

        if isDuplicate(value, index: index) {
            Text("The same model is already above, so this one is skipped.")
                .font(.caption)
                .foregroundStyle(AppTheme.Status.warningStrong)
        }

        HStack(spacing: 8) {
            if value.provider == .openRouter {
                Button("Refresh Models") {
                    Task { await aiService.fetchOpenRouterModels() }
                }
                .help("Refresh models")
            }
            Spacer(minLength: 0)
            if slots.count > 1 {
                Button("Remove", role: .destructive) { remove(value.id) }
                    .help(index == 0 ? "Remove this model; the next one moves to the top" : "Remove this fallback")
            }
        }
    }

    @ViewBuilder
    private func modelPicker(_ slot: Binding<Slot>) -> some View {
        let provider = slot.wrappedValue.provider
        let model = slot.model
        switch provider {
        case .localCLI:
            LabeledContent("Model") {
                Text("Default")
                    .foregroundColor(AppTheme.Text.secondary)
            }
        case .voiceInkRefine:
            let models = VoiceInkRefineService.availableModelNames
            if models.count > 1 {
                SettingsPicker("Model", selection: model, options: models, title: { $0 })
            } else {
                LabeledContent("Model") {
                    Text(verbatim: VoiceInkRefineService.resolvedModelName(model.wrappedValue))
                        .foregroundColor(AppTheme.Text.secondary)
                }
            }
        case .anthropic, .openAI:
            CatalogModelPicker(provider: provider, model: model)
        default:
            let models = modelOptions(for: provider, current: model.wrappedValue)
            if provider.supportsCustomModelID {
                EnhancementModelPicker(
                    title: "Model",
                    provider: provider,
                    models: models,
                    savedCustomModelID: aiService.customModelID(for: provider),
                    draftModel: model
                )
            } else if models.isEmpty {
                LabeledContent("Model") {
                    Text(provider == .openRouter ? "No models loaded" : "No models available")
                        .foregroundColor(AppTheme.Text.secondary)
                        .italic()
                }
            } else {
                SettingsPicker("Model", selection: model, options: models, title: { $0 })
            }
        }
    }

    // MARK: - Options

    /// Upstream's choices for the mode's own model: connected providers that can enhance.
    private var primaryProviders: [AIProvider] {
        snapshot.connectedAIProviders.filter(\.supportsEnhancement)
    }

    /// The first card takes any of them; fallbacks need a prompt and a model, so not VoiceInk Refine or Local CLI.
    /// A provider that was set and then disconnected stays listed, so the card still shows what is set.
    private func providerOptions(index: Int, current: AIProvider) -> [AIProvider] {
        var providers = index == 0 ? primaryProviders : primaryProviders.filter(Self.canBeFallback)
        if !providers.contains(current) {
            providers.append(current)
        }
        return providers
    }

    private static func canBeFallback(_ provider: AIProvider) -> Bool {
        provider != .voiceInkRefine && provider != .localCLI
    }

    /// The provider's models, with the set one first when the list doesn't have it (as upstream's form does).
    private func modelOptions(for provider: AIProvider, current: String) -> [String] {
        var models = snapshot.availableModels(for: provider)
        if models.isEmpty {
            models = aiService.availableModels(for: provider)
        }
        if !current.isEmpty, !models.contains(current), !provider.supportsCustomModelID {
            models.insert(current, at: 0)
        }
        return models
    }

    private func defaultModel(for provider: AIProvider) -> String {
        switch provider {
        case .localCLI: return ""
        case .voiceInkRefine: return VoiceInkRefineService.resolvedModelName(nil)
        default: return snapshot.selectedModel(for: provider)
        }
    }

    private func modelTitle(_ slot: Slot) -> String {
        slot.model.isEmpty ? String(localized: "Default model") : slot.model
    }

    private func subtitle(_ slot: Slot, index: Int) -> String {
        let role = index == 0 ? String(localized: "Used first") : String(localized: "Fallback \(index)")
        return "\(slot.provider.rawValue) · \(role)"
    }

    private var canReorder: Bool {
        slots.count > 1 && slots.allSatisfy { Self.canBeFallback($0.provider) }
    }

    private var canAddFallback: Bool {
        guard let first = slots.first, first.provider != .voiceInkRefine else { return false }
        return slots.count < ModeFallback.maxModels && primaryProviders.contains(where: Self.canBeFallback)
    }

    private func isDuplicate(_ slot: Slot, index: Int) -> Bool {
        slots.prefix(index).contains { $0.provider == slot.provider && $0.model == slot.model }
    }

    // MARK: - Changes

    private func setProvider(_ provider: AIProvider, of id: Slot.ID) {
        guard let index = slots.firstIndex(where: { $0.id == id }), slots[index].provider != provider else { return }
        slots[index].provider = provider
        slots[index].model = defaultModel(for: provider)
        slots[index].thinking = nil
        if provider == .ollama {
            aiService.refreshOllamaAvailabilityInBackground()
        }
    }

    private func addFallback() {
        let used = Set(slots.map(\.provider))
        let candidates = primaryProviders.filter(Self.canBeFallback)
        guard let provider = candidates.first(where: { !used.contains($0) }) ?? candidates.first else { return }
        let slot = Slot(provider: provider, model: defaultModel(for: provider))
        withAnimation(animation) {
            slots.append(slot)
            expanded = slot.id
        }
    }

    private func remove(_ id: Slot.ID) {
        guard slots.count > 1 else { return }
        withAnimation(animation) {
            slots.removeAll { $0.id == id }
            if expanded == id { expanded = nil }
        }
    }

    private func move(_ id: Slot.ID, to destination: Int) {
        guard let from = slots.firstIndex(where: { $0.id == id }) else { return }
        withAnimation(animation) {
            slots.move(fromOffsets: IndexSet(integer: from), toOffset: destination > from ? destination + 1 : destination)
        }
    }

    // MARK: - Storage

    /// The mode's own model as upstream's form shows it.
    private var draftPrimary: (provider: AIProvider, model: String)? {
        let provider =
            draft.selectedAIProvider.flatMap(AIProvider.init(rawValue:)).flatMap {
                primaryProviders.contains($0) ? $0 : nil
            } ?? primaryProviders.first
        guard let provider else { return nil }
        switch provider {
        case .localCLI:
            return (provider, "")
        case .voiceInkRefine:
            return (provider, VoiceInkRefineService.resolvedModelName(draft.selectedAIModel))
        default:
            if let model = draft.selectedAIModel, !model.isEmpty { return (provider, model) }
            return (provider, snapshot.selectedModel(for: provider))
        }
    }

    private func load() {
        guard let primary = draftPrimary else { return }
        let first = Slot(
            provider: primary.provider, model: primary.model, thinking: ModeThinking.stagedLevel(for: draft.id))
        let fallbacks = ModeFallback.stagedTargets(for: draft.id).map {
            Slot(provider: $0.provider, model: $0.model, thinking: $0.thinkingLevel)
        }
        slots = [first] + fallbacks
    }

    private func reloadPrimaryIfChanged() {
        guard let primary = draftPrimary, let first = slots.first,
            primary.provider != first.provider || primary.model != first.model
        else { return }
        slots[0].provider = primary.provider
        slots[0].model = primary.model
    }

    /// Stages the cards: the first in upstream's draft fields, the rest as the mode's fallbacks.
    /// Writes only what changed, so opening the form and closing it leaves the mode as it was.
    private func write() {
        guard let first = slots.first else { return }

        if let primary = draftPrimary, primary.provider != first.provider || primary.model != first.model {
            draft.selectedAIProvider = first.provider.rawValue
            draft.selectedAIModel = first.provider == .localCLI ? nil : first.model
        }
        if first.provider != .voiceInkRefine, draft.selectedPromptId == nil {
            draft.selectedPromptId = snapshot.firstPromptId
        }
        if ModeThinking.stagedLevel(for: draft.id) != first.thinking {
            ModeThinking.stage(first.thinking, for: draft.id)
        }

        let fallbacks = slots.dropFirst().map {
            EnhancementFallback.Target(provider: $0.provider, model: $0.model, thinkingLevel: $0.thinking)
        }
        if ModeFallback.stagedTargets(for: draft.id) != fallbacks {
            ModeFallback.stage(fallbacks, for: draft.id)
        }
    }
}

/// Moves the dragged card to where the pointer is, as it passes over the other cards.
private struct SlotDropDelegate: DropDelegate {
    let target: ModeModelPriorityList.Slot.ID
    @Binding var slots: [ModeModelPriorityList.Slot]
    @Binding var dragging: ModeModelPriorityList.Slot.ID?
    let isEnabled: Bool
    let animation: Animation

    func validateDrop(info: DropInfo) -> Bool {
        isEnabled && dragging != nil
    }

    func dropEntered(info: DropInfo) {
        guard isEnabled, let dragging, dragging != target,
            let from = slots.firstIndex(where: { $0.id == dragging }),
            let to = slots.firstIndex(where: { $0.id == target })
        else { return }
        withAnimation(animation) {
            slots.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
