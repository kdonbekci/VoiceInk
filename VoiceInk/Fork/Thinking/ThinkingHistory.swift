import CryptoKit
import Foundation
import Synchronization

/// Fork: which thinking level each enhancement ran with, for the history page.
///
/// Upstream's `Transcription` model is off limits (its migrations would later run against the fork's
/// store), so records live in a fork-owned file and are found again by a hash of what every enhancement
/// caller stores on the transcription: the enhanced text and the AI request's two messages.
/// Records only exist for enhancements made after this was added; older entries show nothing.
final class ThinkingHistory: Sendable {
    struct Record: Codable, Equatable, Sendable {
        /// The mode's level when the enhancement ran; nil when it was left at "Default".
        let level: ThinkingLevel?
        /// Whether a request carried that level. False when the provider or model doesn't take it.
        let applied: Bool
        let date: Date
    }

    static let shared = ThinkingHistory(
        fileURL: AppDirectories.data.appendingPathComponent("fork-thinking-history.json"))

    /// Oldest records are dropped past this; a record is about 100 bytes.
    static let maxRecords = 2000

    private let fileURL: URL
    private let records = Mutex<[String: Record]?>(nil)
    /// The latest records not yet written; a queued write takes whatever is newest.
    private let unwritten = Mutex<[String: Record]?>(nil)
    private let writeQueue = DispatchQueue(label: "design.wiggle.VoiceInk.thinking-history", qos: .utility)

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    // MARK: - Recording

    func save(_ record: Record, text: String, systemMessage: String?, userMessage: String?) {
        let key = Self.key(text: text, systemMessage: systemMessage, userMessage: userMessage)
        let snapshot = records.withLock { cached -> [String: Record] in
            var all = cached ?? load()
            all[key] = record
            if all.count > Self.maxRecords {
                let oldest = all.sorted { $0.value.date < $1.value.date }.prefix(all.count - Self.maxRecords)
                for (key, _) in oldest { all.removeValue(forKey: key) }
            }
            cached = all
            return all
        }
        let needsWrite = unwritten.withLock { pending in
            defer { pending = snapshot }
            return pending == nil
        }
        guard needsWrite else { return }
        writeQueue.async { [self] in
            guard let latest = unwritten.withLock({ pending in defer { pending = nil }; return pending }),
                let data = try? JSONEncoder().encode(latest)
            else { return }
            try? FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: - Lookup

    func record(text: String?, systemMessage: String?, userMessage: String?) -> Record? {
        guard let text, !text.isEmpty else { return nil }
        let key = Self.key(text: text, systemMessage: systemMessage, userMessage: userMessage)
        return records.withLock { cached in
            if cached == nil { cached = load() }
            return cached?[key]
        }
    }

    func record(for transcription: Transcription) -> Record? {
        record(
            text: transcription.enhancedText, systemMessage: transcription.aiRequestSystemMessage,
            userMessage: transcription.aiRequestUserMessage)
    }

    /// Value for the "Thinking" row of the history info popover (hook in `HistoryInfoPopover.detailItems`).
    func title(for transcription: Transcription) -> String? {
        record(for: transcription).map(Self.title(for:))
    }

    /// Part of the enhanced step's detail line (hook in `HistoryJournalDetailView.enhancedStep`).
    func detail(for transcription: Transcription) -> String? {
        title(for: transcription).map { String(localized: "Thinking: \($0)") }
    }

    static func title(for record: Record) -> String {
        guard let level = record.level else { return String(localized: "Default") }
        if record.applied { return level.title }
        return String(localized: "Default (\(level.title) not supported by this model)")
    }

    // MARK: - Storage

    static func key(text: String, systemMessage: String?, userMessage: String?) -> String {
        // JSON keeps the three parts apart, so no text can pass for another split of the same characters.
        let parts = (try? JSONEncoder().encode([text, systemMessage ?? "", userMessage ?? ""])) ?? Data()
        return SHA256.hash(data: parts).map { String(format: "%02x", $0) }.joined()
    }

    private func load() -> [String: Record] {
        guard let data = try? Data(contentsOf: fileURL),
            let decoded = try? JSONDecoder().decode([String: Record].self, from: data)
        else { return [:] }
        return decoded
    }
}
