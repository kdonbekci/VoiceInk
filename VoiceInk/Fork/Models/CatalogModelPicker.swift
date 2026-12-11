import SwiftUI

/// Fork: the Model row of a mode's model card when its provider is Anthropic or OpenAI (`ModeModelPriorityList`).
///
/// The card's provider only: first its current models, cheapest first, then every other model its API offers
/// (`ProviderModelList`). A model ID can also be typed in, as upstream's picker allows.
struct CatalogModelPicker: View {
    let provider: AIProvider
    @Binding var model: String

    @ObservedObject private var lists = ProviderModelList.shared
    @State private var isEnteringCustom = false
    @State private var customDraft = ""

    private struct Option {
        let model: String
        let title: String
        let section: String
    }

    var body: some View {
        let options = self.options
        LabeledContent {
            SettingsMenuPicker(
                selection: $model,
                options: options.map(\.model),
                title: { model in options.first { $0.model == model }?.title ?? model },
                section: { model in options.first { $0.model == model }?.section },
                actions: [
                    SettingsMenuAction(title: String(localized: "Custom Model ID…")) {
                        customDraft = ""
                        isEnteringCustom = true
                    },
                    SettingsMenuAction(title: String(localized: "Refresh Model List")) {
                        Task { await lists.refresh(provider) }
                    },
                ]
            )
        } label: {
            HStack(spacing: 4) {
                Text("Model")
                InfoTip(
                    "Current models come first, cheapest at the top, with their price in US dollars per million input / output tokens. Below them is every other model the provider's API offers your key."
                )
            }
            // The menu's long titles would otherwise squeeze the label into a column.
            .fixedSize()
        }
        .onAppear { lists.refreshIfStale(provider) }

        if isEnteringCustom {
            LabeledContent("Model ID") {
                HStack(spacing: 6) {
                    TextField("Model ID", text: $customDraft)
                        .appTextField()
                        .onSubmit(useCustomModel)
                    Button("Use", action: useCustomModel)
                        .disabled(trimmedDraft.isEmpty)
                    Button("Cancel") { isEnteringCustom = false }
                }
            }
        }

        if let status {
            Text(verbatim: status)
                .font(.caption)
                .foregroundStyle(AppTheme.Text.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Options

    private var options: [Option] {
        let currentSection = String(localized: "Current models · $ per M tokens in / out")
        let otherSection = String(localized: "Other models")
        var options = EnhancementModelCatalog.currentModels(for: [provider]).map {
            Option(model: $0.id, title: "\($0.name) — \($0.price.label)", section: currentSection)
        }

        let listed = lists.models[provider]
            ?? provider.availableModels.map { ProviderModelList.Model(id: $0, name: nil, isDeprecated: false) }
        options += EnhancementModelCatalog.others(listed, provider: provider).map { model in
            var title = model.id
            if let price = EnhancementModelCatalog.price(of: model.id) {
                title += " — \(price.label)"
            }
            if model.isDeprecated {
                title += " " + String(localized: "(deprecated)")
            }
            return Option(model: model.id, title: title, section: otherSection)
        }

        // A model that isn't listed (typed in, or no longer offered) still shows as the selection.
        if !model.isEmpty, !options.contains(where: { $0.model == model }) {
            options.append(Option(model: model, title: model, section: otherSection))
        }
        return options
    }

    private var status: String? {
        if lists.loading.contains(provider), lists.models[provider] == nil {
            return String(localized: "Loading the model list…")
        }
        return lists.errors[provider].map { String(localized: "Couldn't load \(provider.rawValue)'s model list: \($0)") }
    }

    // MARK: - Custom model ID

    private var trimmedDraft: String {
        customDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func useCustomModel() {
        guard !trimmedDraft.isEmpty else { return }
        model = trimmedDraft
        isEnteringCustom = false
    }
}
