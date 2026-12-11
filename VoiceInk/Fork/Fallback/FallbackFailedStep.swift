import SwiftUI

/// Fork: the history detail's step for the mode's model when it failed and the fallback wrote the text,
/// shown right above "Enhanced" (hook in `HistoryTranscriptDetail.body`). It names the failed model, how long
/// it ran, its thinking level, and why it failed; the Enhanced step below shows the fallback's own model and time.
/// Shows nothing for enhancements that didn't fall back.
struct FallbackFailedStep: View {
    let transcription: Transcription

    var body: some View {
        if let record = FallbackHistory.shared.record(for: transcription) {
            JournalStep(
                tint: AppTheme.Status.warningStrong,
                title: "Model failed",
                detail: FallbackHistory.failedDetail(for: record),
                isLast: false
            ) {
                EmptyView()
            } content: {
                Text(verbatim: record.failure)
                    .font(.callout)
                    .foregroundStyle(AppTheme.Text.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
