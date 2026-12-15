import Foundation

/// Shortens a context message for the legacy two-field correction context:
/// past the soft limit it cuts at the next sentence end before the hard
/// ceiling, else at the soft limit, and marks the cut with "…". Voice spec §10.13.
enum ConversationContextTruncator {
    struct Result: Equatable, Sendable {
        let text: String
        let wasTruncated: Bool
    }

    static let defaultSoftLimit = 500
    static let defaultHardCeiling = 600

    static func truncate(_ text: String,
                         softLimit: Int = defaultSoftLimit,
                         hardCeiling: Int = defaultHardCeiling) -> Result {
        // Negative limits would make the slice below trap; a ceiling under the
        // soft limit simply disables the sentence-end search.
        let soft = max(softLimit, 0)
        let hard = max(hardCeiling, soft)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(trimmed)
        guard chars.count > soft else { return Result(text: trimmed, wasTruncated: false) }

        let end = min(chars.count, hard)
        if soft < end,
           let cut = chars[soft..<end].firstIndex(where: SentenceSplitter.isTerminator) {
            return Result(text: String(chars[...cut]) + "…", wasTruncated: true)
        }
        return Result(text: String(chars.prefix(soft)) + "…", wasTruncated: true)
    }
}
