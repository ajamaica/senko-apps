import AppIntents
import Foundation
import UniformTypeIdentifiers

// Senko's shared folder (`/var/senko/shared`, the one the Files app also shows) in Siri's files
// vocabulary. Chat workspaces, skills and memory stay out: they belong to a chat or to Senko itself.

@AppEntity(schema: .files.file)
struct SenkoFileEntity: FileEntity {
    static let defaultQuery = SenkoFileEntityQuery()
    static let supportedContentTypes: [UTType] = [.item, .folder]

    let id: FileEntityIdentifier
    let url: URL
    let name: String
    let isDirectory: Bool
    let detail: String

    var creationDate: Date?
    var fileModificationDate: Date?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(detail)",
                              image: .init(systemName: isDirectory ? "folder" : FileKind(fileName: name).symbol))
    }

    /// Nil when nothing is at `url`, when it is a link, or when it lies outside the shared folder.
    init?(url: URL) {
        guard SenkoFileSiri.contains(url), let item = FileItem(url: url),
              let id = try? FileEntityIdentifier.file(url: url) else { return nil }
        self.id = id
        self.url = url
        name = SenkoFileSiri.isRoot(url) ? AppLocalized("Shared") : item.name
        isDirectory = item.isDirectory
        detail = SenkoFileSiri.guestPath(url)
        creationDate = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.creationDate] as? Date
        fileModificationDate = item.modified
    }
}

struct SenkoFileEntityQuery: EntityStringQuery {
    func entities(for identifiers: [FileEntityIdentifier]) async throws -> [SenkoFileEntity] {
        guard await SenkoSuiteSiriAccess.isOpen else { return [] }
        var found: [SenkoFileEntity] = []
        for identifier in identifiers {
            if let url = try? await identifier.fileURL, let entity = SenkoFileEntity(url: url) { found.append(entity) }
        }
        return found
    }

    /// The shared folder itself (so "make a folder in Shared" has a target), then what is in it, newest first.
    func suggestedEntities() async throws -> [SenkoFileEntity] {
        guard await SenkoSuiteSiriAccess.isOpen else { return [] }
        let root = SenkoFileSiri.root
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let items = names.filter { !$0.hasPrefix(".") }
            .compactMap { SenkoFileEntity(url: root.appendingPathComponent($0)) }
            .sorted { ($0.fileModificationDate ?? .distantPast) > ($1.fileModificationDate ?? .distantPast) }
        return (SenkoFileEntity(url: root).map { [$0] } ?? []) + items.prefix(50)
    }

    func entities(matching string: String) async throws -> [SenkoFileEntity] {
        guard await SenkoSuiteSiriAccess.isOpen else { return [] }
        return SenkoFileSiri.search(string)
    }
}

enum SenkoFileSiriError: LocalizedError {
    case notFolder, invalidName, sharedFolder, missing, outside, documents, images

    var errorDescription: String? {
        switch self {
        case .notFolder: AppLocalized("Choose a folder, not a file.")
        case .invalidName: AppLocalized("That name can't be used for a file or folder.")
        case .sharedFolder: AppLocalized("The shared folder itself can't be moved, renamed or deleted.")
        case .missing: AppLocalized("That file or folder is no longer there.")
        case .outside: AppLocalized("That would leave Senko's shared folder.")
        case .documents: AppLocalized("Documents, spreadsheets and presentations are kept by Documents. Rename, move or delete them in Docs, Sheets or Slides.")
        case .images: AppLocalized("Image projects are kept by Images. Rename or delete them there.")
        }
    }
}

/// The shared folder on disk, and how its entries map to the Files browser's paths.
enum SenkoFileSiri {
    static var root: URL { SenkoPaths.shared }

    private static let searchVisitLimit = 5_000
    private static let searchResultLimit = 50

