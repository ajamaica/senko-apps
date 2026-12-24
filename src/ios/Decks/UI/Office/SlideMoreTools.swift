import Foundation

/// More Tools' index of the catalog (spec §4.4): every controls.json entry, grouped by its catalog group in the
/// order groups first appear, searchable by its shown name, its shown group and its English name. Rows show the
/// catalog-name table's words in the app's language (SlideCatalogNames). Pure; Android twin SlideMoreTools.kt.
enum SlideMoreTools {
    struct Entry: Hashable {
        /// The entry's index in `controls`; several entries can share a command id ("Solid fill", "No fill").
        let index: Int
        let command: String
        let label: String
        let group: String
        /// The catalog's own (English) label, which search also matches.
        var english: String = ""
        var id: String { "slides.moretools.\(index)" }
    }

    static func entries(_ catalog: DeckValue) -> [Entry] {
        catalog["controls"].array.enumerated().map { index, control in
            Entry(index: index, command: control["id"].text, label: label(control), group: control["group"].text,
                  english: control["label"].text)
        }
    }

    /// The words a row shows: the entry's label in the app's language (the catalog-name table).
    static func label(_ control: DeckValue) -> String { SlideCatalogNames.command(control) }

    static func sections(_ catalog: DeckValue, search: String) -> [(group: String, entries: [Entry])] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var order: [String] = []
        var byGroup: [String: [Entry]] = [:]
        // A blank (non-object) entry keeps its index in `entries` but gets no row and no empty-name section.
        for entry in entries(catalog) where !entry.command.isEmpty
            && (query.isEmpty || (entry.label + " " + SlideCatalogNames.word(entry.group) + " " + entry.english)
                .localizedCaseInsensitiveContains(query)) {
            if byGroup[entry.group] == nil { order.append(entry.group) }
            byGroup[entry.group, default: []].append(entry)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }

    static func entries(for command: String, in catalog: DeckValue) -> [Entry] { entries(catalog).filter { $0.command == command } }

    /// The entries of every one of `commands`, in catalog order (a ribbon tool that is a menu of several commands'
    /// entries: SmartArt, Guides).
    static func entries(for commands: [String], in catalog: DeckValue) -> [Entry] {
        let wanted = Set(commands)
        return entries(catalog).filter { wanted.contains($0.command) }
    }

    static func control(_ entry: Entry, in catalog: DeckValue) -> DeckValue {
        let controls = catalog["controls"].array
        return controls.indices.contains(entry.index) ? controls[entry.index] : .null
    }

    enum Field: String { case id, label }

    /// The first catalog control whose `id` (a command) or `label` (Custom…'s entry) is `value`; nil when there is none.
    /// The one lookup the Slides controls use.
    static func control(_ field: Field, _ value: String, in catalog: DeckValue) -> DeckValue? {
        catalog["controls"].array.first { $0[field.rawValue].text == value }
    }

    /// An entry with no fields runs at once with its preset params ("No fill"); any field opens its form.
    static func needsForm(_ control: DeckValue) -> Bool { !control["fields"].array.isEmpty }

    /// A row's chevron says it opens something (a form); a row that runs at once (Cut, Copy) has none (S4 critique #11).
    static func showsChevron(_ control: DeckValue) -> Bool { needsForm(control) }
}
