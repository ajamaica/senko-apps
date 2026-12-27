import SwiftUI
import UIKit

/// The virtualized grid (R2 spec §5.5): one `UIScrollView` for scrolling, momentum and bounce,
/// and nine sticky panes over it (the header corner, column and row headers, frozen rows and
/// columns, and the body). Each pane is tiled: a tile draws its 256-point square once with Core
/// Graphics and keeps it, so scrolling only moves layers and draws the tiles coming into view.
/// Cells come from `SheetCellCache` in blocks; a block's arrival redraws only the tiles it covers.
@MainActor
final class SheetGridView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate, @preconcurrency UIEditMenuInteractionDelegate,
    UIContextMenuInteractionDelegate, UIPointerInteractionDelegate {
    enum Segment { case header, frozen, body }

    /// A row or column a header border resizes.
    enum Line: Equatable, Hashable {
        case row(Int)
        case column(Int)
    }

    static let tile: CGFloat = 256
    static let minZoom = 0.5
    static let maxZoom = 4.0

    let scrollView = UIScrollView()
    private var panes: [SheetPane] = []
    private let frozenColumnLine = UIView()
    private let frozenRowLine = UIView()

    private(set) var layout: SheetLayout?
    private(set) var rows = SheetAxis(defaultSize: 15, runs: [], count: 0)
    private(set) var cols = SheetAxis(defaultSize: 48, runs: [], count: 0)
    private(set) var cache: SheetCellCache?
    private(set) var zoom = 1.0
    private(set) var selection = SheetCell(row: 0, col: 0)
    /// The selected rectangle (the model's `selectionRange`).
    private(set) var selectionRange = SheetRange(row: 0, col: 0, rows: 1, cols: 1)
    /// Fill mode: the selection's corner handle drags a fill.
    private(set) var filling = false
    /// The marching ants: what was cut or copied, on this sheet.
    private(set) var copyMarker: SheetRange?
    /// While the fill handle drags: the range the fill would cover. In move mode: where the block would land.
    private(set) var fillPreview: SheetRange?
    /// Move mode (Move Cells › Drag on the Sheet): a drag on the selection moves its cells.
    private(set) var moving = false
    /// The auditing arrows on this sheet (Trace Precedents, Dependents and Error).
    private(set) var trace: [SheetTools.Arrow] = []
    private(set) var frozenRows = 0
    private(set) var frozenCols = 0
    private var headerHeight: CGFloat = 20
    private var headerWidth: CGFloat = 36
    private var pinchStart: (zoom: Double, sheet: CGPoint, location: CGPoint)?
    private var drag: Drag?
    private let dragPan = UIPanGestureRecognizer()
    private var editMenu: UIEditMenuInteraction?
    /// The selection's handles, top-left and bottom-right, above every pane (so the headers never
    /// cover them).
    private let handleViews = [SheetHandleView(), SheetHandleView()]

    /// What a drag that started on a handle or a header moves.
    private enum Drag {
        /// A selection handle: the opposite corner stays.
        case handle(anchor: SheetCell)
        case columns(anchor: Int)
        case rows(anchor: Int)
        /// The fill handle (fill mode, or the pointer's square), from the selection.
        case fill(source: SheetRange)
        /// The pointer drags over cells: a range from this cell.
        case cells(anchor: SheetCell)
        /// The pointer drags a header border: the line and its size (points) when the drag began.
        case resize(Line, start: Double)
        /// R5 wave 2: the selected chart moves (`chart.move` on release).
        case chart(SheetChart)
        /// Move mode: the selection's block, held at `grab`, moves (`range.move` on release).
        case move(source: SheetRange, grab: SheetCell)
    }

    /// The last input was a pointer (mouse or trackpad): the selection shows the square fill handle
    /// instead of the round touch handles, and a drag over cells selects instead of scrolling.
    private(set) var pointerMode = false
    /// The cell under the pointer (tinted), or nil.
    private(set) var hoverCell: SheetCell?
    /// The pointer's square fill handle (at the selection's bottom-right corner).
    private let fillSquare = UIView()
    /// While a header border drags: the dashed guide at the line's new edge.
    private let resizeGuide = CAShapeLayer()
    /// The pointer's resize: the line and its new size, for the guide.
    private var resizing: (line: Line, points: Double)?
    /// How far from a header border (points) the pointer resizes.
    static let borderReach: CGFloat = 4
    /// The fill square's side.
    static let fillSquareSide: CGFloat = 7
    /// How much of the grid's bottom a sheet covers (the tool panel): the selection is kept above it.
    private(set) var obscuredBottom: CGFloat = 0

    /// How far from a handle's centre a touch still takes it.
    static let handleReach: CGFloat = 22

    /// A tap picked a cell.
    var onSelect: (SheetCell) -> Void = { _ in }
    /// The handles or the headers picked a rectangle (with its active cell); `settled` at the end of a drag.
    var onSelectRange: (SheetRange, SheetCell, Bool) -> Void = { _, _, _ in }
    /// The fill handle let go over this range (the selection grown down or right); true: copy
    /// (⌥ or ⌃ held on the pointer's square).
    var onFill: (SheetRange, Bool) -> Void = { _, _ in }
    /// ⇧-click: the selection extends from the active cell to this one.
    var onExtend: (SheetCell) -> Void = { _ in }
    /// A header border was dragged: the line's new size, in points.
    var onResize: (Line, Double) -> Void = { _, _ in }
    /// Cells arrived from the engine (the format controls' colours follow).
    var onCellsLoaded: () -> Void = {}
    /// A tap away from the selection ended fill mode.
    var onEndFill: () -> Void = {}
    /// Move mode: the block let go with its top-left at this cell.
    var onMove: (SheetRange, SheetCell) -> Void = { _, _ in }
    /// A tap ended move mode.
    var onEndMove: () -> Void = {}
    /// The menu's items for the selection (long press, a tap on the selection).
    var menuEntries: () -> [SheetsMenuEntry] = { [] }
    /// A menu item, a VoiceOver action or a standard edit command (cut, copy, paste) ran.
    var onAction: (SheetsAction) -> Void = { _ in }
    /// Whether an action is enabled now.
    var canPerform: (SheetsAction) -> Bool = { _ in false }
    /// A double tap or typing asks to edit the selected cell; typing passes what was typed.
    var onEdit: (String?) -> Void = { _ in }
    /// A Sheets shortcut (OfficeShortcuts.sheets); true when taken.
    var onShortcut: (OfficeShortcuts.SheetCommand) -> Bool = { _ in false }
    /// Pinch or the zoom buttons changed the zoom (a fraction, 1 is 100%).
    var onZoom: (Double) -> Void = { _ in }

    // R5 wave 2: charts, drawn above the cells in each pane at their anchors.

    /// The shown sheet's charts, in drawing order (`SS_LAYOUT`'s `charts`).
    private(set) var charts: [SheetChart] = []
    /// The selected chart's key (`SheetChart.key`), outlined with handles.
    private(set) var selectedChartKey: String?
    /// While the selected chart is dragged: how far, in this view's points.
    private(set) var chartDrag: CGSize?
    /// A chart's picture for the current zoom, scale and appearance (nil until it is made).
    var chartImage: (SheetChart) -> CGImage? = { _ in nil }
    /// The charts some pane shows changed (culled per pane): their pictures are wanted.
    var onChartsShown: ([SheetChart]) -> Void = { _ in }
    /// A tap picked a chart (nil: a cell, so no chart).
    var onChartSelect: (SheetChart?) -> Void = { _ in }
    /// A chart's menu (Change Type, Title, Legend, Show Data, Delete).
    var chartMenu: (SheetChart) -> UIMenu? = { _ in nil }
    /// A chart's VoiceOver label and actions.
    var chartLabel: (SheetChart) -> String = { $0.title ?? "" }
    var chartActions: (SheetChart) -> [UIAccessibilityCustomAction] = { _ in [] }
    /// The selected chart was dropped with its top-left over this cell.
    var onChartMove: (SheetChart, SheetCell) -> Void = { _, _ in }
    /// Light or dark changed (the charts are drawn again for it).
    var onAppearanceChange: () -> Void = {}
    /// The chart keys the panes showed last (only a change is reported).
    private var shownChartKeys: [String] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        // style: exception (Document and canvas content: the sheet's white paper behind the grid)
        backgroundColor = .white
        scrollView.delegate = self
        // style: exception (Document and canvas content: the sheet's white paper behind the grid)
        scrollView.backgroundColor = .white
        scrollView.showsHorizontalScrollIndicator = true
        scrollView.showsVerticalScrollIndicator = true
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = false
        scrollView.delaysContentTouches = false
        scrollView.translatesAutoresizingMaskIntoConstraints = true
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.isAccessibilityElement = false
        addSubview(scrollView)
        for y in [Segment.body, .frozen, .header] {
            for x in [Segment.body, .frozen, .header] {
                let pane = SheetPane(x: x, y: y, grid: self)
                panes.append(pane)
                scrollView.addSubview(pane)
            }
        }
        for line in [frozenColumnLine, frozenRowLine] {
            // style: exception (Document and canvas content: the frozen rows' and columns' divider line on the grid)
            line.backgroundColor = UIColor(red: 0x9C / 255, green: 0x91 / 255, blue: 0x82 / 255, alpha: 1)
            line.isUserInteractionEnabled = false
            line.isHidden = true
            scrollView.addSubview(line)
        }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        tap.delegate = self
        doubleTap.delegate = self
        doubleTap.numberOfTapsRequired = 2
        tap.require(toFail: doubleTap)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        dragPan.addTarget(self, action: #selector(dragged(_:)))
        dragPan.delegate = self
        dragPan.maximumNumberOfTouches = 1
        // A drag on a handle or a header moves the selection; anywhere else it scrolls.
        scrollView.panGestureRecognizer.require(toFail: dragPan)
        addGestureRecognizer(tap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(pinch)
        addGestureRecognizer(dragPan)
        // A tap on the selection: the edit-menu bar (Cut, Copy, Paste, Fill). A long press (or a
        // secondary click): the vertical context menu with every item.
        let menu = UIEditMenuInteraction(delegate: self)
        addInteraction(menu)
        editMenu = menu
        addInteraction(UIContextMenuInteraction(delegate: self))
        // The pointer: hover tints a cell; its shape is a crosshair over the fill square and a
        // resize beam over a header border.
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        addGestureRecognizer(hover)
        addInteraction(UIPointerInteraction(delegate: self))
        for handle in handleViews { addSubview(handle) }
        // style: exception (Document and canvas content: the fill handle's ember square on the grid)
        fillSquare.backgroundColor = UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 1)
        // style: exception (Document and canvas content: the fill handle's white ring on the grid)
        fillSquare.layer.borderColor = UIColor.white.cgColor
        // style: exception (Document and canvas content: the fill handle's ring width on the grid)
        fillSquare.layer.borderWidth = 1
        fillSquare.isUserInteractionEnabled = false
        fillSquare.isHidden = true
        fillSquare.frame = CGRect(x: 0, y: 0, width: Self.fillSquareSide, height: Self.fillSquareSide)
        fillSquare.accessibilityIdentifier = "sheets.fillSquare"
        addSubview(fillSquare)
        // style: exception (Document and canvas content: the row or column resize guide on the grid)
        resizeGuide.strokeColor = UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 1).cgColor
        resizeGuide.lineWidth = 1
        resizeGuide.lineDashPattern = [4, 3]
        resizeGuide.isHidden = true
        layer.addSublayer(resizeGuide)
        isAccessibilityElement = false
        accessibilityContainerType = .dataTable
        accessibilityIdentifier = "sheets.grid"
        // The grid and its column/row headers read left to right in every language (the app forces each UIView's
        // direction through the appearance proxy; this wins over it).
        keepsLeftToRight()
        // Headers follow light and dark mode and the colour theme; cells stay on white.
        registerForTraitChanges([UITraitUserInterfaceStyle.self, SenkoThemeTrait.self]) { (view: SheetGridView, _) in
            view.applyPaletteBackground()
            view.relayout(redrawAll: true)
            view.onAppearanceChange()
        }
        applyPaletteBackground()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Configuration

    /// The grid's and panes' backgrounds follow the palette's surface (bounce areas, blank panes).
    private func applyPaletteBackground() {
        let surface = UIColor(sheet: palette.surface)
        backgroundColor = surface
        scrollView.backgroundColor = surface
        for pane in panes where pane.x != .header && pane.y != .header { pane.backgroundColor = surface }
    }

    /// A sheet's geometry and its cells (a new sheet, or the layout after an edit).
    func configure(layout: SheetLayout, cache: SheetCellCache, zoom: Double, keepOffset: Bool) {
        let sameSheet = self.layout?.sheet == layout.sheet && self.cache === cache
        self.layout = layout
        self.cache = cache
        var used = layout.used.map { ($0.row + $0.rows, $0.col + $0.cols) } ?? (0, 0)
        // The grid reaches past every chart too, not only the used range: a chart below or right of
        // the last used cell can be scrolled to (review R5e re-review).
        let chartEnd = Self.chartsEnd(layout)
        used = (max(used.0, chartEnd.row), max(used.1, chartEnd.col))
        let rowCount = min(SheetLimits.rows, max(used.0 + 100, keepOffset && sameSheet ? rows.count : 0, 200))
        let colCount = min(SheetLimits.cols, max(used.1 + 10, keepOffset && sameSheet ? cols.count : 0, 30))
        rows = SheetAxis(defaultSize: layout.defaultRowHeight, runs: layout.rowHeights, count: rowCount)
        cols = SheetAxis(defaultSize: layout.defaultColWidth, runs: layout.colWidths, count: colCount)
        frozenRows = min(layout.frozen?.rows ?? 0, rowCount)
        frozenCols = min(layout.frozen?.cols ?? 0, colCount)
        transform = layout.rightToLeft ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        cache.onLoaded = { [weak self] range in
            self?.redraw(range)
            self?.onCellsLoaded()
        }
        self.zoom = zoom
        if !(keepOffset && sameSheet) { scrollView.contentOffset = .zero }
        charts = layout.charts
        if let key = selectedChartKey, !charts.contains(where: { $0.key == key }) { selectedChartKey = nil }
        relayout(redrawAll: true)
    }

    /// The row and column just past the farthest chart's bottom-right corner (0, 0 without charts).
    static func chartsEnd(_ layout: SheetLayout) -> (row: Int, col: Int) {
        guard !layout.charts.isEmpty else { return (0, 0) }
        let rows = SheetAxis(defaultSize: layout.defaultRowHeight, runs: layout.rowHeights, count: SheetLimits.rows)
        let cols = SheetAxis(defaultSize: layout.defaultColWidth, runs: layout.colWidths, count: SheetLimits.cols)
        var end = (row: 0, col: 0)
        for chart in layout.charts {
            let a = chart.anchor
            let bottom = rows.offset(of: a.row) + a.dy + a.height, right = cols.offset(of: a.col) + a.dx + a.width
            end.row = max(end.row, rows.index(at: bottom) + 1)
            end.col = max(end.col, cols.index(at: right) + 1)
        }
        return end
    }

    // MARK: Charts (R5 wave 2)

    /// A chart's rectangle in sheet coordinates (points × zoom), moved by a drag in progress.
    func chartSheetRect(_ chart: SheetChart) -> CGRect {
        let a = chart.anchor
        var rect = CGRect(x: (cols.offset(of: a.col) + a.dx) * zoom, y: (rows.offset(of: a.row) + a.dy) * zoom,
                          width: a.width * zoom, height: a.height * zoom)
        if let drag = chartDrag, chart.key == selectedChartKey { rect = rect.offsetBy(dx: drag.width, dy: drag.height) }
        return rect
    }

    /// A chart's rectangle in this view, in the pane of segments `x`, `y`, cut to that pane.
    func chartViewRect(_ chart: SheetChart, x: Segment, y: Segment) -> CGRect {
        let sheet = chartSheetRect(chart)
        let offset = scrollView.contentOffset
        let rect = CGRect(x: headerWidth + sheet.minX - (x == .body ? offset.x : 0), y: headerHeight + sheet.minY - (y == .body ? offset.y : 0),
                          width: sheet.width, height: sheet.height)
        return rect.intersection(segmentClip(x: x, y: y))
    }

    /// What this view shows of a chart, across the panes it is in (nil when none shows it).
    func chartViewFrame(_ chart: SheetChart) -> CGRect? {
        var frame: CGRect?
        for (x, y) in [(Segment.frozen, Segment.frozen), (.body, .frozen), (.frozen, .body), (.body, .body)] {
            let rect = chartViewRect(chart, x: x, y: y)
            guard !rect.isNull, rect.width > 0, rect.height > 0 else { continue }
            frame = frame?.union(rect) ?? rect
        }
        return frame
    }

    /// The part of this view the pane of segments `x`, `y` shows.
    private func segmentClip(x: Segment, y: Segment) -> CGRect {
        let bodyX = headerWidth + frozenWidth, bodyY = headerHeight + frozenHeight
        let x0 = x == .frozen ? headerWidth : bodyX, x1 = x == .frozen ? min(bounds.width, bodyX) : bounds.width
        let y0 = y == .frozen ? headerHeight : bodyY, y1 = y == .frozen ? min(bounds.height, bodyY) : bounds.height
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }

    /// The segments of the pane under a point of this view (nil over the headers).
    private func segments(at point: CGPoint) -> (x: Segment, y: Segment)? {
        let local = convert(point, to: scrollView)
        let px = local.x - scrollView.contentOffset.x, py = local.y - scrollView.contentOffset.y
        guard px >= headerWidth, py >= headerHeight else { return nil }
        return (px < headerWidth + frozenWidth ? .frozen : .body, py < headerHeight + frozenHeight ? .frozen : .body)
    }

    /// The topmost chart under a point of this view, in the pane that shows that point.
    func chart(at point: CGPoint) -> SheetChart? {
        guard let (x, y) = segments(at: point) else { return nil }
        return charts.last { chartViewRect($0, x: x, y: y).contains(point) }
    }

    /// The shown sheet's charts changed (the model's list after a read of the layout).
    func setCharts(_ charts: [SheetChart]) {
        self.charts = charts
        if let key = selectedChartKey, !charts.contains(where: { $0.key == key }) { selectedChartKey = nil }
        placeCharts()
    }

    func setSelectedChart(_ key: String?) {
        guard selectedChartKey != key else { return }
        selectedChartKey = key
        placeCharts()
        placeHandles()
    }

    /// A chart's picture arrived (or every chart's, with nil): the panes show it.
    func chartImagesChanged() {
        for pane in panes { pane.refreshChartContents() }
    }

    /// Places the charts in every pane (culled to what each shows) and reports the ones shown.
    func placeCharts() {
        var shown: [SheetChart] = [], keys: [String] = []
        for pane in panes where !pane.isHidden {
            for chart in pane.placeCharts() where !keys.contains(chart.key) {
                keys.append(chart.key)
                shown.append(chart)
            }
        }
        if keys != shownChartKeys {
            shownChartKeys = keys
            onChartsShown(shown)
        }
    }

    /// The charts some pane shows now.
    var shownCharts: [SheetChart] { charts.filter { shownChartKeys.contains($0.key) } }

    func setZoom(_ zoom: Double) {
        let clamped = min(Self.maxZoom, max(Self.minZoom, zoom))
        guard clamped != self.zoom else { return }
        // Keep the top-left cell in place.
        let topLeft = CGPoint(x: (scrollView.contentOffset.x + frozenWidth) / self.zoom, y: (scrollView.contentOffset.y + frozenHeight) / self.zoom)
        self.zoom = clamped
        updateHeaderSizes()
        scrollView.contentOffset = CGPoint(x: max(0, topLeft.x * clamped - frozenWidth), y: max(0, topLeft.y * clamped - frozenHeight))
        relayout(redrawAll: true)
    }

    func setSelection(_ next: SheetSelection, scroll: Bool) {
        let old = selectionRange
        selection = next.active
        selectionRange = next.range
        if scroll { scrollToSelection() }
        placeSelectionViews()
        // Headers highlight the selected rows and columns.
        if old != selectionRange {
            redrawHeaders(old)
            redrawHeaders(selectionRange)
        }
    }

    /// Scrolls so `cell` shows (⇧-arrows and ⇧-click keep the moving corner in view).
    func scroll(to cell: SheetCell) {
        scrollToCell(cell)
        placeSelectionViews()
    }

    /// A sheet covers `height` points of the grid's bottom (0: none): the selection scrolls above it.
    func setObscuredBottom(_ height: CGFloat) {
        let height = max(0, min(height, bounds.height - headerHeight - frozenHeight - 20))
        guard abs(height - obscuredBottom) > 0.5 else { return }
        obscuredBottom = height
        if height > 0 { revealSelection() }
    }

    /// Keeps the selection above what covers the grid: the whole range when it fits, else its active cell.
    func revealSelection() {
        guard let input = renderInput else { return }
        let range = clamped(selectionRange)
        let rect = SheetRenderer.frame(range, input)
        let h = length(.body, horizontal: false) - obscuredBottom
        if rect.height <= h, range.row >= frozenRows {
            var offset = scrollView.contentOffset
            let y = rect.minY - frozenHeight
            if y < offset.y { offset.y = y } else if y + rect.height > offset.y + h { offset.y = y + rect.height - h }
            offset.y = max(0, offset.y)
            if offset != scrollView.contentOffset {
                scrollView.contentOffset = offset
                growIfNeeded()
            }
        }
        scrollToCell(selection)
        placeSelectionViews()
    }

    func setCopyMarker(_ range: SheetRange?) {
        guard copyMarker != range else { return }
        copyMarker = range
        placeSelectionViews()
    }

    func setMoving(_ moving: Bool) {
        guard self.moving != moving else { return }
        self.moving = moving
        if !moving { fillPreview = nil }
        placeSelectionViews()
    }

    func setTrace(_ arrows: [SheetTools.Arrow]) {
        guard trace != arrows else { return }
        trace = arrows
        placeSelectionViews()
    }

    func setFilling(_ filling: Bool) {
        guard self.filling != filling else { return }
        self.filling = filling
        if !filling { fillPreview = nil }
        placeSelectionViews()
    }

    /// The workbook changed (an edit, undo or redo): every tile redraws as fresh cells come.
    func cellsChanged() {
        cache?.invalidate()
        requestCells()
    }

    var renderInput: SheetRenderInput? {
        guard let layout, let cache else { return nil }
        return SheetRenderInput(rows: rows, cols: cols, zoom: zoom, showGridlines: layout.showGridlines, rightToLeft: layout.rightToLeft,
                                defaultFont: layout.font, cache: cache, selection: selection, selectionRange: selectionRange,
                                copyMarker: copyMarker, fillPreview: fillPreview, filling: filling, palette: palette)
    }

    /// Light: the file on white. Dark: Senko's dark surface, ink and line tokens (`SheetPalette`).
    var palette: SheetPalette {
        guard traitCollection.userInterfaceStyle == .dark else { return .light }
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        func token(_ color: Color) -> SheetColor {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(color).resolvedColor(with: dark).getRed(&r, green: &g, blue: &b, alpha: &a)
            func byte(_ v: CGFloat) -> UInt32 { UInt32((min(1, max(0, v)) * 255).rounded()) }
            return SheetColor(rgb: byte(r) << 16 | byte(g) << 8 | byte(b))
        }
        return SheetPalette(dark: true, surface: token(SenkoColor.surface), ink: token(SenkoColor.ink), line: token(SenkoColor.line))
    }

    /// Senko's chrome tokens, resolved for this view's light or dark mode; the selected line's
    /// tint is the ember at low alpha over the raised colour.
    var headerColors: SheetHeaderColors {
        let traits = traitCollection
        func token(_ color: Color) -> UIColor { UIColor(color).resolvedColor(with: traits) }
        let raised = token(SenkoColor.raised), ember = token(SenkoColor.ember)
        return SheetHeaderColors(background: raised, text: token(SenkoColor.secondary), line: token(SenkoColor.line),
                                 selectedBackground: Self.blend(ember, over: raised, alpha: 0.22), selectedText: ember)
    }

    private static func blend(_ top: UIColor, over bottom: UIColor, alpha: CGFloat) -> UIColor {
        var (r1, g1, b1, a1, r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0, 0, 0, 0, 0)
        top.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        bottom.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        // style: exception (Document and canvas content: a grid header colour blended from two palette colours)
        return UIColor(red: r1 * alpha + r2 * (1 - alpha), green: g1 * alpha + g2 * (1 - alpha), blue: b1 * alpha + b2 * (1 - alpha), alpha: 1)
    }

    // MARK: Geometry

    var frozenWidth: CGFloat { cols.offset(of: frozenCols) * zoom }
    var frozenHeight: CGFloat { rows.offset(of: frozenRows) * zoom }
    var headerSize: CGSize { CGSize(width: headerWidth, height: headerHeight) }

    private func updateHeaderSizes() {
        let sizes = SheetRenderer.headerSizes(zoom: zoom, maxRow: rows.count)
        headerHeight = sizes.columnHeight
        headerWidth = sizes.rowWidth
    }

    func start(_ segment: Segment, horizontal: Bool) -> CGFloat {
        switch segment {
        case .header: 0
        case .frozen: horizontal ? headerWidth : headerHeight
        case .body: horizontal ? headerWidth + frozenWidth : headerHeight + frozenHeight
        }
    }

    func length(_ segment: Segment, horizontal: Bool) -> CGFloat {
        let total = horizontal ? scrollView.bounds.width : scrollView.bounds.height
        switch segment {
        case .header: return horizontal ? headerWidth : headerHeight
        case .frozen: return min(horizontal ? frozenWidth : frozenHeight, max(0, total - (horizontal ? headerWidth : headerHeight)))
        case .body: return max(0, total - start(.body, horizontal: horizontal))
        }
    }

    /// Where a pane's content starts in sheet coordinates (points × zoom).
    func sheetOrigin(_ segment: Segment, horizontal: Bool) -> CGFloat {
        segment == .body ? (horizontal ? frozenWidth : frozenHeight) : 0
    }

    func lines(_ segment: Segment, horizontal: Bool) -> Range<Int> {
        let frozen = horizontal ? frozenCols : frozenRows
        let count = horizontal ? cols.count : rows.count
        return segment == .frozen ? 0..<frozen : frozen..<max(frozen, count)
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        relayout(redrawAll: false)
    }

    private func relayout(redrawAll: Bool) {
        updateHeaderSizes()
        let width = headerWidth + cols.length * zoom
        let height = headerHeight + rows.length * zoom
        if scrollView.contentSize != CGSize(width: width, height: height) {
            scrollView.contentSize = CGSize(width: width, height: height)
        }
        placePanes()
        if redrawAll { for pane in panes { pane.redrawAll() } }
        requestCells()
    }

    private func placePanes() {
        let offset = scrollView.contentOffset
        for pane in panes {
            let frame = CGRect(x: offset.x + start(pane.x, horizontal: true), y: offset.y + start(pane.y, horizontal: false),
                               width: length(pane.x, horizontal: true), height: length(pane.y, horizontal: false))
            if pane.frame != frame { pane.frame = frame }
            let origin = CGPoint(x: pane.x == .body ? offset.x : 0, y: pane.y == .body ? offset.y : 0)
            if pane.bounds.origin != origin { pane.bounds.origin = origin }
            pane.isHidden = frame.width <= 0 || frame.height <= 0
            if !pane.isHidden { pane.layoutTiles() }
        }
        frozenColumnLine.isHidden = frozenCols == 0
        frozenRowLine.isHidden = frozenRows == 0
        frozenColumnLine.frame = CGRect(x: offset.x + headerWidth + frozenWidth - 0.75, y: offset.y, width: 1.5, height: scrollView.bounds.height)
        frozenRowLine.frame = CGRect(x: offset.x, y: offset.y + headerHeight + frozenHeight - 0.75, width: scrollView.bounds.width, height: 1.5)
        scrollView.bringSubviewToFront(frozenColumnLine)
        scrollView.bringSubviewToFront(frozenRowLine)
        placeCharts()
        placeHandles()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        growIfNeeded()
        placePanes()
        requestCells()
    }

    /// The grid reaches 200 rows past what the user can see; scrolling on adds more, to Excel's limit.
    private func growIfNeeded() {
        let offset = scrollView.contentOffset
        let bottom = (offset.y + scrollView.bounds.height * 3) / zoom
        let right = (offset.x + scrollView.bounds.width * 3) / zoom
        var grew = false
        if bottom > rows.length, rows.count < SheetLimits.rows {
            rows.count = min(SheetLimits.rows, rows.count + 500)
            grew = true
        }
        if right > cols.length, cols.count < SheetLimits.cols {
            cols.count = min(SheetLimits.cols, cols.count + 20)
            grew = true
        }
        if grew {
            updateHeaderSizes()
            scrollView.contentSize = CGSize(width: headerWidth + cols.length * zoom, height: headerHeight + rows.length * zoom)
        }
    }

    /// Asks the cache for the cells the panes show, plus half a screen around them.
    private func requestCells() {
        guard let cache, rows.count > 0, cols.count > 0 else { return }
        let offset = scrollView.contentOffset
        let w = length(.body, horizontal: true), h = length(.body, horizontal: false)
        let x0 = offset.x + frozenWidth - w / 2, x1 = offset.x + frozenWidth + w * 1.5
        let y0 = offset.y + frozenHeight - h / 2, y1 = offset.y + frozenHeight + h * 1.5
        let bodyRows = rows.span(from: max(0, y0) / zoom, to: y1 / zoom)
        let bodyCols = cols.span(from: max(0, x0) / zoom, to: x1 / zoom)
        var regions = [(bodyRows, bodyCols)]
        if frozenRows > 0 { regions.append((SheetSpan(first: 0, last: frozenRows - 1), bodyCols)) }
        if frozenCols > 0 { regions.append((bodyRows, SheetSpan(first: 0, last: frozenCols - 1))) }
        if frozenRows > 0 && frozenCols > 0 { regions.append((SheetSpan(first: 0, last: frozenRows - 1), SheetSpan(first: 0, last: frozenCols - 1))) }
        cache.want(regions)
    }

    /// Redraws the tiles showing these cells (with room for text spilling into them).
    private func redraw(_ range: SheetRange) {
        guard let input = renderInput else { return }
        let spill = SheetRenderer.spill
        let wide = SheetRange(row: range.row, col: max(0, range.col - spill), rows: range.rows, cols: range.cols + 2 * spill)
        let rect = SheetRenderer.frame(wide, input)
        for pane in panes { pane.redraw(sheetRect: rect) }
        if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .layoutChanged, argument: nil) }
    }

    private func redrawHeaders(_ range: SheetRange) {
        guard let input = renderInput else { return }
        let rect = SheetRenderer.frame(clamped(range), input)
        for pane in panes where pane.x == .header || pane.y == .header { pane.redraw(sheetRect: rect) }
    }

    /// The range cut to the lines the grid has (whole rows and columns reach Excel's limits).
    func clamped(_ range: SheetRange) -> SheetRange {
        let rowEnd = min(range.row + range.rows, max(rows.count, range.row + 1))
        let colEnd = min(range.col + range.cols, max(cols.count, range.col + 1))
        return SheetRange(row: range.row, col: range.col, rows: max(1, rowEnd - range.row), cols: max(1, colEnd - range.col))
    }

    private func scrollToSelection() { scrollToCell(selection) }

    private func scrollToCell(_ cell: SheetCell) {
        guard let input = renderInput else { return }
        let active = cache?.merge(at: cell.row, cell.col) ?? SheetRange(row: cell.row, col: cell.col, rows: 1, cols: 1)
        let rect = SheetRenderer.frame(active, input)
        var offset = scrollView.contentOffset
        let w = length(.body, horizontal: true), h = max(1, length(.body, horizontal: false) - obscuredBottom)
        let selection = cell
        if selection.col >= frozenCols {
            let x = rect.minX - frozenWidth
            if x < offset.x { offset.x = x } else if x + rect.width > offset.x + w { offset.x = min(x, x + rect.width - w) }
        }
        if selection.row >= frozenRows {
            let y = rect.minY - frozenHeight
            if y < offset.y { offset.y = y } else if y + rect.height > offset.y + h { offset.y = min(y, y + rect.height - h) }
        }
        offset.x = max(0, offset.x)
        offset.y = max(0, offset.y)
        if offset != scrollView.contentOffset {
            scrollView.contentOffset = offset
            growIfNeeded()
        }
    }

    /// The cell under a point in this view, if it is over cells; a header picks its line.
    func cell(at point: CGPoint) -> SheetCell? {
        let local = convert(point, to: scrollView)
        let offset = scrollView.contentOffset
        let px = local.x - offset.x, py = local.y - offset.y
        func sheet(_ p: CGFloat, horizontal: Bool) -> (Segment, CGFloat) {
            let header = horizontal ? headerWidth : headerHeight
            let frozen = horizontal ? frozenWidth : frozenHeight
            if p < header { return (.header, 0) }
            if p < header + frozen { return (.frozen, p - header) }
            return (.body, p - header + (horizontal ? offset.x : offset.y))
        }
        let (xs, x) = sheet(px, horizontal: true)
        let (ys, y) = sheet(py, horizontal: false)
        if xs == .header && ys == .header { return nil }
        let col = xs == .header ? selection.col : cols.index(at: x / zoom)
        let row = ys == .header ? selection.row : rows.index(at: y / zoom)
        return SheetCell(row: min(row, rows.count - 1), col: min(col, cols.count - 1))
    }

    /// What a point in this view is over.
    enum Hit: Equatable {
        case cell(SheetCell)
        case columnHeader(Int)
        case rowHeader(Int)
        case corner
    }

    func hit(at point: CGPoint) -> Hit {
        let local = convert(point, to: scrollView)
        let px = local.x - scrollView.contentOffset.x, py = local.y - scrollView.contentOffset.y
        let inColumnHeader = py < headerHeight, inRowHeader = px < headerWidth
        if inColumnHeader && inRowHeader { return .corner }
        guard let cell = cell(at: point) else { return .corner }
        if inColumnHeader { return .columnHeader(cell.col) }
        if inRowHeader { return .rowHeader(cell.row) }
        return .cell(cell)
    }

    /// The top-left of a merge stands for the whole merge.
    private func anchor(_ cell: SheetCell) -> SheetCell {
        guard let merge = cache?.merge(at: cell.row, cell.col) else { return cell }
        return SheetCell(row: merge.row, col: merge.col)
    }

    /// A point in sheet coordinates (points × zoom) shown in this view, for the pane showing
    /// line `row` and column `col`.
    private func viewPoint(_ sheet: CGPoint, row: Int, col: Int) -> CGPoint {
        let offset = scrollView.contentOffset
        return CGPoint(x: col < frozenCols ? headerWidth + sheet.x : headerWidth + sheet.x - offset.x,
                       y: row < frozenRows ? headerHeight + sheet.y : headerHeight + sheet.y - offset.y)
    }

    /// The selection's two handles in this view: top-left and bottom-right (nil off screen, or
    /// scrolled under the frozen panes).
    func handleCenters() -> (topLeft: CGPoint?, bottomRight: CGPoint?) {
        guard let input = renderInput else { return (nil, nil) }
        let range = selectionRange
        let rect = SheetRenderer.frame(range, input)
        let last = (row: range.row + range.rows - 1, col: range.col + range.cols - 1)
        let topLeft = viewPoint(CGPoint(x: rect.minX, y: rect.minY), row: range.row, col: range.col)
        let bottomRight = viewPoint(CGPoint(x: rect.maxX, y: rect.maxY), row: last.row, col: last.col)
        func shown(_ point: CGPoint, row: Int, col: Int) -> CGPoint? {
            let left = headerWidth + (col < frozenCols ? 0 : frozenWidth), top = headerHeight + (row < frozenRows ? 0 : frozenHeight)
            let area = CGRect(x: left, y: top, width: bounds.width - left, height: bounds.height - top).insetBy(dx: -4, dy: -4)
            return area.contains(point) ? point : nil
        }
        return (shown(topLeft, row: range.row, col: range.col), shown(bottomRight, row: last.row, col: last.col))
    }

    /// Places the outline, ants and fill preview in each pane, and the handles above them all.
    private func placeSelectionViews() {
        for pane in panes { pane.placeSelection() }
        placeHandles()
    }

    private func placeHandles() {
        let centers = handleCenters()
        // The pointer shows the square fill handle instead of the round touch handles (fill mode keeps its handle).
        let square = pointerMode && !filling
        // A selected chart has its own handles; a cell handle never shows over a chart (charts sit above
        // the cells, as in Excel; review R5e, M12).
        let underChart: (CGPoint) -> Bool = { [unowned self] point in
            guard let (x, y) = self.segments(at: point) else { return false }
            return self.charts.contains { self.chartViewRect($0, x: x, y: y).contains(point) }
        }
        for (index, center) in [centers.topLeft, centers.bottomRight].enumerated() {
            let handle = handleViews[index]
            handle.isHidden = center == nil || square || selectedChartKey != nil || center.map(underChart) == true
            guard let center else { continue }
            handle.fill = index == 1 && filling
            handle.center = center
        }
        fillSquare.isHidden = !square || centers.bottomRight == nil || selectedChartKey != nil || centers.bottomRight.map(underChart) == true
        if let corner = centers.bottomRight { fillSquare.center = corner }
        for handle in handleViews { bringSubviewToFront(handle) }
        bringSubviewToFront(fillSquare)
    }

    /// The selection's frame in this view, cut to what the grid shows (the edit menu sits beside it).
    func selectionFrame() -> CGRect? {
        guard let input = renderInput else { return nil }
        let range = clamped(selectionRange)
        let rect = SheetRenderer.frame(range, input)
        let last = (row: range.row + range.rows - 1, col: range.col + range.cols - 1)
        let a = viewPoint(CGPoint(x: rect.minX, y: rect.minY), row: range.row, col: range.col)
        let b = viewPoint(CGPoint(x: rect.maxX, y: rect.maxY), row: last.row, col: last.col)
        let frame = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        let visible = frame.intersection(CGRect(x: headerWidth, y: headerHeight, width: bounds.width - headerWidth, height: bounds.height - headerHeight))
        return visible.isNull ? nil : visible
    }

    // MARK: Gestures

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        becomeFirstResponder()
        let point = gesture.location(in: self)
        let hit = hit(at: point)
        if gesture.modifierFlags.contains(.shift), !filling {
            // ⇧-click extends the selection from the active cell (or the header selection's first line).
            switch hit {
            case .cell(let cell): onExtend(anchor(cell))
            case .columnHeader(let col):
                let picked = SheetSelection.columns(selection.col, col)
                onSelectRange(picked.range, picked.active, true)
            case .rowHeader(let row):
                let picked = SheetSelection.rows(selection.row, row)
                onSelectRange(picked.range, picked.active, true)
            case .corner: break
            }
            return
        }
        // R5 wave 2: a tap on a chart selects it (charts sit above the cells); anywhere else a chart's
        // selection ends.
        if !filling, let chart = chart(at: point) {
            if chart.key == selectedChartKey, !pointerMode {
                showChartMenu(chart, at: point)
            } else {
                onChartSelect(chart)
            }
            return
        }
        if selectedChartKey != nil { onChartSelect(nil) }
        if filling {
            // A tap ends fill mode (and picks what it touched).
            onEndFill()
        } else if moving {
            onEndMove()
        } else if !pointerMode, case .cell(let cell) = hit, SheetRenderer.contains(selectionRange, cell.row, cell.col) {
            // A tap on the selection opens its menu (a click selects, as on a desktop).
            showMenu(at: point)
            return
        }
        switch hit {
        case .cell(let cell): onSelect(anchor(cell))
        case .columnHeader(let col):
            let picked = SheetSelection.columns(col, col)
            onSelectRange(picked.range, picked.active, true)
        case .rowHeader(let row):
            let picked = SheetSelection.rows(row, row)
            onSelectRange(picked.range, picked.active, true)
        case .corner: break
        }
    }

    /// A long press (or a secondary click) on a cell or a header picks it first when it is
    /// outside the selection. False over the corner.
    private func pickForMenu(at point: CGPoint) -> Bool {
        switch hit(at: point) {
        case .cell(let cell):
            if !SheetRenderer.contains(selectionRange, cell.row, cell.col) { onSelect(anchor(cell)) }
        case .columnHeader(let col):
            if !(selectionRange.rows >= SheetLimits.rows && selectionRange.col <= col && col < selectionRange.col + selectionRange.cols) {
                let picked = SheetSelection.columns(col, col)
                onSelectRange(picked.range, picked.active, true)
            }
        case .rowHeader(let row):
            if !(selectionRange.cols >= SheetLimits.cols && selectionRange.row <= row && row < selectionRange.row + selectionRange.rows) {
                let picked = SheetSelection.rows(row, row)
                onSelectRange(picked.range, picked.active, true)
            }
        case .corner: return false
        }
        return true
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        // A press on a handle (over the cells; the header band is the headers') drags it: no menu there.
        let handles = handleCenters()
        var overCells = false
        if case .cell = hit(at: location) { overCells = true }
        let onHandle = overCells && [handles.topLeft, handles.bottomRight].contains { center in
            center.map { hypot($0.x - location.x, $0.y - location.y) <= Self.handleReach } ?? false
        }
        // R5 wave 2: a press on a chart selects it and opens its own menu.
        if !filling, let chart = chart(at: location) {
            if chart.key != selectedChartKey { onChartSelect(chart) }
            becomeFirstResponder()
            guard let menu = chartMenu(chart) else { return nil }
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
        }
        guard !filling, !onHandle, pickForMenu(at: location) else { return nil }
        becomeFirstResponder()
        let entries = menuEntries()
        guard !entries.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            SheetsMenu.uiMenu(entries) { action in self?.onAction(action) }
        }
    }

    /// The menu lifts the selection, not the whole grid.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        targetedSelectionPreview()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
                                dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        targetedSelectionPreview()
    }

    private func targetedSelectionPreview() -> UITargetedPreview? {
        let chartFrame = selectedChartKey.flatMap { key in charts.first { $0.key == key } }.flatMap(chartViewFrame)
        guard let frame = chartFrame ?? selectionFrame(), frame.width > 0, frame.height > 0 else { return nil }
        let parameters = UIPreviewParameters()
        // style: exception (Document and canvas content: the selection's lift preview outline on the grid)
        parameters.visiblePath = UIBezierPath(roundedRect: frame.insetBy(dx: -2, dy: -2), cornerRadius: 4)
        return UITargetedPreview(view: self, parameters: parameters, target: UIPreviewTarget(container: self, center: CGPoint(x: bounds.midX, y: bounds.midY)))
    }

    /// The chart's menu as the edit-menu bar, beside it (a tap on the selected chart).
    private var chartMenuShown: SheetChart?

    func showChartMenu(_ chart: SheetChart, at point: CGPoint) {
        chartMenuShown = chart
        editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: "chart", sourcePoint: point))
    }

    /// The edit-menu bar for the selection: Cut, Copy, Paste and Fill (a long press has them all).
    func showMenu(at point: CGPoint) {
        chartMenuShown = nil
        guard !SheetsMenu.quick(menuEntries()).isEmpty else { return }
        editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        if configuration.identifier as? String == "chart", let chart = chartMenuShown { return chartMenu(chart) }
        return SheetsMenu.uiMenu(SheetsMenu.quick(menuEntries())) { [weak self] action in self?.onAction(action) }
    }

    /// The bar sits beside the selection, above or below it, never over it.
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        if configuration.identifier as? String == "chart" { return CGRect(origin: configuration.sourcePoint, size: .zero) }
        return selectionFrame() ?? CGRect(origin: configuration.sourcePoint, size: .zero)
    }

    /// Handles and headers drag the selection; the fill handle drags a fill. Anything else scrolls.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dragPan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let translation = dragPan.translation(in: self)
        let now = dragPan.location(in: self)
        let start = CGPoint(x: now.x - translation.x, y: now.y - translation.y)
        drag = dragKind(at: start)
        return drag != nil
    }

    private func dragKind(at point: CGPoint) -> Drag? {
        if moving {
            // Move mode: only a drag that starts on the selection does anything (it moves the block).
            guard case .cell(let cell) = hit(at: point), SheetRenderer.contains(selectionRange, cell.row, cell.col) else { return nil }
            return .move(source: selectionRange, grab: cell)
        }
        // R5 wave 2: the selected chart drags (anything else over a chart scrolls).
        if !filling, let chart = chart(at: point) {
            return chart.key == selectedChartKey && !chart.isUnsupported ? .chart(chart) : nil
        }
        if pointerMode, let drag = pointerDragKind(at: point) { return drag }
        let handles = handleCenters()
        func near(_ center: CGPoint?) -> Bool {
            guard let center else { return false }
            return hypot(center.x - point.x, center.y - point.y) <= Self.handleReach
        }
        let range = selectionRange
        let first = SheetCell(row: range.row, col: range.col)
        let last = SheetCell(row: range.row + range.rows - 1, col: range.col + range.cols - 1)
        // A drag that starts in the header band selects lines, even beside a handle at the corner.
        switch hit(at: point) {
        case .columnHeader(let col): return filling ? nil : .columns(anchor: col)
        case .rowHeader(let row): return filling ? nil : .rows(anchor: row)
        case .corner: return nil
        case .cell: break
        }
        if near(handles.bottomRight) { return filling ? .fill(source: range) : .handle(anchor: first) }
        if filling { return nil }
        if near(handles.topLeft) { return .handle(anchor: last) }
        return nil
    }

    @objc private func dragged(_ gesture: UIPanGestureRecognizer) {
        guard let drag else { return }
        let point = gesture.location(in: self)
        if gesture.state == .changed { autoScroll(near: point) }
        let ended = gesture.state == .ended
        guard gesture.state == .changed || ended else {
            if gesture.state == .cancelled || gesture.state == .failed { finishDrag() }
            return
        }
        if case .chart(let chart) = drag {
            let moved = gesture.translation(in: self)
            chartDrag = ended ? nil : CGSize(width: moved.x, height: moved.y)
            placeCharts()
            if ended {
                // Where its top-left landed (unzoomed), as the cell under it: `chart.move`.
                let a = chart.anchor
                let x = cols.offset(of: a.col) + a.dx + moved.x / zoom, y = rows.offset(of: a.row) + a.dy + moved.y / zoom
                let cell = SheetCell(row: rows.index(at: max(0, y)), col: cols.index(at: max(0, x)))
                if cell.row != a.row || cell.col != a.col { onChartMove(chart, cell) }
                finishDrag()
            }
            return
        }
        guard let cell = cell(at: point) else { return }
        switch drag {
        case .handle(let anchor):
            let range = SheetRange(row: min(anchor.row, cell.row), col: min(anchor.col, cell.col),
                                   rows: abs(anchor.row - cell.row) + 1, cols: abs(anchor.col - cell.col) + 1)
            let active = SheetRenderer.contains(range, selection.row, selection.col) ? selection : anchor
            onSelectRange(range, active, ended)
        case .columns(let anchor):
            let picked = SheetSelection.columns(anchor, cell.col)
            onSelectRange(picked.range, picked.active, ended)
        case .rows(let anchor):
            let picked = SheetSelection.rows(anchor, cell.row)
            onSelectRange(picked.range, picked.active, ended)
        case .cells(let anchor):
            let range = SheetRange(row: min(anchor.row, cell.row), col: min(anchor.col, cell.col),
                                   rows: abs(anchor.row - cell.row) + 1, cols: abs(anchor.col - cell.col) + 1)
            onSelectRange(range, anchor, ended)
        case .resize(let line, let start):
            let moved = gesture.translation(in: self)
            let delta = (line.isColumn ? moved.x : moved.y) / zoom
            let points = max(0, ((start + delta) * 4).rounded() / 4)
            resizing = ended ? nil : (line, points)
            placeResizeGuide()
            if ended, points != start { onResize(line, points) }
        case .chart: break
        case .move(let source, let grab):
            let target = SheetTools.moveTarget(source: source, grab: grab, to: cell)
            if ended {
                fillPreview = nil
                placeSelectionViews()
                onMove(source, SheetCell(row: target.row, col: target.col))
            } else if fillPreview != target {
                fillPreview = target
                placeSelectionViews()
            }
        case .fill(let source):
            let target = SheetSelection.fillTarget(source: source, to: cell)
            if ended {
                fillPreview = nil
                placeSelectionViews()
                // ⌥ or ⌃ held: a copy rather than a series.
                let copy = !gesture.modifierFlags.intersection([.alternate, .control]).isEmpty
                if let target { onFill(target, copy) }
            } else if fillPreview != target {
                fillPreview = target
                placeSelectionViews()
            }
        }
        if ended { finishDrag() }
    }

    private func finishDrag() {
        drag = nil
        if chartDrag != nil {
            chartDrag = nil
            placeCharts()
        }
        if resizing != nil {
            resizing = nil
            placeResizeGuide()
        }
        if fillPreview != nil {
            fillPreview = nil
            placeSelectionViews()
        }
    }

    /// A drag held near the grid's edge scrolls that way.
    private func autoScroll(near point: CGPoint) {
        let edge: CGFloat = 28, step: CGFloat = 16
        var offset = scrollView.contentOffset
        if point.x > bounds.width - edge { offset.x += step } else if point.x < headerWidth + frozenWidth + edge, offset.x > 0 { offset.x -= step }
        if point.y > bounds.height - edge { offset.y += step } else if point.y < headerHeight + frozenHeight + edge, offset.y > 0 { offset.y -= step }
        let maxX = max(0, scrollView.contentSize.width - scrollView.bounds.width)
        let maxY = max(0, scrollView.contentSize.height - scrollView.bounds.height)
        offset = CGPoint(x: min(maxX, max(0, offset.x)), y: min(maxY, max(0, offset.y)))
        if offset != scrollView.contentOffset { scrollView.contentOffset = offset }
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        becomeFirstResponder()
        if let chart = chart(at: gesture.location(in: self)) { return onChartSelect(chart) }
        guard let cell = cell(at: gesture.location(in: self)) else { return }
        onSelect(anchor(cell))
        onEdit(nil)
    }

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            let location = gesture.location(in: scrollView)
            let p = CGPoint(x: location.x - scrollView.contentOffset.x, y: location.y - scrollView.contentOffset.y)
            let sheet = CGPoint(x: (p.x - headerWidth + scrollView.contentOffset.x) / zoom, y: (p.y - headerHeight + scrollView.contentOffset.y) / zoom)
            pinchStart = (zoom, sheet, p)
        case .changed:
            guard let start = pinchStart else { return }
            let zoom = min(Self.maxZoom, max(Self.minZoom, start.zoom * gesture.scale))
            guard abs(zoom - self.zoom) > 0.005 else { return }
            self.zoom = zoom
            updateHeaderSizes()
            scrollView.contentSize = CGSize(width: headerWidth + cols.length * zoom, height: headerHeight + rows.length * zoom)
            scrollView.contentOffset = CGPoint(x: max(0, start.sheet.x * zoom - start.location.x + headerWidth),
                                               y: max(0, start.sheet.y * zoom - start.location.y + headerHeight))
            placePanes()
            for pane in panes { pane.redrawAll() }
            placeSelectionViews()
        case .ended, .cancelled, .failed:
            pinchStart = nil
            relayout(redrawAll: false)
            onZoom(zoom)
        default: break
        }
    }

    /// The handle and header drag may start while the context menu's press is still deciding
    /// (that press begins at touch-down to lift the selection; a drag then cancels the menu).
    /// Never with the scroll view's pan or the pinch.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === dragPan else { return false }
        return !(other === scrollView.panGestureRecognizer || other is UIPinchGestureRecognizer || other is UITapGestureRecognizer)
    }

    // MARK: Hardware keyboard (OfficeShortcuts.sheets; Android: SheetKeys)

    override var canBecomeFirstResponder: Bool { true }

    /// The Sheets shortcut table as key commands, listed in the ⌘-hold overlay. The clipboard keys and
    /// ⌘A use the standard actions (a paste the system starts reads the clipboard without asking).
    override var keyCommands: [UIKeyCommand]? { Self.sheetKeyCommands() }

    static func sheetKeyCommands() -> [UIKeyCommand] {
        OfficeShortcuts.sheets.flatMap { shortcut in
            shortcut.keys.filter { $0.platforms.contains("ios") }.map { key in
                // A hidden alternate (Backspace) works but has no title, so the ⌘-hold overlay doesn't list it.
                let title = key.hidden ? "" : Self.title(shortcut.command)
                let command = UIKeyCommand(title: title, action: action(for: shortcut.command), input: input(key.key),
                                           modifierFlags: OfficeKeyCommands.flags(key.modifiers), propertyList: shortcut.command.rawValue,
                                           attributes: key.hidden ? [.hidden] : [])
                command.discoverabilityTitle = key.hidden ? nil : title
                if key.hidden { command.attributes.insert(.hidden) }
                command.wantsPriorityOverSystemBehavior = true
                // R5: a held key repeats only for moves, extends, Undo and Redo; ⌘B and the other
                // one-shot commands run once per press.
                command.repeatBehavior = SheetsDocumentModel.repeatsWhileHeld(shortcut.command) ? .repeatable : .nonRepeatable
                return command
            }
        }
    }

    /// The key command's input for a table key name.
    static func input(_ key: String) -> String {
        switch key {
        case "enter": "\r"
        case "tab": "\t"
        case "escape": UIKeyCommand.inputEscape
        case "delete": UIKeyCommand.inputDelete
        case "backspace": "\u{8}"
        case "f2": UIKeyCommand.f2
        case "up": UIKeyCommand.inputUpArrow
        case "down": UIKeyCommand.inputDownArrow
        case "left": UIKeyCommand.inputLeftArrow
        case "right": UIKeyCommand.inputRightArrow
        default: key
        }
    }

    private static func action(for command: OfficeShortcuts.SheetCommand) -> Selector {
        switch command {
        case .cut: #selector(UIResponderStandardEditActions.cut(_:))
        case .copy: #selector(UIResponderStandardEditActions.copy(_:))
        case .paste: #selector(UIResponderStandardEditActions.paste(_:))
        case .selectAll: #selector(UIResponderStandardEditActions.selectAll(_:))
        default: #selector(performSheetShortcut(_:))
        }
    }

    /// The localized title (the ⌘-hold overlay): the menu item's or button's own word where there is one.
    static func title(_ command: OfficeShortcuts.SheetCommand) -> String {
        switch command {
        case .bold: AppLocalized("Bold")
        case .italic: AppLocalized("Italic")
        case .underline: AppLocalized("Underline")
        case .cut: AppLocalized("Cut")
        case .copy: AppLocalized("Copy")
        case .paste: AppLocalized("Paste")
        case .pasteValues: AppLocalized("Paste Values")
        case .undo: AppLocalized("Undo")
        case .redo: AppLocalized("Redo")
        case .fillDown: AppLocalized("Fill Down")
        case .fillRight: AppLocalized("Fill Right")
        case .clear: AppLocalized("Clear Contents")
        case .editCell: AppLocalized("Edit Cell")
        case .cancel: AppLocalized("Cancel Edit or Copy")
        case .selectAll: AppLocalized("Select All")
        case .moveDown: AppLocalized("Move Down (key command)")
        case .moveUp: AppLocalized("Move Up (key command)")
        case .moveRight: AppLocalized("Move Right (key command)")
        case .moveLeft: AppLocalized("Move Left (key command)")
        case .extendDown: AppLocalized("Extend Selection Down")
        case .extendUp: AppLocalized("Extend Selection Up")
        case .extendRight: AppLocalized("Extend Selection Right")
        case .extendLeft: AppLocalized("Extend Selection Left")
        }
    }

    @objc func performSheetShortcut(_ sender: Any?) {
        guard let raw = (sender as? UICommand)?.propertyList as? String, let command = OfficeShortcuts.SheetCommand(rawValue: raw) else { return }
        // The arrows move on screen: a right-to-left sheet is drawn mirrored.
        if layout?.rightToLeft == true, let key = (sender as? UIKeyCommand)?.input,
           key == UIKeyCommand.inputLeftArrow || key == UIKeyCommand.inputRightArrow {
            switch command {
            case .moveLeft: _ = onShortcut(.moveRight); return
            case .moveRight: _ = onShortcut(.moveLeft); return
            default: break
            }
        }
        _ = onShortcut(command)
    }

    // The standard edit commands (the menu's Paste, and the keyboard's ⌘X, ⌘C, ⌘V, ⌘A, ⌘B, ⌘I, ⌘U)
    // reach the grid as its first responder. A paste the system started reads the clipboard without asking.
    override func cut(_ sender: Any?) { _ = onShortcut(.cut) }
    override func copy(_ sender: Any?) { _ = onShortcut(.copy) }
    override func paste(_ sender: Any?) { _ = onShortcut(.paste) }
    override func selectAll(_ sender: Any?) { _ = onShortcut(.selectAll) }
    override func toggleBoldface(_ sender: Any?) { _ = onShortcut(.bold) }
    override func toggleItalics(_ sender: Any?) { _ = onShortcut(.italic) }
    override func toggleUnderline(_ sender: Any?) { _ = onShortcut(.underline) }

    /// The system's own Bold, Italic, Underline and clipboard commands (the main menu's ⌘B, ⌘I, ⌘U,
    /// ⌘X, ⌘C, ⌘V and ⌘A) don't repeat while held over the grid either (R5).
    override func validate(_ command: UICommand) {
        super.validate(command)
        if Self.oneShotStandardActions.contains(command.action) { command.repeatBehavior = .nonRepeatable }
    }

    static let oneShotStandardActions: Set<Selector> = [
        #selector(UIResponderStandardEditActions.toggleBoldface(_:)), #selector(UIResponderStandardEditActions.toggleItalics(_:)),
        #selector(UIResponderStandardEditActions.toggleUnderline(_:)), #selector(UIResponderStandardEditActions.cut(_:)),
        #selector(UIResponderStandardEditActions.copy(_:)), #selector(UIResponderStandardEditActions.paste(_:)),
        #selector(UIResponderStandardEditActions.selectAll(_:)),
    ]

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(cut(_:)): canPerform(.cut)
        case #selector(copy(_:)): canPerform(.copy)
        case #selector(paste(_:)): canPerform(.paste)
        case #selector(selectAll(_:)), #selector(toggleBoldface(_:)), #selector(toggleItalics(_:)), #selector(toggleUnderline(_:)),
             #selector(performSheetShortcut(_:)): true
        default: super.canPerformAction(action, withSender: sender)
        }
    }

    /// What a key that is no shortcut types into the cell: its character, with ⌥ applied ("€", "@" on
    /// some layouts). ⌘ is the shortcuts' and the system's, and ⌃ without ⌥ is a shortcut's.
    static func typed(_ characters: String, modifiers: UIKeyModifierFlags) -> String? {
        if modifiers.contains(.command) || (modifiers.contains(.control) && !modifiers.contains(.alternate)) { return nil }
        guard !characters.isEmpty, characters.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }),
              !characters.unicodeScalars.contains(where: { (0xF700...0xF8FF).contains($0.value) }) else { return nil }
        return characters
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key, let typed = Self.typed(key.characters, modifiers: key.modifierFlags) else { continue }
            onEdit(typed)
            handled = true
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    // MARK: Pointer (trackpad and mouse)

    /// Any press says which input came last: a pointer shows the square fill handle and selects by dragging.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        setPointerMode(touch.type == .indirectPointer)
        return true
    }

    func setPointerMode(_ on: Bool) {
        guard pointerMode != on else { return }
        pointerMode = on
        if !on { setHover(nil) }
        placeHandles()
    }

    @objc private func hovered(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            // Hover only tints: the input mode follows presses (a cursor resting over the window isn't a click).
            if case .cell(let cell) = hit(at: gesture.location(in: self)) { setHover(anchor(cell)) } else { setHover(nil) }
        default:
            setHover(nil)
        }
    }

    func setHover(_ cell: SheetCell?) {
        guard hoverCell != cell else { return }
        hoverCell = cell
        for pane in panes { pane.placeSelection() }
    }

    /// The header border near `point` (within `borderReach`), as the line whose far edge it is.
    func border(at point: CGPoint) -> Line? {
        guard let input = renderInput else { return nil }
        let local = convert(point, to: scrollView)
        let px = local.x - scrollView.contentOffset.x, py = local.y - scrollView.contentOffset.y
        if py < headerHeight, px >= headerWidth, case .columnHeader(let col)? = Optional(hit(at: point)) {
            for c in [col, col - 1] where c >= 0 {
                let rect = SheetRenderer.frame(SheetRange(row: 0, col: c, rows: 1, cols: 1), input)
                let edge = viewPoint(CGPoint(x: rect.maxX, y: 0), row: 0, col: c).x
                if abs(edge - point.x) <= Self.borderReach { return .column(c) }
            }
        }
        if px < headerWidth, py >= headerHeight, case .rowHeader(let row)? = Optional(hit(at: point)) {
            for r in [row, row - 1] where r >= 0 {
                let rect = SheetRenderer.frame(SheetRange(row: r, col: 0, rows: 1, cols: 1), input)
                let edge = viewPoint(CGPoint(x: 0, y: rect.maxY), row: r, col: 0).y
                if abs(edge - point.y) <= Self.borderReach { return .row(r) }
            }
        }
        return nil
    }

    /// The square fill handle's frame, with some slack, when the pointer shows it.
    private func fillSquareTarget() -> CGRect? {
        guard pointerMode, !filling, !fillSquare.isHidden else { return nil }
        return fillSquare.frame.insetBy(dx: -3, dy: -3)
    }

    /// A pointer drag: a header border resizes, the square fills, cells select a range.
    private func pointerDragKind(at point: CGPoint) -> Drag? {
        if let line = border(at: point) {
            return .resize(line, start: line.isColumn ? cols.size(of: line.index) : rows.size(of: line.index))
        }
        if let square = fillSquareTarget(), square.contains(point) { return .fill(source: selectionRange) }
        if !filling, case .cell(let cell) = hit(at: point) {
            let start = anchor(cell)
            onSelect(start)
            return .cells(anchor: start)
        }
        return nil
    }

    private func placeResizeGuide() {
        guard let resizing, let input = renderInput else {
            resizeGuide.isHidden = true
            return
        }
        let index = resizing.line.index
        let one = SheetRange(row: resizing.line.isColumn ? 0 : index, col: resizing.line.isColumn ? index : 0, rows: 1, cols: 1)
        let rect = SheetRenderer.frame(one, input)
        let path = UIBezierPath()
        if resizing.line.isColumn {
            let x = viewPoint(CGPoint(x: rect.minX, y: 0), row: 0, col: index).x + resizing.points * zoom
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: bounds.height))
        } else {
            let y = viewPoint(CGPoint(x: 0, y: rect.minY), row: index, col: 0).y + resizing.points * zoom
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: bounds.width, y: y))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        resizeGuide.frame = bounds
        resizeGuide.path = path.cgPath
        resizeGuide.isHidden = false
        resizeGuide.zPosition = 20
        CATransaction.commit()
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest,
                            defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        let point = request.location
        if let line = border(at: point) {
            let rect = CGRect(x: point.x - Self.borderReach, y: point.y - Self.borderReach, width: 2 * Self.borderReach, height: 2 * Self.borderReach)
            return UIPointerRegion(rect: rect, identifier: line.pointerID as NSString)
        }
        if let square = fillSquareTarget(), square.contains(point) {
            return UIPointerRegion(rect: square, identifier: "fill" as NSString)
        }
        return nil
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        Self.pointerStyle(for: region.identifier as? String)
    }

    /// A crosshair over the fill square; a beam with arrows (a resize cursor) over a header border.
    static func pointerStyle(for id: String?) -> UIPointerStyle? {
        guard let id else { return nil }
        if id == "fill" {
            let path = UIBezierPath(rect: CGRect(x: -8, y: -0.75, width: 16, height: 1.5))
            path.append(UIBezierPath(rect: CGRect(x: -0.75, y: -8, width: 1.5, height: 16)))
            return UIPointerStyle(shape: .path(path), constrainedAxes: [])
        }
        if id.hasPrefix("column") {
            let style = UIPointerStyle(shape: .verticalBeam(length: 18), constrainedAxes: [])
            style.accessories = [.arrow(.left), .arrow(.right)]
            return style
        }
        if id.hasPrefix("row") {
            let style = UIPointerStyle(shape: .horizontalBeam(length: 18), constrainedAxes: [])
            style.accessories = [.arrow(.top), .arrow(.bottom)]
            return style
        }
        return nil
    }

    // MARK: Accessibility (cells as a data table)

    private var elementCache: [Int: SheetCellElement] = [:]
    private var columnHeaderCache: [Int: SheetHeaderElement] = [:]
    private var rowHeaderCache: [Int: SheetHeaderElement] = [:]

    override var accessibilityElements: [Any]? {
        // Covered by Ask Senko's sheet (`accessibilityElementsHidden`), the cells would still answer where the sheet is.
        get { accessibilityElementsHidden ? [] : visibleElements() }
        set {}
    }

    private func visibleElements() -> [Any] {
        guard let input = renderInput else { return [] }
        var elements: [Any] = []
        let offset = scrollView.contentOffset
        let w = length(.body, horizontal: true), h = length(.body, horizontal: false)
        let rowSpans = [SheetSpan(first: 0, last: frozenRows - 1),
                        rows.span(from: (offset.y + frozenHeight) / zoom, to: (offset.y + frozenHeight + h) / zoom)]
        let colSpans = [SheetSpan(first: 0, last: frozenCols - 1),
                        cols.span(from: (offset.x + frozenWidth) / zoom, to: (offset.x + frozenWidth + w) / zoom)]
        var used = Set<Int>()
        // The column headers first, then each row's header before its cells.
        for colSpan in colSpans where !colSpan.isEmpty {
            for col in colSpan.first...colSpan.last where cols.size(of: col) > 0 {
                elements.append(columnHeader(col, input))
            }
        }
        for rowSpan in rowSpans where !rowSpan.isEmpty {
            for row in rowSpan.first...rowSpan.last where rows.size(of: row) > 0 {
                elements.append(rowHeader(row, input))
                for colSpan in colSpans where !colSpan.isEmpty {
                    for col in colSpan.first...colSpan.last where cols.size(of: col) > 0 {
                        let cell = anchor(SheetCell(row: row, col: col))
                        let key = SheetCellCache.key(cell.row, cell.col)
                        guard used.insert(key).inserted, let element = element(for: cell, input) else { continue }
                        elements.append(element)
                    }
                }
            }
        }
        // R5 wave 2: each chart on screen, after the cells it sits over: "Sales, column chart".
        elements.append(contentsOf: chartElements())
        if elementCache.count > 2000 { elementCache = elementCache.filter { used.contains($0.key) } }
        if columnHeaderCache.count > 400 { columnHeaderCache = [:] }
        if rowHeaderCache.count > 400 { rowHeaderCache = [:] }
        return elements
    }

    private var chartElementCache: [String: SheetChartElement] = [:]

    /// The charts some pane shows, as VoiceOver elements: each one's frame is what its panes show of
    /// it (clipped per pane), and its actions are the chart menu's.
    func chartElements() -> [SheetChartElement] {
        var out: [SheetChartElement] = []
        for chart in charts {
            guard let frame = chartViewFrame(chart) else { continue }
            let element = chartElementCache[chart.key] ?? SheetChartElement(accessibilityContainer: self)
            chartElementCache[chart.key] = element
            element.accessibilityLabel = chartLabel(chart)
            element.accessibilityIdentifier = "sheets.chart.\(chart.key)"
            element.accessibilityTraits = chart.key == selectedChartKey ? [.image, .selected] : [.image]
            element.accessibilityFrameInContainerSpace = frame
            element.activate = { [weak self] in self?.onChartSelect(chart) }
            element.actions = { [weak self] in self?.chartActions(chart) ?? [] }
            out.append(element)
        }
        if chartElementCache.count > 200 { chartElementCache = [:] }
        return out
    }

    /// A column's header for VoiceOver ("Column B", a header); activating it selects the column.
    private func columnHeader(_ col: Int, _ input: SheetRenderInput) -> SheetHeaderElement {
        let element = columnHeaderCache[col] ?? SheetHeaderElement(accessibilityContainer: self)
        columnHeaderCache[col] = element
        element.accessibilityLabel = String(format: AppLocalized("Column %@"), SheetCell.columnName(col))
        element.accessibilityIdentifier = "sheets.header.column.\(SheetCell.columnName(col))"
        let selected = selectionRange.rows >= SheetLimits.rows && selectionRange.col <= col && col < selectionRange.col + selectionRange.cols
        element.accessibilityTraits = selected ? [.header, .selected] : .header
        element.cols = NSRange(location: col, length: 1)
        let x = SheetRenderer.frame(SheetRange(row: 0, col: col, rows: 1, cols: 1), input)
        let left = col < frozenCols ? headerWidth + x.minX : headerWidth + x.minX - scrollView.contentOffset.x
        element.accessibilityFrameInContainerSpace = CGRect(x: left, y: 0, width: x.width, height: headerHeight)
            .intersection(paneClip(row: nil, col: col, headerBand: true))
        element.activate = { [weak self] in
            let picked = SheetSelection.columns(col, col)
            self?.onSelectRange(picked.range, picked.active, true)
        }
        return element
    }

    /// A row's header for VoiceOver ("Row 3", a header); activating it selects the row.
    private func rowHeader(_ row: Int, _ input: SheetRenderInput) -> SheetHeaderElement {
        let element = rowHeaderCache[row] ?? SheetHeaderElement(accessibilityContainer: self)
        rowHeaderCache[row] = element
        element.accessibilityLabel = String(format: AppLocalized("Row %@"), String(row + 1))
        element.accessibilityIdentifier = "sheets.header.row.\(row + 1)"
        let selected = selectionRange.cols >= SheetLimits.cols && selectionRange.row <= row && row < selectionRange.row + selectionRange.rows
        element.accessibilityTraits = selected ? [.header, .selected] : .header
        element.rows = NSRange(location: row, length: 1)
        let y = SheetRenderer.frame(SheetRange(row: row, col: 0, rows: 1, cols: 1), input)
        let top = row < frozenRows ? headerHeight + y.minY : headerHeight + y.minY - scrollView.contentOffset.y
        element.accessibilityFrameInContainerSpace = CGRect(x: 0, y: top, width: headerWidth, height: y.height)
            .intersection(paneClip(row: row, col: nil, headerBand: true))
        element.activate = { [weak self] in
            let picked = SheetSelection.rows(row, row)
            self?.onSelectRange(picked.range, picked.active, true)
        }
        return element
    }

    /// The menu's enabled items as VoiceOver actions on a cell; each selects the cell first when
    /// it is outside the selection.
    private func customActions(for cell: SheetCell) -> [UIAccessibilityCustomAction] {
        let inside = SheetRenderer.contains(selectionRange, cell.row, cell.col)
        return menuEntries().flatMap(\.leaves).compactMap { entry in
            guard let action = entry.action, entry.enabled || !inside else { return nil }
            return UIAccessibilityCustomAction(name: entry.title, image: SheetsMenu.image(entry)) { [weak self] _ in
                guard let self else { return false }
                if !SheetRenderer.contains(self.selectionRange, cell.row, cell.col) { self.onSelect(cell) }
                guard self.canPerform(action) else { return false }
                self.onAction(action)
                return true
            }
        }
    }

    private func element(for cell: SheetCell, _ input: SheetRenderInput) -> SheetCellElement? {
        let key = SheetCellCache.key(cell.row, cell.col)
        let element = elementCache[key] ?? SheetCellElement(accessibilityContainer: self)
        elementCache[key] = element
        element.cell = cell
        let drawn = cache?.cell(cell.row, cell.col)
        element.accessibilityLabel = cell.a1
        var value = drawn?.hasValue == true ? drawn?.text ?? "" : ""
        if drawn?.formula == true { value += value.isEmpty ? AppLocalized("formula") : ", " + AppLocalized("formula") }
        element.accessibilityValue = value
        element.accessibilityIdentifier = "sheets.cell.\(cell.a1)"
        element.accessibilityTraits = cell == selection ? [.selected] : []
        let range = cache?.merge(at: cell.row, cell.col) ?? SheetRange(row: cell.row, col: cell.col, rows: 1, cols: 1)
        element.rows = NSRange(location: range.row, length: range.rows)
        element.cols = NSRange(location: range.col, length: range.cols)
        element.accessibilityFrameInContainerSpace = convertFromSheet(SheetRenderer.frame(range, input), cell: cell)
        element.activate = { [weak self] in
            self?.onSelect(cell)
            self?.onEdit(nil)
        }
        element.actions = { [weak self] in self?.customActions(for: cell) ?? [] }
        return element
    }

    /// A sheet rectangle in this view's coordinates, for the pane that shows `cell`.
    private func convertFromSheet(_ rect: CGRect, cell: SheetCell) -> CGRect {
        let offset = scrollView.contentOffset
        let x = cell.col < frozenCols ? headerWidth + rect.minX : headerWidth + rect.minX - offset.x
        let y = cell.row < frozenRows ? headerHeight + rect.minY : headerHeight + rect.minY - offset.y
        return CGRect(x: x, y: y, width: rect.width, height: rect.height).intersection(paneClip(row: cell.row, col: cell.col, headerBand: false))
    }

    /// The part of this view a line's pane shows (R5 parity ruling): a frozen row or column's pane
    /// ends at the frozen line, a scrolling one starts after it, and both start after the headers, so a
    /// cell scrolled under the frozen rows or the headers is cut to what shows. `nil` leaves that axis
    /// to the body; `headerBand` keeps the other axis to the header strip (a header's own frame).
    func paneClip(row: Int?, col: Int?, headerBand: Bool) -> CGRect {
        let bodyX = headerWidth + frozenWidth, bodyY = headerHeight + frozenHeight
        var x0 = headerWidth, x1 = bounds.width, y0 = headerHeight, y1 = bounds.height
        if let col { if col < frozenCols { x1 = min(x1, bodyX) } else { x0 = max(x0, bodyX) } }
        if let row { if row < frozenRows { y1 = min(y1, bodyY) } else { y0 = max(y0, bodyY) } }
        if headerBand {
            if row == nil { y0 = 0; y1 = min(bounds.height, headerHeight) }
            if col == nil { x0 = 0; x1 = min(bounds.width, headerWidth) }
        }
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
}

