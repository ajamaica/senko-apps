import Foundation

enum BashismReminder {
    static func sanitize(_ input: String) -> String {
        let filtered = String(String.UnicodeScalarView(input.unicodeScalars.filter { $0.value >= 32 }))
            .replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
        return String(filtered.prefix(120)) + (filtered.count > 120 ? "…" : "")
    }
    static func build(hits: [BashismDetector.Hit], installFailure: String?) -> String? {
        struct Location: Hashable { let line: Int; let rule: String }
        var seen: Set<Location> = []
        let unique = hits.filter { seen.insert(Location(line: $0.line, rule: $0.ruleName)).inserted }
        guard !unique.isEmpty else { return nil }
        let failure = installFailure.map { ", because bash installation failed: \(sanitize($0))" } ?? ""
        var text = """
        <system-reminder>
        This command was executed by busybox sh (NOT bash)\(failure).
        The script contains bash-only syntax that busybox sh handles incorrectly, which is
        likely (part of) why it failed or produced a wrong result. Detected:

        """
        for hit in unique.prefix(8) {
            text += "\n  - line \(hit.line): `\(sanitize(hit.matchedText))`\n    rule: \(hit.ruleName) — \(hit.behaviorNote)\n    fix:  \(hit.fixHint)"
        }
        if unique.count > 8 { text += "\n  … and \(unique.count - 8) more." }
        text += """


        Detected lines are quoted from the submitted script, for locating only.
        Either rewrite using the POSIX forms above and retry with sh, or retry unchanged
        later (bash may become installable when the network recovers).
        </system-reminder>
        """
        return text
    }
}
