import SwiftUI
import UIKit

/// Inline ```score card. Contract: src/shared/blocks/score/README.md.
final class ScoreAttachment: HostedCardAttachment {
    let block: ScoreBlock

    init(block: ScoreBlock) {
        self.block = block
        super.init(language: ScoreBlockRenderer.language, cardHeight: ScoreCardModel.cardHeight(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        let actions = cardActions()
        return AnyView(ScoreCardView(block: block, actions: actions) { [weak container] in
            container?.presentFullScreen(ScoreFullScreenView(block: block, actions: actions))
        })
    }
}

enum ScoreBlockRenderer: RichBlockRenderer {
    static let language = ScoreBlock.language
    static let maxBytes = ScoreBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ScoreBlock.parse(body).map(ScoreAttachment.init(block:))
    }
}

/// Display logic of the score card, kept free of views so it can be tested (Android: ScoreCardModel).
enum ScoreCardModel {
    static let headerHeight: CGFloat = 28, teamHeight: CGFloat = 32, infoHeight: CGFloat = 20

    /// The info line shows `start` for a scheduled game, else `venue`.
    static func showsStart(_ block: ScoreBlock) -> Bool { block.status == .scheduled && block.start != nil }

    static func hasInfo(_ block: ScoreBlock) -> Bool { showsStart(block) || block.venue != nil }

    /// 12 vertical padding + header + two team rows + optional info line + 16 error line, plus the footer.
    static func cardHeight(for block: ScoreBlock) -> CGFloat {
        12 + headerHeight + 2 * teamHeight + (hasInfo(block) ? infoHeight : 0) + 16 + footerHeight
    }

    /// Holds the 48 Style Refresh button.
    static let footerHeight: CGFloat = 48

    /// Period table cell: the score, or `-` when it is missing.
    static func cell(_ score: Int?) -> String { score.map(String.init) ?? "-" }

    static func infoText(_ block: ScoreBlock) -> String? {
        showsStart(block) ? block.start.map { TrackCardModel.instantText($0) } : block.venue
    }

    static func statusLabel(_ block: ScoreBlock) -> String {
        let label: String
        switch block.status {
        case .scheduled: label = AppLocalized("Scheduled")
        case .live: label = AppLocalized("Live")
        case .halftime: label = AppLocalized("Halftime")
        case .final: label = AppLocalized("Final")
        case .postponed: label = AppLocalized("Postponed")
        case .cancelled: label = AppLocalized("Cancelled")
        case .unknown: label = AppLocalized("Unknown")
        }
        if block.status == .live, let clock = block.clock { return "\(label) · \(clock)" }
        return label
    }

    static func symbol(_ sport: ScoreSport) -> String {
        switch sport {
        case .soccer: return "soccerball"
        case .baseball: return "baseball.fill"
        case .basketball: return "basketball.fill"
        case .football: return "football.fill"
        case .hockey: return "hockey.puck.fill"
        case .rugby: return "figure.rugby"
        case .other: return "sportscourt.fill"
        }
    }
}

private extension ScoreStatus {
    /// Live and halftime ember (the game is on), final success, the rest neutral (as Android).
    var tone: SenkoBadge.Tone {
        switch self {
        case .live: return .ember
        case .halftime: return .ember
        case .final: return .success
        case .postponed, .cancelled, .scheduled, .unknown: return .neutral
        }
    }
}

private struct ScoreHeader: View {
    let block: ScoreBlock
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: ScoreCardModel.symbol(block.sport)).foregroundStyle(SenkoColor.secondary)
            Text(block.league ?? "").senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                if block.status == .live { Circle().fill(SenkoColor.ember).frame(width: 6, height: 6) }
                SenkoBadge(verbatim: ScoreCardModel.statusLabel(block), tone: block.status.tone)
            }
        }
    }
}

private struct ScoreTeamRow: View {
    let block: ScoreBlock
    let side: ScoreSide

    var body: some View {
        let team = block.team(side)
        let won = block.winner == side, lost = block.winner != nil && !won
        HStack(spacing: 8) {
            if let abbr = team.abbr {
                Text(abbr).senkoType(.body, emphasis: true).frame(width: 48, alignment: .leading).lineLimit(1)
            }
            Text(team.name).senkoType(.body, emphasis: won).lineLimit(1)
            Spacer(minLength: 4)
            Text(team.score.map(String.init) ?? "")
                .senkoType(.title, emphasis: !lost).monospacedDigit()
                .foregroundStyle(lost ? SenkoColor.secondary : SenkoColor.ink)
        }
        .frame(height: ScoreCardModel.teamHeight)
        .accessibilityElement(children: .combine)
    }
}

/// The game at full-screen size: each side's short name large over its full name, the score between them, then the
/// start or venue and when it was checked.
private struct ScoreHero: View {
    let block: ScoreBlock