extension SheetGridView: UIAccessibilityContainerDataTable {
    func accessibilityDataTableCellElement(forRow row: Int, column: Int) -> (any UIAccessibilityContainerDataTableCell)? {
        guard let input = renderInput, row < rows.count, column < cols.count else { return nil }
        return element(for: anchor(SheetCell(row: row, col: column)), input)
    }

    func accessibilityRowCount() -> Int { rows.count }
    func accessibilityColumnCount() -> Int { cols.count }

    func accessibilityHeaderElements(forColumn column: Int) -> [any UIAccessibilityContainerDataTableCell]? {
        guard let input = renderInput, column < cols.count else { return nil }
        return [columnHeader(column, input)]
    }

    func accessibilityHeaderElements(forRow row: Int) -> [any UIAccessibilityContainerDataTableCell]? {
        guard let input = renderInput, row < rows.count else { return nil }
        return [rowHeader(row, input)]
    }
}

/// A column or row header for VoiceOver: "Column B" or "Row 3", with the header trait.
final class SheetHeaderElement: UIAccessibilityElement, UIAccessibilityContainerDataTableCell {
    var rows = NSRange(location: NSNotFound, length: 0)
    var cols = NSRange(location: NSNotFound, length: 0)
    var activate: () -> Void = {}

    func accessibilityRowRange() -> NSRange { rows }
    func accessibilityColumnRange() -> NSRange { cols }

