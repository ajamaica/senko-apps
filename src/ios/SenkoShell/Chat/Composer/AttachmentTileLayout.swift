import SwiftUI

/// The file icon for an attachment, by extension (case-insensitive). The
/// composer's chips and the sent message's tiles share this one table.
enum AttachmentFileIcon {
    static func symbol(forFileName name: String) -> String {
        symbol(forExtension: (name as NSString).pathExtension)
    }

    static func symbol(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "pdf", "doc", "docx", "pages": "doc.richtext"
        case "txt", "log", "csv", "md", "markdown": "doc.text"
        case "mp4", "mov", "avi", "mkv": "film"
        case "mp3", "wav", "m4a", "aac": "waveform"
        case "zip", "tar", "gz", "7z": "doc.zipper"
        default: "doc"
        }
    }
}

/// Square tiles in wrapping rows, from the leading or the trailing edge.
struct AttachmentTileFlow: Layout {
    enum Edge { case leading, trailing }

    var edge: Edge
    var spacing: CGFloat
    var lineSpacing: CGFloat
    /// Report the whole proposed width (the composer) instead of hugging the rows (a message).
    var fillsWidth: Bool

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(_ width: CGFloat?, _ sizes: [CGSize]) -> [Row] {
        let limit = width.flatMap { $0.isFinite ? $0 : nil } ?? .infinity
        var rows: [Row] = []
        var row = Row()
        for (index, size) in sizes.enumerated() {
            let added = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if !row.indices.isEmpty, added > limit + 0.5 {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let laid = rows(proposal.width, sizes)
        let height = laid.reduce(0) { $0 + $1.height } + CGFloat(max(0, laid.count - 1)) * lineSpacing
        let hugged = laid.map(\.width).max() ?? 0
        let width = fillsWidth ? (proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? hugged) : hugged
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in rows(bounds.width, sizes) {
            var x = edge == .leading ? bounds.minX : bounds.maxX - row.width
            for index in row.indices {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}
