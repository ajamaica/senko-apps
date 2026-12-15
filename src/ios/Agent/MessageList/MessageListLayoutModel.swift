import UIKit

// MARK: - Height ledger

/// Every height the message-list layout knows, by row index, and the rules
/// for which one wins. Kept out of `MessageListLayout` so the policy is plain
/// value code.
///
/// Resolution order for a row: measured → precalculated → estimated →
/// `defaultHeight`. Measured heights survive invalidation cycles (that is the
/// point of this layout); they are only dropped explicitly.
struct MessageListHeightLedger {
    enum Source: String { case cache, pre, est, def }

    /// Real self-sized heights.
    private(set) var measured: [Int: CGFloat] = [:]
    /// Text-engine measurements (rendered markdown, user bubbles, memo seeds).
    private(set) var precalculated: [Int: CGFloat] = [:]
    /// Coarse guesses.
    private(set) var estimated: [Int: CGFloat] = [:]
    /// Self-sizing results held back while the user browses (applied on thaw).
    private(set) var deferred: [Int: CGFloat] = [:]
    /// Last real height per content key, with the bounds width it was measured
    /// at, so a row re-entering view can be seeded with its true height.
    private var memo: [String: (height: CGFloat, width: CGFloat)] = [:]
    /// Row index → content key for the current snapshot.
    private(set) var keys: [Int: String] = [:]
    /// Footer row index → hugs the row above (no gap). Missing means hug.
    private var footerHugs: [Int: Bool] = [:]

    var defaultHeight: CGFloat = 200

    func height(at i: Int) -> CGFloat {
        measured[i] ?? precalculated[i] ?? estimated[i] ?? defaultHeight
    }

    func source(at i: Int) -> Source {
        if measured[i] != nil { return .cache }
        if precalculated[i] != nil { return .pre }
        if estimated[i] != nil { return .est }
        return .def
    }

    // MARK: Seeding

    /// Seeds never replace a measured height.
    mutating func seedEstimate(_ h: CGFloat, at i: Int) {
        guard measured[i] == nil else { return }
        estimated[i] = h
    }

    mutating func seedPrecalculated(_ h: CGFloat, at i: Int) {
        guard measured[i] == nil else { return }
        precalculated[i] = h
    }

    mutating func recordMeasured(_ h: CGFloat, at i: Int) { measured[i] = h }

    /// Forget row `i`'s measured height and its memo entry.
    mutating func forgetMeasured(at i: Int) {
        measured.removeValue(forKey: i)
        if let key = keys[i] { memo.removeValue(forKey: key) }
    }

    mutating func setKey(_ key: String, at i: Int) { keys[i] = key }

    func key(at i: Int) -> String? { keys[i] }

    mutating func setFooterHug(_ hug: Bool, at i: Int) { footerHugs[i] = hug }

    /// True when row `i` is a footer that should sit flush under the row above.
    func hugsPrevious(_ i: Int) -> Bool {
        (keys[i]?.hasPrefix("f:") ?? false) && (footerHugs[i] ?? true)
    }

    /// Carry measured / precalculated / estimated heights across a snapshot
    /// change, following each row's identity to its new index. Rows that
    /// disappeared lose theirs; new rows start empty.
    mutating func remap(from old: [MessageListItem], to new: [MessageListItem]) {
        var oldIndex: [MessageListItem: Int] = [:]
        for (i, item) in old.enumerated() { oldIndex[item] = i }
        var m: [Int: CGFloat] = [:], p: [Int: CGFloat] = [:], e: [Int: CGFloat] = [:]
        for (i, item) in new.enumerated() {
            guard let j = oldIndex[item] else { continue }
            if let h = measured[j] { m[i] = h }
            if let h = precalculated[j] { p[i] = h }
            if let h = estimated[j] { e[i] = h }
        }
        measured = m
        precalculated = p
        estimated = e
    }

    /// After a width change every width-dependent height is stale. The memo is
    /// width-tagged, so it stays.
    mutating func dropWidthDependentHeights() {
        measured.removeAll()
        precalculated.removeAll()
        estimated.removeAll()
    }

    /// Session change / font change: forget everything except held-back
    /// deferred corrections.
    mutating func reset() {
        dropWidthDependentHeights()
        memo.removeAll()
        keys.removeAll()
        footerHugs.removeAll()
    }

    // MARK: Memo

    func memoHeight(forKey key: String, width: CGFloat) -> CGFloat? {
        guard let entry = memo[key], abs(entry.width - width) < 1 else { return nil }
        return entry.height
    }

    /// Footers are never memoized: their height follows transient state.
    mutating func memoize(_ height: CGFloat, forKey key: String, boundsWidth: CGFloat) {
        guard height >= 4, boundsWidth > 1, !key.hasPrefix("f:") else { return }
        memo[key] = (height, boundsWidth)
    }

    mutating func forgetMemo(forKey key: String) { memo.removeValue(forKey: key) }

    // MARK: Self-sizing gate

