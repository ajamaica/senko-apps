import Foundation

/// One document on the Documents screen.
struct DocSummary: Equatable {
    var url: URL
    var title: String
    var modified: Date
}

/// The Documents folder (design spec §6): listing, creating from templates,
/// importing, renaming, duplicating and deleting `.docx` files, and the Sheets
/// tab's `.xlsx`, `.xlsm`, `.csv`, `.tsv`, `.xls` and `.xlt` files (R5: an `.xls` is never written). Android mirror: office/core/DocumentStore.kt.
struct DocumentStore {
    /// Which files a list shows.
    enum Kind: String, CaseIterable {
        case documents, spreadsheets

        var extensions: Set<String> {
            switch self {
            case .documents: ["docx"]
            case .spreadsheets: ["xlsx", "xlsm", "csv", "tsv", "xls", "xlt"]
            }
        }

        static func of(_ url: URL) -> Kind? {
            let ext = url.pathExtension.lowercased()
            return allCases.first { $0.extensions.contains(ext) }
        }
    }

    let root: URL

    static let maxTitleCodePoints = 120
    /// Filesystems such as Android's ext4 allow 255 bytes per name; this leaves
    /// room for " NNN.docx".
    static let maxTitleBytes = 200

    /// Newest first; hidden files (save temps), folders and files of other kinds are skipped.
    func list(_ kind: Kind = .documents) throws -> [DocSummary] {
        try ensureRoot()
        let urls = try FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles])
        return urls
            .filter { url in
                kind.extensions.contains(url.pathExtension.lowercased())
                    && (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            }
            .map { url in
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                return DocSummary(url: url, title: url.deletingPathExtension().lastPathComponent,
                                  modified: modified ?? .distantPast)
            }
            .sorted { $0.modified != $1.modified ? $0.modified > $1.modified : $0.title < $1.title }
    }

    /// A new document from a template's bytes (a `.docx` from src/shared/docs/templates), or a
    /// new spreadsheet's bytes with `extension` `xlsx`.
    func create(title: String, template: Data, extension ext: String = "docx") throws -> URL {
        try ensureRoot()
        let url = uniqueURL(for: title, extension: ext)
        try place(at: url) { try template.write(to: $0) }
        return url
    }

    /// Copies a file the caller already opened (a document checked by WordCraft, a spreadsheet by the
    /// Sheets engine), keeping its extension, so a bad file never enters the list.
    func importCopy(checked source: URL) throws -> URL {
        try ensureRoot()
        let ext = source.pathExtension.lowercased()
        let url = uniqueURL(for: source.deletingPathExtension().lastPathComponent, extension: ext)
        try place(at: url) { try FileManager.default.copyItem(at: source, to: $0) }
        return url
    }

    /// A hidden file in the folder for staging an import (hidden files never list).
    func stagingURL() throws -> URL {
        try ensureRoot()
        return root.appendingPathComponent(".\(UUID().uuidString).import")
    }

    /// Removes staging files an interrupted import left (older than `age` seconds, so another
    /// window's import in progress keeps its own).
    func removeStaleStaging(olderThan age: TimeInterval = 600, now: Date = Date()) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name.hasPrefix(".") && name.hasSuffix(".import") {
            let url = root.appendingPathComponent(name)
            let modified = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? .distantPast
            if now.timeIntervalSince(modified) > age { try? fm.removeItem(at: url) }
        }
    }

    /// Moves a staged, already-checked file into place under a unique name.
    func adopt(_ staged: URL, title: String, extension ext: String) throws -> URL {
        let url = uniqueURL(for: title, extension: ext)
        try place(at: url) { try FileManager.default.moveItem(at: staged, to: $0) }
        return url
    }

    func rename(_ url: URL, to title: String) throws -> URL {
        let ext = url.pathExtension.lowercased()
        let clean = Self.sanitized(title, extension: ext)
        guard clean != url.deletingPathExtension().lastPathComponent else { return url }
        // The document's own name doesn't count as taken, so "report" → "Report" works.
        let target = uniqueURL(for: clean, ignoring: url, extension: ext)
        // The title can resolve back to this same file ("Report 2" → "Report" while "Report" exists).
        guard target.standardizedFileURL != url.standardizedFileURL else { return url }
        try FileManager.default.moveItem(at: url, to: target)
        return target
    }

    func duplicate(_ url: URL) throws -> URL {
        let target = uniqueURL(for: url.deletingPathExtension().lastPathComponent + " copy",
                               extension: url.pathExtension.lowercased())
        try place(at: target) { try FileManager.default.copyItem(at: url, to: $0) }
        return target
    }

    func delete(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }

    /// "Title.docx", or "Title 2.docx", "Title 3.docx"… if taken (case-insensitive); the same
    /// for a spreadsheet's `extension`.
    func uniqueURL(for title: String, ignoring own: URL? = nil, extension ext: String = "docx") -> URL {
        let base = Self.sanitized(title, extension: ext)
        var taken = Set(((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).map { $0.lowercased() })
        if let own { taken.remove(own.lastPathComponent.lowercased()) }
        var name = base
        var counter = 2
        while taken.contains((name + "." + ext).lowercased()) {
            name = "\(base) \(counter)"
            counter += 1
        }
        return root.appendingPathComponent(name + "." + ext)
    }

    /// SPEC.md "Documents folder", steps 1–7, on Unicode code points so that
    /// Android (DocumentStore.kt) produces the same name for the same title. A spreadsheet's
    /// title drops its own `extension` where a document's drops ".docx".
    static func sanitized(_ title: String, extension ext: String = "docx") -> String {
        var scalars: [Unicode.Scalar] = title.unicodeScalars.map { scalar in
            switch scalar.value {
            case 0x2F, 0x3A, 0x5C, 0x00...0x1F, 0x7F...0x9F, 0x2028, 0x2029: return "-"
            default: return scalar
            }
        }
        strip(&scalars)
        let suffix = "." + ext.lowercased()
        let length = suffix.unicodeScalars.count
        if scalars.count >= length, String(String.UnicodeScalarView(scalars.suffix(length))).lowercased() == suffix {
            scalars.removeLast(length)
        }
        scalars = Array(scalars.prefix(maxTitleCodePoints))
        var bytes = 0
        let fitting = scalars.prefix { scalar in
            bytes += utf8Length(scalar)
            return bytes <= maxTitleBytes
        }
        scalars = Array(fitting)
        strip(&scalars)
        return scalars.isEmpty ? "Untitled" : String(String.UnicodeScalarView(scalars))
    }

    /// Drops leading spaces and dots and trailing spaces, where a space is
    /// general category Zs (tabs and newlines were already replaced by "-").
    private static func strip(_ scalars: inout [Unicode.Scalar]) {
        while let first = scalars.first, first == "." || isSpace(first) { scalars.removeFirst() }
        while let last = scalars.last, isSpace(last) { scalars.removeLast() }
    }

    private static func isSpace(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .spaceSeparator
    }

    private static func utf8Length(_ scalar: Unicode.Scalar) -> Int {
        switch scalar.value {
        case ..<0x80: return 1
        case ..<0x800: return 2
        case ..<0x10000: return 3
        default: return 4
        }
    }

    /// Writes through a hidden temp file and then moves it into place: a failed
    /// write never leaves a partial document, an existing document is never
    /// replaced, and the new file is dated now (copies would otherwise keep
    /// the source's date and sort below newer documents).
    private func place(at url: URL, _ write: (URL) throws -> Void) throws {
        let fm = FileManager.default
        let temp = root.appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: temp) }
        try write(temp)
        try fm.moveItem(at: temp, to: url)
        try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func ensureRoot() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
}
