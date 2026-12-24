import Foundation

/// The catalog's words in the app language (spec §6; S4 rulings 3–8). The table is src/shared/decks/ui/command-names.json;
/// `python3 scripts/office/slides_strings.py catalog` generates this target's SlidesCatalog.xcstrings from it (never edit
/// that file). Keys are the English names (a command by its label, groups, field labels, gallery labels and sections) and
/// `option:<token>` for a choice option. A name the table doesn't know shows its English; a token, its spelled-out words.
/// Words the model reads stay English (SlidesAsk). Android twin: SlideCatalogNames.kt (SlideCatalogWords).
enum SlideCatalogNames {
    static let table = "SlidesCatalog"

    /// `english` in the app's language (the in-app override, as AppLocalized follows it), or `english` itself.
    static func word(_ english: String) -> String {
        english.isEmpty ? english : AppBundle.current.localizedString(forKey: english, value: english, table: table)
    }

    /// `english` where it means something else than the same word elsewhere (the "Cut" transition is not the clipboard's
    /// Cut): the table's context key "`english` (`context`)" first, else `word(english)`. The context key's English is
    /// `english`, so English reads the same.
    static func word(_ english: String, context: String) -> String {
        let key = "\(english) (\(context))"
        let found = AppBundle.current.localizedString(forKey: key, value: key, table: table)
        return found == key ? word(english) : found
    }

    /// A catalog entry's name: its own label in the app's language (entries sharing a command id keep their own labels).
    static func command(_ control: DeckValue) -> String { word(control["label"].text) }

    /// A choice option's words for its engine token ("sng" → "Single"), or the token spelled out when the table doesn't know it.
    static func option(_ token: String) -> String {
        let key = "option:" + token
        let word = AppBundle.current.localizedString(forKey: key, value: key, table: table)
        return word == key ? spelled(token) : word
    }

    /// A choice option's words when the table has them, else `fallback` (an icon's own label from the engine).
    static func option(_ token: String, fallback: String) -> String {
        let key = "option:" + token
        let word = AppBundle.current.localizedString(forKey: key, value: key, table: table)
        return word == key ? fallback : word
    }

    /// "bentConnector3" → "Bent Connector3": a token's own words, the same on Android (SlideCatalogWords.spelled).
    static func spelled(_ token: String) -> String {
        token.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Whether the table has `key` (an English name or `option:<token>`). For tests.
    static func knows(_ key: String) -> Bool {
        let missing = "\u{1}missing\u{1}"
        return Bundle.main.localizedString(forKey: key, value: missing, table: table) != missing
    }
}
