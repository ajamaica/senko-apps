import SwiftUI
import UIKit

// MARK: - Model

/// Locale-aware display. Blocks are metric; weight follows the locale's body-weight unit,
/// every other metric keeps its fixed unit (steps, kcal, min, h, bpm, ms).
enum HealthFormat {
    /// The locale's body-weight unit (kg, lb, or st).
    static func weightUnit(locale: Locale = .current) -> UnitMass {
        UnitMass(forLocale: locale, usage: .personWeight)
    }

    static func string(_ value: Double, key: HealthMetricKey, locale: Locale = .current) -> String {
        if key == .weight {
            return Measurement(value: value, unit: UnitMass.kilograms).formatted(
                .measurement(width: .abbreviated, usage: .personWeight,
                             numberFormatStyle: .number.precision(.fractionLength(0...1))).locale(locale))
        }
        let number = value.formatted(.number.precision(.fractionLength(0...key.decimals)).locale(locale))
        return key == .steps ? number : "\(number) \(key.unit)"
    }
}

/// Fixed card geometry and what the inline card shows.
enum HealthCardLayout {
    static let padding: CGFloat = 12, spacing: CGFloat = 8, headerHeight: CGFloat = 20
    /// The footer holds the 48 Style Refresh button.
    static let tileHeight: CGFloat = 56, ringsHeight: CGFloat = 56, footerHeight: CGFloat = 48
    static let maxTiles = 4

    /// Fixed per block (rings row or not): never re-measured after layout.
    static func bodyHeight(for block: HealthBlock) -> CGFloat {
        padding * 2 + headerHeight + spacing + tileHeight + (block.rings == nil ? 0 : spacing + ringsHeight)
    }

    static func cardHeight(for block: HealthBlock) -> CGFloat { bodyHeight(for: block) + spacing + footerHeight }

    /// Metrics shown as inline tiles: the first four, in block order.
    static func tiles(_ block: HealthBlock) -> [HealthMetric] { Array(block.metrics.prefix(maxTiles)) }

    /// Tile / full-screen headline text; "–" when the metric has no value.
    static func headline(_ metric: HealthMetric, locale: Locale = .current) -> String {
        metric.headline.map { HealthFormat.string($0, key: metric.key, locale: locale) } ?? "–"
    }
}

/// Chart specs for the full-screen view (rendered by RichChartView).
enum HealthCharts {
    /// One chart per metric (bars for cumulative metrics, a line otherwise); weight is converted to the
    /// locale's unit. nil when the metric has no daily points.
    static func spec(_ block: HealthBlock, metric: HealthMetric, locale: Locale = .current,
                     timeZone: TimeZone = .current) -> ChartSpec? {
        guard var spec = block.chartSpec(for: metric, timeZone: timeZone) else { return nil }
        if metric.key == .weight {
            let unit = HealthFormat.weightUnit(locale: locale)
            spec.yUnit = unit.symbol
            spec.series = spec.series.map { series in
                var series = series
                series.points = series.points.map { point in
                    ChartPoint(x: point.x, y: Measurement(value: point.y, unit: UnitMass.kilograms).converted(to: unit).value)
                }
                return series
            }
        }
        return spec
    }
}

extension HealthMetricKey {
    var title: String {
        switch self {
        case .steps: return AppLocalized("Steps")
        case .activeEnergy: return AppLocalized("Active energy")
        case .exerciseMinutes: return AppLocalized("Exercise")
        case .sleepHours: return AppLocalized("Sleep")
        case .restingHeartRate: return AppLocalized("Resting HR")
        case .heartRate: return AppLocalized("Heart rate")
        case .hrv: return AppLocalized("HRV")
        case .weight: return AppLocalized("Weight")
        }
    }
}

private func lastDaysText(_ days: Int) -> String {
    days == 1 ? AppLocalized("Last 1 day") : AppLocalized("Last \(days) days")
}

// MARK: - Attachment

/// Inline card for ```health fences. Height is fixed from the parsed block (rings row or not).
final class HealthAttachment: HostedCardAttachment {
    static func height(for block: HealthBlock) -> CGFloat { HealthCardLayout.cardHeight(for: block) }

    let block: HealthBlock

    init(block: HealthBlock) {
        self.block = block
        super.init(language: HealthBlockRenderer.language, cardHeight: Self.height(for: block))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let block = block
        let actions = cardActions()
        return AnyView(HealthCardView(block: block, actions: actions) { [weak container] in
            container?.presentFullScreen(HealthFullScreenView(block: block))
        })
    }
}