    /// Resolved path with the `/private` firmlink folded.
    private static func comparable(_ url: URL) -> String {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    static func isRoot(_ url: URL) -> Bool { comparable(url) == comparable(root) }

    private static func isLink(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    /// Whether `url` is the shared folder or a real entry in it. A link is never one, whatever it points to
    /// (a link to `../skills` would otherwise be a folder to write into), and with every link on the way
    /// resolved the entry must still lie inside the folder.
    static func contains(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        if isRoot(url) { return true }
        let entry = url.standardizedFileURL
        guard ![".", "..", ""].contains(entry.lastPathComponent), !isLink(entry) else { return false }
        let base = comparable(root)
        return FileBrowserPaths.isSameOrInside(comparable(entry.deletingLastPathComponent()), base)
            && FileBrowserPaths.isSameOrInside(comparable(entry), base)
    }

    /// Checked again right before a write: `folder` (an existing folder that takes a new entry) is still a real
    /// folder inside the shared folder once every link is resolved.
    static func requireDestination(_ folder: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) else { throw SenkoFileSiriError.missing }
        guard isDirectory.boolValue else { throw SenkoFileSiriError.notFolder }
        guard contains(folder) else { throw SenkoFileSiriError.outside }
    }

    /// Checked again right before a move, rename or delete: the entry is still there, still a real entry of the
    /// shared folder, and not one a suite keeps (see `requireUnmanaged`).
    static func requireMutable(_ url: URL) throws {
        guard !isRoot(url) else { throw SenkoFileSiriError.sharedFolder }
        guard (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil else { throw SenkoFileSiriError.missing }
        guard contains(url) else { throw SenkoFileSiriError.outside }
        try requireUnmanaged(url)
    }

    /// Documents (Docs, Sheets, Slides) and Images guard their own files: an open editor would save back to the
    /// old path, and deleting the folder would take the whole library. Their folders, anything in them and any
    /// folder holding them can be opened and listed here, but not moved, renamed or deleted.
    static func requireUnmanaged(_ url: URL) throws {
        let path = comparable(url)
        let managed: [(URL, SenkoFileSiriError)] = [(OfficeEnvironment.documentsURL, .documents), (ImagesStore.applicationRoot(), .images)]
        for (folder, error) in managed {
            let kept = comparable(folder)
            if FileBrowserPaths.isSameOrInside(path, kept) || FileBrowserPaths.isSameOrInside(kept, path) { throw error }
        }
    }

    /// Path components below the shared folder.
    static func relativeComponents(_ url: URL) -> [String] {
        guard !isRoot(url) else { return [] }
        let entry = url.standardizedFileURL
        let parent = comparable(entry.deletingLastPathComponent()), base = comparable(root)
        return parent.dropFirst(base.count).split(separator: "/").map(String.init) + [entry.lastPathComponent]
    }

    /// `/var/senko/shared/…`, as the Files browser and the agent name it.
    static func guestPath(_ url: URL) -> String {
        FileBrowserPaths.join([SenkoPaths.Guest.shared] + relativeComponents(url))
    }

    /// The entry's address in the Files browser Home opens.
    static func browserURL(_ url: URL) -> URL {
        RuntimeBrowserFiles.url(forGuestPath: guestPath(url))
    }

    static func search(_ query: String) -> [SenkoFileEntity] {
        func folded(_ value: String) -> String {
            value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
        }
        let needle = folded(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !needle.isEmpty,
              let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [SenkoFileEntity] = []
        var visited = 0
        while let next = walker.nextObject() as? URL, visited < searchVisitLimit, found.count < searchResultLimit {
            visited += 1
            if folded(next.lastPathComponent).contains(needle), let entity = SenkoFileEntity(url: next) { found.append(entity) }
        }
        return found
    }

    /// A single path component that is safe to create.
    static func validName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 255,
              !name.contains("/"), !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw SenkoFileSiriError.invalidName
        }
        return name
    }

    /// Never overwrites, and treats a dangling link at the target as taken (as the browser's transfers do).
    static func requireFree(_ url: URL) throws {
        if (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil { throw FileBrowserError.targetExists }
    }
}
