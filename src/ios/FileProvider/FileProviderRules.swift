#if !targetEnvironment(macCatalyst)
import FileProvider
import Foundation
import UniformTypeIdentifiers

/// What the File Provider is allowed to do, decided without touching the disk.
///
/// Built into both the extension and the app, because no test can load an extension.
/// Keep the denials in step with `FileProviderItem.capabilities`.
enum FileProviderRules {
    typealias Identifier = NSFileProviderItemIdentifier

    static let fixedFolders = ["memory", "skills", "shared"]
    private static let readOnlyFolders: Set<String> = ["memory", "skills"]

    /// Paths are split on the `/` scalar. Splitting on characters would miss a slash that a
    /// combining mark has joined, and the file system would still treat it as a separator.
    private static func components(of identifier: Identifier) -> [String] {
        identifier.rawValue.unicodeScalars
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0) }
    }

    private static func isFixed(_ identifier: Identifier) -> Bool {
        let parts = components(of: identifier)
        return parts.count == 1 && fixedFolders.contains(parts[0])
    }

    private static func isReadOnlyFolder(_ identifier: Identifier) -> Bool {
        let parts = components(of: identifier)
        return parts.count == 1 && readOnlyFolders.contains(parts[0])
    }

    private static func isUnderReadOnlyFolder(_ identifier: Identifier) -> Bool {
        let parts = components(of: identifier)
        return parts.count > 1 && readOnlyFolders.contains(parts[0])
    }

    // MARK: Denials

    static func deny(create parent: Identifier) -> Bool {
        parent == .rootContainer || parent == .trashContainer
            || isReadOnlyFolder(parent) || isUnderReadOnlyFolder(parent)
    }

    /// `destination` is the parent the item asks for. It only counts when `fields` carries a
    /// parent change and that parent differs from the current one.
    ///
    /// Metadata the system keeps for every item (last used date, tags, favourite rank) is
    /// accepted everywhere: refusing it would leave the change pending and retried for ever.
    static func deny(modify id: Identifier,
                     fields: NSFileProviderItemFields,
                     destination: Identifier?) -> Bool {
        var movedTo: Identifier?
        if fields.contains(.parentItemIdentifier), destination != parent(of: id) {
            movedTo = destination
        }
        if isUnderReadOnlyFolder(id) {
            return fields.contains(.filename) || fields.contains(.contents) || movedTo != nil
        }
        if id == .rootContainer || isFixed(id), fields.contains(.filename) || movedTo != nil {
            return true
        }
        return movedTo.map(deny(create:)) ?? false
    }

    static func deny(delete id: Identifier) -> Bool {
        id == .rootContainer || isFixed(id) || isUnderReadOnlyFolder(id)
    }

    // MARK: Names and identifiers

    static func isSafeName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != ".." else { return false }
        return !name.utf8.contains(UInt8(ascii: "/")) && !name.utf8.contains(0)
    }

    /// Names the enumerator never lists in `parent`. An item created under one would vanish from
    /// Files. Old app data (`logs`, `mounted-folders.json`) only ever lived at the top level, so
    /// a user's own folder of that name further down stays visible.
    static func isHiddenName(_ name: String, in parent: Identifier) -> Bool {
        name.hasPrefix(".") || (name.hasPrefix("NSFileProvider") && name.hasSuffix("Identifier"))
            || (parent == .rootContainer && oldMetadataNames.contains(name))
    }

    static let oldMetadataNames: Set<String> = ["logs", "mounted-folders.json"]

    /// The enumerator and the item only ever produce relative paths made of plain names.
    static func isSafeIdentifier(_ identifier: Identifier) -> Bool {
        components(of: identifier).allSatisfy(isSafeName)
    }

    static func parent(of identifier: Identifier) -> Identifier {
        let scalars = identifier.rawValue.unicodeScalars
        guard let slash = scalars.lastIndex(of: "/"), slash != scalars.startIndex else {
            return .rootContainer
        }
        return Identifier(String(scalars[..<slash]))
    }

    static func child(named name: String, in parent: Identifier) -> Identifier {
        parent == .rootContainer ? Identifier(name) : Identifier(parent.rawValue + "/" + name)
    }

    /// The containers whose listing an operation changed, each named once.
    static func signals(from oldParent: Identifier, to newParent: Identifier) -> [Identifier] {
        oldParent == newParent ? [oldParent] : [oldParent, newParent]
    }

    /// `report.txt`, then `report (1).txt`, `report (2).txt`.
    static func recoveredName(_ name: String, attempt: Int) -> String {
        guard attempt > 0 else { return name }
        let path = name as NSString
        guard !path.pathExtension.isEmpty else { return "\(name) (\(attempt))" }
        return "\(path.deletingPathExtension) (\(attempt)).\(path.pathExtension)"
    }

    // MARK: Item templates

    enum NewItem: Equatable {
        case folder
        case file
        case symbolicLink
    }

    /// A package conforms to `public.directory` too, but arrives as contents, so it is a file
    /// here. A template with no type and no contents can only be a folder.
    static func newItem(contentType: UTType?, hasContents: Bool) -> NewItem {
        guard let contentType else { return hasContents ? .file : .folder }
        if contentType.conforms(to: .symbolicLink) { return .symbolicLink }
        return contentType.conforms(to: .folder) || contentType == .directory ? .folder : .file
    }

    /// Whether an item is a package document. The item's own type decides; when it is missing
    /// or says no more than "data" or "folder", the file name extension does.
    static func isPackage(contentType: UTType?, filename: String) -> Bool {
        if let contentType, contentType.conforms(to: .package) { return true }
        let generic: [UTType] = [.item, .data, .content, .compositeContent, .directory, .folder]
        if let contentType, !contentType.isDynamic, !generic.contains(contentType) { return false }
        let pathExtension = (filename as NSString).pathExtension
        // The lookup has to ask for packages: by default it only finds data types, and an
        // undeclared extension comes back as a dynamic type that conforms to whatever was asked.
        guard !pathExtension.isEmpty, let byName = UTType(filenameExtension: pathExtension, conformingTo: .package) else {
            return false
        }
        return !byName.isDynamic && byName.conforms(to: .package)
    }

    // MARK: Startup

    static func providerRoot(container: URL?, temporary: URL) -> URL {
        (container ?? temporary).appendingPathComponent("SenkoFileProvider", isDirectory: true)
    }

    struct Launch {
        var domain: String
        var version: String?
        var build: String?
        var executableDate: Date?
        var runsOnMac: Bool
        var root: URL
        var folderCounts: [(name: String, count: Int)]
    }

    /// Field reports of crashes before `main` on a Mac are read against this line.
    static func traceLine(_ launch: Launch) -> String {
        let built = launch.executableDate.map { ISO8601DateFormatter().string(from: $0) } ?? "?"
        let counts = launch.folderCounts.map { "\($0.name)=\($0.count)" }.joined(separator: " ")
        return "init domain=\(launch.domain) ver=\(launch.version ?? "?")(\(launch.build ?? "?")) "
            + "exec=\(built) mac=\(launch.runsOnMac) providerRoot=\(launch.root.path) "
            + "resolved=\(launch.root.resolvingSymlinksInPath().path) [\(counts)]"
    }
}

