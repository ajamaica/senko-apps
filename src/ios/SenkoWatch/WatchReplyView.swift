import SwiftUI

/// A reply as the iPhone laid it out: formatted text and compact cards.
struct WatchReplyView: View {
    let blocks: [SenkoWatchProtocol.Block]
    /// Sends a card's choice as a follow-up. nil while a choice cannot be sent.
    var send: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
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
            Text(styled(.body))
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        case .heading:
            Text(styled(.headline, heavy: true))
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, SenkoSpace.s2)
                .accessibilityAddTraits(.isHeader)
        case .item:
            HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s6) {
                marker
                Text(styled(.body))
                    .foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: SenkoSpace.s0)
            }
            .padding(.leading, CGFloat(block.indent ?? 0) * SenkoSpace.s10)
            .accessibilityElement(children: .combine)
        case .quote:
            Text(styled(.body))
                .foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, SenkoSpace.s8)
                .overlay(alignment: .leading) {
                    Capsule().fill(SenkoColor.raised).frame(width: SenkoBorder.strong)
                }
        case .code:
            Text(verbatim: block.code ?? "")
                .senkoMono(.footnote)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .senkoWatchCard(radius: SenkoRadius.sm, padding: SenkoSpace.s8)
        case .rule:
            Rectangle().fill(SenkoColor.raised).frame(height: SenkoBorder.regular).padding(.vertical, SenkoSpace.s2)
                .accessibilityHidden(true)
        case .card:
            if let card = block.card { WatchCardView(card: card, send: send) }
        }
    }

    @ViewBuilder private var marker: some View {
        if let done = block.done {
            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                .senkoType(.footnote)
                .foregroundStyle(done ? SenkoColor.ember : SenkoColor.secondary)
                .accessibilityLabel(done ? "Done" : "Not done")
        } else {
            Text(verbatim: block.marker ?? "•")
                .senkoType(.body)
                .foregroundStyle(SenkoColor.secondary)
        }
    }

    private func styled(_ role: SenkoType, heavy: Bool = false) -> AttributedString {
        var out = AttributedString()
        for span in block.spans ?? [] {
            let bits = span.style ?? 0
            var part = AttributedString(span.text)
            if bits & SenkoWatchProtocol.Span.code != 0 {
                part.font = .system(role.textStyle, design: .monospaced)
            } else {
                let bold = heavy || bits & SenkoWatchProtocol.Span.bold != 0
                let font = role.font(emphasis: bold)
                part.font = bits & SenkoWatchProtocol.Span.italic != 0 ? font.italic() : font
            }
            if bits & SenkoWatchProtocol.Span.strike != 0 { part.strikethroughStyle = .single }
            // A link cannot be opened from here; the colour says there is one in the chat.
            if bits & SenkoWatchProtocol.Span.link != 0 { part.foregroundColor = SenkoColor.ember }
            out += part
        }
        return out
    }
}

private struct WatchCardView: View {
    let card: SenkoWatchProtocol.Card
    let send: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s6) {
            if !card.label.isEmpty {
                HStack(spacing: SenkoSpace.s6) {
                    Image(systemName: card.icon).accessibilityHidden(true)
                    Text(card.label)
                    Spacer(minLength: SenkoSpace.s0)
                }
                .senkoType(.caption, emphasis: true)
                .foregroundStyle(SenkoColor.ember)
            }
            if let title = card.title {
                Text(title)
                    .senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let value = card.value {
                Text(value)
                    .senkoType(.title)
                    .foregroundStyle(SenkoColor.ink)
                    .senkoFit(.strong)
                    .lineLimit(2)
            }
            if let target = card.target { WatchCountdown(target: target) }
            if let detail = card.detail {
                Text(detail)
                    .senkoType(.footnote)
                    .foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array((card.rows ?? []).enumerated()), id: \.offset) { _, row in
                WatchCardRow(row: row, send: send)
            }
            if let note = card.note {
                Text(note)
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .senkoWatchCard()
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
            .senkoType(.title)
            .foregroundStyle(SenkoColor.ink)
            .senkoFit(.strong)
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
                HStack(spacing: SenkoSpace.s6) {
                    Text(row.label)
                        .senkoType(.footnote, emphasis: true)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: SenkoSpace.s0)
                    Image(systemName: "arrow.up.circle.fill").accessibilityHidden(true)
                }
                .foregroundStyle(SenkoColor.ink)
                .frame(maxWidth: .infinity, minHeight: SenkoControl.Action.compactHeight, alignment: .leading)
                .padding(.horizontal, SenkoSpace.s10)
                .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .contentShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
            }
            .buttonStyle(.plain)
            .disabled(send == nil)
            .opacity(send == nil ? SenkoOpacity.disabled : 1)
            .accessibilityHint("Review before sending to your iPhone.")
        } else if let done = row.done {
            HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s6) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .senkoType(.footnote)
                    .foregroundStyle(done ? SenkoColor.ember : SenkoColor.secondary)
                    .accessibilityLabel(done ? "Done" : "Not done")
                label(muted: done)
                Spacer(minLength: SenkoSpace.s0)
            }
            .accessibilityElement(children: .combine)
        } else if let zone = row.zone.flatMap(TimeZone.init(identifier:)) {
            HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s6) {
                label(muted: true)
                Spacer(minLength: SenkoSpace.s4)
                TimelineView(.everyMinute) { context in
                    Text(context.date, format: Date.FormatStyle(time: .shortened, timeZone: zone))
                        .senkoType(.body, emphasis: true)
                        .foregroundStyle(SenkoColor.ink)
                }
            }
            .accessibilityElement(children: .combine)
        } else if let value = row.value {
            // Side by side only when both are short; an address or an event title needs the width.
            if row.label.count + value.count <= 20 {
                HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s6) {
                    label(muted: true)
                    Spacer(minLength: SenkoSpace.s4)
                    self.value(value)
                }
                .accessibilityElement(children: .combine)
            } else {
                VStack(alignment: .leading, spacing: SenkoSpace.s2) {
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
            .senkoType(.footnote)
            .foregroundStyle(muted ? SenkoColor.secondary : SenkoColor.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func value(_ text: String, muted: Bool = false) -> some View {
        Text(text)
            .senkoType(.footnote, emphasis: !muted)
            .foregroundStyle(muted ? SenkoColor.secondary : SenkoColor.ink)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}
