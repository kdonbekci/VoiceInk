import Foundation

/// Fork: the models each catalog provider's API offers this key (`GET /v1/models`), for the "Other models"
/// sections of `CatalogModelPicker`. Kept in UserDefaults (`fork.providerModels.<provider>`) so the list is
/// there at the next launch, and refreshed when the picker shows a list older than a day.
@MainActor
final class ProviderModelList: ObservableObject {
    static let shared = ProviderModelList()

    struct Model: Codable, Equatable, Hashable, Sendable {
        let id: String
        /// The provider's own name for it (Anthropic sends one), if any.
        let name: String?
        let isDeprecated: Bool
    }

    private struct Stored: Codable {
        let date: Date
        let models: [Model]
    }

    @Published private(set) var models: [AIProvider: [Model]] = [:]
    @Published private(set) var loading: Set<AIProvider> = []
    @Published private(set) var errors: [AIProvider: String] = [:]

    private var fetchedAt: [AIProvider: Date] = [:]
    private static let keyPrefix = "fork.providerModels."
    private static let maxAge: TimeInterval = 24 * 60 * 60

    private init() {
        for provider in EnhancementModelCatalog.providers {
            guard let data = UserDefaults.standard.data(forKey: Self.keyPrefix + provider.rawValue),
                let stored = try? JSONDecoder().decode(Stored.self, from: data)
            else { continue }
            models[provider] = stored.models
            fetchedAt[provider] = stored.date
        }
    }

    func refreshIfStale(_ provider: AIProvider) {
        guard let date = fetchedAt[provider], Date().timeIntervalSince(date) < Self.maxAge else {
            Task { await refresh(provider) }
            return
        }
    }

    func refresh(_ provider: AIProvider) async {
        guard EnhancementModelCatalog.providers.contains(provider), !loading.contains(provider),
            let key = APIKeyManager.shared.getAPIKey(forProvider: provider.rawValue)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !key.isEmpty
        else { return }

        loading.insert(provider)
        defer { loading.remove(provider) }
        do {
            let fetched = provider == .anthropic ? try await Self.anthropicModels(key: key) : try await Self.openAIModels(key: key)
            models[provider] = fetched
            errors[provider] = nil
            let now = Date()
            fetchedAt[provider] = now
            if let data = try? JSONEncoder().encode(Stored(date: now, models: fetched)) {
                UserDefaults.standard.set(data, forKey: Self.keyPrefix + provider.rawValue)
            }
        } catch {
            errors[provider] = error.localizedDescription
        }
    }

    // MARK: - Anthropic

    private struct AnthropicPage: Decodable {
        struct Entry: Decodable {
            let id: String
            let display_name: String?
            let lifecycle: String?
        }
        let data: [Entry]
        let has_more: Bool?
        let last_id: String?
    }

    /// Active and deprecated models (the endpoint's default), newest first.
    private static func anthropicModels(key: String) async throws -> [Model] {
        var result: [Model] = []
        var after: String?
        repeat {
            var components = URLComponents(string: "https://api.anthropic.com/v1/models")!
            components.queryItems = [URLQueryItem(name: "limit", value: "1000")]
                + (after.map { [URLQueryItem(name: "after_id", value: $0)] } ?? [])
            var request = URLRequest(url: components.url!)
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            let page = try JSONDecoder().decode(AnthropicPage.self, from: try await fetch(request))
            result += page.data.map { Model(id: $0.id, name: $0.display_name, isDeprecated: $0.lifecycle == "deprecated") }
            after = page.has_more == true ? page.last_id : nil
        } while after != nil && result.count < 5000
        return result
    }

    // MARK: - OpenAI

    private struct OpenAIPage: Decodable {
        struct Entry: Decodable {
            let id: String
            let created: Int?
        }
        let data: [Entry]
    }

    /// Text models that answer on Chat Completions, newest first. OpenAI lists every model the key can use
    /// (audio, images, embeddings, moderation…) with no type field, so they're told apart by ID.
    private static func openAIModels(key: String) async throws -> [Model] {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let page = try JSONDecoder().decode(OpenAIPage.self, from: try await fetch(request))
        let ids = Set(page.data.map(\.id))
        return page.data
            .filter { isOpenAIChatModel($0.id, among: ids) }
            .sorted { ($0.created ?? 0, $1.id) > ($1.created ?? 0, $0.id) }
            .map { Model(id: $0.id, name: nil, isDeprecated: false) }
    }

    /// GPT and o-series chat models, without dated snapshots whose alias is also listed. Pro, Codex and
    /// deep-research models are Responses-only, and the rest of the excluded names aren't chat models.
    nonisolated static func isOpenAIChatModel(_ id: String, among ids: Set<String>) -> Bool {
        guard id.hasPrefix("gpt-") || id.range(of: #"^o\d"#, options: .regularExpression) != nil else { return false }
        let excluded = [
            "audio", "realtime", "tts", "transcribe", "image", "search", "embedding", "instruct", "moderation",
            "codex", "cyber", "-pro", "deep-research", "computer-use", "chat-latest",
        ]
        guard !excluded.contains(where: id.contains) else { return false }
        let alias = EnhancementModelCatalog.undated(id)
        return alias == id || !ids.contains(alias)
    }

    // MARK: - Request

    private static func fetch(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 15
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw FetchError(statusCode: http.statusCode)
        }
        return data
    }

    struct FetchError: LocalizedError {
        let statusCode: Int
        var errorDescription: String? {
            statusCode == 401 ? String(localized: "The API key was rejected.") : String(localized: "HTTP \(statusCode)")
        }
    }
}
