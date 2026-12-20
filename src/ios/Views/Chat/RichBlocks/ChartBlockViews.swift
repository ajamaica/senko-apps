import Charts
import SwiftUI
import UIKit

/// Series colors; Android uses the same values (ChartPalette in ChartViews.kt).
enum ChartPalette {
    static let colors: [Color] = [
        // style: exception (Markdown and code: chart series colour)
        Color(red: 0x3B / 255.0, green: 0x82 / 255.0, blue: 0xF6 / 255.0),
        // style: exception (Markdown and code: chart series colour)
        Color(red: 0xF5 / 255.0, green: 0x9E / 255.0, blue: 0x0B / 255.0),
        // style: exception (Markdown and code: chart series colour)
        Color(red: 0x10 / 255.0, green: 0xB9 / 255.0, blue: 0x81 / 255.0),
        // style: exception (Markdown and code: chart series colour)
        Color(red: 0xEF / 255.0, green: 0x44 / 255.0, blue: 0x44 / 255.0),
    ]
    static func color(_ index: Int) -> Color { colors[index % colors.count] }
}

/// Chart for a `ChartSpec`; fills the frame its parent gives it and shows a legend for > 1 series.
/// `interactive`: scrub with a value tooltip and pinch to zoom the x axis (full screen). Otherwise
/// static and not hit-testable, so taps reach the card around it.
struct RichChartView: View {
    let spec: ChartSpec
    let interactive: Bool
    private let plot: ChartPlot
    @State private var selectedX: Double?
    @State private var zoom = 1.0
    @State private var pinchBase = 1.0
    @State private var scrollX: Double
    @Environment(\.layoutDirection) private var direction

    init(spec: ChartSpec, interactive: Bool) {
        self.spec = spec
        self.interactive = interactive
        let plot = ChartPlot(spec: spec)
        self.plot = plot
        _scrollX = State(initialValue: plot.domain.lowerBound)
    }

    /// The x axis runs left to right in every language (a chart's axis never mirrors); the tooltip keeps the reading
    /// direction.
    var body: some View {
        plotArea.keepsLeftToRight()
    }

    @ViewBuilder private var plotArea: some View {
        if interactive {
            chart
                .chartXSelection(value: $selectedX)
                .chartScrollableAxes(.horizontal)
                .chartXVisibleDomain(length: plot.visibleLength(zoom: zoom))
                .chartScrollPosition(x: $scrollX)
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in zoom = min(max(pinchBase * Double(value.magnification), 1), plot.maxZoom) }
                        .onEnded { _ in pinchBase = zoom }
                )
                // The pinch has no VoiceOver equivalent, so the same zoom is offered as actions.
                .accessibilityAction(named: Text("Zoom in")) { setZoom(zoom * 2) }
                .accessibilityAction(named: Text("Zoom out")) { setZoom(zoom / 2) }
                .accessibilityAction(named: Text("Reset zoom")) { setZoom(1) }
        } else {
            chart.allowsHitTesting(false)
        }
    }

    private func setZoom(_ value: Double) {
        zoom = plot.clampedZoom(value)
        pinchBase = zoom
    }

    private var chart: some View {
        Chart {
            ForEach(Array(plot.series.enumerated()), id: \.offset) { index, series in
                ForEach(Array(series.points.enumerated()), id: \.offset) { _, point in
                    mark(seriesIndex: index, name: series.name, point: point)
                }
            }
            if interactive, let x = selectedX, let selection = plot.selection(near: x) {
                RuleMark(x: .value("Selected", selection.x))
                    // style: exception (Markdown and code: the chart's selection rule is chart drawing)
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        ChartTooltip(selection: selection, plot: plot).environment(\.layoutDirection, direction)
                    }
            }
        }
        .chartXScale(domain: plot.domain)
        .chartForegroundStyleScale(domain: plot.series.map(\.name),
                                   range: plot.series.indices.map { ChartPalette.color($0) })
        .chartLegend(plot.series.count > 1 ? .visible : .hidden)
        .chartXAxis {
            AxisMarks(values: plot.axisValues(desiredCount: plot.axisLabelCount(base: interactive ? 6 : 4, zoom: zoom))) { value in
                AxisGridLine()
                AxisTick()
                AxisValueLabel {
                    if let x = value.as(Double.self) { Text(verbatim: plot.label(for: x)) }
                }
            }
        }
    }

    /// A lone point draws no line or area, so mark it explicitly.
    @ChartContentBuilder
    private func singlePointMark(name: String, point: ChartPlot.Point) -> some ChartContent {
        PointMark(x: .value("X", point.x), y: .value("Y", point.y))
            .foregroundStyle(by: .value("Series", name))
            .symbolSize(30)
    }

    @ChartContentBuilder
    private func mark(seriesIndex: Int, name: String, point: ChartPlot.Point) -> some ChartContent {
        switch spec.kind {
        case .line:
            LineMark(x: .value("X", point.x), y: .value("Y", point.y), series: .value("Series", name))
                .foregroundStyle(by: .value("Series", name))
            if plot.series[seriesIndex].points.count == 1 { singlePointMark(name: name, point: point) }
        case .area:
            AreaMark(x: .value("X", point.x), y: .value("Y", point.y), series: .value("Series", name), stacking: .unstacked)
                .foregroundStyle(by: .value("Series", name))
                .opacity(0.3)
            LineMark(x: .value("X", point.x), y: .value("Y", point.y), series: .value("Series", name))
                .foregroundStyle(by: .value("Series", name))
            if plot.series[seriesIndex].points.count == 1 { singlePointMark(name: name, point: point) }
        case .bar:
            let span = plot.barSpan(x: point.x, seriesIndex: seriesIndex)
            BarMark(xStart: .value("X", span.lowerBound), xEnd: .value("X", span.upperBound), y: .value("Y", point.y))
                .foregroundStyle(by: .value("Series", name))
        case .point:
            PointMark(x: .value("X", point.x), y: .value("Y", point.y))
                .foregroundStyle(by: .value("Series", name))
                .symbolSize(30)
        }
    }
}

