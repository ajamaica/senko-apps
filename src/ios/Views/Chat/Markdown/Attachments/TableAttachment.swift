import UIKit

/// A markdown table inside a chat reply: one attachment character in the reply's text.
///
/// It holds the table's content, tells the text system how much room the table needs on a line, and builds the
/// view that is placed over that room (`makeView(width:)`, in `TableAttachment+View.swift`). The content can be
/// replaced while a reply streams; the object stays the same so the host can tell an update from a new table.
/// Spec: `docs/cleanroom/ios/chat-markdown-table.md`.
final class TableAttachment: NSTextAttachment {
    private(set) var alignments: [RawTableColumnAlignment]
    private(set) var rows: [RawTableRow]
    let theme: SelectableMarkdownTheme

    /// Called for a tapped link in a cell. Read when a view is built; later changes do not reach built views.
    var onOpenURL: ((URL) -> Void)?
    /// The chat's link gate, handed to link cells (TableCellTextView.linksGate), which read it when a link is used.
    var linksGate = ChatLinksGate { false }
    /// The content changed since the host last built a view. The host sets it back to false.
    var needsViewRebuild: Bool = false
    /// The size may have changed, so the host has to ask for bounds again. The host sets it back to false.
    var needsLayoutInvalidation: Bool = false
    /// Where the user left the table scrolled sideways. A new view opens there.
    var preservedScrollOffset: CGPoint?
    /// Goes up on every content change and every width reset, so the host notices a change that left the
    /// surrounding text untouched.
    private(set) var contentGeneration: UInt64 = 0

    /// The narrowest line any table in the process was really asked to fit. A measuring pass with an unlimited
    /// line and nothing better to go by uses it. It only ever goes down.
    nonisolated(unsafe) static var narrowestRealWidth: CGFloat = 380

    struct TableLayout {
        /// The width the layout was asked for.
        let width: CGFloat
        let columnWidths: [CGFloat]
        let rowHeights: [CGFloat]
        /// The columns together, or `width` when they are narrower than it.
        let tableWidth: CGFloat

        var totalHeight: CGFloat { rowHeights.reduce(Metrics.outerBorder, +) }
    }

    enum Metrics {
        static let narrowestColumn: CGFloat = 80
        static let lowestRow: CGFloat = 36
        /// Space between a cell's text and the column edge, on each side.
        static let sidePadding: CGFloat = 16
        /// Extra room a column gets beyond its text and padding, so text does not touch the divider.
        static let columnSpare: CGFloat = 12
        /// Space above and below a cell's text together.
        static let rowPadding: CGFloat = 16
        /// A column never grows beyond this many line widths; longer text wraps.
        static let widestColumnInLineWidths: CGFloat = 5
        /// The top and bottom border, added to the height the text system reserves.
        static let outerBorder: CGFloat = 2
        /// A proposed line at least this wide is a measuring pass with no real width.
        static let probeLineWidth: CGFloat = 100_000
        static let widestReportedProbe: CGFloat = 32_768
        /// A probe's width guess this close to the drawn width (as a share of it) counts as the drawn width.
        static let probeNearness: CGFloat = 0.25
    }

    /// The layout this table is drawn with, for one width, until it is dropped.
    private var heldLayout: TableLayout?
    /// The longest cell of every column, in characters, when `heldLayout` was taken.
    private var longestCellsAtLayout: [Int]?
    /// The usable width of the last real bounds request answered from a layout that is still held.
    private var lastRealWidth: CGFloat?

    init(alignments: [RawTableColumnAlignment], rows: [RawTableRow], theme: SelectableMarkdownTheme) {
        self.alignments = alignments
        self.rows = rows
        self.theme = theme
        super.init(data: nil, ofType: nil)
        // The text system only asks an attachment for its bounds when it has something to draw.
        image = Self.blankPixel
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("TableAttachment is never archived") }

    private static let blankPixel = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

    // MARK: Content

    var columnCount: Int { alignments.count }

    /// The cells of a row that belong to a column. Cells beyond the last column are ignored everywhere.
    func columnCells(of row: RawTableRow) -> ArraySlice<RawTableCell> { row.cells.prefix(columnCount) }

