import Foundation

/// A refusal from `senko-publish`: the code the agent sees and a sentence it can act on.
/// `status` is the backend's HTTP status, 0 when the device refused before sending anything, or
/// `noReply` when a request went out and nothing came back.
struct PublishError: Error, Equatable, Sendable {
    let code: String
    let message: String
    var status = 0

    static let noReply = -1

    static let folderChanged = PublishError(
        code: "folder_changed",
        message: "The folder changed while it was being read. Wait until nothing is writing to it, then run the command again.")
}

/// An app folder read into memory, ready to send.
struct PublishPackage: Sendable {
    /// The manifest's name, else the folder's own name, cleaned to one plain line.
    let name: String
    /// `name` in a top-level `senko.app.json`, when that file parses as an object and has one.
    let manifestName: String?
    let files: [(path: String, data: Data)]
    let bytes: Int
    let skipped: [String]
}

/// Reads an app folder for publishing (rules: `src/shared/publish/README.md`, "Packing a folder").
///
/// The agent may still be writing to the folder, and it can put anything in it, including a link to a
/// file outside the chat. So every entry is opened relative to the folder's own descriptor and links
/// are never followed, and the folder is listed again after reading: any difference refuses the pack.
enum PublishPacker {
    static let maxBytes = 20_000_000
    static let maxFiles = 1_000
    static let maxNameLength = 80

    private struct Entry: Equatable {
        let path: String
        let size: Int64
        let seconds: Int
        let nanoseconds: Int

        init(path: String, _ info: stat) {
            self.path = path
            size = Int64(info.st_size)
            seconds = Int(info.st_mtimespec.tv_sec)
            nanoseconds = Int(info.st_mtimespec.tv_nsec)
        }
    }

    private struct Listing: Equatable {
        var files: [Entry] = []
        var skipped: [String] = []
    }

    /// Packs the folder at `folder`, which must itself be a real folder, not a link.
    /// `afterListing` runs between listing and reading; tests change the folder there.
    static func pack(folder: URL, fallbackName: String? = nil, afterListing: () -> Void = {}) throws -> PublishPackage {
        let root = open(folder.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else {
            throw PublishError(code: "usage", message: "There is no folder at that path.")
        }
        defer { close(root) }
        return try pack(directory: root, fallbackName: fallbackName ?? folder.lastPathComponent, afterListing: afterListing)
    }

    /// Packs the folder open at `directory`. The caller found it without following a link and keeps
    /// it open, so what is read is the folder that was checked, whatever happens to its path meanwhile.
    static func pack(directory root: Int32, fallbackName: String, afterListing: () -> Void = {}) throws -> PublishPackage {
        let listing = try list(root)
        guard listing.files.contains(where: { $0.path == "index.html" }) else {
            throw PublishError(code: "missing_index", message: "The folder needs an index.html at its top level.")
        }
        guard listing.files.count <= maxFiles else { throw tooManyFiles }
        let total = listing.files.reduce(Int64(0)) { $0 + $1.size }
        guard total <= Int64(maxBytes) else {
            throw PublishError(code: "too_large", message: "An app can be at most \(maxBytes) bytes. This folder has \(total).")
        }

        afterListing()
        var files: [(path: String, data: Data)] = []
        files.reserveCapacity(listing.files.count)
        for entry in listing.files { files.append((entry.path, try read(root, entry))) }
        // Each file matched its listing when it was read. A second listing also catches files that
        // were added, removed or rewritten while the others were being read.
        guard try list(root) == listing else { throw PublishError.folderChanged }

        let manifest = files.first { $0.path == "senko.app.json" }.flatMap { manifestName($0.data) }
        // Enough to tell the person what was left out; a .git folder would otherwise list thousands.
        return PublishPackage(name: manifest ?? cleanName(fallbackName) ?? defaultName, manifestName: manifest,
                              files: files, bytes: Int(total), skipped: Array(listing.skipped.prefix(skippedLimit)))
    }

    static let skippedLimit = 100
    static let defaultName = "App"

    /// A name as one plain line: white space runs become one space, control and invisible formatting
    /// characters go (they could hide or reorder what the sheet shows), the ends are trimmed, it is
    /// cut to 80 Unicode scalars, which is how the backend counts, and trimmed again. Nil when
    /// nothing is left.
    static func cleanName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var cleaned = String.UnicodeScalarView()
        var space = false
        for scalar in raw.unicodeScalars {
            // White space first: a line break or tab is also a control character, and separates words.
            if scalar.properties.isWhitespace {
                space = true
                continue
            }
            let category = scalar.properties.generalCategory
            if category == .control || category == .format { continue }
            if space, !cleaned.isEmpty { cleaned.append(" ") }
            space = false
            cleaned.append(scalar)
        }
        var cut = String.UnicodeScalarView()
        cut.append(contentsOf: cleaned.prefix(maxNameLength))
        // The cut can land right after a word, leaving the space that followed it.
        if cut.last == " " { cut.removeLast() }
        return cut.isEmpty ? nil : String(cut)
    }