    override func accessibilityActivate() -> Bool {
        activate()
        return true
    }
}

/// One chart for VoiceOver: its title and type ("Sales, column chart"); activating selects it, and its
/// actions are the chart menu's (Show Data among them).
final class SheetChartElement: UIAccessibilityElement {
    var activate: () -> Void = {}
    var actions: () -> [UIAccessibilityCustomAction] = { [] }

    override func accessibilityActivate() -> Bool {
        activate()
        return true
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { actions() }
        set {}
    }
}

/// One cell for VoiceOver: "B3, 612.40, formula".
final class SheetCellElement: UIAccessibilityElement, UIAccessibilityContainerDataTableCell {
    var cell = SheetCell(row: 0, col: 0)
    var rows = NSRange(location: 0, length: 1)
    var cols = NSRange(location: 0, length: 1)
    var activate: () -> Void = {}
    /// The menu's items, read when VoiceOver asks (they follow the selection and `SS_COMMANDS`).
    var actions: () -> [UIAccessibilityCustomAction] = { [] }

    func accessibilityRowRange() -> NSRange { rows }
    func accessibilityColumnRange() -> NSRange { cols }

    override func accessibilityActivate() -> Bool {
        activate()
        return true
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { actions() }
        set {}
    }
}

/// One of the grid's nine panes: tiles in its own content coordinates, moved by `bounds.origin`.
@MainActor
final class SheetPane: UIView {
    struct TileKey: Hashable {
        let x: Int
        let y: Int
    }

