import SwiftUI
import UIKit

/// Inline ```track card. Contract: src/shared/blocks/track/README.md.
final class TrackAttachment: HostedCardAttachment {
    let block: TrackBlock

    init(block: TrackBlock) {
        self.block = block
        super.init(language: TrackBlockRenderer.language, cardHeight: Self.height(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Fixed height from the parsed block; never re-measured.
    static func height(for block: TrackBlock) -> CGFloat {
        TrackCardModel.bodyHeight(for: block) + TrackCardModel.footerHeight
    }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        let actions = cardActions()
        return AnyView(TrackCardView(block: block, actions: actions) { [weak container] in
            container?.presentFullScreen(TrackFullScreenView(block: block, actions: actions))
        })
    }
}

enum TrackBlockRenderer: RichBlockRenderer {
    static let language = "track"
    static let maxBytes = TrackBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        TrackBlock.parse(body).map(TrackAttachment.init(block:))
    }
}

/// Colour role of the status chip (mapped to a concrete colour by the view).
enum TrackStatusRole: Equatable { case active, positive, warning, negative, neutral }

/// Display logic of the track card, kept free of views so it can be tested.
enum TrackCardModel {
    /// 12 vertical padding + 40 header + rows present.
    static func bodyHeight(for block: TrackBlock) -> CGFloat {
        var h: CGFloat = 12 + 40
        if block.route != nil { h += 20 }
        if block.eta != nil { h += 20 }
        if !block.events.isEmpty { h += 38 }
        return h
    }

    /// "As of" + Refresh row (48, the Style button) and the error slot (16).
    static let footerHeight: CGFloat = 64

    static func role(_ status: TrackStatus) -> TrackStatusRole {
        switch status {
        case .delivered, .landed: return .positive
        case .delayed, .exception: return .warning
        case .cancelled: return .negative
        case .unknown: return .neutral
        case .scheduled, .inTransit, .outForDelivery, .departed: return .active
        }
    }

    static func label(_ status: TrackStatus) -> String {
        switch status {
        case .scheduled: return AppLocalized("Scheduled")
        case .inTransit: return AppLocalized("In transit")
        case .outForDelivery: return AppLocalized("Out for delivery")
        case .delivered: return AppLocalized("Delivered")
        case .departed: return AppLocalized("Departed")
        case .landed: return AppLocalized("Landed")
        case .delayed: return AppLocalized("Delayed")
        case .cancelled: return AppLocalized("Cancelled")
        case .exception: return AppLocalized("Exception")
        case .unknown: return AppLocalized("Unknown")
        }
    }

    /// A day shows a date only (the calendar day as written, never shifted); an instant shows date and time.
    static func timeText(_ time: TrackTime, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        switch time {
        case let .day(y, m, d):
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let date = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) ?? Date()
            return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: locale, calendar: calendar, timeZone: timeZone))
        case let .instant(date):
            return instantText(date, locale: locale, timeZone: timeZone)
        }
    }

    static func instantText(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
    }

    static func etaText(_ block: TrackBlock, locale: Locale = .current, timeZone: TimeZone = .current) -> String? {
        block.eta.map { AppLocalized("ETA \(timeText($0, locale: locale, timeZone: timeZone))") }
    }

    static func asOfText(_ block: TrackBlock, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        AppLocalized("As of \(instantText(block.checkedAt, locale: locale, timeZone: timeZone))")
    }

    static func eventSubtitle(_ e: TrackEvent, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        [e.place, instantText(e.time, locale: locale, timeZone: timeZone)].compactMap { $0 }.joined(separator: " · ")
    }

    /// Full-screen timeline: newest first (the parser's order), the first row marked latest.
    static func timeline(_ block: TrackBlock) -> [(event: TrackEvent, isLatest: Bool)] {
        block.events.enumerated().map { ($0.element, $0.offset == 0) }
    }
}

private extension TrackStatusRole {
    /// Active ember, positive success, warning warning, negative error, neutral neutral (as Android).
    var tone: SenkoBadge.Tone {
        switch self {
        case .active: return .ember
        case .positive: return .success
        case .warning: return .warning
        case .negative: return .error
        case .neutral: return .neutral
        }
    }
}

private struct TrackHeader: View {
    let block: TrackBlock
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: block.kind == .flight ? "airplane" : "shippingbox.fill").foregroundStyle(SenkoColor.secondary)
            VStack(alignment: .leading, spacing: 0) {
                if let carrier = block.carrier {
                    Text(carrier).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Text(block.id).senkoType(.body, emphasis: true).monospaced().lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            SenkoBadge(verbatim: TrackCardModel.label(block.status), tone: TrackCardModel.role(block.status).tone)
        }
    }
}

struct TrackCardView: View {
    let block: TrackBlock
    @ObservedObject var actions: RichCardActions
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                TrackHeader(block: block).frame(height: 40)
                if let route = block.route {
                    Text(route).senkoType(.footnote).lineLimit(1).frame(height: 20)
                }
                if let eta = TrackCardModel.etaText(block) {
                    Text(eta).senkoType(.footnote).foregroundStyle(SenkoColor.secondary).lineLimit(1).frame(height: 20)
                }
                if let latest = block.events.first {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(latest.text).senkoType(.footnote).lineLimit(1)
                        Text(TrackCardModel.eventSubtitle(latest)).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    }
                    .frame(height: 38, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(AppLocalized("Tracking details"))
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(TrackCardModel.asOfText(block)).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    Spacer()
                    RichCardRefresh(prompt: block.refreshPrompt, actions: actions)
                }
                .frame(height: SenkoControl.hitArea)
                CardErrorLine(text: actions.lastError).lineLimit(1).frame(height: 16, alignment: .leading)
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 12)
        .chatRichCardSurface()
    }
}

struct TrackEventRow: View {
    let event: TrackEvent
    let isLatest: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(isLatest ? SenkoColor.ember : SenkoColor.secondary.opacity(0.5))
                .frame(width: 10, height: 10)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(event.text).senkoType(.body)
                Text(TrackCardModel.eventSubtitle(event)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
        }
    }
}

struct TrackFullScreenView: View {
    let block: TrackBlock
    @ObservedObject var actions: RichCardActions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TrackHeader(block: block)
                    if let route = block.route { Text(route) }
                    if let eta = TrackCardModel.etaText(block) { Text(eta) }
                    Text(TrackCardModel.asOfText(block)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    if actions.lastError != nil { CardErrorLine(text: actions.lastError) }
                }
                Section {
                    if block.events.isEmpty {
                        Text(AppLocalized("No tracking events yet")).foregroundStyle(SenkoColor.secondary)
                    }
                    ForEach(Array(TrackCardModel.timeline(block).enumerated()), id: \.offset) { _, row in
                        TrackEventRow(event: row.event, isLatest: row.isLatest)
                    }
                }
                if let url = block.sourceURL {
                    Section {
                        Button {
                            openThenDismiss(url)
                        } label: {
                            Label(AppLocalized("Open tracking page"), systemImage: "safari")
                        }
                    }
                }
            }
            .navigationTitle(AppLocalized("Tracking details"))
            .navigationBarTitleDisplayMode(.inline)
            .richCardDetailBar {
                RichCardRefresh(prompt: block.refreshPrompt, actions: actions) { dismiss() }
            }
        }
    }

    /// The chat presents links behind this sheet, so close it first; a failure then shows on the inline card
    /// (same `actions`).
    private func openThenDismiss(_ url: URL) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            _ = await actions.open(url)
        }
    }
}
