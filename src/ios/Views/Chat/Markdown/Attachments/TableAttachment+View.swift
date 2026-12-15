import UIKit

extension TableAttachment {
    /// Builds the table's view for a message `width` wide: a bordered area that scrolls sideways when the table
    /// is wider, with one row view per row and one cell view per cell. Every call gives a new tree; a built tree
    /// never follows later changes of the attachment.
    func makeView(width: CGFloat) -> UIView {
        let layout = computeLayout(for: width)
        let height = layout.rowHeights.reduce(0, +)
        let visible = CGRect(x: 0, y: 0, width: width, height: height)
        let whole = CGRect(x: 0, y: 0, width: layout.tableWidth, height: height)

        let wrapper = UIView(frame: visible)
        wrapper.backgroundColor = .clear

        let scroll = TableScrollView(frame: visible)
        scroll.contentSize = whole.size
        scroll.isScrollEnabled = true
        scroll.showsHorizontalScrollIndicator = true
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceHorizontal = false
        scroll.alwaysBounceVertical = false
        scroll.clipsToBounds = true
        // style: exception (Markdown and code: the table frame)
        scroll.layer.cornerRadius = 8
        // style: exception (Markdown and code: the table frame)
        scroll.layer.borderWidth = 0.5
        let border = theme.tableBorderColor
        scroll.borderColorProvider = { traits in border.resolvedColor(with: traits).cgColor }
        scroll.applyBorderColorForCurrentTraits()
        scroll.onUserScroll = { [weak self] offset in self?.preservedScrollOffset = offset }

        let stack = UIStackView(frame: whole)
        stack.axis = .vertical
        stack.spacing = 0
        scroll.addSubview(stack)
        wrapper.addSubview(scroll)

        let build = RowBuild(
            layout: layout,
            startsOnRight: Self.startsOnRight(plainText()),
            openURL: onOpenURL,
            linksGate: linksGate,
            copyText: { [weak self] in
                // Reads the table as it is now, not as it was when this view was built.
                guard let self else { return }
                UIPasteboard.general.string = self.plainText()
                SenkoPassingNote.show(AppLocalized("Table copied"), systemImage: "checkmark.circle.fill")
            },
            copyPicture: { [weak stack, theme] in
                guard let stack else { return }
                Self.copyPicture(of: stack, theme: theme)
            })
        var top: CGFloat = 0
        for (index, rowHeight) in layout.rowHeights.enumerated() {
            let rowView = makeRow(index, top: top, build: build)
            stack.addArrangedSubview(rowView)
            top += rowHeight
        }

        // Where to open: where the user left it, else at the first column of a table that reads from the right.
        var opening = preservedScrollOffset?.x
        if opening == nil, build.startsOnRight, layout.tableWidth > width {
            opening = layout.tableWidth - width
        }
        if let opening, opening > 0 {
            let reach = max(0, layout.tableWidth - width)
            let position = CGPoint(x: min(max(0, opening), reach), y: 0)
            scroll.contentOffset = position
            // The host may lay the new view out right after adding it, which can move a scroll view back to
            // its start. Put it in place once more when that is over.
            DispatchQueue.main.async { [weak scroll] in scroll?.contentOffset = position }
        }
        return wrapper
    }

    /// What every row of one build shares.
    private struct RowBuild {
        let layout: TableLayout
        let startsOnRight: Bool
        let openURL: ((URL) -> Void)?
        let linksGate: ChatLinksGate
        let copyText: () -> Void
        let copyPicture: () -> Void
    }

