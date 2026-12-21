#if !targetEnvironment(macCatalyst)
import FileProvider
import Foundation

/// The file work behind each File Provider call, against an injected root.
///
/// Nothing here is safe to run concurrently: the extension calls it from one serial queue.
/// The shell and the in-app browser still write to the same folders, so every step that can
/// lose data is a single atomic system call, never a check followed by an action. Writes and
/// deletes go through folders held open by descriptor, so a folder or link swapped in on a
/// path after a check can't redirect them.
struct FileProviderDisk: Sendable {
    typealias Identifier = NSFileProviderItemIdentifier

    enum Kind: Equatable {
        case missing, file, directory, link, other
    }

    /// Where an entry really lives once links are followed.
    enum Placement: Equatable {
        case missing, outside
        case inside(Identifier)
    }

    struct Entry {
        var url: URL
        var parent: Identifier
        var isRoot = false
    }

    struct Outcome {
        var entry: Entry
        var signals: [Identifier]
        /// The disk copy the system holds is stale: it should fetch this entry's contents.
        var fetch = false
    }

    struct Change {
        var fields: NSFileProviderItemFields
        var filename: String
        var parent: Identifier
        var contents: URL?
        /// The item is a package document, whose contents are a folder.
        var isPackage = false
    }

    /// Fetched copies start with this, so a later launch can find the ones nobody took.
    static let fetchPrefix = "senko-fetch-"
    private static let attemptLimit = 10_000

    let root: URL

    /// Beside the root, so on the same volume and never enumerated.
    var stagingFolder: URL {
        root.deletingLastPathComponent()
            .appendingPathComponent("SenkoConfig/FileProviderStaging", isDirectory: true)
    }

    // MARK: Looking

