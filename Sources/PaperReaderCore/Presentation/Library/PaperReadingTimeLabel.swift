import SwiftUI

struct PaperReadingTimeLabel: View {
    let paper: Paper
    let tokens: ThemeTokens
    @EnvironmentObject private var tracker: ReadingTimeTracker

    var body: some View {
        let seconds = max(paper.readingTime, tracker.totals[paper.id] ?? 0)
        let value = ReadingTimeFormatter.string(seconds)
        HStack(spacing: PaperSpacing.xs) {
            Image(systemName: "clock")
            Text(value)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(tokens.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("累计阅读时长")
        .accessibilityValue(value)
        .help("累计阅读 \(value)")
    }
}

package enum ReadingTimeFormatter {
    package static func string(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int(seconds / 60))
        if minutes < 60 { return "\(minutes)分" }
        return "\(minutes / 60)小时\(minutes % 60)分"
    }
}