    let x: SheetGridView.Segment
    let y: SheetGridView.Segment
    private unowned let grid: SheetGridView
    private var tiles: [TileKey: SheetTileView] = [:]
    private var spare: [SheetTileView] = []
    private let selectionView = UIView()
    /// The marching ants around what was cut or copied.
    private let copyLayer = CAShapeLayer()
    /// The dashed outline of the fill handle's target.
    private let fillLayer = CAShapeLayer()
    /// The auditing arrows: precedents and dependents in blue, an error's path in red.
    private let traceLayer = CAShapeLayer()
    private let traceErrorLayer = CAShapeLayer()
    /// The pointer's hovered cell, tinted.
    private let hoverView = UIView()
    /// R5 wave 2: this pane's chart layers by chart key (only the charts it shows: culled per pane).
    private var chartLayers: [String: CALayer] = [:]
    /// The selected chart's outline and handles in this pane.
    private let chartSelection = CAShapeLayer()
    private let chartHandles = CAShapeLayer()

    init(x: SheetGridView.Segment, y: SheetGridView.Segment, grid: SheetGridView) {
        (self.x, self.y, self.grid) = (x, y, grid)
        super.init(frame: .zero)
        clipsToBounds = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = x == .header || y == .header ? .clear : .white
        selectionView.isUserInteractionEnabled = false
        // style: exception (Document and canvas content: the cell selection's ember frame on the grid)
        selectionView.layer.borderColor = UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 1).cgColor
        // style: exception (Document and canvas content: the cell selection's frame width on the grid)
        selectionView.layer.borderWidth = 2
        selectionView.isHidden = true
        selectionView.layer.zPosition = 10
        // style: exception (Document and canvas content: the copy and fill marching ants' and chart selection's ember on the grid)
        let ember = UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 1)
        for layer in [copyLayer, fillLayer] {
            layer.fillColor = nil
            layer.strokeColor = ember.cgColor
            layer.lineWidth = 2
            layer.lineDashPattern = [5, 3]
            layer.zPosition = 11
            layer.isHidden = true
        }
        // style: exception (Document and canvas content: the auditing arrows' blue and red on the grid, as a spreadsheet draws them)
        let traceColors = [UIColor(red: 0x2F / 255, green: 0x6F / 255, blue: 0xDE / 255, alpha: 1), UIColor(red: 0xD9 / 255, green: 0x36 / 255, blue: 0x2B / 255, alpha: 1)]
        for (shape, color) in zip([traceLayer, traceErrorLayer], traceColors) {
            shape.fillColor = nil
            shape.strokeColor = color.cgColor
            shape.lineWidth = 1.5
            shape.lineJoin = .round
            shape.zPosition = 12
            shape.isHidden = true
        }
        hoverView.isUserInteractionEnabled = false
        // style: exception (Document and canvas content: the hovered cell's tint on the grid)
        hoverView.backgroundColor = UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 0.12)
        hoverView.isHidden = true
        hoverView.layer.zPosition = 9
        if x != .header && y != .header {
            addSubview(hoverView)
            addSubview(selectionView)
            layer.addSublayer(copyLayer)
            layer.addSublayer(fillLayer)
            layer.addSublayer(traceLayer)
            layer.addSublayer(traceErrorLayer)
            // style: exception (Document and canvas content: the chart selection's white handles on the grid)
            for (shape, fill) in [(chartSelection, nil), (chartHandles, UIColor.white.cgColor)] {
                shape.fillColor = fill
                shape.strokeColor = ember.cgColor
                shape.lineWidth = 2
                shape.zPosition = 21
                shape.isHidden = true
                layer.addSublayer(shape)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private var isCorner: Bool { x == .header && y == .header }

    /// The tile grid: square tiles along scrolling or frozen axes; one tile across a header's thickness.
    private func tileSize() -> CGSize {
        CGSize(width: x == .header ? max(bounds.width, 1) : SheetGridView.tile,
               height: y == .header ? max(bounds.height, 1) : SheetGridView.tile)
    }

    func layoutTiles() {
        if isCorner {
            backgroundColor = grid.headerColors.background
            return
        }
        let size = tileSize()
        let visible = bounds
        let x0 = Int(floor(visible.minX / size.width)), x1 = Int(floor((visible.maxX - 0.01) / size.width))
        let y0 = Int(floor(visible.minY / size.height)), y1 = Int(floor((visible.maxY - 0.01) / size.height))
        var keep = Set<TileKey>()
        if x1 >= x0 && y1 >= y0 {
            for ty in y0...y1 {
                for tx in x0...x1 {
                    let key = TileKey(x: tx, y: ty)
                    keep.insert(key)
                    let frame = CGRect(x: CGFloat(tx) * size.width, y: CGFloat(ty) * size.height, width: size.width, height: size.height)
                    if let tile = tiles[key] {
                        if tile.frame != frame {
                            tile.frame = frame
                            tile.setNeedsDisplay()
                        }
                        continue
                    }
                    let tile = spare.popLast() ?? SheetTileView(pane: self)
                    tile.frame = frame
                    tile.isHidden = false
                    tile.setNeedsDisplay()
                    // Added after the grid's island was set: island it too (the attribute is per view).
                    if tile.superview == nil { tile.keepsLeftToRight(); insertSubview(tile, at: 0) }
                    tiles[key] = tile
                }
            }
        }
        for (key, tile) in tiles where !keep.contains(key) {
            tiles[key] = nil
            tile.isHidden = true
            if spare.count < 24 { spare.append(tile) } else { tile.removeFromSuperview() }
        }
        placeSelection()
    }

    func redrawAll() {
        if isCorner {
            backgroundColor = grid.headerColors.background
            return
        }
        // Header tiles span the pane's thickness, which a zoom changes.
        if x == .header || y == .header {
            for tile in tiles.values { tile.removeFromSuperview() }
            tiles = [:]
            spare = []
            layoutTiles()
        }
        for tile in tiles.values { tile.setNeedsDisplay() }
        placeSelection()
        placeCharts()
    }

    // MARK: Charts (R5 wave 2)

    /// Places the charts this pane shows, above its cells and the cell selection (as in Excel), each
    /// at its anchor; charts outside what it shows have no layer. Returns the charts it shows.
    @discardableResult
    func placeCharts() -> [SheetChart] {
        guard x != .header, y != .header else { return [] }
        let ox = grid.sheetOrigin(x, horizontal: true), oy = grid.sheetOrigin(y, horizontal: false)
        let visible = bounds.insetBy(dx: -32, dy: -32)
        let rtl = grid.layout?.rightToLeft == true
        var shown: [SheetChart] = []
        var keep = Set<String>()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (order, chart) in grid.charts.enumerated() {
            let rect = grid.chartSheetRect(chart).offsetBy(dx: -ox, dy: -oy)
            guard rect.width > 0, rect.height > 0, rect.intersects(visible) else { continue }
            keep.insert(chart.key)
            shown.append(chart)
            let chartLayer = chartLayers[chart.key] ?? {
                let made = CALayer()
                made.contentsGravity = .resize
                made.masksToBounds = true
                // style: exception (Document and canvas content: a chart's placeholder frame on the grid)
                made.borderColor = UIColor(white: 0.75, alpha: 1).cgColor
                layer.addSublayer(made)
                chartLayers[chart.key] = made
                return made
            }()
            chartLayer.zPosition = 20 + CGFloat(order) / 1000
            chartLayer.bounds = CGRect(origin: .zero, size: rect.size)
            chartLayer.position = CGPoint(x: rect.midX, y: rect.midY)
            // A right-to-left sheet is drawn mirrored: the chart is turned back to read normally.
            chartLayer.setAffineTransform(rtl ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
            chartLayer.contentsScale = grid.traitCollection.displayScale
            setContents(chartLayer, chart)
        }
        for (key, chartLayer) in chartLayers where !keep.contains(key) {
            chartLayer.removeFromSuperlayer()
            chartLayers[key] = nil
        }
        placeChartSelection(ox: ox, oy: oy)
        CATransaction.commit()
        return shown
    }

    private func setContents(_ chartLayer: CALayer, _ chart: SheetChart) {
        if let image = grid.chartImage(chart) {
            chartLayer.contents = image
            chartLayer.backgroundColor = nil
            // style: exception (Document and canvas content: a drawn chart has no placeholder frame)
            chartLayer.borderWidth = 0
        } else {
            // Until its picture is made: a quiet frame where the chart goes.
            chartLayer.contents = nil
            chartLayer.backgroundColor = UIColor(sheet: grid.palette.surface).cgColor
            // style: exception (Document and canvas content: a chart's placeholder frame width on the grid)
            chartLayer.borderWidth = 1
        }
    }

    /// The pictures changed (a render landed, the zoom or the appearance moved).
    func refreshChartContents() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for chart in grid.charts { if let chartLayer = chartLayers[chart.key] { setContents(chartLayer, chart) } }
        CATransaction.commit()
    }

    /// The selected chart's outline and its eight handles.
    private func placeChartSelection(ox: CGFloat, oy: CGFloat) {
        guard let key = grid.selectedChartKey, let chart = grid.charts.first(where: { $0.key == key }),
              case let rect = grid.chartSheetRect(chart).offsetBy(dx: -ox - bounds.minX, dy: -oy - bounds.minY),
              rect.intersects(CGRect(origin: .zero, size: bounds.size).insetBy(dx: -16, dy: -16)) else {
            chartSelection.isHidden = true
            chartHandles.isHidden = true
            return
        }
        let handles = UIBezierPath()
        let side: CGFloat = 9
        for px in [rect.minX, rect.midX, rect.maxX] {
            for py in [rect.minY, rect.midY, rect.maxY] where !(px == rect.midX && py == rect.midY) {
                handles.append(UIBezierPath(ovalIn: CGRect(x: px - side / 2, y: py - side / 2, width: side, height: side)))
            }
        }
        for shape in [chartSelection, chartHandles] {
            shape.frame = bounds
            shape.isHidden = false
        }
        chartSelection.path = UIBezierPath(rect: rect).cgPath
        chartHandles.path = handles.cgPath
    }

    /// Redraws the tiles meeting a rectangle in sheet coordinates.
    func redraw(sheetRect: CGRect) {
        let ox = grid.sheetOrigin(x, horizontal: true), oy = grid.sheetOrigin(y, horizontal: false)
        for tile in tiles.values {
            var frame = tile.frame
            if x != .header { frame.origin.x += ox } else { frame.origin.x = sheetRect.minX; frame.size.width = max(sheetRect.width, 1) }
            if y != .header { frame.origin.y += oy } else { frame.origin.y = sheetRect.minY; frame.size.height = max(sheetRect.height, 1) }
            if frame.intersects(sheetRect) { tile.setNeedsDisplay() }
        }
    }

    /// The selection's outline, the marching ants and the fill preview (the handles are the grid's). A range is
    /// drawn in every pane it meets, so a merge across a frozen line is outlined in both panes
    /// (each pane clips it at its edge).
    func placeSelection() {
        guard x != .header, y != .header, let input = grid.renderInput else { return }
        let range = input.selectionRange
        if let rect = paneRect(range, input) {
            selectionView.frame = CGRect(x: rect.minX - 1, y: rect.minY - 1, width: rect.width + 1, height: rect.height + 1)
            let multiple = range.rows > 1 || range.cols > 1
            // style: exception (Document and canvas content: a multi-cell selection's ember tint on the grid)
            selectionView.backgroundColor = multiple ? UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 0.08) : .clear
            selectionView.isHidden = false
        } else {
            selectionView.isHidden = true
        }
        place(copyLayer, input.copyMarker, input, animated: true)
        place(fillLayer, input.fillPreview, input, animated: false)
        placeTrace(input)
        if let cell = grid.hoverCell {
            let range = grid.cache?.merge(at: cell.row, cell.col) ?? SheetRange(row: cell.row, col: cell.col, rows: 1, cols: 1)
            if let rect = paneRect(range, input) {
                hoverView.frame = rect
                hoverView.isHidden = false
            } else {
                hoverView.isHidden = true
            }
        } else {
            hoverView.isHidden = true
        }
    }

    private func place(_ layer: CAShapeLayer, _ range: SheetRange?, _ input: SheetRenderInput, animated: Bool) {
        guard let range, let rect = paneRect(range, input) else {
            layer.isHidden = true
            layer.removeAllAnimations()
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = bounds
        layer.path = UIBezierPath(rect: rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY)).cgPath
        layer.isHidden = false
        CATransaction.commit()
        if animated, !UIAccessibility.isReduceMotionEnabled, layer.animation(forKey: "ants") == nil {
            let ants = CABasicAnimation(keyPath: "lineDashPhase")
            ants.fromValue = 0
            ants.toValue = 8
            // style: exception (Motion: the marching ants loop while a copy is marked; 0.6 s is the loop's period)
            ants.duration = 0.6
            ants.repeatCount = .infinity
            layer.add(ants, forKey: "ants")
        }
    }

    /// The auditing arrows in this pane: an outline around each block of cells read, and a line with an arrowhead from
    /// its first cell to the cell that reads it. The pane clips what it doesn't show.
    private func placeTrace(_ input: SheetRenderInput) {
        let arrows = grid.trace
        guard !arrows.isEmpty else {
            traceLayer.isHidden = true
            traceErrorLayer.isHidden = true
            return
        }
        let ox = grid.sheetOrigin(x, horizontal: true) + bounds.minX, oy = grid.sheetOrigin(y, horizontal: false) + bounds.minY
        func local(_ range: SheetRange) -> CGRect { SheetRenderer.frame(grid.clamped(range), input).offsetBy(dx: -ox, dy: -oy) }
        let plain = UIBezierPath(), error = UIBezierPath()
        for arrow in arrows {
            let path = arrow.kind == .error ? error : plain
            let from = local(arrow.from)
            let first = local(SheetRange(row: arrow.from.row, col: arrow.from.col, rows: 1, cols: 1))
            let to = local(SheetRange(row: arrow.to.row, col: arrow.to.col, rows: 1, cols: 1))
            if arrow.from.rows > 1 || arrow.from.cols > 1 { path.append(UIBezierPath(rect: from)) }
            let start = CGPoint(x: first.midX, y: first.midY), end = CGPoint(x: to.midX, y: to.midY)
            path.append(UIBezierPath(ovalIn: CGRect(x: start.x - 2.5, y: start.y - 2.5, width: 5, height: 5)))
            path.move(to: start)
            path.addLine(to: end)
            let angle = atan2(end.y - start.y, end.x - start.x), head: CGFloat = 8
            for side in [-1.0, 1.0] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - head * cos(angle + side * 0.45), y: end.y - head * sin(angle + side * 0.45)))
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (shape, path) in [(traceLayer, plain), (traceErrorLayer, error)] {
            shape.frame = bounds
            shape.path = path.cgPath
            shape.isHidden = path.isEmpty
        }
        CATransaction.commit()
    }

    /// A range's frame in this pane's coordinates, cut to a little past what the pane shows (whole
    /// rows and columns reach Excel's limits); nil when the range misses the pane's lines.
    private func paneRect(_ range: SheetRange, _ input: SheetRenderInput) -> CGRect? {
        let rowLines = grid.lines(y, horizontal: false), colLines = grid.lines(x, horizontal: true)
        guard range.row < rowLines.upperBound, range.row + range.rows > rowLines.lowerBound,
              range.col < colLines.upperBound, range.col + range.cols > colLines.lowerBound else { return nil }
        let rect = SheetRenderer.frame(grid.clamped(range), input)
        let local = CGRect(x: rect.minX - grid.sheetOrigin(x, horizontal: true), y: rect.minY - grid.sheetOrigin(y, horizontal: false),
                           width: rect.width, height: rect.height)
        let visible = bounds.insetBy(dx: -8, dy: -8)
        guard local.intersects(visible) else { return nil }
        // Keep the edges that show; cut the ones far outside to the margin.
        let minX = max(local.minX, visible.minX), minY = max(local.minY, visible.minY)
        let maxX = min(local.maxX, visible.maxX), maxY = min(local.maxY, visible.maxY)
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Draws one tile: `rect` is in the tile's coordinates; `origin` the tile's place in the pane.
    func draw(tileRect rect: CGRect, origin: CGPoint, context: CGContext) {
        guard let input = grid.renderInput else { return }
        let ox = grid.sheetOrigin(x, horizontal: true), oy = grid.sheetOrigin(y, horizontal: false)
        let sheetX = origin.x + rect.minX + (x == .header ? 0 : ox)
        let sheetY = origin.y + rect.minY + (y == .header ? 0 : oy)
        context.saveGState()
        defer { context.restoreGState() }
        // Draw in sheet coordinates (or the header's own along its thickness).
        context.translateBy(x: rect.minX - sheetX, y: rect.minY - sheetY)
        let sheetRect = CGRect(x: sheetX, y: sheetY, width: rect.width, height: rect.height)
        let colors = grid.headerColors
        switch (x, y) {
        case (.header, .header):
            break
        case (_, .header):
            SheetRenderer.drawColumnHeaders(in: sheetRect, height: grid.headerSize.height, input, colLimit: grid.lines(x, horizontal: true),
                                            colors: colors, context: context)
        case (.header, _):
            SheetRenderer.drawRowHeaders(in: sheetRect, width: grid.headerSize.width, input, rowLimit: grid.lines(y, horizontal: false),
                                         colors: colors, context: context)
        default:
            SheetRenderer.drawCells(in: sheetRect, input, rowLimit: grid.lines(y, horizontal: false), colLimit: grid.lines(x, horizontal: true),
                                    context: context)
        }
    }
}

