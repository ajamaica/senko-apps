import Foundation

/// What the Photos and Videos editors' titles say and keep, pure so it is unit-tested.
enum EditorHeaderRules {
    /// The longest title a rename keeps.
    static let titleLimit = 80

    /// Exact copy: `Saved`, `Editing…`, `Not saved` (English; the editors localize it).
    static func saveStateText(busy: Bool, saved: Bool, failed: Bool) -> String {
        if failed { return "Not saved" }
        return busy || !saved ? "Editing…" : "Saved"
    }

    /// The trimmed title cut to `limit` characters (none when nil), or nil when nothing is left to name the document.
    static func validTitle(_ raw: String, limit: Int? = titleLimit) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let limit else { return trimmed }
        return String(trimmed.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
