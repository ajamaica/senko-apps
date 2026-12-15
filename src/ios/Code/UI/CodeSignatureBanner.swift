import SwiftUI

/// A running server's signature help over the caret: one line, monospaced, the active parameter in bold (the engine's
/// UTF-16 offsets in the label). Shown on `(` and `,`, hidden on `)`, Esc, another tab or the caret leaving the line.
/// The label is the server's text: plain, hidden characters visible (`CodeServerText`). `code.signature.banner`.
/// Android twin: code/ui/CodeSignatureBanner.kt.
// style: exception (Style composition: one senkoCard with the signature in senkoMono, lifted by a shadow on the SenkoElevation.raised token in SenkoColor.shadow; no fill, border, radius or type of its own)
struct CodeSignatureBanner: View {
    let help: CodeSignatureHelp

    var body: some View {
        if let shown = help.shown {
            let parts = Self.parts(shown.signature.label, parameter: shown.parameter)
            Text(Self.attributed(parts))
                .senkoMono(.footnote)
                .foregroundStyle(SenkoColor.secondary)
                .lineLimit(1).truncationMode(.tail)
                .padding(.horizontal, SenkoSpace.s10).padding(.vertical, SenkoSpace.s6)
                .senkoCard()
                .shadow(color: SenkoColor.shadow, radius: SenkoElevation.raised)
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: parts.before + parts.bold + parts.after))
                .accessibilityValue(Text(verbatim: parts.bold))
                .accessibilityIdentifier("code.signature.banner")
        }
    }

    /// The three parts as one plain attributed string, the parameter bold in ink (no link, nothing else: the text is
    /// the server's).
    static func attributed(_ parts: (before: String, bold: String, after: String)) -> AttributedString {
        var bold = AttributedString(parts.bold)
        bold.inlinePresentationIntent = .stronglyEmphasized
        bold.foregroundColor = SenkoColor.ink
        return AttributedString(parts.before) + bold + AttributedString(parts.after)
    }

    /// The signature's label split around the bold parameter (offsets clamped into the label and moved off the inside
    /// of a surrogate pair), each part shown plain. No parameter (or no offsets): all of it before.
    static func parts(_ label: String, parameter: CodeSignatureHelp.Parameter?) -> (before: String, bold: String, after: String) {
        let units = Array(label.utf16)
        func show(_ range: Range<Int>) -> String {
            CodeServerText.shown(String(decoding: units[range], as: UTF16.self), bytes: CodeServerText.itemBytes)
        }
        guard let start = parameter?.start, let end = parameter?.end else { return (show(0..<units.count), "", "") }
        func clamp(_ offset: Int) -> Int {
            let value = min(max(0, offset), units.count)
            return value > 0 && value < units.count && UTF16.isTrailSurrogate(units[value]) ? value - 1 : value
        }
        let from = clamp(min(start, end)), to = max(from, clamp(max(start, end)))
        return (show(0..<from), show(from..<to), show(to..<units.count))
    }
}