enum HealthBlockRenderer: RichBlockRenderer {
    static let language = "health"
    static let maxBytes = HealthBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        HealthBlock.parse(body).map(HealthAttachment.init(block:))
    }
}

// MARK: - Inline card

struct HealthCardView: View {
    let block: HealthBlock
    @ObservedObject var actions: RichCardActions
    /// Presents the full-screen dashboard (wired by `HealthAttachment` to a UIKit presenter).
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: HealthCardLayout.spacing) {
            // Only the body opens the dashboard, so a Refresh tap in the footer never does.
            VStack(alignment: .leading, spacing: HealthCardLayout.spacing) {
                HStack {
                    Label(AppLocalized("Health"), systemImage: "heart.fill")
                        .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                    Spacer()
                    Image(systemName: "arrow.up.left.and.arrow.down.right").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary)
                }
                .frame(height: HealthCardLayout.headerHeight)
                HStack(spacing: 8) {
                    ForEach(HealthCardLayout.tiles(block), id: \.key) { HealthTile(metric: $0) }
                }
                .frame(height: HealthCardLayout.tileHeight)
                if let rings = block.rings {
                    HealthRingsRow(rings: rings).frame(height: HealthCardLayout.ringsHeight)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { onOpen() }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(AppLocalized("Opens the health dashboard"))
            HStack {
                if let error = actions.lastError {
                    CardErrorLine(text: error).lineLimit(1)
                } else {
                    Text(lastDaysText(block.days)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                }
                Spacer()
                RichCardRefresh(prompt: block.refreshPrompt, actions: actions)
            }
            .frame(height: HealthCardLayout.footerHeight)
        }
        .padding(HealthCardLayout.padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
    }
}

struct HealthTile: View {
    let metric: HealthMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(metric.key.title).senkoType(.micro).foregroundStyle(SenkoColor.secondary).lineLimit(1)
            Text(HealthCardLayout.headline(metric))
                .senkoType(.headline).monospacedDigit().lineLimit(1).senkoFit(.most)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Apple-style activity rings: move (outer), exercise, stand (inner).
struct HealthRingsView: View {
    let rings: HealthRings
    private let line: CGFloat = 7

    var body: some View {
        ZStack {
            ring(rings.move, color: .red, inset: 0)
            ring(rings.exercise, color: .green, inset: line + 2)
            ring(rings.stand, color: .cyan, inset: (line + 2) * 2)
        }
    }

    @ViewBuilder private func ring(_ ring: HealthRing?, color: Color, inset: CGFloat) -> some View {
        if let ring {
            ZStack {
                Circle().stroke(color.opacity(0.25), lineWidth: line)
                Circle().trim(from: 0, to: min(max(ring.progress, 0), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(inset + line / 2)
        }
    }
}

struct HealthRingsRow: View {
    let rings: HealthRings

    var body: some View {
        HStack(spacing: 12) {
            HealthRingsView(rings: rings).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 1) {
                if let r = rings.move { line(AppLocalized("Move"), r, unit: "kcal", color: .red) }
                if let r = rings.exercise { line(AppLocalized("Exercise"), r, unit: "min", color: .green) }
                if let r = rings.stand { line(AppLocalized("Stand"), r, unit: "h", color: .cyan) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func line(_ name: String, _ ring: HealthRing, unit: String, color: Color) -> some View {
        let value = ring.value.formatted(.number.precision(.fractionLength(0)))
        let goal = ring.goal.formatted(.number.precision(.fractionLength(0)))
        return Text(verbatim: "\(name) \(value)/\(goal) \(unit)")
            .senkoType(.micro).monospacedDigit().foregroundStyle(color).lineLimit(1)
    }
}

// MARK: - Full screen

struct HealthFullScreenView: View {
    let block: HealthBlock

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                    VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                        Text(lastDaysText(block.days)).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        if let rings = block.rings { HealthRingsRow(rings: rings).frame(height: HealthCardLayout.ringsHeight) }
                    }
                    .richCardDetailPanel()
                    ForEach(block.metrics, id: \.key) { metric in
                        VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(metric.key.title).senkoType(.headline)
                                Spacer()
                                Text(HealthCardLayout.headline(metric)).senkoType(.headline).monospacedDigit()
                            }
                            if let spec = HealthCharts.spec(block, metric: metric) {
                                RichChartView(spec: spec, interactive: true).frame(height: 200)
                            } else {
                                Text(AppLocalized("No daily data")).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                            }
                        }
                        .richCardDetailPanel()
                    }
                }
                .richCardDetailMargins()
            }
            .senkoNavigationTitle(Text(AppLocalized("Health")))
            .richCardDetailBar()
        }
    }
}
