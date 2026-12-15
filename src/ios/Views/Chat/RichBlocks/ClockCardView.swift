import SwiftUI
import UIKit

/// Inline ```clock card. Contract: src/shared/blocks/clock/README.md.
final class ClockAttachment: HostedCardAttachment {
    let block: ClockBlock

    init(block: ClockBlock) {
        self.block = block
        super.init(language: ClockBlockRenderer.language, cardHeight: ClockCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        AnyView(ClockCardView(block: block))
    }
}

enum ClockBlockRenderer: RichBlockRenderer {
    static let language = ClockBlock.language
    static let maxBytes = ClockBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ClockBlock.parse(body).map(ClockAttachment.init(block:))
    }
}

/// Display logic of the clock card, kept free of views so it can be tested (Android: ClockCardModel).
enum ClockCardModel {
    static let titleHeight: CGFloat = 28, rowHeight: CGFloat = 44

    static func cardHeight(for block: ClockBlock) -> CGFloat {
        (block.title != nil ? titleHeight : 0) + rowHeight * CGFloat(block.places.count) + 12
    }

    /// Contract "Offset text": nil for the same offset.
    static func offsetText(minutes: Int) -> String? {
        guard minutes != 0 else { return nil }
        let a = abs(minutes)
        let parts = [a >= 60 ? "\(a / 60)h" : nil, a % 60 != 0 ? "\(a % 60)m" : nil].compactMap { $0 }
        return (minutes > 0 ? "+" : "-") + parts.joined(separator: " ")
    }

    static func offsetMinutes(_ zone: TimeZone, device: TimeZone, now: Date) -> Int {
        (zone.secondsFromGMT(for: now) - device.secondsFromGMT(for: now)) / 60
    }

    /// Calendar date in `zone` minus the date in `device`, at `now` (−1, 0 or +1).
    static func dayDelta(_ zone: TimeZone, device: TimeZone, now: Date) -> Int {
        func dayNumber(_ tz: TimeZone) -> Int {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let c = cal.dateComponents([.year, .month, .day], from: now)
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            let midnight = utc.date(from: DateComponents(year: c.year, month: c.month, day: c.day)) ?? now
            return Int((midnight.timeIntervalSince1970 / 86_400).rounded(.down))
        }
        return dayNumber(zone) - dayNumber(device)
    }

    static func timeText(_ zone: TimeZone, now: Date, locale: Locale = .current) -> String {
        now.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: zone))
    }

    /// "Yesterday" / "Tomorrow" when the day differs, then the offset, joined by " · ".
    static func detail(_ place: ClockPlace, device: TimeZone, now: Date) -> String {
        let zone = place.timeZone(device: device)
        let delta = dayDelta(zone, device: device, now: now)
        let day: String? = delta < 0 ? AppLocalized("Yesterday") : delta > 0 ? AppLocalized("Tomorrow") : nil
        return [day, offsetText(minutes: offsetMinutes(zone, device: device, now: now))].compactMap { $0 }.joined(separator: " · ")
    }
}

struct ClockCardView: View {
    let block: ClockBlock

    var body: some View {
        // Redraws only while the card is on screen.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let device = TimeZone.current
            VStack(alignment: .leading, spacing: 0) {
                if let title = block.title {
                    HStack(spacing: 6) {
                        Image(systemName: "clock").foregroundStyle(SenkoColor.secondary)
                        Text(title).senkoType(.body, emphasis: true).lineLimit(1)
                    }
                    .frame(height: ClockCardModel.titleHeight)
                }
                ForEach(Array(block.places.enumerated()), id: \.offset) { _, place in
                    let detail = ClockCardModel.detail(place, device: device, now: context.date)
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(place.displayLabel ?? AppLocalized("Here")).senkoType(.body).lineLimit(1)
                            if !detail.isEmpty {
                                Text(detail).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(ClockCardModel.timeText(place.timeZone(device: device), now: context.date))
                            .senkoType(.title, emphasis: true).monospacedDigit()
                            .lineLimit(1)
                    }
                    .frame(height: ClockCardModel.rowHeight)
                    .accessibilityElement(children: .combine)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}
