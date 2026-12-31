import Foundation
import Darwin
import CryptoKit

/// Synchronous IO, used exclusively inside ImagesCoordinator's serialized worker.
/// The editable .pcraft file is canonical; the hidden metadata file is a recoverable cache.
/// App-owned path components are opened relative to an already-open directory,
/// without following links. User-visible names never participate in paths.
struct ImagesStore: Sendable {
    struct Record: Codable, Sendable {
        var format = 1
        let id: ImagesProjectID
        var title: String
        var modified: Date
        var native: Data
        var thumbnail: Data
        var fingerprint: String? = nil
    }
    enum Fault: Sendable { case none, beforeReplace }
    let root: URL
    /// Only an OS-granted container may be used as an anchor. Never derive this
    /// from a project, import, export, or other caller-supplied path.
    var trustedContainer: URL? = nil
    var fault: Fault = .none
    private static let maximumBytes = 128 * 1024 * 1024
    private static let maximumTitle = 120

    static func applicationRoot() -> URL {
        let base = AIChatViewModel.senkoSharedPersistentDir
        #if DEBUG
        if let value = UserDefaults.standard.string(forKey: "imagesTestFolder"),
           let id = UUID(uuidString: value) {
            return base.appendingPathComponent("ImagesTests").appendingPathComponent(id.uuidString)
        }
        #endif
        return base.appendingPathComponent("Images", isDirectory:true)
    }

    static func applicationStore() -> Self {
        Self(root: applicationRoot(), trustedContainer: SenkoPaths.containerRoot)
    }

