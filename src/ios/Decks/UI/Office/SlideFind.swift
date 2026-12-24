import Foundation

/// Find and Replace's data: the engine's `ui.find` matches, the row each one shows and the `text.replace` params that
/// replace one of them or all. Pure; Android twin: SlideFind.kt.
enum SlideFind {
    struct Match: Equatable, Identifiable {
        /// The match's place in the list.
        let id: Int
        /// The slide's index, as `slide.go` takes it, and its number as shown.
        let slide: Int
        let number: Int
        let notes: Bool
        let before: String
        let match: String
        let after: String
        /// Where the match is, as `text.replace` takes it back: slide, shape, cell, para, start and end.
        let at: DeckValue
    }

    /// What the two fields and toggles ask for.
    struct Query: Equatable {
        var text = ""
        var with = ""
        var matchCase = false
        var wholeWords = false
    }

    static let placeKeys = ["slide", "shape", "cell", "para", "start", "end"]

    /// `ui.find`'s params.
    static func params(_ query: Query) -> [String: DeckValue] {
        ["text": .string(query.text), "matchCase": .bool(query.matchCase), "wholeWords": .bool(query.wholeWords)]
    }

    /// `ui.find`'s list; anything else (an error's null) is no matches.
    static func matches(_ result: DeckValue) -> [Match] {
        result.array.enumerated().map { index, item in
            var at: [String: DeckValue] = [:]
            for key in placeKeys { at[key] = item[key] }
            let slide = Int(item["slide"].number)
            return Match(id: index, slide: slide, number: item["number"] == .null ? slide + 1 : Int(item["number"].number),
                         notes: item["notes"].flag, before: item["before"].text, match: item["match"].text,
                         after: item["after"].text, at: .object(at))
        }
    }

    /// `text.replace`'s params: one match (`at`), or every match without it. An empty `with` deletes the text.
    static func replace(_ query: Query, at match: Match? = nil) -> [String: DeckValue] {
        var params = params(query)
        params["with"] = .string(query.with)
        if let match { params["at"] = match.at }
        return params
    }

    /// The match Replace changes: the current row's, or the first one when no row is current.
    static func target(_ matches: [Match], current: Int?) -> Match? {
        matches.first { $0.id == current } ?? matches.first
    }

    /// The row to mark after a replace took row `current` away: the row that moved up into its place, if any.
    static func currentAfterReplace(_ current: Int?, count: Int) -> Int? {
        guard let current, current < count else { return nil }
        return current
    }

    /// A row's line and the part of it to emphasise (character offsets): the words before, the match and the words
    /// after as one string, so it reads in order in either direction. Line breaks in the surroundings become spaces.
    static func line(_ match: Match) -> (text: String, emphasis: Range<Int>) {
        func flat(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ") }
        let before = flat(match.before), found = flat(match.match)
        return (before + found + flat(match.after), before.count..<(before.count + found.count))
    }

    /// The same line as one attributed string and the match's range in it; the view gives that range its weight and
    /// the accent colour.
    static func attributed(_ match: Match) -> (line: AttributedString, emphasis: Range<AttributedString.Index>) {
        let (text, range) = line(match)
        let line = AttributedString(text)
        let start = line.index(line.startIndex, offsetByCharacters: range.lowerBound)
        let end = line.index(start, offsetByCharacters: range.count)
        return (line, start..<end)
    }

    /// "Slide 3", or "Slide 3 · Notes" for a match in the speaker notes.
    static func heading(_ match: Match) -> String {
        match.notes ? AppLocalized("Slide \(match.number) · Notes") : AppLocalized("Slide \(match.number)")
    }

    /// The count line: "3 matches", "No matches", or "Replaced 3" after Replace All.
    static func count(_ matches: Int, replaced: Int? = nil) -> String {
        if let replaced { return AppLocalized("Replaced \(replaced)") }
        return matches == 0 ? AppLocalized("No matches") : AppLocalized("\(matches) matches")
    }
}