    func update(alignments newAlignments: [RawTableColumnAlignment], rows newRows: [RawTableRow]) {
        guard newAlignments != alignments || newRows != rows else { return }
        let shapeChanged = newAlignments.count != alignments.count || newRows.count != rows.count
        alignments = newAlignments
        rows = newRows
        needsViewRebuild = true
        contentGeneration &+= 1
        // Kept behaviour (spec U4): with the same shape, sizes are only measured again when some column's
        // longest cell got longer in characters. Text that is wider but not longer keeps the old sizes.
        guard shapeChanged || hasGrownSinceLayout() else { return }
        dropLayout()
        needsLayoutInvalidation = true
    }

    func invalidateCachedLayoutForWidthChange() {
        dropLayout()
        needsViewRebuild = true
        needsLayoutInvalidation = true
        contentGeneration &+= 1
    }

    /// The table as text for the pasteboard: cells joined by tabs, rows by newlines, in row and column order.
    func plainText() -> String {
        let lines = rows.map { row in columnCells(of: row).map(\.content.plainText).joined(separator: "\t") }
        return lines.joined(separator: "\n").filter { $0 != "\u{200B}" && $0 != "\u{200A}" }
    }

    /// Whether text reads from the right: its first strongly directional character decides, and the app's
    /// direction when it has none. The renderer uses this for paragraphs too.
    static func startsOnRight(_ text: String) -> Bool {
        ContentDirection.startsOnRight(text, otherwise: AppDirection.current)
    }

    static func tableScrollView(in wrapper: UIView) -> TableScrollView? {
        if let scroll = wrapper as? TableScrollView { return scroll }
        for child in wrapper.subviews {
            if let scroll = child as? TableScrollView { return scroll }
        }
        return nil
    }

    // MARK: Size on a line

