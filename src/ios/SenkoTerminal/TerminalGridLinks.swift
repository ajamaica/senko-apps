import Foundation

/// Finds the web links on a snapshot's lines and says which columns they cover.
@MainActor
enum TerminalGridLinks {
    /// Links in document lines `lines` of `snapshot`, as grid columns, sorted
    /// by line then column. A URL wrapped over rows gives one entry per row.
    /// Up to `TerminalTextDocument.linkLookback` lines on either side of
    /// `lines` are read too, so a URL wrapped across an edge is found.
    static func links(in snapshot: TerminalGridSnapshot, lines: Range<Int>) -> [TerminalGridLink] {
        let wanted = lines.clamped(to: 0..<snapshot.lineCount)
        guard !wanted.isEmpty else { return [] }
        let lookback = TerminalTextDocument.linkLookback
        let scanned = max(0, wanted.lowerBound - lookback)..<min(snapshot.lineCount, wanted.upperBound + lookback)

        var text = ""
        // Where each scanned line starts in `text`, in UTF-16 units.
        var starts: [Int] = []
        var length = 0
        for index in scanned {
            if index > scanned.lowerBound {
                text.append("\n")
                length += 1
            }
            starts.append(length)
            let line = TerminalTextStyler.text(of: snapshot.line(index))
            text += line
            length += line.utf16.count
        }

        var out: [TerminalGridLink] = []
        for link in TerminalLinkDetector.links(in: text) {
            for index in wanted {
                var offset = starts[index - scanned.lowerBound]
                if offset >= link.range.upperBound { break }
                var columns: Range<Int>?
                for (column, cell) in snapshot.line(index).enumerated() where !cell.isWideTrailer {
                    let end = offset + cell.character.utf16.count
                    if offset < link.range.upperBound, end > link.range.location {
                        columns = (columns?.lowerBound ?? column)..<(column + max(Int(cell.width), 1))
                    }
                    offset = end
                }
                if let columns { out.append(TerminalGridLink(line: index, columns: columns)) }
            }
        }
        return out
    }
}
