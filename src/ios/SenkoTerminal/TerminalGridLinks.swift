import Foundation
import SenkoTerminal

/// Finds the web links on a snapshot's lines and says which columns they cover.
@MainActor
enum TerminalGridLinks {
    /// Times text was built and searched, for checking that lines without "http" never get that far.
    private(set) static var detectorRuns = 0

    /// Whether `lines`, or those read around them, spell "http" anywhere. Much
    /// cheaper than `links`: it only looks at cells. Line ends are read over,
    /// as a wrapped row continues on the next one.
    static func mayHoldLinks(in snapshot: TerminalGridSnapshot, lines: Range<Int>) -> Bool {
        let scheme: [UInt8] = Array("http".utf8)
        var matched = 0
        return snapshot.withLines { lineCells in
            for index in scanned(snapshot, lines) {
                for cell in lineCells(index) where cell.ch & ST_TRAILER == 0 {
                    // A space is stored as no scalar. Setting this bit lowercases ASCII letters
                    // and makes no other byte one of these.
                    let scalar = cell.ch & ST_SCALAR
                    let byte = scalar < 0x80 ? UInt8(scalar) | 0x20 : 0
                    if byte == scheme[matched] {
                        matched += 1
                        if matched == scheme.count { return true }
                    } else {
                        matched = byte == scheme[0] ? 1 : 0
                    }
                }
            }
            return false
        }
    }

    /// `lines` and up to `TerminalTextDocument.linkLookback` lines on either side.
    private static func scanned(_ snapshot: TerminalGridSnapshot, _ lines: Range<Int>) -> Range<Int> {
        let wanted = lines.clamped(to: 0..<snapshot.lineCount)
        guard !wanted.isEmpty else { return wanted }
        let lookback = TerminalTextDocument.linkLookback
        return max(0, wanted.lowerBound - lookback)..<min(snapshot.lineCount, wanted.upperBound + lookback)
    }

    /// Links in document lines `lines` of `snapshot`, as grid columns, sorted
    /// by line then column. A URL wrapped over rows gives one entry per row.
    /// Up to `TerminalTextDocument.linkLookback` lines on either side of
    /// `lines` are read too, so a URL wrapped across an edge is found.
    static func links(in snapshot: TerminalGridSnapshot, lines: Range<Int>) -> [TerminalGridLink] {
        let wanted = lines.clamped(to: 0..<snapshot.lineCount)
        guard !wanted.isEmpty, mayHoldLinks(in: snapshot, lines: wanted) else { return [] }
        let scanned = scanned(snapshot, wanted)
        detectorRuns += 1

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

        // Where line `index` ends in `text`, before its newline.
        func end(_ index: Int) -> Int {
            let next = index - scanned.lowerBound + 1
            return next < starts.count ? starts[next] - 1 : length
        }
        let wantedText = starts[wanted.lowerBound - scanned.lowerBound]..<end(wanted.upperBound - 1)

        var out: [TerminalGridLink] = []
        for link in TerminalLinkDetector.links(in: text)
        where link.range.upperBound > wantedText.lowerBound && link.range.location < wantedText.upperBound {
            for index in wanted {
                var offset = starts[index - scanned.lowerBound]
                if offset >= link.range.upperBound { break }
                if end(index) <= link.range.location { continue }
                var columns: Range<Int>?
                for (column, cell) in snapshot.line(index).enumerated() where !cell.isWideTrailer {
                    let next = offset + cell.character.utf16.count
                    if offset < link.range.upperBound, next > link.range.location {
                        columns = (columns?.lowerBound ?? column)..<(column + max(Int(cell.width), 1))
                    }
                    offset = next
                }
                if let columns { out.append(TerminalGridLink(line: index, columns: columns)) }
            }
        }
        return out
    }
}