/// The errors Files reacts to. Files falls back to a hard delete only when a move to trash is
/// refused with exactly this policy code, so don't swap it for a nicer one.
enum FileProviderFailure {
    static let denied: Error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError)
    static let invalidName: Error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError)
    static let unsupported: Error = NSError(domain: NSCocoaErrorDomain, code: NSFeatureUnsupportedError)
    static let cancelled: Error = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
    static let noSuchItem: Error = NSFileProviderError(.noSuchItem)
    static let collision: Error = NSFileProviderError(.filenameCollision)
    static let notEmpty: Error = NSFileProviderError(.directoryNotEmpty)
    static let outOfSpace: Error = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)

    /// A change that went through, at least in part, but can't be reported as the item that
    /// was asked for, because the shell moved a folder during it. Nothing is undone: after a
    /// commit the extension never deletes, moves back or discards anything. It logs where the
    /// entry `landed`, signals the folders still in the tree, and replies `error`.
    struct Committed: Error {
        var error: Error
        var signals: [NSFileProviderItemIdentifier]
        var landed: String
    }

    /// A refused delete. The extension turns it into `.deletionRejected` built from the item,
    /// so the system puts the item back instead of retrying.
    struct DeletionRejected: Error {
        var entry: FileProviderDisk.Entry
    }

    /// What the system gets back. File system calls fail with POSIX errors, which the system
    /// would treat as unknown and retry, so they become the errors it knows.
    static func boundary(_ error: Error) -> Error {
        let error = error as NSError
        switch error.domain {
        case NSFileProviderErrorDomain:
            return error
        case NSPOSIXErrorDomain:
            return posix(Int32(error.code), underlying: error)
        case NSCocoaErrorDomain:
            switch error.code {
            case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
                return noSuchItem
            case NSFileWriteUnknownError, NSFileReadUnknownError:
                if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError,
                   underlying.domain == NSPOSIXErrorDomain {
                    return posix(Int32(underlying.code), underlying: underlying)
                }
                return error
            default:
                return error
            }
        default:
            return wrapped(error)
        }
    }

    private static func posix(_ code: Int32, underlying: NSError) -> Error {
        switch code {
        case ENOENT, ENOTDIR: return noSuchItem
        case EEXIST: return collision
        case ENOTEMPTY: return notEmpty
        case ENOSPC, EDQUOT: return NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError,
                                            userInfo: [NSUnderlyingErrorKey: underlying])
        case ENAMETOOLONG, EILSEQ: return NSError(domain: NSCocoaErrorDomain, code: NSFileWriteInvalidFileNameError,
                                                  userInfo: [NSUnderlyingErrorKey: underlying])
        case EACCES, EPERM, EROFS: return NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError,
                                                  userInfo: [NSUnderlyingErrorKey: underlying])
        case ECANCELED: return cancelled
        default: return wrapped(underlying)
        }
    }

    private static func wrapped(_ error: NSError) -> Error {
        NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [NSUnderlyingErrorKey: error])
    }
}

