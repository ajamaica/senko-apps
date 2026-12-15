import Foundation

private let logger = AppLogger(category: "AIChatVM")

/// Where a session's compact divider sits in the reloaded transcript, and
/// whether its marker had to be repaired to get there.
///
/// Agent history is never trimmed on load (the summary is applied when a
/// request is built, see `AgentHistorySanitizer.effectiveHistory`), so this
/// only decides the divider's index and which bubbles above it turn grey.
struct CompactDividerPlacement {
    /// Insert position, which is also how many bubbles end up above the
    /// divider. 0 = divider on top, nothing greyed.
    let index: Int
    /// How the index was found. Diagnostic only (logged).
    let route: Route
    /// The marker re-anchored on a row that exists, to be written back.
    /// Only set by the created-at heal.
    let healedMarker: CompactMarker?

    enum Route: String {
        /// v2: just after `lastCompactedMessageId`'s bubble.
        case anchor = "v2(lcmId)"
        case anchorHealed = "v2(orphan→healByCreatedAt)"
        case anchorUnresolved = "v2(unresolved→noGray)"
        case anchorNotOnScreen = "v2(uiMiss→noGray)"
        /// v1 compact-all marker (no boundary ids).
        case compactAll = "compactAll(lastCompactedMessageId)"
        case compactAllHealed = "compactAll(orphanedLcm→healByCreatedAt)"
        case compactAllKeptTail = "compactAll(orphanedLcm→tailAnchor)"
        /// v1 compact-before marker: just before the first kept row.
        case boundary = "boundary"
        case unresolved = "unresolved"
    }

    static func resolve(
        _ marker: CompactMarker,
        rows: [RawMessage],
        bubbles: [ChatMessage],
        historyRowIds: Set<String>
    ) -> CompactDividerPlacement {
        let placement: CompactDividerPlacement
        if marker.version >= 2 {
            placement = afterAnchor(marker, rows: rows, bubbles: bubbles, historyRowIds: historyRowIds)
        } else {
            let boundary = legacyBoundaryRowId(of: marker, in: rows)
            if boundary == nil, marker.firstKeptMessageId == nil, marker.boundaryMessageId == nil {
                placement = afterCompactAll(marker, rows: rows, bubbles: bubbles, historyRowIds: historyRowIds)
            } else {
                placement = beforeBoundary(boundary, rows: rows, bubbles: bubbles)
            }
        }
        logger.info("[Compact] Phase2.5 marker=\(marker.id.prefix(8)) v\(marker.version) route=\(placement.route.rawValue) insertIdx=\(placement.index)/uiCount=\(bubbles.count) healed=\(placement.healedMarker != nil)")
        return placement
    }

    /// Adds the divider at `index` and greys every bubble above it except
    /// info rows.
    func insert(summary: String, into bubbles: inout [ChatMessage]) {
        for bubble in bubbles[..<index] where bubble.role != .systemInfo {
            bubble.isCompactedHistory = true
        }
        let divider = ChatMessage(role: .compactDivider, content: "\(index) messages compacted")
        divider.compactSummary = summary
        bubbles.insert(divider, at: index)
    }

    // MARK: v1 boundary lookup

    /// The first kept row of a v1 marker: `firstKeptMessageId`, then
    /// `boundaryMessageId`, then the legacy `firstKeptSortOrder`.
    ///
    /// A compact-all marker (no boundary ids, `lastCompactedMessageId` set)
    /// skips the sort-order step: its `firstKeptSortOrder` was a past-end
    /// sentinel when written and, once the session grows, points at some
    /// unrelated row.
    static func legacyBoundaryRowId(of marker: CompactMarker, in rows: [RawMessage]) -> String? {
        if let named = marker.firstKeptMessageId ?? marker.boundaryMessageId,
           rows.contains(where: { $0.id == named }) {
            return named
        }
        let isCompactAll = marker.firstKeptMessageId == nil && marker.boundaryMessageId == nil
            && marker.lastCompactedMessageId != nil
        if isCompactAll { return nil }
        return rows.first { $0.sortOrder >= marker.firstKeptSortOrder }?.id
    }

