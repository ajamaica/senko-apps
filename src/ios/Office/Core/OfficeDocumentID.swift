import Foundation

/// An Office file's stable id (phase 3 plan, stable ids; phase 5 for Docs): a UUID in one of the file's extended
/// attributes (`idKey`), as Slides keeps its deck id. A rename, or a move within the documents folder, keeps it, so an
/// Ask Senko chat still finds its file; Senko's own saves (atomic, so a new file) put it back (`write`).
///
/// A copy made outside Senko (Files' Duplicate, `cp`) carries the attributes too. The id is stamped with the file's
/// inode (`inodeKey`), which a rename keeps and a copy never has. A stamp naming another inode marks a copy only when
/// another file in the folder carries the same id with a matching stamp (the original); a lone file whose inode changed
/// (a move across volumes, a restore, another app's safe-save) keeps its id and is stamped again.
///
/// Shared by `SheetsDocumentID` (`com.usesenko.sheet.*`) and `DocsDocumentID` (`com.usesenko.doc.*`). With `folders`,
/// the documents are folders instead (`codeProjects`: a Code project's id on its folder, the same rules). Foundation
/// only, so the Office core builds without the app (scripts/office/test-ios-core.sh). Android twin:
/// office/core/OfficeDocumentId.kt.
struct OfficeDocumentID: Sendable {
    let idKey: String
    let inodeKey: String
    /// The file extensions (lowercased) that count as this kind's documents in a folder.
    let extensions: Set<String>
    /// Whether this kind's documents are folders (any visible one counts) rather than regular files.
    let folders: Bool

    init(idKey: String, inodeKey: String, extensions: Set<String>) {
        self.idKey = idKey
        self.inodeKey = inodeKey
        self.extensions = extensions
        folders = false
    }

    /// Ids on folders: every visible folder in a parent counts when telling a copy from the original.
    init(folderIDKey idKey: String, inodeKey: String) {
        self.idKey = idKey
        self.inodeKey = inodeKey
        extensions = []
        folders = true
    }

    /// Word documents: `com.usesenko.doc.id`, stamped `com.usesenko.doc.inode` (Android `user.senko.doc.*`).
    static let docs = OfficeDocumentID(idKey: "com.usesenko.doc.id", inodeKey: "com.usesenko.doc.inode", extensions: ["docx"])

    /// Senko Code projects: `com.usesenko.code.id` on the project's folder, stamped `com.usesenko.code.inode` (Android
    /// `user.senko.code.*`).
    static let codeProjects = OfficeDocumentID(folderIDKey: "com.usesenko.code.id", inodeKey: "com.usesenko.code.inode")

    /// The id on `url` when it is this file's own (not a copy's), else nil. Assigns and stamps nothing.
    func stored(on url: URL) -> UUID? {
        guard let id = rawID(on: url) else { return nil }
        if stampMatches(url) { return id }
        // A stale stamp: a copy only when the original, stamped right, sits beside it.
        let mine = Self.key(url)
        let original = documents(in: url.deletingLastPathComponent()).contains {
            Self.key($0) != mine && rawID(on: $0) == id && stampMatches($0) && hasStamp($0)
        }
        return original ? nil : id
    }

    /// Writes `id` on `url`, stamped with its inode; false when the file system refuses.
    @discardableResult
    func store(_ id: UUID, on url: URL) -> Bool {
        guard Self.write(id.uuidString, idKey, on: url) else { return false }
        if let inode = Self.inode(of: url) { _ = Self.write(String(inode), inodeKey, on: url) }
        return true
    }

    /// `url`'s id, assigned now when it has none or carries a copied one, and stamped with the file's inode now. When
    /// the attribute can't be written, the new id is still returned for this open, so the chat works; it just won't
    /// follow a rename.
    func id(for url: URL) -> UUID {
        if let id = stored(on: url) {
            if !stampMatches(url) || !hasStamp(url) { store(id, on: url) }
            return id
        }
        let id = UUID()
        store(id, on: url)
        return id
    }

    /// The document carrying `id` directly in `folder`, wherever its name has moved there. A plain read of the folder:
    /// no id is assigned or stamped, and a copy is never taken for it.
    func url(for id: UUID, in folder: URL) -> URL? {
        documents(in: folder).sorted { $0.lastPathComponent < $1.lastPathComponent }.first { stored(on: $0) == id }
    }

    /// The document now lives at `to`: its id moves there, and `from` lets it go.
    func transfer(from: URL, to: URL) {
        guard let id = stored(on: from) else { return }
        store(id, on: to)
        removexattr(from.path, idKey, XATTR_NOFOLLOW)
        removexattr(from.path, inodeKey, XATTR_NOFOLLOW)
    }

    /// Writes `data` over `url` atomically (a new file in its place) and puts its id back on it.
    func write(_ data: Data, to url: URL) throws {
        let id = stored(on: url)
        try data.write(to: url, options: .atomic)
        if let id { store(id, on: url) }
    }

    #if DEBUG
    /// Tests: stamps `url` with an inode it doesn't have (as after a move across volumes).
    func stampWrongInodeForTesting(on url: URL) {
        _ = Self.write("1", inodeKey, on: url)
    }
    #endif

    // MARK: Attributes

    private static func read(_ name: String, on url: URL) -> String? {
        var bytes = [UInt8](repeating: 0, count: 64)
        let count = getxattr(url.path, name, &bytes, bytes.count, 0, XATTR_NOFOLLOW)
        guard count > 0 else { return nil }
        return String(decoding: bytes.prefix(count), as: UTF8.self)
    }

    private static func write(_ value: String, _ name: String, on url: URL) -> Bool {
        let bytes = Array(value.utf8)
        return setxattr(url.path, name, bytes, bytes.count, 0, XATTR_NOFOLLOW) == 0
    }

    private func rawID(on url: URL) -> UUID? {
        Self.read(idKey, on: url).flatMap(UUID.init(uuidString:))
    }

    private func hasStamp(_ url: URL) -> Bool { Self.read(inodeKey, on: url) != nil }

    /// No stamp (written before stamps, or by a tool that only set the id) counts as matching.
    private func stampMatches(_ url: URL) -> Bool {
        guard let stamp = Self.read(inodeKey, on: url) else { return true }
        return stamp == Self.inode(of: url).map(String.init)
    }

    /// This kind's documents directly in `folder`, never a link: regular files with one of `extensions`, or with
    /// `folders` any visible folder.
    private func documents(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                    options: [.skipsHiddenFiles])) ?? []
        return files.filter { url in
            guard folders || extensions.contains(url.pathExtension.lowercased()),
                  let info = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            guard info.isSymbolicLink != true else { return false }
            return folders ? info.isDirectory == true : info.isRegularFile == true
        }
    }

    private static func inode(of url: URL) -> UInt64? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        return UInt64(info.st_ino)
    }

    /// A file's identity: its standardized, symlink-resolved path, NFC and lowercased (as `SheetsCommand.key`).
    static func key(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping.lowercased()
    }
}
