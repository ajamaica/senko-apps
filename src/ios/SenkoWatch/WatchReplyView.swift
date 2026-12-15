import SwiftUI

/// A reply as the iPhone laid it out: formatted text and compact cards.
struct WatchReplyView: View {
    let blocks: [SenkoWatchProtocol.Block]
    /// Sends a card's choice as a follow-up. nil while a choice cannot be sent.
    var send: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                WatchBlockView(block: block, send: send)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .privacySensitive()
    }
}

private struct WatchBlockView: View {
    let block: SenkoWatchProtocol.Block
    let send: ((String) -> Void)?

    var body: some View {
        switch block.kind {
        case .text:
            Text(styled(size: 16, style: .body))
                .foregroundStyle(WatchStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
        case .heading:
            Text(styled(size: 17, style: .headline, heavy: true))
                .foregroundStyle(WatchStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
        case .item:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                marker
                Text(styled(size: 16, style: .body))
                    .foregroundStyle(WatchStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.leading, CGFloat(block.indent ?? 0) * 10)
            .accessibilityElement(children: .combine)
        case .quote:
            Text(styled(size: 15, style: .callout))
                .foregroundStyle(WatchStyle.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 8)
                .overlay(alignment: .leading) {
                    Capsule().fill(WatchStyle.raised).frame(width: 3)
                }
        case .code:
            Text(verbatim: block.code ?? "")
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(WatchStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(WatchStyle.surface, in: RoundedRectangle(cornerRadius: 10))
        case .rule:
            Rectangle().fill(WatchStyle.raised).frame(height: 1).padding(.vertical, 2)
                .accessibilityHidden(true)
        case .card:
            if let card = block.card { WatchCardView(card: card, send: send) }
        }
    }

    @ViewBuilder private var marker: some View {
        if let done = block.done {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .font(.footnote)
                .foregroundStyle(done ? WatchStyle.ember : WatchStyle.mutedInk)
                .accessibilityLabel(done ? "Done" : "Not done")
        } else {
            Text(verbatim: block.marker ?? "•")
                .font(WatchStyle.font(16, relativeTo: .body))
                .foregroundStyle(WatchStyle.mutedInk)
        }
    }

    private func styled(size: CGFloat, style: Font.TextStyle, heavy: Bool = false) -> AttributedString {
        var out = AttributedString()
        for span in block.spans ?? [] {
            let bits = span.style ?? 0
            var part = AttributedString(span.text)
            if bits & SenkoWatchProtocol.Span.code != 0 {
                part.font = .system(size: size - 2, design: .monospaced)
            } else {
                let bold = heavy || bits & SenkoWatchProtocol.Span.bold != 0
                let font = WatchStyle.font(size, bold ? .bold : .regular, relativeTo: style)
                part.font = bits & SenkoWatchProtocol.Span.italic != 0 ? font.italic() : font
            }
            if bits & SenkoWatchProtocol.Span.strike != 0 { part.strikethroughStyle = .single }
            // A link cannot be opened from here; the colour says there is one in the chat.
            if bits & SenkoWatchProtocol.Span.link != 0 { part.foregroundColor = WatchStyle.ember }
            out += part
        }
        return out
    }
}

private struct WatchCardView: View {
    let card: SenkoWatchProtocol.Card
    let send: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !card.label.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: card.icon).accessibilityHidden(true)
                    Text(card.label)
                    Spacer(minLength: 0)
                }
                .font(WatchStyle.font(12, .medium, relativeTo: .caption2))
                .foregroundStyle(WatchStyle.ember)
            }
            if let title = card.title {
                Text(title)
                    .font(WatchStyle.font(15, .medium, relativeTo: .headline))
                    .foregroundStyle(WatchStyle.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let value = card.value {
                Text(value)
                    .font(WatchStyle.font(22, .medium, relativeTo: .title3))
                    .foregroundStyle(WatchStyle.ink)
                    .minimumScaleFactor(0.7)
                    .lineLimit(2)
            }
            if let target = card.target { WatchCountdown(target: target) }
            if let detail = card.detail {
                Text(detail)
                    .font(WatchStyle.font(13, relativeTo: .footnote))
                    .foregroundStyle(WatchStyle.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array((card.rows ?? []).enumerated()), id: \.offset) { _, row in
                WatchCardRow(row: row, send: send)
            }
            if let note = card.note {
                Text(note)
                    .font(WatchStyle.font(12, relativeTo: .caption2))
                    .foregroundStyle(WatchStyle.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(WatchStyle.surface, in: RoundedRectangle(cornerRadius: WatchStyle.corner))
        .accessibilityElement(children: .contain)
    }
}

/// The time left, kept current by the system. Once the moment has passed it says so.
private struct WatchCountdown: View {
    let target: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Group {
                if target > context.date {
                    Text(target, style: .relative)
                } else {
                    Text("Time’s up")
                }
            }
            .font(WatchStyle.font(22, .medium, relativeTo: .title3))
            .foregroundStyle(WatchStyle.ink)
            .minimumScaleFactor(0.7)
            .lineLimit(1)
        }
    }
}

private struct WatchCardRow: View {
    let row: SenkoWatchProtocol.Row
    let send: ((String) -> Void)?

    var body: some View {
        if let prompt = row.send {
            Button { send?(prompt) } label: {
                HStack(spacing: 6) {
                    Text(row.label)
                        .font(WatchStyle.font(14, .medium, relativeTo: .callout))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.circle.fill").accessibilityHidden(true)
                }
                .foregroundStyle(WatchStyle.ink)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .padding(.horizontal, 10)
                .background(WatchStyle.raised, in: RoundedRectangle(cornerRadius: 12))
                .contentShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(send == nil)
            .opacity(send == nil ? 0.55 : 1)
            .accessibilityHint("Review before sending to your iPhone.")
        } else if let done = row.done {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.footnote)
                    .foregroundStyle(done ? WatchStyle.ember : WatchStyle.mutedInk)
                    .accessibilityLabel(done ? "Done" : "Not done")
                label(muted: done)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        } else if let zone = row.zone.flatMap(TimeZone.init(identifier:)) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                label(muted: true)
                Spacer(minLength: 4)
                TimelineView(.everyMinute) { context in
                    Text(context.date, format: Date.FormatStyle(time: .shortened, timeZone: zone))
                        .font(WatchStyle.font(15, .medium, relativeTo: .callout))
                        .foregroundStyle(WatchStyle.ink)
                }
            }
            .accessibilityElement(children: .combine)
        } else if let value = row.value {
            // Side by side only when both are short; an address or an event title needs the width.
            if row.label.count + value.count <= 20 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    label(muted: true)
                    Spacer(minLength: 4)
                    self.value(value)
                }
                .accessibilityElement(children: .combine)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    label(muted: false)
                    self.value(value, muted: true)
                }
                .accessibilityElement(children: .combine)
            }
        } else {
            label(muted: false)
        }
    }

    private func label(muted: Bool) -> some View {
        Text(row.label)
            .font(WatchStyle.font(14, relativeTo: .callout))
            .foregroundStyle(muted ? WatchStyle.mutedInk : WatchStyle.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func value(_ text: String, muted: Bool = false) -> some View {
        Text(text)
            .font(WatchStyle.font(muted ? 13 : 14, muted ? .regular : .medium, relativeTo: .callout))
            .foregroundStyle(muted ? WatchStyle.mutedInk : WatchStyle.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