/// One-off repairs of folders that older builds left behind.
struct FileProviderRecovery {
    static let fakeTrashName = "NSFileProviderTrashContainerItemIdentifier"
    private static let attemptLimit = 10_000

    static let refuge = NSFileProviderItemIdentifier("shared/_recovered_trash")

    let root: URL
    /// Moves an entry to a destination, never over anything. By default it goes through the
    /// refuge folder held open, so a link swapped in for it can't redirect the move.
    var move: ((URL, URL) throws -> Void)?
    var log: (String) -> Void = { _ in }

    private var appGroup: URL { root.deletingLastPathComponent() }
    private var config: URL { appGroup.appendingPathComponent("SenkoConfig", isDirectory: true) }

    /// An old bug made a real folder under this name when Files trashed something. The folder
    /// only goes once it is empty, so a failed move costs nothing and the next launch retries.
    func recoverFakeTrash() {
        let fakeTrash = root.appendingPathComponent(Self.fakeTrashName, isDirectory: true)
        guard FileProviderDisk.kind(at: fakeTrash) == .directory else { return }
        let refuge = root.appendingPathComponent("shared/_recovered_trash", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: refuge, withIntermediateDirectories: true)
            let entries = try FileManager.default.contentsOfDirectory(at: fakeTrash, includingPropertiesForKeys: nil)
            for entry in entries {
                rescue(entry, into: refuge)
            }
        } catch {
            log("recovery: fake trash stays, \(error.localizedDescription)")
            return
        }
        if rmdir(fakeTrash.path) != 0 {
            log("recovery: fake trash stays, errno \(errno)")
        }
    }

    private func rescue(_ entry: URL, into refuge: URL) {
        for attempt in 0..<Self.attemptLimit {
            let name = FileProviderRules.recoveredName(entry.lastPathComponent, attempt: attempt)
            do {
                if let move {
                    try move(entry, refuge.appendingPathComponent(name))
                } else {
                    try FileProviderDisk(root: root).move(entry, into: Self.refuge, named: name)
                }
                return
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            } catch {
                log("recovery: entry stays, \(error.localizedDescription)")
                return
            }
        }
        log("recovery: entry stays, no free name")
    }

    /// The extension writes no log files now.
    func removeOldLogFolders() {
        let folders = [root.appendingPathComponent("logs", isDirectory: true),
                       config.appendingPathComponent("logs", isDirectory: true)]
        for folder in folders where FileProviderDisk.kind(at: folder) == .directory {
            do {
                try FileProviderDisk.removeEntry(at: folder)
            } catch {
                log("recovery: old logs stay, \(error.localizedDescription)")
            }
        }
    }

    /// Without the copy in `SenkoConfig`, the one in the root is the only copy.
    func removeMovedFolderList() {
        let name = "mounted-folders.json"
        guard FileProviderDisk.kind(at: config.appendingPathComponent(name)) == .file else { return }
        let old = root.appendingPathComponent(name)
        guard FileProviderDisk.kind(at: old) != .missing else { return }
        do {
            try FileProviderDisk.removeEntry(at: old)
        } catch {
            log("recovery: old folder list stays, \(error.localizedDescription)")
        }
    }
}
#endif