    private func makeRow(_ index: Int, top: CGFloat, build: RowBuild) -> UIView {
        let layout = build.layout
        let rowHeight = layout.rowHeights[index]
        let rowView = UIView(frame: CGRect(x: 0, y: top, width: layout.tableWidth, height: rowHeight))
        rowView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            rowView.heightAnchor.constraint(equalToConstant: rowHeight),
            rowView.widthAnchor.constraint(equalToConstant: layout.tableWidth),
        ])

        // Cells are added in column order whatever the direction, so assistive technologies read them in
        // column order. Only the frames are mirrored for a table that starts on the right.
        let font = rowFont(index)
        var columnStart: CGFloat = 0
        for (column, cell) in columnCells(of: rows[index]).enumerated() {
            let columnWidth = layout.columnWidths[column]
            let content = TableCellContent(nodes: cell.content, font: font, theme: theme,
                                           alignment: alignments[column], tableStartsOnRight: build.startsOnRight)
            let slot = CGRect(x: columnStart + Metrics.sidePadding, y: 0,
                              width: columnWidth - 2 * Metrics.sidePadding, height: rowHeight)
                .fromStartEdge(width: layout.tableWidth, startsOnRight: build.startsOnRight)
            let cellView = content.hasLinks
                ? makeLinkCell(content, slot: slot, build: build)
                : makeLabelCell(content, slot: slot, build: build)
            rowView.addSubview(cellView)
            watchFormulas(of: content, in: cellView, rowHeight: rowHeight)

            columnStart += columnWidth
            if column < columnCount - 1 {
                let divider = CGRect(x: columnStart - 0.25, y: 0, width: 0.5, height: rowHeight)
                    .fromStartEdge(width: layout.tableWidth, startsOnRight: build.startsOnRight)
                rowView.addSubview(makeLine(divider))
            }
        }
        if index < rows.count - 1 {
            rowView.addSubview(makeLine(CGRect(x: 0, y: rowHeight - 0.25, width: layout.tableWidth, height: 0.5)))
        }
        return rowView
    }

    private func makeLine(_ frame: CGRect) -> UIView {
        let line = UIView(frame: frame)
        line.backgroundColor = theme.tableBorderColor
        return line
    }

    /// A cell without links: a light label, as high as its text and centred in the row.
    private func makeLabelCell(_ content: TableCellContent, slot: CGRect, build: RowBuild) -> UIView {
        let label = TableCellLabel(frame: slot)
        label.backgroundColor = .clear
        label.numberOfLines = 0
        label.attributedText = content.text
        label.selectableAttributedText = content.text
        label.copyTableAction = build.copyText
        label.copyTableImageAction = build.copyPicture
        Self.centre(label, in: slot.height)
        return label
    }

    /// A cell with links: a text view from the start, so the links can be tapped.
    private func makeLinkCell(_ content: TableCellContent, slot: CGRect, build: RowBuild) -> UIView {
        let view = TableCellTextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.linkTextAttributes = TableCellContent.linkLook(theme)
        view.attributedText = content.text
        view.onOpenURL = build.openURL
        view.linksGate = build.linksGate
        view.frame = slot
        Self.centre(view, in: slot.height)
        return view
    }

    /// Places a cell view so its text sits in the middle of a row `rowHeight` high.
    private static func centre(_ cellView: UIView, in rowHeight: CGFloat) {
        let room = CGSize(width: cellView.frame.width, height: .greatestFiniteMagnitude)
        let textHeight = cellView.sizeThatFits(room).height
        var frame = cellView.frame
        frame.origin.y = (rowHeight - textHeight) / 2
        // A label is as high as its text. A text view keeps the row's height and is only moved down.
        if cellView is UILabel { frame.size.height = textHeight }
        cellView.frame = frame
    }

    /// Starts the cell's formulas rendering and shows them when they are ready. Formulas that finish in the same
    /// turn of the main queue cause one refresh. Column widths and row heights stay as they were measured.
    private func watchFormulas(of content: TableCellContent, in cellView: UIView, rowHeight: CGFloat) {
        guard !content.formulas.isEmpty else { return }
        // The callback is kept by the formula, and the cell's text keeps the formula. So the callback must not
        // keep the text: it reads it back from the cell view, which it holds weakly.
        var refreshQueued = false
        let formulaLoaded = { [weak cellView] in
            guard !refreshQueued else { return }
            refreshQueued = true
            DispatchQueue.main.async {
                refreshQueued = false
                guard let cellView else { return }
                if let label = cellView as? TableCellLabel {
                    label.attributedText = label.selectableAttributedText
                    label.setNeedsDisplay()
                } else if let textView = cellView as? UITextView {
                    textView.attributedText = textView.attributedText
                }
                Self.centre(cellView, in: rowHeight)
            }
        }
        for formula in content.formulas {
            formula.onLoad = formulaLoaded
            formula.beginRenderingIfNeeded()
        }
    }

    /// Puts a picture of the whole table (not only the part in view) on the pasteboard.
    private static func copyPicture(of stack: UIStackView, theme: SelectableMarkdownTheme) {
        guard stack.bounds.width > 0, stack.bounds.height > 0 else { return }
        // A selection and its handles do not belong in the picture.
        var pending: [UIView] = [stack]
        while let view = pending.popLast() {
            if let textView = view as? UITextView {
                textView.selectedTextRange = nil
                _ = textView.resignFirstResponder()
            }
            pending.append(contentsOf: view.subviews)
        }
        stack.layoutIfNeeded()

        let traits = stack.traitCollection
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = true
        let picture = UIGraphicsImageRenderer(bounds: stack.bounds, format: format).image { context in
            // style: exception (Markdown and code: the table frame)
            UIColor.systemBackground.resolvedColor(with: traits).setFill()
            context.fill(stack.bounds)
            stack.layer.render(in: context.cgContext)
            // style: exception (Markdown and code: the table frame)
            let outline = UIBezierPath(roundedRect: stack.bounds.insetBy(dx: 0.25, dy: 0.25), cornerRadius: 8)
            outline.lineWidth = 0.5
            theme.tableBorderColor.resolvedColor(with: traits).setStroke()
            outline.stroke()
        }
        UIPasteboard.general.image = picture
        SenkoPassingNote.show(AppLocalized("Table image copied"), systemImage: "checkmark.circle.fill")
    }
}
