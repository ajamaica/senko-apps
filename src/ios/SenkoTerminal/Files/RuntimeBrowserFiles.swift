import Foundation

/// A failure the file browser shows to the user. The message is already localized.
struct FileBrowserError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }

    static var targetExists: FileBrowserError { .init(message: AppLocalized("An item with this name is already there.")) }
    static var intoItself: FileBrowserError { .init(message: AppLocalized("A folder can't go inside itself.")) }
    static func commandFailed(_ code: Int32) -> FileBrowserError {
        .init(message: String(format: AppLocalized("The file operation failed (%lld)."), Int64(code)))
    }
}

/// The guest (runtime) side of the file browser, addressed by `senko-runtime:///<guest path>`
/// URLs. These URLs are never handed to host file APIs. Every member blocks, so callers run
/// them off the main thread.
///
/// A browser opened from a chat uses `senko-runtime://<chat id>/<guest path>`: the chat's own
/// folders (`/var/senko/workspace`, `attachments`, `offloads`, `browser`) are only mounted
/// when the runtime is opened for that chat, so every operation carries the id along.
enum RuntimeBrowserFiles {
    static let scheme = "senko-runtime"
    static let root = URL(string: "senko-runtime:///")!

    /// The guest root as seen from one chat, or the plain root without one.
    static func root(chat: String?) -> URL {
        guard let chat, !chat.isEmpty, let url = URL(string: scheme + "://" + chat + "/"), url.host == chat else {
            return root
        }
        return url
    }

    /// The chat a guest URL belongs to, nil for the plain root.
    static func chat(of url: URL) -> String? {
        guard isGuest(url), let host = url.host, !host.isEmpty else { return nil }
        return host
    }

    /// Guest shell commands give up after this long.
    static let commandTimeout: TimeInterval = 120

    /// Import limits (§8.8).
    static let importMaxDepth = 64
    static let importMaxEntries = 16_384
    static let importMaxBytes: Int64 = 512 << 20

    static func isGuest(_ url: URL) -> Bool { url.scheme == scheme }

    /// The guest path a virtual URL names, always absolute and without a trailing slash.
    static func guestPath(_ url: URL) -> String {
        let path = url.path
        guard !path.isEmpty, path != "/" else { return "/" }
        let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
        return trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
    }

    static func url(forGuestPath path: String, chat: String? = nil) -> URL {
        let relative = path.split(separator: "/").joined(separator: "/")
        let base = root(chat: chat)
        return relative.isEmpty ? base : base.appendingPathComponent(relative)
    }