extension ChartPlot {
    /// Axis label budget that follows the zoom: `base` labels at zoom 1, proportionally more when zoomed in
    /// (the visible window shrinks), at least 2 and never above the number of distinct x values.
    /// A zoom step kept within what the pinch allows: 1 (everything) to `maxZoom`.
    func clampedZoom(_ zoom: Double) -> Double { min(max(zoom, 1), maxZoom) }

    func axisLabelCount(base: Int, zoom: Double) -> Int {
        let scaled = max(2, Int((Double(base) * min(max(zoom, 1), maxZoom)).rounded()))
        return min(scaled, max(xs.count, 1))
    }
}

private struct ChartTooltip: View {
    let selection: ChartPlot.Selection
    let plot: ChartPlot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: selection.label).senkoType(.caption, emphasis: true)
            ForEach(selection.values, id: \.seriesIndex) { v in
                HStack(spacing: 4) {
                    Circle().fill(ChartPalette.color(v.seriesIndex)).frame(width: 6, height: 6)
                    Text(verbatim: plot.series.count > 1 ? "\(v.name): \(plot.formatY(v.y))" : plot.formatY(v.y))
                        .senkoType(.caption).monospacedDigit()
                }
            }
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
    }
}

/// One row per distinct x, one column per series.
struct ChartDataTable: View {
    let plot: ChartPlot
    let xLabel: String?

    /// Header row followed by one row per distinct x; "–" where a series has no point.
    static func cells(plot: ChartPlot, xLabel: String?) -> [[String]] {
        [[xLabel ?? AppLocalized("X")] + plot.series.map(\.name)]
            + plot.rows.map { [$0.label] + $0.values.map { $0.map(plot.formatY) ?? "–" } }
    }

    var body: some View {
        let table = Self.cells(plot: plot, xLabel: xLabel)
        LazyVStack(alignment: .leading, spacing: 0) {
            row(table[0], header: true)
            ForEach(Array(table.dropFirst().enumerated()), id: \.offset) { _, cells in
                Divider()
                row(cells, header: false)
            }
        }
    }

    private func row(_ cells: [String], header: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, cell in
                Text(verbatim: cell)
                    .senkoType(.caption, emphasis: header)
                    .monospacedDigit()
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: i == 0 ? .leading : .trailing)
            }
        }
        .padding(.vertical, 6)
    }
}

struct ChartFullScreenView: View {
    let spec: ChartSpec

    var body: some View {
        let plot = ChartPlot(spec: spec)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                    VStack(alignment: .leading, spacing: SenkoSpace.s12) {
                        if let caption = plot.axisCaption {
                            Text(verbatim: caption).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        }
                        RichChartView(spec: spec, interactive: true).frame(height: 320)
                        Text("Pinch to zoom. Touch and drag to read values.")
                            .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    }
                    .richCardDetailPanel()
                    ChartDataTable(plot: plot, xLabel: spec.xLabel).richCardDetailPanel()
                }
                .richCardDetailMargins()
            }
            .senkoNavigationTitle(Text(spec.title ?? AppLocalized("Chart")))
            .richCardDetailBar()
        }
    }
}

struct ChartCardView: View {
    let spec: ChartSpec
    /// Presents the full-screen chart (wired by `ChartAttachment` to a UIKit presenter).
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = spec.title {
                Text(verbatim: title).senkoType(.body, emphasis: true).lineLimit(1).frame(height: 18)
            }
            RichChartView(spec: spec, interactive: false)
                .frame(height: ChartAttachment.chartHeight(for: spec))
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .chatRichCardSurface()
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(spec.title.map { AppLocalized("Chart") + ", " + $0 } ?? AppLocalized("Chart"))
        .accessibilityHint(AppLocalized("Opens the chart full screen"))
    }
}

/// Inline card for ```chart fences.
final class ChartAttachment: HostedCardAttachment {
    let spec: ChartSpec

    /// Chart area incl. the legend row Swift Charts adds for > 1 series.
    static func chartHeight(for spec: ChartSpec) -> CGFloat { 160 + (spec.series.count > 1 ? 20 : 0) }
    /// Padding 12 + title row 18 + spacing 4 (with a title) + chart + padding 12.
    static func cardHeight(for spec: ChartSpec) -> CGFloat {
        24 + (spec.title == nil ? 0 : 22) + chartHeight(for: spec)
    }

    init(spec: ChartSpec) {
        self.spec = spec
        super.init(language: ChartBlockRenderer.language, cardHeight: Self.cardHeight(for: spec))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func makeContent(container: CardContainerView) -> AnyView {
        let spec = spec
        return AnyView(ChartCardView(spec: spec) { [weak container] in
            container?.presentFullScreen(ChartFullScreenView(spec: spec))
        })
    }
}

enum ChartBlockRenderer: RichBlockRenderer {
    static let language = "chart"
    static let maxBytes = ChartBlock.maxBytes
    static func makeAttachment(body: String, context: RichBlockContext) -> HostedCardAttachment? {
        ChartBlock.parse(body).map(ChartAttachment.init(spec:))
    }
}
