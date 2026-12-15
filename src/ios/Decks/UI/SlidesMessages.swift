import Foundation

/// The engine boundary's failure messages (DeckWorker, DeckSession) in the app language, at display time (S4 Task 4
/// fix round 2). The English list is src/shared/decks/ui/engine-messages.json `shown`; scripts/office/slides_strings.py
/// (section 8) keeps this table equal to it and requires every boundary message to be listed there. Unknown text (the
/// engine's own words, a system error) shows as it is. Android twin: SlidesMessages.kt.
enum SlidesMessages {
    /// English as thrown → its catalog key (the same English).
    static let keys: [String: String.LocalizationValue] = [
        "Another presentation is open.": "Another presentation is open.", // l10n-keys
        "Choose a shorter file name.": "Choose a shorter file name.", // l10n-keys
        "Could not complete this presentation edit.": "Could not complete this presentation edit.", // l10n-keys
        "Could not create presentation storage.": "Could not create presentation storage.", // l10n-keys
        "Could not read the chosen file.": "Could not read the chosen file.", // l10n-keys
        "Could not read the copied Slides objects.": "Could not read the copied Slides objects.", // l10n-keys
        "Could not remove presentation file.": "Could not remove presentation file.", // l10n-keys
        "Could not save this presentation.": "Could not save this presentation.", // l10n-keys
        "Enter a presentation name.": "Enter a presentation name.", // l10n-keys
        "Invalid presentation storage.": "Invalid presentation storage.", // l10n-keys
        "Open a presentation first.": "Open a presentation first.", // l10n-keys
        "Presentation changed during this gesture.": "Presentation changed during this gesture.", // l10n-keys
        "Presentation changed. Choose the media file again.": "Presentation changed. Choose the media file again.", // l10n-keys
        "Presentation changed. Refresh these slides before editing.": "Presentation changed. Refresh these slides before editing.", // l10n-keys
        "Presentation changed. Reopen this tool.": "Presentation changed. Reopen this tool.", // l10n-keys
        "Presentation closed.": "Presentation closed.", // l10n-keys
        "Presentation no longer exists.": "Presentation no longer exists.", // l10n-keys
        "Presentation storage cannot contain symbolic links.": "Presentation storage cannot contain symbolic links.", // l10n-keys
        "Presentations must be 128 MiB or smaller.": "Presentations must be 128 MiB or smaller.", // l10n-keys
        "These slides changed. Reopen the text editor.": "These slides changed. Reopen the text editor.", // l10n-keys
    ]

    /// `text` in the app language when it is a known boundary message (a `stale_revision: ` code prefix dropped), else
    /// `text` itself.
    static func shown(_ text: String) -> String {
        let english = text.hasPrefix(stalePrefix) ? String(text.dropFirst(stalePrefix.count)) : text
        return keys[english].map { AppLocalized($0) } ?? text
    }

    private static let stalePrefix = "stale_revision: "
}
