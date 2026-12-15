import Foundation

/// A Word document's stable id (phase 5 plan, stable id): a UUID in the file's `com.usesenko.doc.id` extended attribute,
/// stamped with its inode in `com.usesenko.doc.inode`, by the same rules as Sheets (OfficeDocumentID): a rename or a move
/// within the documents folder keeps it, a copy gets a new one. Senko's own writes of the file (the editor's autosave,
/// `senko-docs` and Ask Senko's edits) put it back. An Ask Senko chat's `DocumentRef(kind: "docs", id:)` carries it, so
/// a chat-list row still finds its document. Android twin: office/docs/ask/DocsDocumentId.kt (`user.senko.doc.id`).
enum DocsDocumentID {
    static var attribute: String { OfficeDocumentID.docs.idKey }
    static var inodeAttribute: String { OfficeDocumentID.docs.inodeKey }

    /// The id on `url` when it is this file's own (not a copy's), else nil. Assigns and stamps nothing.
    static func stored(on url: URL) -> UUID? { OfficeDocumentID.docs.stored(on: url) }

    /// `url`'s id: created now when it has none or carries a copied one (the copy gets its own), and stamped again.
    static func id(for url: URL) -> UUID { OfficeDocumentID.docs.id(for: url) }

    /// The document carrying `id` directly in `folder` (the Office documents folder by default), wherever its name has
    /// moved there; nil when it is gone. Assigns and stamps nothing.
    static func url(for id: UUID, in folder: URL = OfficeEnvironment.documentsURL) -> URL? {
        OfficeDocumentID.docs.url(for: id, in: folder)
    }

    /// Writes `data` over `url` atomically and puts its id back on it.
    static func write(_ data: Data, to url: URL) throws { try OfficeDocumentID.docs.write(data, to: url) }
}
