import Foundation

/// Fork: which thinking level each enhancement ran with, for the history page.
/// Stored in `fork-thinking-history.json` in the data folder (see `EnhancementRecordStore`).
final class ThinkingHistory: Sendable {
    struct Record: EnhancementRecord, Equatable {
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

    private let store: EnhancementRecordStore<Record>

    init(fileURL: URL) {
        store = EnhancementRecordStore(fileURL: fileURL, maxRecords: Self.maxRecords)
    }

    func save(_ record: Record, text: String, systemMessage: String?, userMessage: String?) {
        store.save(record, text: text, systemMessage: systemMessage, userMessage: userMessage)
    }

    func record(text: String?, systemMessage: String?, userMessage: String?) -> Record? {
        store.record(text: text, systemMessage: systemMessage, userMessage: userMessage)
    }

    func record(for transcription: Transcription) -> Record? {
        store.record(for: transcription)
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

    static func key(text: String, systemMessage: String?, userMessage: String?) -> String {
        EnhancementRecordStore<Record>.key(text: text, systemMessage: systemMessage, userMessage: userMessage)
    }
}
