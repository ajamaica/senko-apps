import Foundation

/// Links into Senko Docs from chat: a `.docx` directly in the Documents folder opens in the editor
/// (src/shared/blocks/document/README.md "Card"; SPEC.md "Agent tool and Draft with Senko" G), and
/// an `.xlsx`, `.xlsm` or `.csv` there in the Sheets screen (`OfficeFileScreen` picks by extension).
enum OfficeLinks {
    /// `fileURL` when it is a .docx or a spreadsheet directly in OfficeEnvironment.documentsURL, else nil.
    static func editableDocument(_ fileURL: URL) -> URL? {
        guard fileURL.isFileURL, DocumentStore.Kind.of(fileURL) != nil else { return nil }
        let folder = OfficeEnvironment.documentsURL.standardizedFileURL.resolvingSymlinksInPath().path
        let parent = fileURL.standardizedFileURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        return parent == folder ? fileURL : nil
    }

    /// The host file a ```document card's `path` names (`/var/senko/shared/Documents/F`), or nil
    /// when the path breaks the card's rules.
    static func cardDocument(path: String) -> URL? {
        guard let name = DocsCard.fileName(path) else { return nil }
        return OfficeEnvironment.documentsURL.appendingPathComponent(name)
    }
}
