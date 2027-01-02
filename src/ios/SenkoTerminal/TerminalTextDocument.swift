import UIKit

/// Keeps a text storage in step with snapshots of a terminal buffer, holding
/// only a window of their lines.
///
/// The document is the scrollback lines, then the grid rows. Laying out text
/// is the expensive step (a burst of output can replace thousands of lines
/// between two updates), so the storage never holds more than the lines near
/// the viewport: the cost of an update depends on the size of the screen, not
/// on how much was written or how long the scrollback is. Every line is
/// exactly one cell tall, so a line's position is known without laying
/// anything out; the host places the window at its lines' position.
///
/// The document keeps the snapshot it was last given. The window can move over
/// it at any time, including while the screen is frozen by a selection.
@MainActor
final class TerminalTextDocument {
    /// Lines kept rendered past each edge of the viewport. The system draws
    /// the whole text view at once, so this also bounds the cost of a frame.
    static let margin = 32
    /// How far a window following new output may grow before it is cut back.
    /// Lines keep their document index as they scroll, so growing only
    /// appends; cutting back rewrites the window.
    static let growth = 32
    /// How far back from the first changed line links are re-detected, so a
    /// URL wrapped over several rows is relinked as a whole.
    static let linkLookback = 16

    let styler: TerminalTextStyler

    /// What it was last updated from. It holds every line: the window can move to any of them.
    private(set) var snapshot: TerminalGridSnapshot?

    /// Document lines held in the storage.
    private(set) var window: Range<Int> = 0..<0
    /// The lines in the storage, oldest first.
    private var rendered: [[TerminalCell]] = []
    /// UTF-16 length of each line in `rendered`, without its newline.
    private var lengths: [Int] = []
    /// Lines the emulator dropped from the front during the last `update`.
    /// Every document line moved up by this many positions.
    private(set) var droppedLines = 0

    init(styler: TerminalTextStyler) {
        self.styler = styler
    }

    var lineCount: Int { snapshot?.lineCount ?? 0 }
    private var gridRows: Int { snapshot?.rowCount ?? 0 }
    /// Past this size the window is cut back as soon as nothing depends on it
    /// (it grows for a selection).
    var isOversized: Bool { window.count > gridRows + 2 * Self.margin + Self.growth }

    private func line(_ index: Int) -> [TerminalCell] {
        snapshot?.line(index) ?? []
    }

    struct Update {
        /// First document line that was rewritten.
        var firstLine: Int
        var lineCount: Int
    }

    /// Brings `storage` up to date with `snapshot`. While `follow` is set the
    /// window stays on the newest lines; otherwise it stays on the same text.
    /// Returns nil when no text changed.
    @discardableResult
    func update(from snapshot: TerminalGridSnapshot, storage: NSMutableAttributedString,
                follow: Bool = true) -> Update? {
        let sinceLast = self.snapshot.flatMap(snapshot.linesDropped(since:))
        let continues = sinceLast != nil
        let dropped = sinceLast ?? 0
        droppedLines = dropped
        self.snapshot = snapshot

        let total = lineCount
        let oldStart = window.lowerBound - dropped
        let oldEnd = window.upperBound - dropped
        let live = gridRows + Self.margin
        let tail = max(0, total - live)..<total
        let target: Range<Int>
        if !continues {
            target = tail
        } else if follow {
            target = oldStart >= 0 && total - oldStart <= live + Self.growth ? oldStart..<total : tail
        } else {
            let start = min(max(0, oldStart), max(0, total - 1))
            let end = min(total, max(start, oldEnd))
            target = start < end ? start..<end : start..<min(total, start + live)
        }
        return write(target, reusing: continues && target.lowerBound == oldStart, storage: storage)
    }

    /// Whether `visible` is near an edge of the window with more lines beyond it.
    func needsMove(for visible: Range<Int>) -> Bool {
        let slack = Self.margin / 2
        return (window.lowerBound > 0 && visible.lowerBound < window.lowerBound + slack)
            || (window.upperBound < lineCount && visible.upperBound > window.upperBound - slack)
    }

    /// Replaces the window with `visible` and its margins.
    func moveWindow(covering visible: Range<Int>, storage: NSMutableAttributedString) {
        let total = lineCount
        let start = max(0, min(visible.lowerBound - Self.margin, total))
        let end = min(total, max(visible.upperBound + Self.margin, start))
        write(start..<end, reusing: start == window.lowerBound, storage: storage)
    }

