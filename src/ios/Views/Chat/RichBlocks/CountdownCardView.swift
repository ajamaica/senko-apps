import SwiftUI
import UIKit

/// Inline ```countdown card. Contract: src/shared/blocks/countdown/README.md.
final class CountdownAttachment: HostedCardAttachment {
    let block: CountdownBlock

    init(block: CountdownBlock) {
        self.block = block
        super.init(language: CountdownBlockRenderer.language, cardHeight: CountdownCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(CountdownCardView(block: block))
    }
}

enum CountdownBlockRenderer: RichBlockRenderer {
    static let language = CountdownBlock.language
    static let maxBytes = CountdownBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        CountdownBlock.parse(body).map(CountdownAttachment.init(block:))
    }
}

/// Display logic of the countdown card, kept free of views so it can be tested (Android: CountdownCardModel).
enum CountdownCardModel {
    /// 12 vertical padding + 24 header + 44 remaining + 18 target line, plus 18 for a note.
    static func cardHeight(for block: CountdownBlock) -> CGFloat {
        12 + 24 + 44 + 18 + (block.note != nil ? 18 : 0)
    }

    /// Contract "Remaining time": nil once finished (`ceil(ms / 1000) ≤ 0`).
    static func remainingText(milliseconds ms: Int64) -> String? {
        guard ms > 0 else { return nil }
        let s = (ms + 999) / 1000
        let d = s / 86_400, h = s % 86_400 / 3600, m = s % 3600 / 60, sec = s % 60
        func pad(_ v: Int64) -> String { v < 10 ? "0\(v)" : "\(v)" }
        if s >= 86_400 { return "\(d)d \(h)h \(m)m" }
        if s >= 3600 { return "\(h)h \(pad(m))m \(pad(sec))s" }
        if s >= 60 { return "\(m)m \(pad(sec))s" }
        return "\(s)s"
    }

    static func remainingText(_ block: CountdownBlock, now: Date) -> String? {
        remainingText(milliseconds: Int64(((block.target.timeIntervalSince1970 - now.timeIntervalSince1970) * 1000).rounded(.down)))
    }

    /// Large text: the remaining time, or "Started" / "Time's up" once finished.
    static func headline(_ block: CountdownBlock, now: Date) -> String {
        remainingText(block, now: now) ?? (block.kind == .timer ? AppLocalized("Time's up") : AppLocalized("Started"))
    }

    /// The target as a date (day targets) or a date and time.
    static func targetText(_ block: CountdownBlock, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        block.target.formatted(Date.FormatStyle(date: .abbreviated, time: block.targetIsDay ? .omitted : .shortened,
                                                locale: locale, timeZone: timeZone))
    }
}

struct CountdownCardView: View {
    let block: CountdownBlock

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: block.kind == .timer ? "timer" : "calendar").foregroundStyle(SenkoColor.secondary)
                Text(block.title).senkoType(.body, emphasis: true).lineLimit(1)
            }
            .frame(height: 24)
            // Redraws only while the card is on screen; the text stops changing once finished.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(CountdownCardModel.headline(block, now: context.date))
                    .senkoType(.display, emphasis: true).monospacedDigit()
                    .lineLimit(1)
                    .senkoFit(.strong)
            }
            .frame(height: 44, alignment: .leading)
            Text(CountdownCardModel.targetText(block)).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                .frame(height: 18)
            if let note = block.note {
                Text(note).senkoType(.caption).lineLimit(1).frame(height: 18)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .accessibilityElement(children: .combine)
    }
}
