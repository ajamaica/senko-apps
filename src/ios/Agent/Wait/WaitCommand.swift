import Foundation

/// Pure parts of `senko-wait`: durations, argument parsing and validation, and the token scan used to
/// refuse check commands that need an offload permission. Mirrors Android WaitCommand.kt.
enum WaitCommand {
    static let minIn = 30
    static let maxSpan = 7 * 86_400
    static let minEvery = 5 * 60
    static let maxEvery = 86_400
    static let maxNote = 200

    enum Request: Equatable {
        case wait(seconds: Int, note: String)
        case watch(every: Int, span: Int, until: String, note: String)
        case list
        case cancel(id: String?)
    }

    struct ParseError: Error, Equatable {
        let message: String
        var showHelp = false
    }

    private static let units: [Character: Int] = ["s": 1, "m": 60, "h": 3_600, "d": 86_400]
    private static let valueFlags: Set<String> = ["note", "every", "for", "until"]
    private static let outputFlags: Set<String> = ["compact", "q", "quiet"]

    /// Seconds for `90m`, `1d12h`…; nil when malformed, zero, or absurdly large.
    static func parseDuration(_ text: String) -> Int? {
        let t = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        guard !t.isEmpty else { return nil }
        var i = 0, total = 0
        while i < t.count {
            var digits = ""
            while i < t.count, t[i].isASCII, t[i].isNumber { digits.append(t[i]); i += 1 }
            guard !digits.isEmpty, digits.count <= 9, i < t.count, let unit = units[t[i]], let n = Int(digits) else { return nil }
            total += n * unit
            guard total <= 100 * 365 * 86_400 else { return nil }
            i += 1
        }
        return total > 0 ? total : nil
    }

    static func parse(_ args: [String]) -> Result<Request, ParseError> {
        var sub: String?
        var positional: [String] = []
        var values: [String: String] = [:]
        var all = false
        var i = 0
        while i < args.count {
            let a = args[i]
            guard a.hasPrefix("-"), a.count > 1 else {
                if sub == nil { sub = a } else { positional.append(a) }
                i += 1
                continue
            }
            let name = String(a.drop(while: { $0 == "-" }))
            var key = name
            var value: String?
            if let eq = name.firstIndex(of: "=") { key = String(name[..<eq]); value = String(name[name.index(after: eq)...]) }
            if outputFlags.contains(key), value == nil { i += 1; continue }
            if key == "all", value == nil { all = true; i += 1; continue }
            guard valueFlags.contains(key) else { return .failure(.init(message: "senko-wait: unknown option '\(a)'")) }
            if value == nil {
                i += 1
                guard i < args.count else { return .failure(.init(message: "senko-wait: --\(key) needs a value")) }
                value = args[i]
            }
            values[key] = value
            i += 1
        }
        let noteError = ParseError(message: "senko-wait: --note is required (1 to \(maxNote) characters)")
        func note() -> String? {
            guard let n = values["note"]?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty, n.count <= maxNote else { return nil }
            return n
        }
        switch sub {
        case "in":
            guard let secs = positional.first.flatMap(parseDuration) else {
                return .failure(.init(message: "senko-wait in: give a duration such as 10m, 2h or 1d"))
            }
            guard (minIn...maxSpan).contains(secs) else { return .failure(.init(message: "senko-wait in: the duration must be between 30s and 7d")) }
            guard let n = note() else { return .failure(noteError) }
            return .success(.wait(seconds: secs, note: n))
        case "watch":
            guard let every = values["every"].flatMap(parseDuration) else {
                return .failure(.init(message: "senko-wait watch: --every needs a duration such as 10m"))
            }
            guard (minEvery...maxEvery).contains(every) else { return .failure(.init(message: "senko-wait watch: --every must be between 5m and 24h")) }
            guard let span = values["for"].flatMap(parseDuration) else {
                return .failure(.init(message: "senko-wait watch: --for needs a duration such as 6h"))
            }
            guard span >= every, span <= maxSpan else { return .failure(.init(message: "senko-wait watch: --for must be at least --every and at most 7d")) }
            guard let until = values["until"]?.trimmingCharacters(in: .whitespacesAndNewlines), !until.isEmpty else {
                return .failure(.init(message: "senko-wait watch: --until needs a shell command that exits 0 when done"))
            }
            guard let n = note() else { return .failure(noteError) }
            return .success(.watch(every: every, span: span, until: until, note: n))
        case "list":
            return .success(.list)
        case "cancel":
            if all { return .success(.cancel(id: nil)) }
            guard let id = positional.first else { return .failure(.init(message: "senko-wait cancel: give a wait id or --all")) }
            return .success(.cancel(id: id))
        case nil:
            return .failure(.init(message: "senko-wait: missing command", showHelp: true))
        case let other?:
            return .failure(.init(message: "senko-wait: unknown command '\(other)'", showHelp: true))
        }
    }

    /// Basenames of every word in a shell command, split on whitespace and shell separators
    /// (including quotes, `=`, braces and backslash so wrapped or assigned names are still seen).
    static func checkTokens(_ command: String) -> Set<String> {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ";|&()`$<>'\"={}\\"))
        return Set(command.components(separatedBy: separators)
            .compactMap { $0.split(separator: "/").last.map(String.init) }
            .filter { !$0.isEmpty })
    }

    static func newId() -> String {
        "w_" + (0..<6).map { _ in String(Int.random(in: 0..<16), radix: 16) }.joined()
    }
}