    var body: some View {
        VStack(spacing: SenkoSpace.s16) {
            ScoreHeader(block: block)
            HStack(alignment: .center, spacing: SenkoSpace.s8) {
                side(.away)
                Text(scoreLine).senkoType(.display, emphasis: true).monospacedDigit().lineLimit(1)
                    .senkoFit(.most).layoutPriority(1)
                side(.home)
            }
            VStack(spacing: SenkoSpace.s2) {
                if let info = ScoreCardModel.infoText(block) { Text(info).senkoType(.footnote).foregroundStyle(SenkoColor.secondary) }
                if let checked = block.checkedAt {
                    Text(AppLocalized("As of \(TrackCardModel.instantText(checked))")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SenkoSpace.s12)
        .accessibilityElement(children: .combine)
    }

    /// "1 – 2", or a dash alone before either side has a score.
    private var scoreLine: String {
        guard block.away.score != nil || block.home.score != nil else { return "–" }
        return "\(ScoreCardModel.cell(block.away.score)) – \(ScoreCardModel.cell(block.home.score))"
    }

    private func side(_ side: ScoreSide) -> some View {
        let team = block.team(side)
        let lost = block.winner != nil && block.winner != side
        return VStack(spacing: SenkoSpace.s4) {
            Text(team.abbr ?? team.name).senkoType(.title, emphasis: !lost).lineLimit(1).senkoFit(.most)
            if team.abbr != nil {
                Text(team.name).senkoType(.footnote).foregroundStyle(SenkoColor.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(lost ? SenkoColor.secondary : SenkoColor.ink)
        .frame(maxWidth: .infinity)
    }
}

struct ScoreCardView: View {
    let block: ScoreBlock
    @ObservedObject var actions: RichCardActions
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ScoreHeader(block: block).frame(height: ScoreCardModel.headerHeight)
                ScoreTeamRow(block: block, side: .away)
                ScoreTeamRow(block: block, side: .home)
                if let info = ScoreCardModel.infoText(block) {
                    Text(info).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1).frame(height: ScoreCardModel.infoHeight)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(AppLocalized("Open game details"))
            VStack(alignment: .leading, spacing: 0) {
                CardErrorLine(text: actions.lastError).lineLimit(1).frame(height: 16, alignment: .leading)
                HStack {
                    if let checked = block.checkedAt {
                        Text(AppLocalized("As of \(TrackCardModel.instantText(checked))")).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                    }
                    Spacer()
                    RichCardRefresh(prompt: block.refreshPrompt, actions: actions)
                }
                .frame(height: ScoreCardModel.footerHeight)
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, 12)
        .chatRichCardSurface()
    }
}

struct ScoreFullScreenView: View {
    let block: ScoreBlock
    @ObservedObject var actions: RichCardActions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            RichCardDetailList {
                Section {
                    ScoreHero(block: block)
                    if actions.lastError != nil { CardErrorLine(text: actions.lastError) }
                }
                if !block.periods.isEmpty {
                    Section(AppLocalized("By period")) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            Grid(alignment: .center, horizontalSpacing: 12, verticalSpacing: 6) {
                                GridRow {
                                    Text(verbatim: "").gridColumnAlignment(.leading)
                                    ForEach(Array(block.periods.enumerated()), id: \.offset) { _, p in
                                        Text(p.label).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.secondary)
                                    }
                                }
                                ForEach([ScoreSide.away, .home], id: \.self) { side in
                                    GridRow {
                                        Text(block.team(side).label).senkoType(.caption, emphasis: true).lineLimit(1)
                                        ForEach(Array(block.periods.enumerated()), id: \.offset) { _, p in
                                            Text(ScoreCardModel.cell(side == .home ? p.home : p.away)).senkoType(.caption).monospacedDigit()
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                if !block.events.isEmpty {
                    Section(AppLocalized("Key events")) {
                        ForEach(Array(block.events.enumerated()), id: \.offset) { _, e in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(e.time ?? "").senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.secondary).frame(width: 48, alignment: .leading)
                                if let side = e.team {
                                    Text(block.team(side).label).senkoType(.caption, emphasis: true).lineLimit(1)
                                }
                                Text(e.text).senkoType(.body)
                            }
                        }
                    }
                }
                if let url = block.sourceURL {
                    Section {
                        Button {
                            dismiss()
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(400))
                                _ = await actions.open(url)
                            }
                        } label: {
                            Label(AppLocalized("Open game page"), systemImage: "safari")
                        }
                    }
                }
            }
            .senkoNavigationTitle(Text(block.league ?? "\(block.away.label) – \(block.home.label)"))
            .richCardDetailBar {
                RichCardRefresh(prompt: block.refreshPrompt, actions: actions) { dismiss() }
            }
        }
    }
}
