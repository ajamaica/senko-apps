import Foundation

/// A dated offer the agent attached to a note it saved, such as a packing list the day before a trip.
///
/// Kept in the app's own storage, never in the memory folder: commands in the sandbox can write there, and a
/// notification must not come from them. It lives only as long as its note and its chat do.
struct SuggestionFollowUp: Codable, Equatable {
    /// Short stable name; a newer follow-up with the same topic replaces the older one.
    var topic: String
    var fireAt: Date
    /// The notification's words, in the person's language.
    var text: String
    /// Put in the composer on tap. Never sent without the person.
    var prompt: String
    /// The note it came from, as written, and the daily log that holds it.
    var note: String
    var noteFile: String
    var sessionId: String
}

/// The checks a follow-up must pass before it is kept. Pure. When in doubt, the answer is no: a missed
/// suggestion costs nothing, a useless one costs trust.
enum SuggestionFollowUpRule {
    static let topicField = "follow_up_topic"
    static let atField = "follow_up_at"
    static let textField = "follow_up_text"
    static let promptField = "follow_up_prompt"
    static let quoteField = "follow_up_quote"
    static let fields = [topicField, atField, textField, promptField, quoteField]

    static let textLimit = 140
    static let promptLimit = 600
    static let minimumQuote = 8
    /// Longer messages are mostly pasted documents, which are not the person speaking.
    static let longestSpokenMessage = 1_500
    static let furthestDays = 60
    static let maxKept = 5
    /// Limits can hold a follow-up back, so the model must not speak of it as a reminder.
    static let noPromise = "It may not be shown, so do not promise it. If the user asked to be reminded, schedule a real reminder."

    enum Refusal: String, Error {
        case incomplete = "topic, at, text, prompt and quote are all needed"
        case badTime = "follow_up_at must be a local time written YYYY-MM-DD HH:MM"
        case outOfRange = "follow_up_at must be between 3 hours and 60 days from now"
        case tooLong = "the text or prompt is too long"
        case notSaid = "follow_up_quote is not something the user typed in this chat"
        case declined = "the user does not want suggestions about this topic"
        case full = "enough follow-ups are waiting already"
    }

    /// `spoken` is what the person typed in this chat. `declined` holds topics they turned away.
    static func make(arguments: [String: Any], note: String, noteFile: String, sessionId: String, spoken: [String],
                     declined: Set<String>, waiting: [SuggestionFollowUp], now: Date,
                     calendar: Calendar) -> Result<SuggestionFollowUp, Refusal> {
        func value(_ key: String) -> String {
            oneLine(arguments[key] as? String ?? "")
        }
        let topic = normalizedTopic(value(topicField))
        let text = value(textField), prompt = value(promptField), quote = value(quoteField)
        guard !topic.isEmpty, !text.isEmpty, !prompt.isEmpty, !quote.isEmpty else { return .failure(.incomplete) }
        guard text.count <= textLimit, prompt.count <= promptLimit else { return .failure(.tooLong) }
        guard let fireAt = localTime(value(atField), calendar: calendar) else { return .failure(.badTime) }
        let ahead = fireAt.timeIntervalSince(now)
        guard ahead >= 3 * 3600, ahead <= Double(furthestDays) * 86_400 else { return .failure(.outOfRange) }
        guard isSaid(quote, in: spoken) else { return .failure(.notSaid) }
        guard !declined.contains(topic) else { return .failure(.declined) }
        guard waiting.filter({ $0.topic != topic && $0.fireAt > now }).count < maxKept else { return .failure(.full) }
        return .success(.init(topic: topic, fireAt: fireAt, text: text, prompt: prompt, note: note,
                              noteFile: noteFile, sessionId: sessionId))
    }

    /// Whether the person typed `quote`, ignoring case, punctuation and spacing.
    static func isSaid(_ quote: String, in spoken: [String]) -> Bool {
        let wanted = letters(quote)
        // Scripts written without spaces say as much in fewer characters.
        let needed = wanted.unicodeScalars.contains { $0.value >= 0x2E80 } ? 4 : minimumQuote
        guard wanted.count >= needed else { return false }
        return spoken.contains { $0.count <= longestSpokenMessage && (" " + letters($0) + " ").contains(needed == 4 ? wanted : " " + wanted + " ") }
    }

    static func normalizedTopic(_ raw: String) -> String {
        String(letters(raw).replacingOccurrences(of: " ", with: "-").prefix(40))
    }

    /// "2026-12-27 10:00" in the calendar's zone, always read as a Gregorian date. Nil for a date that does not exist.
    static func localTime(_ raw: String, calendar: Calendar) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.isLenient = false
        return formatter.date(from: raw.replacingOccurrences(of: "T", with: " "))
    }

    /// Follow-ups that still hold: the note is still there as written, and the chat still exists and is not locked.
    static func valid(_ all: [SuggestionFollowUp], noteExists: (SuggestionFollowUp) -> Bool,
                      chatOpen: (String) -> Bool) -> [SuggestionFollowUp] {
        all.filter { chatOpen($0.sessionId) && noteExists($0) }
    }

    /// Whether a daily log still has `note` as one whole entry, as `memory_write` wrote it.
    static func log(_ text: String, holds note: String) -> Bool {
        let wanted = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return false }
        return MemoryText.entries(in: text).contains { entry in
            guard entry.hasPrefix("<!-- "), let end = entry.firstIndex(of: "\n") else { return false }
            return entry[end...].trimmingCharacters(in: .whitespacesAndNewlines) == wanted
        }
    }

    private static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func letters(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }
}

/// The follow-ups waiting on this device. Not synced, so two devices never both send one.
struct SuggestionFollowUpStore {
    private static let key = "suggestionFollowUpsV1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var all: [SuggestionFollowUp] {
        get { defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([SuggestionFollowUp].self, from: $0) } ?? [] }
        nonmutating set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.key) }
    }

    func save(_ followUp: SuggestionFollowUp) {
        all = all.filter { $0.topic != followUp.topic } + [followUp]
    }

    func remove(topic: String) { all = all.filter { $0.topic != topic } }
}
