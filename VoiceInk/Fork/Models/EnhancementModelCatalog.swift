import Foundation

/// Fork: the Anthropic and OpenAI models the mode form offers, for `CatalogModelPicker`.
///
/// `current` is each provider's current lineup, shown first and sorted by price.
/// Every other model comes from the provider's own model list (`ProviderModelList`), with its price when
/// `prices` knows it. Prices are USD per million tokens at the standard tier, short-context rates, from
/// each provider's pricing page (checked 2026-12-11). When a provider ships new models, add them here
/// and give them a `ThinkingCapabilities` row after checking the docs.
enum EnhancementModelCatalog {
    /// Providers whose model row is `CatalogModelPicker`.
    static let providers: [AIProvider] = [.anthropic, .openAI]

    struct Price: Equatable, Comparable, Sendable {
        let input: Double
        let output: Double

        /// Output first: an enhancement reply is about as long as its transcript, and output costs more.
        static func < (lhs: Price, rhs: Price) -> Bool {
            (lhs.output, lhs.input) < (rhs.output, rhs.input)
        }

        var label: String {
            "\(Self.format(input)) / \(Self.format(output))"
        }

        private static func format(_ value: Double) -> String {
            value < 1 || value.rounded() != value ? String(format: "$%.2f", value) : String(format: "$%.0f", value)
        }
    }

    struct Model: Equatable, Sendable {
        let provider: AIProvider
        let id: String
        let name: String
        let price: Price
    }

    /// The current lineup, cheapest first.
    static let current: [Model] = [
        Model(provider: .anthropic, id: "claude-haiku-5-5", name: "Claude Haiku 5.5", price: Price(input: 0.10, output: 0.50)),
        Model(provider: .anthropic, id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", price: Price(input: 2, output: 10)),
        Model(provider: .anthropic, id: "claude-opus-5-5", name: "Claude Opus 5.5", price: Price(input: 4, output: 20)),
        Model(provider: .anthropic, id: "claude-fable-5-2", name: "Claude Fable 5.2", price: Price(input: 8, output: 40)),
        Model(provider: .openAI, id: "gpt-6-luna", name: "GPT-6 Luna", price: Price(input: 0.10, output: 0.50)),
        Model(provider: .openAI, id: "gpt-6.1-terra", name: "GPT-6.1 Terra", price: Price(input: 1, output: 5)),
        Model(provider: .openAI, id: "gpt-6.2-sol", name: "GPT-6.2 Sol", price: Price(input: 2, output: 10)),
        Model(provider: .openAI, id: "gpt-6.3-astra", name: "GPT-6.3 Astra", price: Price(input: 8, output: 40)),
    ].sorted { $0.price < $1.price }  // Stable: ties keep Anthropic first.

    /// Prices of models outside the current lineup. Claude Haiku 5.5's is for prompts up to 100,000 tokens.
    static let prices: [String: Price] = [
        // Anthropic
        "claude-mythos-5-2": Price(input: 8, output: 40),
        "claude-fable-5-1": Price(input: 10, output: 50),
        "claude-mythos-5-1": Price(input: 10, output: 50),
        "claude-fable-5": Price(input: 10, output: 50),
        "claude-mythos-5": Price(input: 10, output: 50),
        "claude-opus-5": Price(input: 5, output: 25),
        "claude-opus-4-8": Price(input: 5, output: 25),
        "claude-opus-4-7": Price(input: 5, output: 25),
        "claude-opus-4-6": Price(input: 5, output: 25),
        "claude-opus-4-5": Price(input: 5, output: 25),
        "claude-sonnet-5": Price(input: 2, output: 10),
        "claude-sonnet-4-6": Price(input: 3, output: 15),
        "claude-haiku-4-5": Price(input: 1, output: 5),
        // OpenAI
        "gpt-6-astra": Price(input: 10, output: 50),
        "gpt-6.2-astra": Price(input: 8, output: 40),
        "gpt-6.1-sol": Price(input: 2, output: 10),
        "gpt-6-sol": Price(input: 2, output: 10),
        "gpt-5.6-sol": Price(input: 5, output: 30),
        "gpt-5.6-terra": Price(input: 2, output: 12),
        "gpt-5.6-luna": Price(input: 0.20, output: 1.20),
        "gpt-5.5": Price(input: 5, output: 30),
        "gpt-5.4": Price(input: 2.50, output: 15),
        "gpt-5.4-mini": Price(input: 0.75, output: 4.50),
        "gpt-5.4-nano": Price(input: 0.20, output: 1.25),
        "gpt-4.1": Price(input: 2, output: 8),
        "gpt-4.1-mini": Price(input: 0.40, output: 1.60),
    ]

    static func currentModels(for providers: [AIProvider]) -> [Model] {
        current.filter { providers.contains($0.provider) }
    }

    static func isCurrent(_ id: String, provider: AIProvider) -> Bool {
        current.contains { $0.provider == provider && $0.id == id }
    }

    static func price(of id: String) -> Price? {
        if let model = current.first(where: { $0.id == id }) {
            return model.price
        }
        return prices[id] ?? prices[undated(id)]
    }

    /// A dated snapshot's alias: `claude-haiku-4-5-20251001` → `claude-haiku-4-5`, `gpt-4.1-2025-04-14` → `gpt-4.1`.
    static func undated(_ id: String) -> String {
        id.replacingOccurrences(of: #"-(\d{8}|\d{4}-\d{2}-\d{2})$"#, with: "", options: .regularExpression)
    }

    /// The models that aren't current, cheapest first; models without a known price keep their order at the end.
    static func others(_ models: [ProviderModelList.Model], provider: AIProvider) -> [ProviderModelList.Model] {
        let rest = models.filter { !isCurrent($0.id, provider: provider) }
        let priced = rest.compactMap { model in price(of: model.id).map { (model, $0) } }
        // Swift's sort is stable, so equal prices keep the provider's order (newest first).
        return priced.sorted { $0.1 < $1.1 }.map(\.0) + rest.filter { price(of: $0.id) == nil }
    }
}
