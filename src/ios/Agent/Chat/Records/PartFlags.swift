import Foundation

/// The `messages.part_flags` bitmask: which preview-relevant part kinds a row
/// holds, so listSessions can pick a preview row with an indexed integer test
/// instead of scanning `parts_json` [T-ios-listsessions-part-flags].
///
/// Only text and tool-use parts have a bit. Media and tool results set none,
/// so a tool-result-only user row stays 0, exactly the rows the old
/// `LIKE '%"type":"text"%'` filter skipped. Bit values are stored on disk and
/// must not change.
struct PartFlags: OptionSet, Hashable {
    let rawValue: Int

    init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Bit 0: at least one text part, even an empty one.
    static let hasText = PartFlags(rawValue: 1 << 0)
    /// Bit 1: at least one tool call.
    static let hasToolUse = PartFlags(rawValue: 1 << 1)
}

extension PartFlags {
    /// The flag a part of this kind contributes.
    static func flag(for kind: ContentPart.Kind) -> PartFlags {
        switch kind {
        case .text: return .hasText
        case .toolUse: return .hasToolUse
        case .mediaRef, .toolResult: return []
        }
    }

    /// Flags for decoded parts (Swift write paths).
    init(parts: [ContentPart]) {
        self = parts.reduce(into: []) { flags, part in flags.formUnion(Self.flag(for: part.kind)) }
    }

    /// One row per flagged kind: the bit and the exact substring that marks
    /// it in raw `parts_json`. The JSON and SQL derivations both read this
    /// table, so rows written by Swift and by SQL can't disagree.
    ///
    /// Matching only `"type":"<kind>"` keeps the test independent of key
    /// order, which the encoder doesn't fix. An escaped copy inside a tool's
    /// input string never matches, because its quotes are backslashed.
    private static let jsonMarkers: [(flag: PartFlags, marker: String)] = [
        (.hasText, #""type":"text""#),
        (.hasToolUse, #""type":"toolUse""#),
    ]

    /// Flags for an undecoded `parts_json` string (iCloud merge and backfill
    /// paths, which only have the JSON). Same substring test as the SQL.
    init(partsJSON json: String) {
        self = Self.jsonMarkers.reduce(into: []) { flags, entry in
            if json.contains(entry.marker) { flags.insert(entry.flag) }
        }
    }

    /// A SQL expression that computes the flags of `column` (e.g.
    /// `rm.parts_json`, or a bound parameter like `?4`) for INSERT…SELECT
    /// backfills.
    static func sqlExpression(column: String) -> String {
        let terms = jsonMarkers.map { entry in
            "(CASE WHEN \(column) LIKE '%\(entry.marker)%' THEN \(entry.flag.rawValue) ELSE 0 END)"
        }
        return "(" + terms.joined(separator: " | ") + ")"
    }
}
