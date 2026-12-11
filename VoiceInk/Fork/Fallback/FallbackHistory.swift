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
    }

    static let shared = EnhancementRecordStore<Record>(
        fileURL: AppDirectories.data.appendingPathComponent("fork-fallback-history.json"), maxRecords: 2000)

    /// Value for the "Fallback" row of the history info popover (hook in `HistoryInfoPopover.detailItems`).
    static func title(for transcription: Transcription) -> String? {
        shared.record(for: transcription).map(title(for:))
    }

    /// Part of the enhanced step's detail line (hook in `HistoryJournalDetailView.enhancedStep`).
    static func detail(for transcription: Transcription) -> String? {
        shared.record(for: transcription).map { String(localized: "Fallback: \($0.model)") }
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
