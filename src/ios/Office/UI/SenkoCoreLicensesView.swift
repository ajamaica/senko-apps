import SwiftUI

/// R5: Settings › About › Open-source licenses. The bundled `senko-core-licenses.txt` (spec §11; generated
/// by `src/shared/core/scripts/licenses.py`): GridCraft and its patches, WordCraft, DeckCraft, FilmCraft,
/// PhotoCraft and every other crate in Senko's Rust core, each with its license texts. Read into
/// sections of entries, searchable by name, license, author or source.
struct SenkoCoreLicenses: Sendable {
    /// One crate, font or data file, as the file lists it.
    struct Entry: Identifiable, Hashable, Sendable {
        let id: Int
        /// Its first line: "gridcraft-calc 0.5.0 (MIT OR Apache-2.0)".
        let title: String
        /// Its other lines (authors, source, notes), without the license-text references.
        let details: [String]
        /// The ids of its license texts, in the file's order.
        let textIDs: [String]

        /// "gridcraft-calc 0.5.0", and "MIT OR Apache-2.0" from the title's last parentheses.
        var name: String { split.name }
        var license: String? { split.license }

        private var split: (name: String, license: String?) {
            guard title.hasSuffix(")"), let open = title.lastIndex(of: "(") else { return (title, nil) }
            let name = title[..<open].trimmingCharacters(in: .whitespaces)
            let license = title[title.index(after: open)..<title.index(before: title.endIndex)]
            return (name.isEmpty ? title : name, String(license))
        }

        func matches(_ query: String) -> Bool {
            title.localizedCaseInsensitiveContains(query) || details.contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    struct Section: Identifiable, Hashable, Sendable {
        var id: String { title }
        let title: String
        /// The section's own paragraphs (Build-time crates says what they are).
        let note: String
        let entries: [Entry]
    }

    /// What the notices cover, before the first section.
    let preamble: String
    let sections: [Section]
    /// Each license or notice text by its id ("003736bc9840").
    let texts: [String: String]

    static let textsHeading = "License texts"

    /// Reads the generated file: headings underlined with "=", blank-line separated entries, and the
    /// license texts after their "License text ‹id›" banners.
    static func parse(_ text: String) -> SenkoCoreLicenses {
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        func isRule(_ line: String, _ mark: Character) -> Bool { line.count >= 3 && line.allSatisfy { $0 == mark } }
        // Headings: a line over a rule of "=". The last is "License texts": the texts after it hold their
        // own underlined titles (the MPL's), which are not sections.
        var headings: [Int] = []
        for i in 0..<max(0, lines.count - 1) where !lines[i].isEmpty && isRule(lines[i + 1], "=") {
            headings.append(i)
            if lines[i] == textsHeading { break }
        }
        let preambleEnd = headings.first ?? lines.count
        let preamble = lines[0..<preambleEnd].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        var sections: [Section] = []
        var texts: [String: String] = [:]
        var nextID = 0
        for (k, start) in headings.enumerated() {
            let title = lines[start]
            let end = k + 1 < headings.count ? headings[k + 1] : lines.count
            let body = Array(lines[min(start + 2, end)..<end])
            if title == textsHeading {
                texts = parseTexts(body)
                continue
            }
            var note: [String] = [], entries: [Entry] = []
            for block in blocks(body) {
                let first = block[0]
                let isEntry = first.hasSuffix(")") || block.contains { $0.hasPrefix("License texts:") || $0.hasPrefix("Source:") || $0.hasPrefix("File:") }
                guard isEntry else {
                    note.append(block.joined(separator: " "))
                    continue
                }
                var details: [String] = [], ids: [String] = []
                for line in block.dropFirst() {
                    if line.hasPrefix("License texts:") {
                        ids += line.dropFirst("License texts:".count).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                    } else {
                        details.append(line)
                    }
                }
                entries.append(Entry(id: nextID, title: first, details: details, textIDs: ids))
                nextID += 1
            }
            sections.append(Section(title: title, note: note.joined(separator: "\n\n"), entries: entries))
        }
        return SenkoCoreLicenses(preamble: preamble, sections: sections, texts: texts)
    }

    /// Runs of non-blank lines.
    private static func blocks(_ lines: [String]) -> [[String]] {
        var blocks: [[String]] = [], current: [String] = []
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty { blocks.append(current) }
                current = []
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { blocks.append(current) }
        return blocks
    }

    /// "----" / "License text ‹id›" / "----", then the text up to the next banner.
    private static func parseTexts(_ lines: [String]) -> [String: String] {
        func isDashes(_ line: String) -> Bool { line.count >= 20 && line.allSatisfy { $0 == "-" } }
        var texts: [String: String] = [:]
        var id: String?
        var current: [String] = []
        func finish() {
            if let id { texts[id] = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }
            current = []
        }
        var i = 0
        while i < lines.count {
            if isDashes(lines[i]), i + 2 < lines.count, lines[i + 1].hasPrefix("License text "), isDashes(lines[i + 2]) {
                finish()
                id = String(lines[i + 1].dropFirst("License text ".count)).trimmingCharacters(in: .whitespaces)
                i += 3
                continue
            }
            if id != nil { current.append(lines[i]) }
            i += 1
        }
        finish()
        return texts
    }

    /// Text wrapped at a fixed width in the file, reflowed to read on any width: lines of a paragraph
    /// join with a space, a "- " line starts a new item, and blank lines stay paragraph breaks.
    static func reflow(_ text: String) -> String {
        var paragraphs: [String] = []
        var current = ""
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                if !current.isEmpty { paragraphs.append(current) }
                paragraphs.append("")
                current = ""
            } else if line.hasPrefix("- ") || current.isEmpty {
                if !current.isEmpty { paragraphs.append(current) }
                current = line
            } else {
                current += " " + line
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n").replacingOccurrences(of: "\n\n\n", with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The sections with only the entries matching `query` (all of them for an empty query); sections
    /// left empty are dropped.
    func filtered(_ query: String) -> [Section] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return sections }
        return sections.compactMap { section in
            let entries = section.entries.filter { $0.matches(query) }
            return entries.isEmpty ? nil : Section(title: section.title, note: section.note, entries: entries)
        }
    }