    /// POSIX single-quoting for one shell word.
    static func quote(_ word: String) -> String {
        "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Runs a guest shell command. Throws on a non-zero exit, with stderr as the message.
    @discardableResult
    static func command(_ command: String, chat: String? = nil) throws -> String {
        let result = ShellExecutor.executeCommandSync(command, timeout: commandTimeout, sessionID: chat, lineCallback: nil)
        guard result.exitCode == 0 else {
            let message = result.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.isEmpty { throw FileBrowserError.commandFailed(result.exitCode) }
            throw FileBrowserError(message: message)
        }
        return result.output
    }

    // MARK: Listing

    static func list(_ directory: URL) throws -> [FileItem] {
        let path = guestPath(directory)
        return try SandboxKernel.shared.withFiles(sessionID: chat(of: directory)) { files in
            try files.list(path).compactMap { info -> FileItem? in
                let name = (info.path as NSString).lastPathComponent
                guard !name.isEmpty, name != ".", name != ".." else { return nil }
                let isLink = info.mode & 0o170000 == 0o120000
                // A link shows its target's kind, size and date; a dangling link stays a plain entry.
                let target = isLink ? (try? files.stat(path == "/" ? "/" + name : path + "/" + name, follow: true)) : nil
                let shown = target ?? info
                return FileItem(url: directory.appendingPathComponent(name), name: name,
                                directory: shown.isDirectory && (target != nil || !isLink), symlink: isLink,
                                size: Int64(clamping: shown.size), modified: date(shown.modified),
                                targetName: target.map { ($0.path as NSString).lastPathComponent })
            }
        }
    }

    /// Seconds + nanoseconds from the runtime. Missing or malformed values read as no date.
    static func date(_ parts: [UInt64]) -> Date? {
        guard let seconds = parts.first, seconds <= UInt64(Int64.max / 2) else { return nil }
        let nanos = parts.count > 1 ? min(parts[1], 999_999_999) : 0
        return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanos) / 1_000_000_000)
    }

    /// True when anything (including a dangling link) has this guest path.
    static func exists(_ path: String, chat: String? = nil) throws -> Bool {
        try SandboxKernel.shared.withFiles(sessionID: chat) { files in (try? files.stat(path, follow: false)) != nil }
    }

    // MARK: Staging for preview and share

    /// Copies a guest file to `tmp/runtime-export-<uuid>/<name>` and returns the copy. A link's
    /// copy takes its target's name, so previews and shares see the real file type. Host items
    /// are returned unchanged.
    static func preview(_ item: FileItem) throws -> FileItem {
        guard isGuest(item.url) else { return item }
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("runtime-export-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appendingPathComponent(item.targetName)
        do {
            try SandboxKernel.shared.withFiles(sessionID: chat(of: item.url)) { files in
                let source = try files.path(guestPath(item.url))
                try FileManager.default.copyItem(at: source, to: destination)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return FileItem(url: destination, name: item.name, directory: item.isDirectory, symlink: false,
                        size: item.size, modified: item.modified, targetName: item.targetName)
    }

    // MARK: Changes

    /// Recursive delete. A link is removed, never its target.
    static func delete(_ url: URL) throws {
        try command("rm -rf -- " + quote(guestPath(url)), chat: chat(of: url))
    }

    /// Never overwrites; copies keep attributes and links. A collision found at the last moment
    /// fails like any other existing target, and a copy that loses it leaves nothing behind.
    static func transfer(_ source: URL, into folder: URL, move: Bool) throws {
        // Both ends come from one browser, so they share its chat.
        let session = chat(of: source) ?? chat(of: folder)
        let from = guestPath(source)
        let to = guestPath(folder.appendingPathComponent(source.lastPathComponent))
        if FileBrowserPaths.isSameOrInside(guestPath(folder), from) { throw FileBrowserError.intoItself }
        if try isInsideItself(guestPath(folder), source: from, chat: session) { throw FileBrowserError.intoItself }
        if try exists(to, chat: session) { throw FileBrowserError.targetExists }
        if move, try renameIntoPlace(from, to: to, chat: session) { return }
        let parent = (to as NSString).deletingLastPathComponent
        let staging = FileBrowserPaths.join([parent, ".senko-transfer-" + UUID().uuidString])
        do {
            try command("cp -a -- " + quote(from) + " " + quote(staging), chat: session)
            guard try renameIntoPlace(staging, to: to, chat: session) else { throw FileBrowserError.commandFailed(18) }
        } catch {
            try? command("rm -rf -- " + quote(staging), chat: session)
            throw error
        }
        if move { try command("rm -rf -- " + quote(from), chat: session) }
    }

    /// Link-aware form of the into-itself check: both paths are compared as the runtime resolves them.
    private static func isInsideItself(_ folder: String, source: String, chat: String?) throws -> Bool {
        try SandboxKernel.shared.withFiles(sessionID: chat) { files in
            let destination = try files.stat(folder, follow: true).path
            return FileBrowserPaths.isSameOrInside(destination, try files.stat(source, follow: false).path)
        }
    }

    /// False when the two paths are on different mounts, so the caller has to copy.
    private static func renameIntoPlace(_ old: String, to new: String, chat: String?) throws -> Bool {
        do {
            try SandboxKernel.shared.withFiles(sessionID: chat, writing: true) { files in try files.renameExclusive(old, to: new) }
            return true
        } catch RustRuntimeFiles.RenameRefusal.targetExists {
            throw FileBrowserError.targetExists
        } catch RustRuntimeFiles.RenameRefusal.crossesMount {
            return false
        }
    }

    // MARK: Import

    private struct ImportPlan {
        var folders: [String] = []
        var files: [(URL, String)] = []
    }

    /// Imports a host file or folder to the guest path `target`. Refuses links, special files
    /// and oversized trees, and never replaces anything at `target`. The copy is built in a
    /// hidden staging folder next to the target and renamed into place, so a failure never
    /// leaves a partial import visible.
    static func importFile(_ source: URL, to target: String, chat: String? = nil) throws {
        try importFile(source, to: target, chat: chat, beforePublishing: { _ in })
    }

    /// `beforePublishing` runs once the staged copy is built, which is where a test plays the
    /// guest task that creates the target.
    static func importFile(_ source: URL, to target: String, chat: String? = nil,
                           beforePublishing: (RustRuntimeFiles) throws -> Void) throws {
        let plan = try planImport(source)
        let parent = (target as NSString).deletingLastPathComponent
        let staging = (parent.isEmpty ? "/" : parent).appending(parent.hasSuffix("/") ? "" : "/")
            + ".senko-import-" + UUID().uuidString
        try SandboxKernel.shared.withFiles(sessionID: chat, writing: true) { files in
            if (try? files.stat(target, follow: false)) != nil { throw FileBrowserError.targetExists }
            do {
                try stage(plan, at: staging, sourceIsFolder: !plan.folders.isEmpty, files: files)
                try beforePublishing(files)
                try files.commit()
                try files.renameExclusive(staging, to: target)
            } catch RustRuntimeFiles.RenameRefusal.targetExists {
                removeTree(staging, files: files)
                throw FileBrowserError.targetExists
            } catch {
                removeTree(staging, files: files)
                throw error
            }
        }
    }

    /// A folder is checked out once (one grant for the whole tree) and filled on the host side.
    private static func stage(_ plan: ImportPlan, at staging: String, sourceIsFolder: Bool,
                              files: RustRuntimeFiles) throws {
        let fm = FileManager.default
        guard sourceIsFolder else {
            guard let (host, _) = plan.files.first else { return }
            let destination = try files.path(staging, writing: true)
            try? fm.removeItem(at: destination)
            return try fm.copyItem(at: host, to: destination)
        }
        try files.mkdir(staging)
        let folder = try files.path(staging, writing: true)
        for relative in plan.folders where !relative.isEmpty {
            try fm.createDirectory(at: folder.appendingPathComponent(relative), withIntermediateDirectories: true)
        }
        for (host, relative) in plan.files {
            try fm.copyItem(at: host, to: folder.appendingPathComponent(relative))
        }
    }

    /// Walks the source without following links and enforces the limits.
    private static func planImport(_ source: URL) throws -> ImportPlan {
        var plan = ImportPlan()
        var entries = 0
        var bytes: Int64 = 0
        func visit(_ url: URL, relative: String, depth: Int) throws {
            guard depth <= importMaxDepth else {
                throw FileBrowserError(message: AppLocalized("Folders are nested too deeply to import."))
            }
            entries += 1
            guard entries <= importMaxEntries else {
                throw FileBrowserError(message: AppLocalized("There are too many items to import."))
            }
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            switch attributes[.type] as? FileAttributeType {
            case .typeDirectory?:
                plan.folders.append(relative)
                let names = try FileManager.default.contentsOfDirectory(atPath: url.path).sorted()
                for name in names {
                    try visit(url.appendingPathComponent(name), relative: relative.isEmpty ? name : relative + "/" + name,
                              depth: depth + 1)
                }
            case .typeRegular?:
                bytes += (attributes[.size] as? NSNumber)?.int64Value ?? 0
                guard bytes <= importMaxBytes else {
                    throw FileBrowserError(message: AppLocalized("The files are larger than 512 MB."))
                }
                plan.files.append((url, relative))
            default:
                throw FileBrowserError(message: AppLocalized("Links and special files can't be imported."))
            }
        }
        try visit(source, relative: "", depth: 0)
        return plan
    }

    /// Best-effort recursive removal through the file API (no shell: the caller holds the runtime).
    private static func removeTree(_ path: String, files: RustRuntimeFiles) {
        guard let info = try? files.stat(path, follow: false) else { return }
        if info.isDirectory {
            for child in (try? files.list(path)) ?? [] {
                removeTree(path + "/" + (child.path as NSString).lastPathComponent, files: files)
            }
            try? files.remove(path, directory: true)
        } else {
            try? files.remove(path)
        }
    }
}

/// Path rules shared by the guest and host sides.
enum FileBrowserPaths {
    /// True when `candidate` is `folder` or lies inside it (string comparison of absolute paths).
    static func isSameOrInside(_ candidate: String, _ folder: String) -> Bool {
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        let path = candidate.hasSuffix("/") && candidate.count > 1 ? String(candidate.dropLast()) : candidate
        return path == base || path.hasPrefix(base + "/") || base.isEmpty
    }

    /// Joins path parts with single slashes.
    static func join(_ parts: [String]) -> String {
        var out = ""
        for part in parts where !part.isEmpty {
            if out.isEmpty { out = part; continue }
            let left = out.hasSuffix("/") ? String(out.dropLast()) : out
            let right = part.hasPrefix("/") ? String(part.dropFirst()) : part
            out = right.isEmpty ? left : left + "/" + right
            if out.isEmpty { out = "/" }
        }
        return out
    }
}
