import Foundation

/// The colour swatches (spec §4.4: Office colour choices + Custom…, no raw hex + Apply). `name` is the English key
/// the views pass to AppLocalized. The first choice is automatic / none. Pure; Android twin SlideSwatches.kt.
enum SlideSwatches {
    enum Kind: String, CaseIterable { case text, highlight, fill, line, shading, background }

    struct Choice: Equatable {
        let name: String
        /// `RRGGBB`; nil is Automatic / None / No Fill / No Outline.
        let hex: String?
    }

    /// Names and `RRGGBB` codes side by side; the names sit on a line of their own, as catalog keys.
    private static func paired(_ names: [String], _ hexes: [String]) -> [Choice] {
        precondition(names.count == hexes.count, "SlideSwatches: \(names.count) names for \(hexes.count) colours")
        return zip(names, hexes).map { Choice(name: $0, hex: $1) }
    }

    private static let standard = paired(
        ["Black", "Gray", "Red", "Orange", "Gold", "Green", "Blue", "Navy", "Purple"], // l10n-keys
        ["000000", "595959", "C00000", "ED7D31", "FFC000", "70AD47", "4472C4", "1F3864", "7030A0"])
    private static let light = paired(
        ["White", "Light Gray"], // l10n-keys
        ["FFFFFF", "D9D9D9"])
    private static let highlights = paired(
        ["Yellow", "Green", "Cyan", "Pink", "Red", "Blue", "Gray"], // l10n-keys
        ["FFFF00", "00FF00", "00FFFF", "FF00FF", "FF0000", "0000FF", "C0C0C0"])

    static func choices(_ kind: Kind) -> [Choice] {
        switch kind {
        case .text: [.init(name: "Automatic", hex: nil)] + standard // l10n-keys
        case .highlight: [.init(name: "None", hex: nil)] + highlights // l10n-keys
        case .fill, .shading: [.init(name: "No Fill", hex: nil)] + light + standard // l10n-keys
        case .line: [.init(name: "No Outline", hex: nil)] + light + standard // l10n-keys
        case .background: [.init(name: "Automatic", hex: nil)] + light + standard // l10n-keys
        }
    }

    static func command(_ kind: Kind) -> String {
        switch kind {
        case .text: "format.color"
        case .highlight: "format.highlight"
        case .fill: "shape.fill"
        case .line: "shape.line"
        case .shading: "table.cellFill"
        case .background: "design.background"
        }
    }

    static func params(_ kind: Kind, hex: String?) -> [String: DeckValue] {
        if let hex { return ["color": .string("#" + hex)] }
        switch kind {
        case .text: return ["color": .string("tx1")]
        case .highlight: return [:]
        case .fill, .line, .shading: return ["none": .bool(true)]
        case .background: return ["reset": .bool(true)]
        }
    }

    /// The catalog entry (controls.json `label`) Custom… opens: its typed colour field.
    static func customLabel(_ kind: Kind) -> String {
        switch kind {
        case .text: "Font Color" // l10n-keys
        case .highlight: "Text Highlight Color" // l10n-keys
        case .fill: "Solid fill" // l10n-keys
        case .line: "Shape Outline" // l10n-keys
        case .shading: "Shading" // l10n-keys
        case .background: "Solid background" // l10n-keys
        }
    }

    /// `RRGGBB` from "#c26742" / "C26742": exactly six ASCII hex digits after an optional "#"; nil for anything else.
    static func normalized(_ text: String) -> String? {
        var hex = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("#") { hex.removeFirst() }
        let bytes = Array(hex.utf8)
        guard bytes.count == 6, bytes.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
        return hex.uppercased()
    }
}
