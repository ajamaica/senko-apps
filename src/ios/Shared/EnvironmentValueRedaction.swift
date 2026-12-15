import Foundation

enum EnvVarRedactor {
    static let minMatchLen = 5
    static let systemReminder = #"<system-reminder>Privacy mode is ON: one or more environment variable values were detected in this output and have been masked. Prefer running commands that consume secrets via environment variable references (e.g. `curl -H "Authorization: Bearer $API_KEY" ...`) rather than echoing them. If the user needs to inspect raw values, ask them to disable Privacy Mode at Settings → Environment Variables.</system-reminder>"#

    static func mask(_ value: String) -> String {
        let size = value.count
        if size < 8 { return String(repeating: "*", count: size) }
        return String(value.prefix(2)) + String(repeating: "*", count: size - 4) + String(value.suffix(2))
    }

    static func redact(_ output: String, against values: [String]) -> (String, Int) {
        let candidates = Set(values.filter { $0.count >= minMatchLen }).sorted { $0.count > $1.count }
        var text = output
        var matches = 0
        for candidate in candidates where text.contains(candidate) {
            text = text.replacingOccurrences(of: candidate, with: mask(candidate))
            matches += 1
        }
        return (text, matches)
    }

    static func redactIfEnabled(_ output: String) -> (String, Int) {
        guard EnvVarPrivacyStore.isEnabled() else { return (output, 0) }
        let values = EnvironmentVariableDisk.read().compactMap { EnvVarStore.loadValueSync(forKey: $0.key) }
        let result = redact(output, against: values)
        return result.1 == 0 ? result : (result.0 + "\n\n" + systemReminder, result.1)
    }
}
