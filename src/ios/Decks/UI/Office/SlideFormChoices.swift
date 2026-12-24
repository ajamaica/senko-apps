import Foundation

/// What a catalog form's choice field offers (DeckControlForm): its own `options`, or the entries of the catalog
/// gallery it names. A gallery entry is a plain token or an object whose `name` (or `id`) is the value the command
/// takes, a text or a number (the slides, guides, variants and SmartArt shapes are numbered). Pure; Android twin:
/// the options of DeckTools.kt.
enum SlideFormChoices {
    struct Option: Equatable {
        let label: String
        let value: DeckValue
    }

    /// The galleries whose values are their entries' `id`; the others take `name`.
    static let idGalleries: Set<String> = ["transitions", "animations", "layouts", "objects"]
    /// The galleries whose labels are in the catalog-name table; the others are the deck's own names (document content).
    static let namedGalleries: Set<String> = ["shapes", "transitions", "animations", "tableStyles"]

    /// A value as its option token: a text as it is, a whole number without a fraction ("330").
    static func token(_ value: DeckValue) -> String {
        switch value {
        case .string(let text): text
        case .number(let n): n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n)
        case .bool(let flag): flag ? "true" : "false"
        default: ""
        }
    }

    /// `field`'s options. `values` are the form's current values (an animation's class and effect narrow two fields);
    /// `fonts` are the device's font families, offered beside the deck's.
    static func options(_ field: DeckValue, control: DeckValue, galleries: DeckValue, values: [String: DeckValue] = [:],
                        fonts: [String] = []) -> [Option] {
        func named(_ value: DeckValue) -> Option { Option(label: SlideCatalogNames.option(token(value)), value: value) }
        let gallery = field["gallery"].text
        if field["key"] == .string("option") {
            let animation = control["id"].text.hasPrefix("animation.")
            let effect = values[animation ? "effect" : "kind"]?.text ?? ""
            if let entry = galleries[animation ? "animations" : "transitions"].array.first(where: { $0["id"].text == effect }) {
                return entry["options"].array.map(named)
            }
        }
        if gallery.isEmpty { return field["options"].array.map(named) }
        var entries = galleries[gallery].array
        if gallery == "fonts" { entries = Array(Set(entries.map(\.text) + fonts)).sorted().map(DeckValue.string) }
        if gallery == "animations" {
            let kind = values["class"]?.text ?? "entrance"
            let xml = ["entrance": "entr", "emphasis": "emph", "exit": "exit", "motionPath": "path", "media": "mediacall"][kind] ?? "entr"
            entries = entries.filter { $0["class"].text == xml }
        }
        // A field with both a gallery and options (Design Ideas): the gallery says which of the options fit now, and the
        // options have the names.
        let tokens = Set(field["options"].array.map(token))
        if !tokens.isEmpty { return entries.filter { tokens.contains(token($0)) }.map(named) }
        // A transition name tries its context key first ("Cut (transition)" is not the clipboard's Cut).
        func name(_ english: String) -> String {
            guard namedGalleries.contains(gallery) else { return english }
            return gallery == "transitions" ? SlideCatalogNames.word(english, context: "transition") : SlideCatalogNames.word(english)
        }
        return entries.compactMap { item in
            if case .object = item {
                let value = item[idGalleries.contains(gallery) ? "id" : "name"]
                guard value != .null else { return nil }
                return Option(label: name(item["label"].text.isEmpty ? token(value) : item["label"].text), value: value)
            }
            return item == .null ? nil : Option(label: name(token(item)), value: item)
        }
    }

    /// A choice field's value when the form opens: its default; else nothing for an optional field (the command's own
    /// default); else the first option.
    static func initial(_ field: DeckValue, options: [Option]) -> DeckValue? {
        if field["default"] != .null { return field["default"] }
        return field["optional"].flag ? nil : options.first?.value
    }
}

/// Why the engine turned a command off, in the app language. The engine's reasons are English; the ones listed here
/// have app strings, any other shows as it is. Android twin: SlideDisabledReasons.kt.
enum SlideDisabledReasons {
    /// English as the engine gives it → its catalog key (the same English).
    static let keys: [String: String.LocalizationValue] = [
        "Open one of the master's layouts to add a placeholder.": "Open one of the master's layouts to add a placeholder.", // l10n-keys
        "Design ideas need a slide with a title and a picture or some text.": "Design ideas need a slide with a title and a picture or some text.", // l10n-keys
        "Add a guide first.": "Add a guide first.", // l10n-keys
        "Select a SmartArt graphic.": "Select a SmartArt graphic.", // l10n-keys
    ]

    /// Whether `reason` has an app string (More Tools writes those under the row; the rest stay VoiceOver hints).
    static func known(_ reason: String) -> Bool { keys[reason] != nil }

    static func shown(_ reason: String) -> String { keys[reason].map { AppLocalized($0) } ?? reason }

    /// A command's reason from the engine's command list; empty while it is enabled or gives none.
    static func reason(_ command: String, in commands: DeckValue) -> String {
        guard let entry = commands.array.first(where: { $0["id"].text == command }), !entry["enabled"].flag else { return "" }
        return entry["disabled_reason"].text
    }
}