    /// Never follows a link, so a dangling link is present and a link to a folder is a link.
    static func kind(at url: URL) -> Kind {
        var info = stat()
        let code = url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return EINVAL }
            return lstat(path, &info) == 0 ? 0 : errno
        }
        return kind(code: code, mode: info.st_mode)
    }

    /// How deep a folder is below its mount root, the fixed folder it is in: 0 for a fixed
    /// folder, -1 for the root container (nothing there is inside a mount).
    static func mountDepth(of folder: Identifier) -> Int {
        folder == .rootContainer ? -1 : folder.rawValue.split(separator: "/", omittingEmptySubsequences: false).count - 1
    }

    /// The runtime's rule for a link in a folder `depth` levels below its mount root: relative,
    /// `..` only as a leading run no longer than `depth`, then plain names.
    static func linkKeepsRule(depth: Int, target: String) -> Bool {
        if target.hasPrefix("/") || depth < 0 { return false }
        var up = 0, named = false
        for part in target.split(separator: "/", omittingEmptySubsequences: false) {
            switch part {
            case "", ".": continue
            case "..":
                if named { return false }
                up += 1
            default: named = true
            }
        }
        return up <= depth
    }

    /// Whether `url`, or anything below it, holds a link that would break the runtime's rule once
    /// `url` sits in a folder `depth` levels below its mount root: there it would point somewhere
    /// else, possibly out of the app's folders. Links are never followed; a subfolder that cannot
    /// be read counts as holding one.
    static func holdsClimbingLink(_ url: URL, inFolderAtDepth depth: Int) -> Bool {
        func breaks(_ link: URL, at folderDepth: Int) -> Bool {
            guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link.path) else { return true }
            return !linkKeepsRule(depth: folderDepth, target: target)
        }
        switch kind(at: url) {
        case .link:
            return breaks(url, at: depth)
        case .directory:
            var unreadable = false
            // The enumerator does not enter linked folders.
            guard let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [],
                                                              errorHandler: { _, _ in unreadable = true; return false }) else { return true }
            while let child = walker.nextObject() as? URL {
                // A child at level L sits in a folder depth + L below the mount root.
                if kind(at: child) == .link, breaks(child, at: depth + walker.level) { return true }
            }
            return unreadable
        default:
            return false
        }
    }

    private static func kind(of name: String, in folder: Folder) -> Kind {
        var info = stat()
        let code = name.withCString { fstatat(folder.fd, $0, &info, AT_SYMLINK_NOFOLLOW) == 0 ? 0 : errno }
        return kind(code: code, mode: info.st_mode)
    }

    private static func kind(code: Int32, mode: mode_t) -> Kind {
        guard code == 0 else { return code == ENOENT || code == ENOTDIR ? .missing : .other }
        switch mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .directory
        case S_IFLNK: return .link
        default: return .other
        }
    }

    private static func realPath(_ url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { path in
            guard let path, let resolved = realpath(path, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    func url(for identifier: Identifier) throws -> URL {
        if identifier == .rootContainer { return root }
        guard identifier != .trashContainer, identifier != .workingSet,
              FileProviderRules.isSafeIdentifier(identifier) else {
            throw FileProviderFailure.noSuchItem
        }
        return root.appending(path: identifier.rawValue, directoryHint: .notDirectory)
    }

    /// Follows every link, the last component included.
    func placement(of url: URL) -> Placement {
        guard let real = Self.realPath(url) else { return .missing }
        return placement(real: real)
    }

    private func placement(real: String) -> Placement {
        guard let realRoot = Self.realPath(root) else { return .missing }
        if real == realRoot { return .inside(.rootContainer) }
        let prefix = realRoot + "/"
        guard real.hasPrefix(prefix) else { return .outside }
        return .inside(Identifier(String(real.dropFirst(prefix.count))))
    }

    /// Where an open file or folder really is: asked of the descriptor, not of a path.
    private func placement(ofDescriptor fd: Int32) -> Placement {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(fd, F_GETPATH, &buffer) != -1 else { return .missing }
        return placement(real: String(cString: buffer))
    }

    /// Follows the links on the way to an entry, but not the entry itself: this is the place
    /// a delete or a rename acts on.
    private func placement(ofEntry url: URL) -> Placement {
        switch placement(of: url.deletingLastPathComponent()) {
        case .inside(let parent):
            return .inside(FileProviderRules.child(named: url.lastPathComponent, in: parent))
        case let other:
            return other
        }
    }

    // MARK: Held folders

    /// A folder held open. What happens in it goes through the descriptor, so a folder or a
    /// link swapped in on its path afterwards changes nothing.
    final class Folder {
        let fd: Int32
        /// Where the folder really is, read from the descriptor.
        let placed: Identifier

        fileprivate init(fd: Int32, placed: Identifier) {
            self.fd = fd
            self.placed = placed
        }

        deinit { close(fd) }
    }

    /// Opens a folder of the tree. Links on the way are followed, as identifiers may pass
    /// through links inside the root; the folder is then placed by what was opened.
    func folder(_ url: URL) throws -> Folder {
        let (fd, code) = Self.openPath(url, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else {
            throw code == ENOENT || code == ENOTDIR ? FileProviderFailure.noSuchItem : Self.error(code)
        }
        switch placement(ofDescriptor: fd) {
        case .inside(let placed):
            return Folder(fd: fd, placed: placed)
        case .outside:
            close(fd)
            throw FileProviderFailure.denied
        case .missing:
            close(fd)
            throw FileProviderFailure.noSuchItem
        }
    }

    /// The folder for new entries. A link in `shared` must not reach a read-only tree or leave
    /// the root.
    private func writableFolder(_ identifier: Identifier) throws -> Folder {
        let folder = try folder(try url(for: identifier))
        try refuse(FileProviderRules.deny(create: folder.placed))
        return folder
    }

    /// Where a held folder is now, as the identifier to report: the one asked for while it
    /// still leads to this folder, otherwise its real place. Nil once it has left the tree.
    private func location(of folder: Folder, asked: Identifier) -> Identifier? {
        guard case .inside(let now) = placement(ofDescriptor: folder.fd) else { return nil }
        if let askedURL = try? url(for: asked), case .inside(let resolved) = placement(of: askedURL), resolved == now {
            return asked
        }
        return now
    }

    /// Whether an identifier still names a folder inside the root.
    private func isInside(_ identifier: Identifier) -> Bool {
        guard let url = try? url(for: identifier), case .inside = placement(of: url) else { return false }
        return true
    }

    private func refuse(_ denied: Bool) throws {
        if denied { throw FileProviderFailure.denied }
    }

    // MARK: Operations

    func createFixedFolders() throws {
        for name in FileProviderRules.fixedFolders {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name, isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
    }

    /// Child counts for the trace line, -1 when a folder can't be read.
    func folderCounts() -> [(name: String, count: Int)] {
        FileProviderRules.fixedFolders.map { name in
            let path = root.appendingPathComponent(name, isDirectory: true).path
            return (name, (try? FileManager.default.contentsOfDirectory(atPath: path).count) ?? -1)
        }
    }

    /// Only a crash leaves anything here, and the system resends what didn't finish.
    func clearStaging() throws {
        try Self.removeEntry(at: stagingFolder)
    }

    /// An entry reached through a link that leaves the root is not one of ours.
    func entry(for identifier: Identifier) throws -> Entry {
        if identifier == .rootContainer { return Entry(url: root, parent: .rootContainer, isRoot: true) }
        let url = try url(for: identifier)
        guard Self.kind(at: url) != .missing, case .inside = placement(ofEntry: url) else {
            throw FileProviderFailure.noSuchItem
        }
        return Entry(url: url, parent: FileProviderRules.parent(of: identifier))
    }

    /// Copies an item's content into `folder`. A link gives its target's content, and only
    /// when that target stays inside the root. A file is read from a descriptor placed inside
    /// the root, so a link swapped in for it is never read through.
    func fetch(_ identifier: Identifier,
               into folder: URL,
               shouldStop: () -> Bool = { false }) throws -> (copy: URL, entry: Entry) {
        let entry = try entry(for: identifier)
        guard case .inside(let real) = placement(of: entry.url) else { throw FileProviderFailure.noSuchItem }
        let source = try url(for: real)

        var copy = folder.appendingPathComponent(Self.fetchPrefix + UUID().uuidString)
        if !source.pathExtension.isEmpty { copy.appendPathExtension(source.pathExtension) }
        switch Self.kind(at: source) {
        case .file:
            let (fd, code) = Self.openPath(source, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else {
                throw code == ENOENT || code == ELOOP || code == ENOTDIR ? FileProviderFailure.noSuchItem : Self.error(code)
            }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  case .inside = placement(ofDescriptor: fd) else { throw FileProviderFailure.noSuchItem }
            try Self.copy(from: fd, to: copy, shouldStop: shouldStop)
        case .directory:
            // A package. The copy never follows links inside it.
            try Self.copy(source, to: copy, shouldStop: shouldStop)
        default:
            throw FileProviderFailure.noSuchItem
        }
        return (copy, entry)
    }

    /// Fetched copies the system never took, for example after a crash.
    static func clearFetchCopies(in folders: [URL]) {
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasPrefix(fetchPrefix) {
                try? removeEntry(at: folder.appendingPathComponent(name))
            }
        }
    }

    /// Never overwrites. A name in use is a collision unless `mayAlreadyExist`; then see
    /// `reimport`. `checkpoint` runs right before the commit and throws to stop it.
    func create(named name: String,
                in parent: Identifier,
                as kind: FileProviderRules.NewItem,
                contents: URL?,
                mayAlreadyExist: Bool,
                checkpoint: () throws -> Void = {},
                shouldStop: () -> Bool = { false },
                afterCommit: () -> Void = {}) throws -> Outcome {
        guard FileProviderRules.isSafeName(name) else { throw FileProviderFailure.invalidName }
        let hidden = FileProviderRules.isHiddenName(name, in: parent)
        if mayAlreadyExist, let found = try reimport(name, in: parent, as: kind, contents: contents, mayPlace: !hidden,
                                                     checkpoint: checkpoint, shouldStop: shouldStop) {
            return found
        }
        try refuse(FileProviderRules.deny(create: parent))
        guard !hidden else { throw FileProviderFailure.invalidName }
        guard kind != .symbolicLink else { throw FileProviderFailure.unsupported }

        let folder = try writableFolder(parent)
        do {
            return try placeNew(kind, contents: contents, in: folder, parent: parent,
                                names: [name], checkpoint: checkpoint, shouldStop: shouldStop, afterCommit: afterCommit)
        } catch let error as POSIXError where error.code == .EEXIST {
            guard mayAlreadyExist, let found = try reimport(name, in: parent, as: kind, contents: contents, mayPlace: true,
                                                            checkpoint: checkpoint, shouldStop: shouldStop) else {
                throw FileProviderFailure.collision
            }
            return found
        }
    }

    /// The system recreates items it already had on disk with `mayAlreadyExist`. Nil when the
    /// name is free. The same item comes back as it is. A file with other contents is never
    /// dropped: it goes beside the existing one at a free ` (n)` name. Where nothing may be
    /// written, the provider's copy stands and the system fetches it, since those trees can
    /// only change through Senko.
    ///
    /// `mayPlace` is false for a name Files would never list: then only the existing entry may
    /// come back, and nothing new is made.
    private func reimport(_ name: String,
                          in parent: Identifier,
                          as kind: FileProviderRules.NewItem,
                          contents: URL?,
                          mayPlace: Bool,
                          checkpoint: () throws -> Void,
                          shouldStop: () -> Bool) throws -> Outcome? {
        guard let folder = try? url(for: parent), case .inside(let realParent) = placement(of: folder) else { return nil }
        let target = folder.appending(path: name, directoryHint: .notDirectory)
        guard Self.kind(at: target) != .missing else { return nil }
        let existing = Outcome(entry: Entry(url: target, parent: parent), signals: [])
        let existingIsFolder = placedKind(of: target) == .directory

        switch kind {
        case .folder where existingIsFolder:
            return existing
        case .file where contents == nil && !existingIsFolder:
            return existing   // A dataless reimport: the disk copy is this one.
        case .file:
            if let contents, try sameContents(target, contents, shouldStop: shouldStop) { return existing }
        case .folder, .symbolicLink:
            break
        }

        if FileProviderRules.deny(create: parent) || FileProviderRules.deny(create: realParent) {
            var stale = existing
            stale.fetch = !existingIsFolder
            return stale
        }
        guard mayPlace else { throw FileProviderFailure.invalidName }
        guard kind != .symbolicLink else { throw FileProviderFailure.unsupported }
        let names = (1..<Self.attemptLimit).lazy.map { FileProviderRules.recoveredName(name, attempt: $0) }
        do {
            return try placeNew(kind, contents: contents, in: try writableFolder(parent), parent: parent,
                                names: names, checkpoint: checkpoint, shouldStop: shouldStop)
        } catch let error as POSIXError where error.code == .EEXIST {
            throw FileProviderFailure.collision
        }
    }

    /// Puts a new entry at the first free name, through the held folder. Throws `EEXIST` when
    /// none is free.
    ///
    /// The folder's place is checked before the commit. Should the shell move it during the
    /// commit, the entry stays where it landed (see `Committed`): nothing is ever taken back.
    private func placeNew(_ kind: FileProviderRules.NewItem,
                          contents: URL?,
                          in folder: Folder,
                          parent: Identifier,
                          names: some Sequence<String>,
                          checkpoint: () throws -> Void,
                          shouldStop: () -> Bool,
                          afterCommit: () -> Void = {}) throws -> Outcome {
        let staged = kind == .folder ? nil : try stagedCopy(of: contents, placedAtDepth: Self.mountDepth(of: parent), shouldStop: shouldStop)
        var committed = false
        defer { if !committed { staged.map(discard) } }
        guard let before = location(of: folder, asked: parent), !FileProviderRules.deny(create: before) else {
            throw FileProviderFailure.denied
        }
        try checkpoint()
        for name in names {
            let code: Int32
            if let staged {
                code = staged.withUnsafeFileSystemRepresentation { from in
                    name.withCString { to in
                        guard let from else { return EINVAL }
                        return renameatx_np(AT_FDCWD, from, folder.fd, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
                    }
                }
            } else {
                code = name.withCString { mkdirat(folder.fd, $0, 0o755) == 0 ? 0 : errno }
            }
            guard code == 0 else {
                guard code == EEXIST else { throw Self.error(code) }
                continue
            }
            committed = true
            afterCommit()
            let placed = location(of: folder, asked: parent)
            guard let placed, !FileProviderRules.deny(create: placed) else {
                throw FileProviderFailure.Committed(error: FileProviderFailure.noSuchItem,
                                                    signals: Self.unique([parent, placed].compactMap { $0 }).filter { self.isInside($0) },
                                                    landed: Self.realPath(of: folder, name))
            }
            let url = try url(for: placed).appending(path: name, directoryHint: .notDirectory)
            return Outcome(entry: Entry(url: url, parent: placed), signals: Self.unique([placed, parent]))
        }
        throw POSIXError(.EEXIST)
    }

    private static func unique(_ identifiers: [Identifier]) -> [Identifier] {
        identifiers.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Where an entry of a held folder really is, for the log.
    private static func realPath(of folder: Folder, _ name: String) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(folder.fd, F_GETPATH, &buffer) != -1 else { return "?/\(name)" }
        return String(cString: buffer) + "/" + name
    }

    /// The kind behind an entry, following a link only while it stays inside the root.
    private func placedKind(of url: URL) -> Kind {
        let kind = Self.kind(at: url)
        guard kind == .link else { return kind }
        guard case .inside(let real) = placement(of: url), let target = try? self.url(for: real) else { return .missing }
        return Self.kind(at: target)
    }

    /// Compares an entry with incoming contents: kinds, names, sizes, then bytes.
    private func sameContents(_ entry: URL, _ incoming: URL, shouldStop: () -> Bool) throws -> Bool {
        var existing = entry
        if Self.kind(at: entry) == .link {
            guard case .inside(let real) = placement(of: entry) else { return false }
            existing = try url(for: real)
        }
        return try Self.same(existing, incoming, shouldStop: shouldStop)
    }

    private static func same(_ first: URL, _ second: URL, shouldStop: () -> Bool) throws -> Bool {
        if shouldStop() { throw FileProviderFailure.cancelled }
        let found = Self.kind(at: first)
        guard found == Self.kind(at: second) else { return false }
        switch found {
        case .file:
            return try sameBytes(first, second, shouldStop: shouldStop)
        case .directory:
            let names = try FileManager.default.contentsOfDirectory(atPath: first.path).sorted()
            guard names == (try FileManager.default.contentsOfDirectory(atPath: second.path).sorted()) else { return false }
            for name in names where !(try same(first.appendingPathComponent(name), second.appendingPathComponent(name),
                                              shouldStop: shouldStop)) {
                return false
            }
            return true
        case .link:
            return (try? FileManager.default.destinationOfSymbolicLink(atPath: first.path))
                == (try? FileManager.default.destinationOfSymbolicLink(atPath: second.path))
        case .missing, .other:
            return false
        }
    }

    private static func sameBytes(_ first: URL, _ second: URL, shouldStop: () -> Bool) throws -> Bool {
        func size(_ url: URL) -> UInt64? {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? UInt64
        }
        guard let one = size(first), one == size(second) else { return false }
        let left = try FileHandle(forReadingFrom: first), right = try FileHandle(forReadingFrom: second)
        defer {
            try? left.close()
            try? right.close()
        }
        while true {
            if shouldStop() { throw FileProviderFailure.cancelled }
            let chunk = try left.read(upToCount: 1 << 20) ?? Data()
            guard chunk == (try right.read(upToCount: 1 << 20) ?? Data()) else { return false }
            if chunk.isEmpty { return true }
        }
    }

    /// Where new contents go.
    private enum ContentTarget {
        /// The entry itself, under its new name and folder.
        case entry
        /// The file behind a link, in its own folder.
        case linked(Folder, String, Identifier)
    }

    /// New contents are staged before anything moves, so a refused rename leaves the file as
    /// it was, and a failed swap puts the rename back. Every step goes through held folders.
    func modify(_ identifier: Identifier,
                _ change: Change,
                checkpoint: () throws -> Void = {},
                shouldStop: () -> Bool = { false },
                afterCommit: () -> Void = {}) throws -> Outcome {
        let source = try url(for: identifier)
        let isDenied = { (id: Identifier) in
            FileProviderRules.deny(modify: id, fields: change.fields, destination: change.parent)
        }
        try refuse(isDenied(identifier))
        guard identifier != .rootContainer else { return Outcome(entry: try entry(for: identifier), signals: []) }
        let from = try folder(source.deletingLastPathComponent())
        let oldName = source.lastPathComponent
        let kind = Self.kind(of: oldName, in: from)
        guard kind != .missing else { throw FileProviderFailure.noSuchItem }
        try refuse(isDenied(FileProviderRules.child(named: oldName, in: from.placed)))

        let oldParent = FileProviderRules.parent(of: identifier)
        let moves = change.fields.contains(.parentItemIdentifier) && change.parent != oldParent
        let renames = change.fields.contains(.filename) && change.filename != oldName
        let askedParent = moves ? change.parent : oldParent
        if renames, !FileProviderRules.isSafeName(change.filename)
            || FileProviderRules.isHiddenName(change.filename, in: askedParent) {
            throw FileProviderFailure.invalidName
        }

        let to = moves ? try writableFolder(askedParent) : from
        let newName = renames ? change.filename : oldName
        // A rename in place keeps every link at its depth; a move to another folder does not.
        if moves, Self.holdsClimbingLink(source, inFolderAtDepth: Self.mountDepth(of: askedParent)) { throw FileProviderFailure.denied }

        let contents = change.fields.contains(.contents) ? change.contents : nil
        let target = try contents.map {
            try contentTarget(kind: kind, source: source, incoming: $0, isPackage: change.isPackage)
        }
        let staged = try contents.map { try stagedCopy(of: $0, placedAtDepth: Self.mountDepth(of: askedParent), shouldStop: shouldStop) }
        // After a swap the staged path holds the replaced contents, which go with it. Staged
        // contents that never went in go too. Nothing that was committed is ever discarded.
        defer { staged.map(discard) }
        // The place is checked before anything moves, so the path below is rare.
        guard let before = location(of: to, asked: askedParent),
              !(moves && FileProviderRules.deny(create: before)),
              !isDenied(FileProviderRules.child(named: newName, in: before)) else {
            throw FileProviderFailure.denied
        }
        try checkpoint()

        let moved = moves || renames
        if moved {
            do {
                try Self.rename(oldName, in: from, to: newName, in: to)
            } catch let error as POSIXError where error.code == .EEXIST {
                throw FileProviderFailure.collision
            }
        }
        // The reply and the signals name where the folders are now, not the paths that were
        // asked for. A rename that went through is never taken back: if the folder left the
        // tree or went into a protected one meanwhile, the entry stays where it landed, no
        // new contents follow it there, and the system is told to look again.
        if moved { afterCommit() }
        let sourceParent = location(of: from, asked: oldParent)
        let newParent = location(of: to, asked: askedParent)
        let insideParents = Self.unique([sourceParent, oldParent, newParent, askedParent].compactMap { $0 })
        guard let newParent, !(moves && FileProviderRules.deny(create: newParent)),
              !isDenied(FileProviderRules.child(named: newName, in: newParent)) else {
            throw FileProviderFailure.Committed(error: FileProviderFailure.noSuchItem,
                                                signals: moved ? insideParents.filter { self.isInside($0) } : [],
                                                landed: Self.realPath(of: to, newName))
        }
        let entry = Entry(url: try url(for: newParent).appending(path: newName, directoryHint: .notDirectory), parent: newParent)
        if let staged, let target {
            do {
                switch target {
                case .entry: try Self.swap(staged, into: to, named: newName)
                case .linked(let folder, let name, _): try Self.swap(staged, into: folder, named: name)
                }
            } catch {
                // The rename, if any, stands. The contents stay as they were.
                guard moved else { throw error }
                throw FileProviderFailure.Committed(error: error, signals: insideParents,
                                                    landed: Self.realPath(of: to, newName))
            }
        }
        guard moved || staged != nil else { return Outcome(entry: entry, signals: []) }
        var signals = Self.unique((sourceParent.map { FileProviderRules.signals(from: $0, to: newParent) } ?? [newParent])
                                  + [oldParent, askedParent])
        if case .linked(let folder, _, let real) = target,
           let targetParent = location(of: folder, asked: FileProviderRules.parent(of: real)) {
            // The file that changed is the link's target, listed in its own folder.
            if !signals.contains(targetParent) { signals.append(targetParent) }
        }
        return Outcome(entry: entry, signals: signals)
    }

    /// A link is written through, the same way `fetch` reads through it, so the edit reaches
    /// the file it was opened from. A folder takes new contents only as a package document,
    /// and only from a folder.
    private func contentTarget(kind: Kind, source: URL, incoming: URL, isPackage: Bool) throws -> ContentTarget {
        let incomingIsFolder = Self.kind(at: incoming) == .directory
        // A file takes a file, a package takes a package, and nothing swaps between the two.
        func accepts(_ kind: Kind) -> Bool {
            (kind == .file && !incomingIsFolder) || (kind == .directory && isPackage && incomingIsFolder)
        }
        guard kind == .link else {
            if accepts(kind) { return .entry }
            throw FileProviderFailure.denied
        }
        switch placement(of: source) {
        case .missing:
            throw FileProviderFailure.noSuchItem
        case .outside:
            throw FileProviderFailure.denied
        case .inside(let real):
            let realURL = try url(for: real)
            let folder = try folder(realURL.deletingLastPathComponent())
            let name = realURL.lastPathComponent
            let placed = FileProviderRules.child(named: name, in: folder.placed)
            let isReadOnly = FileProviderRules.deny(modify: placed, fields: .contents, destination: nil)
            guard !isReadOnly, accepts(Self.kind(of: name, in: folder)) else { throw FileProviderFailure.denied }
            return .linked(folder, name, placed)
        }
    }

    /// Removes the entry itself: a link goes, its target stays. A refusal names the entry so
    /// the system can put it back. A path already gone is success, wherever it was.
    ///
    /// A recursive delete stops between entries when `shouldStop` says so, leaving the folder
    /// with what is left. `checkpoint` runs right before the last, committing step.
    func delete(_ identifier: Identifier,
                recursive: Bool,
                checkpoint: () throws -> Void = {},
                shouldStop: () -> Bool = { false }) throws -> Outcome {
        let target = try url(for: identifier)
        let parent = FileProviderRules.parent(of: identifier)
        let gone = Outcome(entry: Entry(url: target, parent: parent), signals: [parent])
        guard Self.kind(at: target) != .missing else { return gone }

        let rejected = FileProviderFailure.DeletionRejected(
            entry: Entry(url: target, parent: parent, isRoot: identifier == .rootContainer))
        guard !FileProviderRules.deny(delete: identifier) else { throw rejected }
        let folder: Folder
        do {
            folder = try self.folder(target.deletingLastPathComponent())
        } catch {
            let error = error as NSError
            if error.domain == NSFileProviderErrorDomain, error.code == NSFileProviderError.noSuchItem.rawValue { return gone }
            throw rejected
        }
        let name = target.lastPathComponent
        guard !FileProviderRules.deny(delete: FileProviderRules.child(named: name, in: folder.placed)) else { throw rejected }
        try Self.remove(name, in: folder.fd, recursive: recursive, checkpoint: checkpoint, shouldStop: shouldStop)
        return gone
    }

    // MARK: Descriptor-bound steps

    /// Removes one entry of an open folder. A real folder is opened without following links
    /// and emptied through its own descriptor. Anything else, a link included, is unlinked
    /// itself: a folder the shell swaps for a link is never descended into.
    private static func remove(_ name: String,
                               in parent: Int32,
                               recursive: Bool,
                               checkpoint: () throws -> Void,
                               shouldStop: () -> Bool) throws {
        var info = stat()
        let found = name.withCString { fstatat(parent, $0, &info, AT_SYMLINK_NOFOLLOW) == 0 ? 0 : errno }
        guard found == 0 else {
            if found == ENOENT { return }
            throw error(found)
        }
        guard info.st_mode & S_IFMT == S_IFDIR else {
            try checkpoint()
            try unlinkEntry(name, in: parent, flags: 0)
            return
        }
        guard recursive else {
            // Nothing to walk, so nothing to open: a folder that can't be read still goes when empty.
            try checkpoint()
            try removeFolderEntry(name, in: parent)
            return
        }
        let (fd, code) = name.withCString { path -> (Int32, Int32) in
            let fd = openat(parent, path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            return (fd, fd >= 0 ? 0 : errno)
        }
        guard fd >= 0 else {
            switch code {
            case ENOENT:
                return
            case ENOTDIR, ELOOP:
                try checkpoint()
                try unlinkEntry(name, in: parent, flags: 0)
                return
            default:
                // Not readable, so not walkable. Empty, it can still go.
                try checkpoint()
                let removed = name.withCString { unlinkat(parent, $0, AT_REMOVEDIR) == 0 ? 0 : errno }
                if removed == 0 || removed == ENOENT { return }
                throw error(code)
            }
        }
        do {
            defer { close(fd) }
            if recursive {
                for child in try names(in: fd) {
                    if shouldStop() { throw FileProviderFailure.cancelled }
                    try remove(child, in: fd, recursive: true, checkpoint: {}, shouldStop: shouldStop)
                }
            }
        }
        try checkpoint()
        try removeFolderEntry(name, in: parent)
    }

    /// `rmdir` relative to the parent. A folder swapped for something else meanwhile: that
    /// entry goes, never what it points at.
    private static func removeFolderEntry(_ name: String, in parent: Int32) throws {
        let removed = name.withCString { unlinkat(parent, $0, AT_REMOVEDIR) == 0 ? 0 : errno }
        switch removed {
        case 0, ENOENT:
            return
        case ENOTEMPTY, EEXIST:
            throw FileProviderFailure.notEmpty
        case ENOTDIR:
            try unlinkEntry(name, in: parent, flags: 0)
        default:
            throw error(removed)
        }
    }

    private static func unlinkEntry(_ name: String, in parent: Int32, flags: Int32) throws {
        let code = name.withCString { unlinkat(parent, $0, flags) == 0 ? 0 : errno }
        guard code == 0 || code == ENOENT else { throw error(code) }
    }

    /// The names in an open folder, read from a duplicate of its descriptor.
    private static func names(in fd: Int32) throws -> [String] {
        let copy = dup(fd)
        guard copy >= 0 else { throw error(errno) }
        guard let directory = fdopendir(copy) else {
            let code = errno
            close(copy)
            throw error(code)
        }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(decoding: $0.prefix(length), as: UTF8.self) }
            if name != ".", name != ".." { names.append(name) }
        }
        return names
    }

    /// Removes an entry and all under it, by descriptor from its parent, never following a link.
    static func removeEntry(at url: URL) throws {
        let (parent, code) = openPath(url.deletingLastPathComponent(), O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard parent >= 0 else {
            if code == ENOENT || code == ENOTDIR { return }
            throw error(code)
        }
        defer { close(parent) }
        try remove(url.lastPathComponent, in: parent, recursive: true, checkpoint: {}, shouldStop: { false })
    }

    /// Moves an entry from outside the tree into one of its folders, never over anything.
    /// The folder is held and must really be the one named.
    func move(_ source: URL, into identifier: Identifier, named name: String) throws {
        let folder = try folder(try url(for: identifier))
        guard folder.placed == identifier else { throw FileProviderFailure.denied }
        let code = source.withUnsafeFileSystemRepresentation { from in
            name.withCString { to in
                guard let from else { return EINVAL }
                return renameatx_np(AT_FDCWD, from, folder.fd, to, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
        guard code == 0 else { throw Self.error(code) }
    }

    /// An exclusive rename between held folders. Some volumes refuse `a` to `A` because the
    /// name is taken by the entry itself; that case goes through a hidden name.
    static func rename(_ name: String, in from: Folder, to newName: String, in to: Folder) throws {
        let code = renameExclusive(name, in: from, to: newName, in: to)
        if code == 0 { return }
        guard code == EEXIST, from === to, isSameEntry(name, newName, in: from) else { throw error(code) }
        try renameThroughAside(name, to: newName, in: from)
    }

    private static func renameExclusive(_ name: String, in from: Folder, to newName: String, in to: Folder) -> Int32 {
        name.withCString { old in
            newName.withCString { new in
                renameatx_np(from.fd, old, to.fd, new, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
            }
        }
    }

    /// A case-only rename in two exclusive steps through a hidden name, so that a file written
    /// to the name in between is never replaced. Then the entry goes back to its old name, or
    /// beside it at a free ` (n)` name, and the rename fails with `EEXIST`.
    static func renameThroughAside(_ name: String, to newName: String, in folder: Folder,
                                   afterSteppingAside: () -> Void = {}) throws {
        let aside = ".senko-rename-\(UUID().uuidString)"
        let stepped = renameExclusive(name, in: folder, to: aside, in: folder)
        guard stepped == 0 else { throw error(stepped) }
        afterSteppingAside()
        let blocked = renameExclusive(aside, in: folder, to: newName, in: folder)
        if blocked == 0 { return }
        for attempt in 0..<attemptLimit {
            let back = renameExclusive(aside, in: folder, to: FileProviderRules.recoveredName(name, attempt: attempt), in: folder)
            if back != EEXIST { break }
        }
        throw error(blocked)
    }

    private static func isSameEntry(_ first: String, _ second: String, in folder: Folder) -> Bool {
        guard first.lowercased() == second.lowercased() else { return false }
        var one = stat(), two = stat()
        let found = first.withCString { fstatat(folder.fd, $0, &one, AT_SYMLINK_NOFOLLOW) } == 0
            && second.withCString { fstatat(folder.fd, $0, &two, AT_SYMLINK_NOFOLLOW) } == 0
        return found && one.st_dev == two.st_dev && one.st_ino == two.st_ino
    }

    /// Swaps staged contents in for an entry in one step, keeping the creation date,
    /// permissions and extended attributes of what it replaces, as `replaceItemAt` does. The
    /// old contents end up at the staged path.
    private static func swap(_ staged: URL, into folder: Folder, named name: String) throws {
        var old = stat()
        let found = name.withCString { fstatat(folder.fd, $0, &old, AT_SYMLINK_NOFOLLOW) == 0 ? 0 : errno }
        guard found == 0 else { throw error(found) }
        let oldFD = name.withCString { openat(folder.fd, $0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) }
        if oldFD >= 0 {
            let (newFD, _) = openPath(staged, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
            if newFD >= 0 {
                _ = fcopyfile(oldFD, newFD, nil, copyfile_flags_t(COPYFILE_XATTR))
                close(newFD)
            }
            close(oldFD)
        }
        let created = Date(timeIntervalSince1970: TimeInterval(old.st_birthtimespec.tv_sec)
                           + TimeInterval(old.st_birthtimespec.tv_nsec) / 1_000_000_000)
        try? FileManager.default.setAttributes([.creationDate: created, .posixPermissions: Int(old.st_mode & 0o7777)],
                                               ofItemAtPath: staged.path)
        let code = staged.withUnsafeFileSystemRepresentation { from in
            name.withCString { to in
                guard let from else { return EINVAL }
                return renameatx_np(AT_FDCWD, from, folder.fd, to, UInt32(RENAME_SWAP)) == 0 ? 0 : errno
            }
        }
        guard code == 0 else { throw error(code) }
    }

    // MARK: Copies

    private func stagedCopy(of contents: URL?, placedAtDepth depth: Int, shouldStop: () -> Bool) throws -> URL {
        try FileManager.default.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
        let staged = stagingFolder.appendingPathComponent(UUID().uuidString)
        if let contents {
            // Copied in, a link keeps its text at a new place: one that climbs or is absolute is refused.
            if Self.holdsClimbingLink(contents, inFolderAtDepth: depth) { throw FileProviderFailure.denied }
            try Self.copy(contents, to: staged, shouldStop: shouldStop)
        } else {
            do {
                try Data().write(to: staged, options: .withoutOverwriting)
            } catch {
                discard(staged)
                throw error
            }
        }
        return staged
    }

    private final class StopRequest {
        let shouldStop: () -> Bool
        /// The errno of the step that failed, before `copyfile` gives up.
        var failure: Int32 = 0
        init(_ shouldStop: @escaping () -> Bool) { self.shouldStop = shouldStop }
    }

    /// Runs a `copyfile` call with a status callback that stops when asked and never retries
    /// a failed step. `body` returns the call's status and errno.
    private static func runCopy(shouldStop: () -> Bool, _ body: (copyfile_state_t?) -> (Int32, Int32)) throws {
        try withoutActuallyEscaping(shouldStop) { shouldStop in
            let request = StopRequest(shouldStop)
            let state = copyfile_state_alloc()
            defer { copyfile_state_free(state) }
            let callback: copyfile_callback_t = { _, stage, _, _, _, context in
                guard let context else { return COPYFILE_QUIT }
                let request = Unmanaged<StopRequest>.fromOpaque(context).takeUnretainedValue()
                // At the error stage, CONTINUE means retry, which never ends on a full disk. After
                // a QUIT the enclosing step reports ECANCELED too, so keep the first errno only.
                guard stage != COPYFILE_ERR else {
                    if request.failure == 0 { request.failure = errno }
                    return COPYFILE_QUIT
                }
                return request.shouldStop() ? COPYFILE_QUIT : COPYFILE_CONTINUE
            }
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(request).toOpaque())
            let (status, code) = withExtendedLifetime(request) { body(state) }
            guard status != 0 else { return }
            let failure = error(request.failure != 0 ? request.failure : code)
            if failure.code == .ECANCELED || (request.failure == 0 && shouldStop()) { throw FileProviderFailure.cancelled }
            throw failure
        }
    }

    /// Clones when the volume can, which is instant. Otherwise copies, checking `shouldStop`
    /// as it goes. Never replaces anything at `destination`, and leaves nothing behind on
    /// failure. Links inside a folder are copied as links.
    static func copy(_ source: URL, to destination: URL, clone: Bool = true, shouldStop: () -> Bool = { false }) throws {
        if shouldStop() { throw FileProviderFailure.cancelled }
        var flags = copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_EXCL | COPYFILE_NOFOLLOW_SRC)
        if clone { flags |= copyfile_flags_t(COPYFILE_CLONE) }
        do {
            try runCopy(shouldStop: shouldStop) { state in
                source.withUnsafeFileSystemRepresentation { from in
                    destination.withUnsafeFileSystemRepresentation { to -> (Int32, Int32) in
                        guard let from, let to else { return (-1, EINVAL) }
                        let status = copyfile(from, to, state, flags)
                        return (status, errno)
                    }
                }
            }
        } catch {
            if (error as? POSIXError)?.code != .EEXIST { try? removeEntry(at: destination) }
            throw error
        }
    }

    /// Copies an open file to a new file, cloning when the volume can.
    static func copy(from source: Int32, to destination: URL, shouldStop: () -> Bool = { false }) throws {
        if shouldStop() { throw FileProviderFailure.cancelled }
        let cloned = destination.withUnsafeFileSystemRepresentation { path in
            path.map { fclonefileat(source, AT_FDCWD, $0, 0) } ?? -1
        }
        if cloned == 0 { return }
        let (target, code) = openPath(destination, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, mode: 0o600)
        guard target >= 0 else { throw error(code) }
        do {
            defer { close(target) }
            try runCopy(shouldStop: shouldStop) { state in
                let status = fcopyfile(source, target, state, copyfile_flags_t(COPYFILE_ALL))
                return (status, errno)
            }
        } catch {
            try? removeEntry(at: destination)
            throw error
        }
    }

    private func discard(_ staged: URL) {
        try? Self.removeEntry(at: staged)
    }

    // MARK: System calls

    private static func openPath(_ url: URL, _ flags: Int32, mode: mode_t = 0) -> (Int32, Int32) {
        url.withUnsafeFileSystemRepresentation { path -> (Int32, Int32) in
            guard let path else { return (-1, EINVAL) }
            let fd = open(path, flags, mode)
            return (fd, fd >= 0 ? 0 : errno)
        }
    }

    private static func error(_ code: Int32) -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
    }
}
#endif