    /// A path as the sheet shows it: without characters that could hide or reorder what is read.
    static func withoutInvisibles(_ text: String) -> String {
        var shown = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            let category = scalar.properties.generalCategory
            if category != .control && category != .format { shown.append(scalar) }
        }
        return String(shown)
    }

    private static var tooManyFiles: PublishError {
        PublishError(code: "too_many_files", message: "An app can have at most \(maxFiles) files.")
    }

    private static func manifestName(_ data: Data) -> String? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return cleanName(object["name"] as? String)
    }

    /// Paths in code point order, the same on every platform.
    private static func ordered(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.lexicographicallyPrecedes(rhs.utf8)
    }

    private static func list(_ root: Int32) throws -> Listing {
        var listing = Listing()
        // Folders still to list, by their path below the root. Each is opened, listed and closed
        // before the next, so a tree of any depth needs two descriptors, not one per level.
        var waiting: [(parts: [String], hidden: Bool)] = [([], false)]
        // The top level is listed first, so a folder with too many files still knows whether it has
        // an index.html; after that there is no point walking the rest of a huge tree.
        while let next = waiting.popLast(), listing.files.count <= maxFiles {
            let directory = try openDirectory(root, next.parts)
            // The stream owns the descriptor from here and closes it.
            guard let stream = fdopendir(directory) else {
                close(directory)
                throw PublishError.folderChanged
            }
            defer { closedir(stream) }
            var names: [String] = []
            while let entry = readdir(stream) {
                let name = withUnsafePointer(to: &entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) }
                }
                if name != "." && name != ".." { names.append(name) }
            }
            for name in names {
                let parts = next.parts + [name]
                var info = stat()
                guard fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw PublishError.folderChanged }
                let isHidden = next.hidden || name.hasPrefix(".")
                switch info.st_mode & S_IFMT {
                case S_IFDIR:
                    waiting.append((parts, isHidden))
                case S_IFREG where !isHidden:
                    listing.files.append(Entry(path: parts.joined(separator: "/"), info))
                default:
                    // Links, hidden files and anything that is not a plain file.
                    listing.skipped.append(parts.joined(separator: "/"))
                }
            }
        }
        listing.files.sort { ordered($0.path, $1.path) }
        listing.skipped.sort(by: ordered)
        return listing
    }

    /// Opens the folder `parts` below `root`, one level at a time and never through a link. Each
    /// level is closed as soon as the next is open. The caller closes the result.
    private static func openDirectory(_ root: Int32, _ parts: [String]) throws -> Int32 {
        // Opened afresh rather than duplicated: a duplicate shares its read position, so a second
        // listing of the same folder would start at the end and see nothing.
        var current = openat(root, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard current >= 0 else { throw PublishError.folderChanged }
        for part in parts {
            let next = openat(current, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(current)
            guard next >= 0 else { throw PublishError.folderChanged }
            current = next
        }
        return current
    }

    private static func read(_ root: Int32, _ entry: Entry) throws -> Data {
        let parts = entry.path.split(separator: "/").map(String.init)
        let directory = try openDirectory(root, Array(parts.dropLast()))
        defer { close(directory) }
        // Non-blocking, so a file swapped for a pipe fails the check below instead of waiting forever.
        let file = openat(directory, parts[parts.count - 1], O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard file >= 0 else { throw PublishError.folderChanged }
        defer { close(file) }

        var before = stat()
        guard fstat(file, &before) == 0, before.st_mode & S_IFMT == S_IFREG,
              Entry(path: entry.path, before) == entry else { throw PublishError.folderChanged }

        // One byte more than listed is asked for, so a file that grew is noticed.
        let wanted = Int(entry.size) + 1
        var data = Data(count: wanted)
        var filled = 0
        while filled < wanted {
            let count = data.withUnsafeMutableBytes { buffer in
                Darwin.read(file, buffer.baseAddress!.advanced(by: filled), wanted - filled)
            }
            if count > 0 { filled += count }
            else if count < 0 && errno == EINTR { continue }
            else if count == 0 { break }
            else { throw PublishError.folderChanged }
        }
        var after = stat()
        guard filled == Int(entry.size), fstat(file, &after) == 0,
              Entry(path: entry.path, after) == entry else { throw PublishError.folderChanged }
        data.count = filled
        return data
    }
}
