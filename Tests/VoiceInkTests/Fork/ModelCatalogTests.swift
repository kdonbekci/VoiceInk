import Foundation
import Testing
@testable import VoiceInk

// Fork: the Anthropic and OpenAI model menu (VoiceInk/Fork/Models).

struct EnhancementModelCatalogTests {
    @Test func currentModelsAreCheapestFirstAcrossProviders() {
        let ids = EnhancementModelCatalog.current.map(\.id)
        #expect(ids == [
            "claude-haiku-5-5", "gpt-6-luna", "gpt-6.1-terra", "claude-sonnet-5-5", "gpt-6.2-sol", "claude-opus-5-5",
            "claude-fable-5-2", "gpt-6.3-astra",
        ])
        #expect(EnhancementModelCatalog.currentModels(for: [.openAI]).allSatisfy { $0.provider == .openAI })
    }

    @Test func everyCurrentModelHasAThinkingRow() {
        for model in EnhancementModelCatalog.current {
            #expect(!ThinkingCapabilities.levels(provider: model.provider, model: model.id).isEmpty, "\(model.id)")
        }
    }

    @Test func pricesMatchDatedSnapshotsAndFormat() throws {
        #expect(EnhancementModelCatalog.price(of: "claude-haiku-4-5-20251001") == .init(input: 1, output: 5))
        #expect(EnhancementModelCatalog.price(of: "gpt-4.1-2025-04-14") == .init(input: 2, output: 8))
        #expect(EnhancementModelCatalog.price(of: "gpt-5.2") == nil)
        #expect(try #require(EnhancementModelCatalog.price(of: "gpt-5.4")).label == "$2.50 / $15")
        #expect(try #require(EnhancementModelCatalog.price(of: "claude-haiku-5-5")).label == "$0.10 / $0.50")
    }

    @Test func otherModelsLeaveOutCurrentAndSortPricedFirst() {
        let listed = ["gpt-6.3-astra", "gpt-5.2", "gpt-5.5", "gpt-6-luna", "gpt-4.1-mini", "gpt-5.1"].map {
            ProviderModelList.Model(id: $0, name: nil, isDeprecated: false)
        }
        let others = EnhancementModelCatalog.others(listed, provider: .openAI).map(\.id)
        #expect(others == ["gpt-4.1-mini", "gpt-5.5", "gpt-5.2", "gpt-5.1"])
    }

    @Test func openAIListKeepsChatModelsOnly() {
        let ids: Set<String> = [
            "gpt-6.2-sol", "gpt-4.1", "gpt-4.1-2025-04-14", "gpt-4o-2024-05-13", "o4-mini", "gpt-5.5-pro",
            "gpt-6-cyber", "gpt-realtime", "gpt-4o-mini-tts", "gpt-image-2", "text-embedding-3-large", "whisper-1",
            "gpt-5.3-codex", "omni-moderation-latest",
        ]
        let kept = ids.filter { ProviderModelList.isOpenAIChatModel($0, among: ids) }
        #expect(kept == ["gpt-6.2-sol", "gpt-4.1", "gpt-4o-2024-05-13", "o4-mini"])
    }
}