    /// Whether a cell's self-sized height should invalidate the layout.
    ///
    /// While `deferring` (the user is browsing), a row that already has a
    /// measured height is frozen unless it grows: a shrink or a visible-size
    /// no-op is held in `deferred` (when it moved more than 0.5pt) and
    /// reported as no change. Growth and first measurements always pass, so
    /// nothing overflows its frame or appears truncated.
    ///
    /// Otherwise a measured row needs more than 2pt of change, an unmeasured
    /// one more than 0.5pt.
    mutating func admit(preferred: CGFloat, original: CGFloat, at i: Int, deferring: Bool) -> Bool {
        let wasMeasured = measured[i] != nil
        if deferring, wasMeasured, preferred <= original + 0.5 {
            if abs(preferred - original) > 0.5 { deferred[i] = preferred }
            return false
        }
        return abs(preferred - original) > (wasMeasured ? 2 : 0.5)
    }

    struct Thaw {
        let index: Int
        let old: CGFloat
        let new: CGFloat
        let applied: Bool
    }

    /// Apply every deferred height that differs from the measured one by more
    /// than 0.5pt (or where nothing was measured), and empty the queue.
    mutating func thawDeferred() -> [Thaw] {
        var report: [Thaw] = []
        for (i, h) in deferred {
            let old = height(at: i)
            let current = measured[i]
            let applies = current == nil || abs((current ?? 0) - h) > 0.5
            if applies { measured[i] = h }
            report.append(Thaw(index: i, old: old, new: h, applied: applies))
        }
        deferred.removeAll()
        return report
    }
}

// MARK: - Streaming spans

/// Row spans of messages still receiving content. The LAST span is
/// open-ended (every row from its start counts), so a growing tail's footer
/// and late-appended rows are covered; earlier spans match exactly.
struct MessageListStreamingSpans: Equatable {
    var ranges: [Range<Int>] = []

    func contains(_ i: Int) -> Bool {
        if let tail = ranges.last, i >= tail.lowerBound { return true }
        return ranges.contains { $0.contains(i) }
    }

    /// First row of the tail span — the old single "streaming index".
    var tailStart: Int? { ranges.last?.lowerBound }

    var isEmpty: Bool { ranges.isEmpty }
}

// MARK: - Frames

/// Pure vertical stacking of rows.
enum MessageListFrames {

    /// Frames for `count` rows of full `width`, top to bottom. A gap of
    /// `spacing` follows each row except: the last row, a zero-height row
    /// (an empty text block renders nothing), and a row followed by a footer
    /// that hugs it — unless that footer is part of a streaming span, where
    /// the typing indicator may still be showing.
    static func stack(count: Int, width: CGFloat, spacing: CGFloat,
                      height: (Int) -> CGFloat, hugsPrevious: (Int) -> Bool,
                      isStreaming: (Int) -> Bool) -> (frames: [CGRect], contentHeight: CGFloat) {
        var frames: [CGRect] = []
        frames.reserveCapacity(count)
        var y: CGFloat = 0
        for i in 0..<count {
            let h = height(i)
            frames.append(CGRect(x: 0, y: y, width: width, height: h))
            y += h
            let next = i + 1
            guard next < count, h > 0 else { continue }
            if hugsPrevious(next) && !isStreaming(next) { continue }
            y += spacing
        }
        return (frames, y)
    }

    /// Indices of frames that intersect `rect` grown by half its height above
    /// and below (frames are sorted by y, so the scan stops at the first one
    /// past the bottom).
    static func indices(in frames: [CGRect], near rect: CGRect) -> [Int] {
        let margin = rect.height * 0.5
        let top = rect.minY - margin
        let bottom = rect.maxY + margin
        var hits: [Int] = []
        for (i, f) in frames.enumerated() {
            if f.maxY < top { continue }
            if f.minY > bottom { break }
            hits.append(i)
        }
        return hits
    }

    /// The contentOffset correction for a row that changed height by `delta`,
    /// so what the user is looking at does not move:
    /// - a row entirely above the viewport always shifts the offset;
    /// - a row whose top is inside the viewport shifts it unless it is
    ///   streaming (its growth happens at the bottom edge);
    /// - a streaming row that grows while pinned to the bottom shifts it too,
    ///   keeping the content's bottom glued to the viewport in the same pass.
    /// Returns nil for no correction.
    static func offsetCorrection(rowFrame: CGRect, viewportTop: CGFloat, viewportHeight: CGFloat,
                                 delta: CGFloat, isStreaming: Bool, pinnedToBottom: Bool) -> CGFloat? {
        let bottom = viewportTop + viewportHeight
        if rowFrame.minY < viewportTop && rowFrame.maxY <= viewportTop { return delta }
        if rowFrame.minY >= viewportTop && rowFrame.minY < bottom && !isStreaming { return delta }
        if isStreaming && pinnedToBottom && delta > 0 { return delta }
        return nil
    }

    /// Where a row sits relative to the viewport, for diagnostics.
    static func position(of frame: CGRect, viewportTop: CGFloat, viewportHeight: CGFloat) -> String {
        if frame.maxY <= viewportTop { return "above" }
        if frame.minY < viewportTop + viewportHeight { return "inside" }
        return "below"
    }
}