    // MARK: Strategies

    /// v2: the anchor row's bubble (any row of a folded run counts). An
    /// anchor that's no longer stored is healed by created-at; an anchor
    /// that is stored but can't be mapped is NOT healed, since rewriting it
    /// would quietly shrink the grey zone.
    private static func afterAnchor(_ marker: CompactMarker, rows: [RawMessage], bubbles: [ChatMessage],
                                    historyRowIds: Set<String>) -> CompactDividerPlacement {
        if let anchorId = marker.lastCompactedMessageId, let anchor = rows.first(where: { $0.id == anchorId }) {
            guard let i = CompactionMath.uiIndex(forAnchor: anchor, in: bubbles) else {
                return CompactDividerPlacement(index: 0, route: .anchorNotOnScreen, healedMarker: nil)
            }
            return CompactDividerPlacement(index: i + 1, route: .anchor, healedMarker: nil)
        }
        return healed(marker, rows: rows, bubbles: bubbles, historyRowIds: historyRowIds, route: .anchorHealed)
            ?? CompactDividerPlacement(index: 0, route: .anchorUnresolved, healedMarker: nil)
    }

    /// v1 compact-all: after `lastCompactedMessageId`'s bubble, matched on
    /// the bubble's first row only. Failing that, heal by created-at, and as
    /// a last resort keep the last few user turns active.
    private static func afterCompactAll(_ marker: CompactMarker, rows: [RawMessage], bubbles: [ChatMessage],
                                        historyRowIds: Set<String>) -> CompactDividerPlacement {
        if let anchorId = marker.lastCompactedMessageId,
           let anchor = rows.first(where: { $0.id == anchorId }),
           let i = bubbles.firstIndex(where: { $0.sourceSortOrder == anchor.sortOrder }) {
            return CompactDividerPlacement(index: i + 1, route: .compactAll, healedMarker: nil)
        }
        if let repaired = healed(marker, rows: rows, bubbles: bubbles, historyRowIds: historyRowIds,
                                 route: .compactAllHealed) {
            return repaired
        }
        let keptTail = CompactionMath.uiAnchorIndexForKeptTail(in: bubbles,
                                                                keepUserTurns: CompactionMath.keepRecentUserTurns)
        return CompactDividerPlacement(index: keptTail, route: .compactAllKeptTail, healedMarker: nil)
    }

    /// v1 compact-before: just before the boundary row's bubble, matched on
    /// the bubble's first row only, so a boundary on a folded row misses.
    private static func beforeBoundary(_ boundaryId: String?, rows: [RawMessage],
                                       bubbles: [ChatMessage]) -> CompactDividerPlacement {
        guard let boundaryId,
              let row = rows.first(where: { $0.id == boundaryId }),
              let i = bubbles.firstIndex(where: { $0.sourceSortOrder == row.sortOrder }) else {
            return CompactDividerPlacement(index: 0, route: .unresolved, healedMarker: nil)
        }
        return CompactDividerPlacement(index: i, route: .boundary, healedMarker: nil)
    }

    /// Re-anchors on the last row created before the marker that agent
    /// history can also resolve; nil if there is none or it has no bubble.
    private static func healed(_ marker: CompactMarker, rows: [RawMessage], bubbles: [ChatMessage],
                               historyRowIds: Set<String>, route: Route) -> CompactDividerPlacement? {
        guard let anchor = CompactionMath.anchorByCreatedAt(in: rows, markerCreatedAt: marker.createdAt,
                                                            historyDbIds: historyRowIds),
              let i = CompactionMath.uiIndex(forAnchor: anchor, in: bubbles) else { return nil }
        logger.warning("[Compact] Phase2.5 self-heal: marker=\(marker.id.prefix(8)) lcmId=\(marker.lastCompactedMessageId?.prefix(8) ?? "nil")→\(anchor.id.prefix(8)) (sortOrder=\(anchor.sortOrder)) version=\(marker.version)→2")
        let repaired = CompactionMath.healedMarker(marker, newAnchor: anchor, lastRaw: rows.last)
        return CompactDividerPlacement(index: i + 1, route: route, healedMarker: repaired)
    }
}
