import SwiftUI

/// Fork: the history detail's steps for the models that failed before a fallback wrote the text, shown right
/// above "Enhanced" (hook in `HistoryTranscriptDetail.body`), one per model in the order tried. Each names the
/// model, how long it ran, its thinking level, and why it failed; the Enhanced step below shows the fallback's
/// own model and time. Shows nothing for enhancements that didn't fall back.
struct FallbackFailedStep: View {
    let transcription: Transcription

    var body: some View {
        if let record = FallbackHistory.shared.record(for: transcription) {
            ForEach(Array(record.allFailures.enumerated()), id: \.offset) { _, failure in
                JournalStep(
                    tint: AppTheme.Status.warningStrong,
                    title: "Model failed",
                    detail: FallbackHistory.failedDetail(for: failure),
                    isLast: false
                ) {
                    EmptyView()
                } content: {
                    Text(verbatim: failure.failure)
                        .font(.callout)
                        .foregroundStyle(AppTheme.Text.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