    override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect,
                                   glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
        let usable = floor(lineFrag.width) - 1
        guard usable > 0 else {
            return CGRect(x: 0, y: 0, width: lineFrag.width, height: Metrics.lowestRow)
        }
        if lineFrag.width >= Metrics.probeLineWidth {
            // The message list measures a cell with an unlimited line. Answer with the height the table has at
            // the best real width known, and leave no trace of that guess.
            let guess = realWidth(behindProbeIn: textContainer)
            let height: CGFloat
            if let heldLayout, abs(heldLayout.width - guess) / max(heldLayout.width, 1) < Metrics.probeNearness {
                // A table in a list or a quote is drawn narrower than its text container. The room reserved
                // has to be that of the table as drawn, so a guess near the drawn width takes its height.
                height = heldLayout.totalHeight
            } else {
                height = computeLayout(for: guess, persist: false).totalHeight
            }
            return CGRect(x: 0, y: 0, width: min(usable, Metrics.widestReportedProbe), height: height)
        }
        Self.narrowestRealWidth = min(Self.narrowestRealWidth, usable)
        let height = computeLayout(for: usable).totalHeight
        lastRealWidth = usable
        return CGRect(x: 0, y: 0, width: usable, height: height)
    }

    private func realWidth(behindProbeIn container: NSTextContainer?) -> CGFloat {
        if let container, container.size.width > 0, container.size.width < Metrics.probeLineWidth {
            return floor(container.size.width) - 1
        }
        return lastRealWidth ?? Self.narrowestRealWidth
    }

    // MARK: Layout

    /// Column widths and row heights for a line `width` wide. With `persist` false the answer is for a width
    /// other than the one on screen and nothing is remembered.
    func computeLayout(for width: CGFloat, persist: Bool = true) -> TableLayout {
        if let heldLayout, heldLayout.width == width { return heldLayout }
        let key = SharedLayouts.Key(width: width, fontSize: theme.baseFontSize, alignments: alignments,
                                    cellTexts: rows.map { row in columnCells(of: row).map(\.content.plainText) })
        let layout: TableLayout
        if let sizes = SharedLayouts.sizes[key] {
            // Kept behaviour (spec L8): a table with the same text, alignments, font size and width as one laid
            // out before takes over its sizes, whatever its own formatting would need.
            layout = TableLayout(width: width, columnWidths: sizes.columns, rowHeights: sizes.rows,
                                 tableWidth: max(sizes.columns.reduce(0, +), width))
        } else {
            layout = measure(width: width, cellTexts: key.cellTexts)
            if persist {
                SharedLayouts.remember(SharedLayouts.Sizes(columns: layout.columnWidths, rows: layout.rowHeights), for: key)
            }
        }
        if persist {
            heldLayout = layout
            longestCellsAtLayout = Self.longestCells(in: key.cellTexts, columns: columnCount)
        }
        return layout
    }

    private func dropLayout() {
        heldLayout = nil
        longestCellsAtLayout = nil
        lastRealWidth = nil
    }

    private func hasGrownSinceLayout() -> Bool {
        guard let before = longestCellsAtLayout, before.count == columnCount else { return true }
        let texts = rows.map { row in columnCells(of: row).map(\.content.plainText) }
        let now = Self.longestCells(in: texts, columns: columnCount)
        return zip(now, before).contains { $0 > $1 }
    }

    private static func longestCells(in cellTexts: [[String]], columns: Int) -> [Int] {
        var longest = [Int](repeating: 0, count: columns)
        for row in cellTexts {
            for (column, text) in row.enumerated() where column < columns {
                longest[column] = max(longest[column], text.count)
            }
        }
        return longest
    }

    func rowFont(_ row: Int) -> UIFont {
        // style: exception (Markdown and code: table text)
        .systemFont(ofSize: theme.baseFontSize, weight: row == 0 ? .semibold : .regular)
    }

    private func measure(width: CGFloat, cellTexts: [[String]]) -> TableLayout {
        // Columns are sized from the plain text of their cells, on one line, in the row's font. Formatting is
        // not looked at (kept behaviour, spec L1 and L10).
        var columns = [CGFloat](repeating: Metrics.narrowestColumn, count: columnCount)
        for (rowIndex, texts) in cellTexts.enumerated() {
            let attributes: [NSAttributedString.Key: Any] = [.font: rowFont(rowIndex)]
            for (column, text) in texts.enumerated() where !text.isEmpty {
                let wish = ceil((text as NSString).size(withAttributes: attributes).width)
                    + 2 * Metrics.sidePadding + Metrics.columnSpare
                columns[column] = max(columns[column], wish)
            }
        }
        let widest = Metrics.widestColumnInLineWidths * width
        columns = columns.map { min($0, widest) }
        let sum = columns.reduce(0, +)
        if sum < width, !columns.isEmpty {
            columns[columns.count - 1] += width - sum
        }

        // Rows are sized from the formatted text, wrapped in the column less its padding.
        let rightToLeft = Self.startsOnRight(plainText())
        var heights: [CGFloat] = []
        heights.reserveCapacity(rows.count)
        for (rowIndex, row) in rows.enumerated() {
            var height = Metrics.lowestRow
            for (column, cell) in columnCells(of: row).enumerated() where !cell.content.isEmpty {
                let text = TableCellContent(nodes: cell.content, font: rowFont(rowIndex), theme: theme,
                                            alignment: alignments[column], tableStartsOnRight: rightToLeft,
                                            findsBareLinks: false).text
                let room = CGSize(width: columns[column] - 2 * Metrics.sidePadding, height: .greatestFiniteMagnitude)
                let needed = text.boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                height = max(height, ceil(needed.height) + Metrics.rowPadding)
            }
            heights.append(height)
        }
        return TableLayout(width: width, columnWidths: columns, rowHeights: heights, tableWidth: max(sum, width))
    }
}

/// Sizes of tables laid out earlier in the process, shared between attachments. A reply that is rendered again
/// (a new attachment with the same content) does not measure its text a second time. Main thread only.
private enum SharedLayouts {
    struct Key: Hashable {
        let width: CGFloat
        let fontSize: CGFloat
        let alignments: [RawTableColumnAlignment]
        let cellTexts: [[String]]
    }

    struct Sizes {
        let columns: [CGFloat]
        let rows: [CGFloat]
    }

    nonisolated(unsafe) static var sizes: [Key: Sizes] = [:]
    private static let capacity = 200

    static func remember(_ value: Sizes, for key: Key) {
        // Starting over is cheaper than tracking age, and a miss only costs one measurement.
        if sizes.count >= capacity { sizes.removeAll(keepingCapacity: true) }
        sizes[key] = value
    }
}