    static func title(_ input: String) throws -> String {
        let title = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= maximumTitle,
              !title.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw ImagesFailure.invalidName
        }
        return title
    }

    /// A title no project in `taken` has: `base`, else "base 2", "base 3"… Every picture from Photos arrives as
    /// "Photo", and a library of rows with one name tells nothing apart. The base gives way to the number at the limit.
    static func uniqueTitle(_ base: String, taken: some Sequence<String>) -> String {
        let taken = Set(taken)
        var title = base, number = 1
        while taken.contains(title) {
            number += 1
            let suffix = " \(number)"
            title = String(base.prefix(maximumTitle - suffix.count)) + suffix
        }
        return title
    }

    func load(_ id: ImagesProjectID) throws -> Record {
        try directory { fd in try read(id, in: fd) }
    }

    func list() throws -> ImagesLibraryListing {
        try directory { fd in
            let duplicate = dup(fd)
            guard duplicate >= 0, let stream = fdopendir(duplicate) else {
                if duplicate >= 0 { Darwin.close(duplicate) }
                throw failure()
            }
            defer { closedir(stream) }
            var result = ImagesLibraryListing()
            var seen = Set<UUID>()
            while let entry = readdir(stream) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) }
                }
                guard name.hasSuffix(".pcraft"), let uuid = UUID(uuidString:String(name.dropLast(7))), seen.insert(uuid).inserted else { continue }
                do {
                    let item = try read(ImagesProjectID(uuid), in: fd)
                    result.projects.append(.init(id: item.id, title: item.title, modified: item.modified, thumbnail: item.thumbnail))
                } catch { result.unreadableCount += 1 }
            }
            result.projects.sort { $0.modified > $1.modified }
            return result
        }
    }

    func write(_ record: Record) throws {
        guard !record.native.isEmpty, record.native.count <= Self.maximumBytes else { throw ImagesFailure.storage("Project is too large.") }
        try directory { fd in
            try replace(record.native, name:filename(record.id), in:fd)
            var metadata = record
            metadata.format = 2
            metadata.fingerprint = Self.fingerprint(record.native)
            metadata.native = Data()
            // The project has committed. A cache failure must not report a failed
            // save or leave a dirty session after the canonical bytes changed.
            if let bytes = try? JSONEncoder().encode(metadata) {
                try? replace(bytes, name:metadataName(record.id), in:fd, injectingFault:false)
            }
        }
    }
    /// Refresh derived metadata without rewriting the canonical editable file.
    func cache(_ record: Record) throws {
        try directory { fd in
            let native = try readBytes(filename(record.id), in:fd, maximum:Self.maximumBytes)
            guard Self.fingerprint(native) == Self.fingerprint(record.native) else { throw ImagesFailure.stale }
            var metadata = record
            metadata.format = 2
            metadata.fingerprint = Self.fingerprint(native)
            metadata.native = Data()
            try replace(JSONEncoder().encode(metadata), name:metadataName(record.id), in:fd, injectingFault:false)
        }
    }
    private func replace(_ bytes: Data, name destination: String, in fd: Int32, injectingFault: Bool = true) throws {
        try checkFile(destination, in:fd, allowMissing:true)
        let temporary = UUID().uuidString + ".pending"
        let output = openat(fd, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard output >= 0 else { throw failure() }
        defer { Darwin.close(output); unlinkat(fd, temporary, 0) }
        try bytes.withUnsafeBytes { buffer in
            var position = 0
            while position < buffer.count {
                let count = Darwin.write(output, buffer.baseAddress!.advanced(by:position), buffer.count-position)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw failure() }
                position += count
            }
        }
        guard fsync(output) == 0 else { throw failure() }
        if injectingFault && fault == .beforeReplace { throw ImagesFailure.storage("Injected replacement failure") }
        try checkFile(destination, in:fd, allowMissing:true)
        guard renameat(fd, temporary, fd, destination) == 0 else { throw failure() }
        _ = fsync(fd)
    }
    static func fingerprint(_ bytes: Data) -> String { SHA256.hash(data:bytes).map { String(format:"%02x", $0) }.joined() }
    func projectURL(_ id: ImagesProjectID) -> URL { root.appendingPathComponent(filename(id)) }
    func projectID(for url: URL) throws -> ImagesProjectID {
        guard url.deletingLastPathComponent().standardizedFileURL == root.standardizedFileURL,
              url.pathExtension.lowercased() == "pcraft", let id = UUID(uuidString:url.deletingPathExtension().lastPathComponent) else { throw ImagesFailure.invalidPath }
        return ImagesProjectID(id)
    }

    /// A copy of the saved project under a new id, titled "‹title› copy". The original's files aren't touched.
    @discardableResult func duplicate(_ id: ImagesProjectID) throws -> ImagesProjectID {
        let original = try load(id), copy = ImagesProjectID(), suffix = " copy"
        try write(Record(id: copy, title: Self.title(original.title.prefix(Self.maximumTitle - suffix.count) + suffix), modified: Date(),
                         native: original.native, thumbnail: original.thumbnail))
        return copy
    }

    func delete(_ id: ImagesProjectID) throws {
        try directory { fd in
            try checkFile(filename(id), in: fd)
            guard unlinkat(fd, filename(id), 0) == 0 else { throw failure() }
            if (try? checkFile(metadataName(id), in:fd)) != nil { _ = unlinkat(fd, metadataName(id), 0) }
        }
    }

    /// Agent/file-system input. Bounded and no-follow, including parent directories.
    /// Native picker grants use ImagesImportedImage.readPickedFile instead.
    static func readSource(_ url: URL) throws -> Data {
        let store = Self(root: url.deletingLastPathComponent())
        return try store.directory(create: false) { fd in
            try store.readBytes(url.lastPathComponent, in: fd, maximum: Self.maximumBytes)
        }
    }
    static func writeExport(_ bytes: Data, to url: URL) throws {
        let store = Self(root:url.deletingLastPathComponent())
        let name = url.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0"), bytes.count <= maximumBytes else { throw ImagesFailure.invalidPath }
        try store.directory(create:false) { fd in try store.replace(bytes, name:name, in:fd) }
    }

    private func filename(_ id: ImagesProjectID) -> String { id.rawValue.uuidString + ".pcraft" }
    private func metadataName(_ id: ImagesProjectID) -> String { "." + id.rawValue.uuidString + ".images" }
    private func read(_ id: ImagesProjectID, in fd: Int32) throws -> Record {
        let native = try readBytes(filename(id), in:fd, maximum:Self.maximumBytes)
        if let data = try? readBytes(metadataName(id), in:fd, maximum:2 * 1024 * 1024),
           var record = try? JSONDecoder().decode(Record.self, from:data), record.format == 2, record.id == id,
           record.fingerprint == Self.fingerprint(native), (try? Self.title(record.title)) == record.title {
            record.native = native
            return record
        }
        // A user or agent can put a native file into shared Files without a cache.
        // Derive its title from the canonical document; never trust stale metadata.
        let engine = try PhotoCraftSession(bytes:native, native:true)
        defer { try? engine.close() }
        let document = try JSONDecoder().decode(ImagesDocument.self, from:engine.inspect().bytes)
        return Record(id:id, title:try Self.title(document.name), modified:Date(), native:native, thumbnail:Data())
    }
    private func readBytes(_ name: String, in fd: Int32, maximum: Int) throws -> Data {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { throw ImagesFailure.invalidPath }
        let input = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard input >= 0 else { throw failure() }
        defer { Darwin.close(input) }
        var info = stat()
        guard fstat(input, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_nlink == 1, info.st_size >= 0, info.st_size <= maximum else { throw ImagesFailure.invalidPath }
        var bytes = Data(count: Int(info.st_size))
        try bytes.withUnsafeMutableBytes { buffer in
            var position = 0
            while position < buffer.count {
                let count = Darwin.read(input, buffer.baseAddress!.advanced(by: position), buffer.count - position)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { throw ImagesFailure.corrupt }
                position += count
            }
        }
        return bytes
    }
    private func checkFile(_ name: String, in fd: Int32, allowMissing: Bool = false) throws {
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) != 0 {
            if allowMissing && errno == ENOENT { return }
            throw failure()
        }
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_nlink == 1 else { throw ImagesFailure.invalidPath }
    }
    private func directory<T>(create: Bool = true, _ body: (Int32) throws -> T) throws -> T {
        guard root.isFileURL, root.path.hasPrefix("/"), !root.path.contains("\0") else { throw ImagesFailure.invalidPath }
        // Inspect the encoded URL as well: Foundation can standardize a path when
        // producing filesystem representations. Never permit encoded dot segments.
        let encoded = URLComponents(url: root, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        let supplied = encoded.removingPercentEncoding ?? encoded
        let suppliedParts = supplied.split(separator: "/", omittingEmptySubsequences: true)
        guard !suppliedParts.contains(".."), !suppliedParts.contains("."), !supplied.contains("\0") else {
            throw ImagesFailure.invalidPath
        }
        var components = root.path.split(separator: "/", omittingEmptySubsequences: true)
        guard !components.contains(".."), !components.contains(".") else { throw ImagesFailure.invalidPath }
        let anchor: String
        if let trustedContainer {
            let parents = trustedContainer.path.split(separator: "/", omittingEmptySubsequences: true)
            guard trustedContainer.isFileURL, !parents.isEmpty,
                  components.starts(with: parents) else { throw ImagesFailure.invalidPath }
            anchor = trustedContainer.path
            components = Array(components.dropFirst(parents.count))
        } else {
            anchor = "/"
        }
        // iOS grants access to the container, not read access to its ancestors.
        // Open that OS-provided anchor directly (allowing the system /var alias),
        // then retain no-follow checks for every app-owned component below it.
        var fd = open(anchor, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw failure() }
        defer { Darwin.close(fd) }
        for component in components {
            let name = String(component)
            var next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0 && errno == ENOENT && create {
                guard mkdirat(fd, name, 0o700) == 0 || errno == EEXIST else { throw failure() }
                next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            guard next >= 0 else { throw ImagesFailure.invalidPath }
            Darwin.close(fd)
            fd = next
        }
        return try body(fd)
    }
    private func failure() -> ImagesFailure { .storage(String(cString: strerror(errno))) }
}
