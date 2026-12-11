import Foundation

/// Fork: which enhancements the fallback model wrote, for the history page.
///
/// Upstream's callers store the mode's model as the transcription's enhancement model before the request
/// runs, so when the fallback wrote the text, history would name the wrong model. A record here says which
/// one did, and why the mode's model was passed over. Only enhancements that fell back have a record.
/// Stored in `fork-fallback-history.json` in the data folder (see `EnhancementRecordStore`).
enum FallbackHistory {
    struct Record: EnhancementRecord, Equatable {
        /// The mode's provider and model, which failed.
        let failedProvider: String
        let failedModel: String
        /// Why it failed, shortened.
        let failure: String
        /// The fallback's provider and model, which wrote the text.
        let provider: String
        let model: String
        let date: Date
        /// How long the mode's model ran before failing, and the level it ran at. Nil in older records.
        var failedDuration: TimeInterval? = nil
        var failedThinking: ThinkingHistory.Record? = nil
        /// How long the fallback took to write the text. Nil in older records.
        var duration: TimeInterval? = nil
    }

    static let shared = EnhancementRecordStore<Record>(
        fileURL: AppDirectories.data.appendingPathComponent("fork-fallback-history.json"), maxRecords: 2000)

    /// Value for the "Fallback" row of the history info popover (hook in `HistoryInfoPopover.detailItems`).
    static func title(for transcription: Transcription) -> String? {
        shared.record(for: transcription).map(title(for:))
    }

    // MARK: - Enhanced step (hooks in `HistoryJournalDetailView.enhancedStep`)

    /// Marks the enhanced step's detail line when the fallback wrote the text.
    static func detail(for transcription: Transcription) -> String? {
        shared.record(for: transcription).map { _ in String(localized: "Fallback") }
    }

    /// The model that wrote the text, in place of the mode's model upstream stored.
    static func model(for transcription: Transcription) -> String? {
        shared.record(for: transcription)?.model
    }

    /// The fallback's own time, in place of upstream's, which also counts the failed attempt.
    static func duration(for transcription: Transcription) -> String? {
        shared.record(for: transcription)?.duration?.formatTiming()
    }

    /// The failed attempt's detail line: its model, how long it ran, and its thinking level.
    static func failedDetail(for record: Record) -> String {
        [
            record.failedModel,
            record.failedDuration?.formatTiming(),
            record.failedThinking.map { String(localized: "Thinking: \(ThinkingHistory.title(for: $0))") },
        ]
        .compactMap { $0 }
        .filter { !$0.isEmpty }
        .joined(separator: " · ")
    }

    static func title(for record: Record) -> String {
        String(
            localized:
                "\(record.model) (\(record.provider)), after \(record.failedModel) failed: \(record.failure)")
    }

    /// Error descriptions can carry a whole HTTP response body.
    static func shortened(_ failure: String, limit: Int = 160) -> String {
        let oneLine = failure.split(whereSeparator: \.isNewline).joined(separator: " ")
        guard oneLine.count > limit else { return oneLine }
        return String(oneLine.prefix(limit - 1)) + "…"
    }
}