    /// Grows the window to include `visible` and its margins, leaving the text
    /// already there alone. Returns the UTF-16 length added before it, so a
    /// selection can be shifted to stay on the same text.
    @discardableResult
    func extendWindow(covering visible: Range<Int>, storage: NSMutableAttributedString) -> Int {
        let total = lineCount
        let start = max(0, min(window.lowerBound, visible.lowerBound - Self.margin))
        let end = min(total, max(window.upperBound, visible.upperBound + Self.margin))
        let oldCount = rendered.count
        if end > window.upperBound {
            let more = (window.upperBound..<end).map(line)
            let text = NSMutableAttributedString()
            lengths += styler.append(more, leadingNewline: !rendered.isEmpty, to: text)
            rendered += more
            storage.append(text)
            detectLinks(inLines: max(0, oldCount - Self.linkLookback)..<rendered.count, storage: storage)
        }
        var inserted = 0
        if start < window.lowerBound {
            let more = (start..<window.lowerBound).map(line)
            let text = NSMutableAttributedString()
            let added = styler.append(more, leadingNewline: false, to: text)
            if !rendered.isEmpty {
                text.append(NSAttributedString(string: "\n", attributes: styler.separatorAttributes))
            }
            inserted = text.length
            storage.insert(text, at: 0)
            rendered.insert(contentsOf: more, at: 0)
            lengths.insert(contentsOf: added, at: 0)
            detectLinks(inLines: 0..<min(rendered.count, more.count + Self.linkLookback), storage: storage)
        }
        window = start..<end
        return inserted
    }

    /// Links `lines` (indexes into `rendered`) again as one text, so a URL
    /// crossing the edge of what was already there becomes a single link.
    private func detectLinks(inLines lines: Range<Int>, storage: NSMutableAttributedString) {
        guard !lines.isEmpty else { return }
        let start = lengths[..<lines.lowerBound].reduce(lines.lowerBound, +)
        let length = lengths[lines].reduce(lines.count - 1, +)
        let range = NSRange(location: start, length: length)
        storage.removeAttribute(.link, range: range)
        for link in TerminalLinkDetector.links(in: storage.attributedSubstring(from: range).string) {
            let linkRange = NSRange(location: start + link.range.location, length: link.range.length)
            storage.addAttribute(.link, value: link.url, range: linkRange)
        }
    }

    /// Makes `storage` hold `target`, keeping the leading lines that match
    /// when `reusing` (the window starts on the same line as before).
    @discardableResult
    private func write(_ target: Range<Int>, reusing: Bool, storage: NSMutableAttributedString) -> Update? {
        var keep = 0
        if reusing {
            let common = min(rendered.count, target.count)
            while keep < common, rendered[keep] == line(target.lowerBound + keep) { keep += 1 }
            if keep == rendered.count, keep == target.count {
                window = target
                return nil
            }
            // Re-render the rows a wrapped URL may continue from.
            var lookback = 0
            while keep > 0, lookback < Self.linkLookback, let last = rendered[keep - 1].last,
                  !last.isWideTrailer, let unit = last.character.utf16.first, last.character.utf16.count == 1,
                  TerminalLinkDetector.isURLCharacter(unit) {
                keep -= 1
                lookback += 1
            }
        }
        // The kept text ends at this offset, before the newline after it.
        let kept = keep == 0 ? 0 : lengths[..<keep].reduce(keep - 1, +)
        let newLines = ((target.lowerBound + keep)..<target.upperBound).map(line)
        let replacement = NSMutableAttributedString()
        let newLengths = styler.append(newLines, leadingNewline: keep > 0, to: replacement)
        for link in TerminalLinkDetector.links(in: replacement.string) {
            replacement.addAttribute(.link, value: link.url, range: link.range)
        }
        storage.replaceCharacters(in: NSRange(location: kept, length: storage.length - kept), with: replacement)
        rendered.replaceSubrange(keep..., with: newLines)
        lengths.replaceSubrange(keep..., with: newLengths)
        window = target
        return Update(firstLine: target.lowerBound + keep, lineCount: newLines.count)
    }
}
