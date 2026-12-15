import Foundation

/// A spreadsheet's stable id (phase 3 plan, stable ids): a UUID in the file's `com.usesenko.sheet.id` extended
/// attribute, as Slides keeps its deck id (DeckWorker.projectID(of:)). A rename, or a move within the documents folder,
/// keeps it, so an Ask Senko chat still finds its spreadsheet; Senko's own saves (atomic, so a new file) put it back.
///
/// A copy made outside Senko (Files' Duplicate, `cp`) carries the attributes too. The id is stamped with the file's
/// inode (`com.usesenko.sheet.inode`), which a rename keeps and a copy never has. A stamp naming another inode marks a
/// copy only when another file in the folder carries the same id with a matching stamp (the original); a lone file
/// whose inode changed (a move across volumes, a restore, another app's safe-save) keeps its id and is stamped again.
/// Android twin: office/sheets/ask/SheetsDocumentId.kt (`user.senko.sheet.id`). The logic is OfficeDocumentID's, shared with Docs.
enum SheetsDocumentID {
    static let attribute = "com.usesenko.sheet.id"
    static let inodeAttribute = "com.usesenko.sheet.inode"
    /// The shared xattr and inode logic (OfficeDocumentID), on Sheets' keys and file types.
    static let files = OfficeDocumentID(idKey: attribute, inodeKey: inodeAttribute, extensions: SheetsCommand.extensions)

    /// The id on `url` when it is this file's own (not a copy's), else nil. Assigns and stamps nothing.
    nonisolated static func stored(on url: URL) -> UUID? { files.stored(on: url) }

    /// Writes `id` on `url`, stamped with its inode; false when the file system refuses.
    @discardableResult
    nonisolated static func store(_ id: UUID, on url: URL) -> Bool { files.store(id, on: url) }

    /// `url`'s id, assigned now when it has none or carries a copied one, and stamped with the file's inode now. When
    /// the attribute can't be written, the new id is still returned for this open, so the chat works; it just won't
    /// follow a rename.
    nonisolated static func id(for url: URL) -> UUID { files.id(for: url) }

    /// The spreadsheet carrying `id` directly in `folder` (the Office documents folder by default), wherever its name
    /// has moved there. A plain read of the folder: no id is assigned or stamped, and a copy is never taken for it.
    nonisolated static func url(for id: UUID, in folder: URL = OfficeEnvironment.documentsURL) -> URL? {
        files.url(for: id, in: folder)
    }

    /// The workbook now lives at `to` (an `.xls` saved as `.xlsx`): its id moves there, and `from` lets it go.
    nonisolated static func transfer(from: URL, to: URL) { files.transfer(from: from, to: to) }

    /// Writes `data` over `url` atomically (a new file in its place) and puts its id back on it.
    nonisolated static func write(_ data: Data, to url: URL) throws { try files.write(data, to: url) }

    #if DEBUG
    /// Tests: stamps `url` with an inode it doesn't have (as after a move across volumes).
    nonisolated static func stampWrongInodeForTesting(on url: URL) { files.stampWrongInodeForTesting(on: url) }
    #endif
}