    /// The bundled file, read and parsed off the main thread.
    static func loadBundled() async -> SenkoCoreLicenses? {
        await Task.detached(priority: .userInitiated) {
            let text: String
            if let xzURL = Bundle.main.url(forResource: "senko-core-licenses.txt", withExtension: "xz"),
               let compressed = try? Data(contentsOf: xzURL),
               let data = try? (compressed as NSData).decompressed(using: .lzma) as Data,
               let decoded = String(data: data, encoding: .utf8) {
                text = decoded
            } else if let url = Bundle.main.url(forResource: "senko-core-licenses", withExtension: "txt"),
                      let raw = try? String(contentsOf: url, encoding: .utf8) {
                text = raw
            } else {
                return nil
            }
            return SenkoCoreLicenses.parse(text)
        }.value
    }
}

/// The list: what the notices cover, then each section's entries (name over license), searchable.
struct SenkoCoreLicensesView: View {
    @State private var licenses: SenkoCoreLicenses?
    @State private var failed = false
    @State private var query = ""

    var body: some View {
        Group {
            if let licenses {
                list(licenses)
            } else if failed {
                SenkoSectionEmpty(title: Text(verbatim: AppLocalized("Notices Not Found")), systemImage: "doc.text.magnifyingglass",
                                  message: Text(verbatim: AppLocalized("This build doesn't include its open-source notices.")))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SenkoSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(SenkoColor.paper)
        .tint(SenkoColor.ember)
        .navigationTitle(AppLocalized("Open-Source Licenses"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard licenses == nil else { return }
            licenses = await SenkoCoreLicenses.loadBundled()
            failed = licenses == nil
        }
    }

    private func list(_ licenses: SenkoCoreLicenses) -> some View {
        let sections = licenses.filtered(query)
        return List {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section {
                    Text(SenkoCoreLicenses.reflow(licenses.preamble))
                        .senkoType(.footnote)
                        .foregroundStyle(SenkoColor.secondary)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("licenses.preamble")
                }
                .listRowBackground(SenkoColor.surface)
            }
            ForEach(sections) { section in
                Section {
                    if !section.note.isEmpty && query.isEmpty {
                        Text(section.note).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    }
                    ForEach(section.entries) { entry in
                        NavigationLink {
                            SenkoCoreLicenseDetail(entry: entry, texts: licenses.texts)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.ink)
                                if let license = entry.license {
                                    Text(license).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .accessibilityIdentifier("licenses.entry.\(entry.name)")
                    }
                } header: {
                    Text(verbatim: "\(section.title) (\(section.entries.count))")
                }
                .listRowBackground(SenkoColor.surface)
            }
            if sections.isEmpty {
                Text(String(format: AppLocalized("Nothing matches “%@”."), query))
                    .foregroundStyle(SenkoColor.secondary)
                    .listRowBackground(SenkoColor.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(AppLocalized("Search crates, licenses or authors")))
        .accessibilityIdentifier("licenses.list")
    }
}

/// One entry: its lines, then each of its license texts in full, in a monospaced, selectable font.
struct SenkoCoreLicenseDetail: View {
    let entry: SenkoCoreLicenses.Entry
    let texts: [String: String]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(entry.title).senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    ForEach(Array(entry.details.enumerated()), id: \.offset) { _, line in
                        Text(line).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    }
                }
                ForEach(entry.textIDs, id: \.self) { id in
                    VStack(alignment: .leading, spacing: 8) {
                        Divider()
                        Text(texts[id] ?? AppLocalized("This text is missing from the notices file."))
                            .senkoType(.footnote).monospaced()
                            .foregroundStyle(SenkoColor.ink)
                            .accessibilityIdentifier("licenses.text.\(id)")
                    }
                }
            }
            .textSelection(.enabled)
            .padding(16)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(SenkoColor.paper)
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