/// A selection handle: a round knob, or a square one for the fill handle.
final class SheetHandleView: UIView {
    var fill = false {
        didSet { if fill != oldValue { setNeedsLayout() } }
    }

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 14, height: 14))
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        // style: exception (Document and canvas content: a selection handle's ember dot on the grid)
        backgroundColor = UIColor(red: 0xAF / 255, green: 0x45 / 255, blue: 0x1F / 255, alpha: 1)
        // style: exception (Document and canvas content: a selection handle's white ring on the grid)
        layer.borderColor = UIColor.white.cgColor
        // style: exception (Document and canvas content: a selection handle's ring width on the grid)
        layer.borderWidth = 2
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = fill ? 2 : bounds.width / 2
    }
}

/// One drawn square of a pane.
final class SheetTileView: UIView {
    private unowned let pane: SheetPane

    init(pane: SheetPane) {
        self.pane = pane
        super.init(frame: .zero)
        isOpaque = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        contentMode = .topLeft
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        pane.draw(tileRect: rect, origin: frame.origin, context: context)
    }
}

extension SheetGridView.Line {
    var isColumn: Bool { if case .column = self { true } else { false } }
    var index: Int {
        switch self {
        case .row(let row): row
        case .column(let col): col
        }
    }
    /// The pointer region's identifier.
    var pointerID: String {
        switch self {
        case .row(let row): "row.\(row)"
        case .column(let col): "column.\(col)"
        }
    }
}
