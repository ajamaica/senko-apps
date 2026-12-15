import Darwin
import Foundation
import Combine
import AVFoundation
import os

@MainActor
final class SenkoOpenURLBroker: ObservableObject {
    static let shared = SenkoOpenURLBroker()
    /// An address to open, and whether it came from a record a guest program
    /// printed rather than from a tap. One value, so every subscriber sees the
    /// origin the address was offered with, whoever consumes it first.
    struct Offer: Equatable {
        let url: URL
        /// The chat or terminal whose guest printed the record; nil for a tap.
        let recordScope: String?
        var isRecord: Bool { recordScope != nil }

        init(url: URL, recordScope: String?) { self.url = url; self.recordScope = recordScope }
        init(url: URL, isRecord: Bool) { self.init(url: url, recordScope: isRecord ? SenkoOpenURLBroker.unscoped : nil) }
    }

    @Published private(set) var pendingOffer: Offer?
    @Published var toolSheetVisible = false
    @Published var terminalVisible = false

    /// The pending address; setting it offers a tapped address.
    var pendingURL: URL? {
        get { pendingOffer?.url }
        set { pendingOffer = newValue.map { Offer(url: $0, isRecord: false) } }
    }

    /// How many pages records may open by themselves, for each chat or terminal
    /// (see `RecordedPageLimit`): a guest in one cannot use up another's window.
    private var limits: [String: RecordedPageLimit] = [:]
    /// Pages a chat's or terminal's records asked for and that were not opened,
    /// since the last one that was; the private preview says so.
    @Published private(set) var droppedPages: [String: Int] = [:]
    /// A monotonic time in seconds (uptime): a change of the device's clock
    /// neither opens nor extends a window. Tests move it by hand.
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    /// The scope of a record whose origin is not known (tests, old callers).
    nonisolated static let unscoped = "unscoped"

    init() {}

    func offer(_ url: URL) { pendingOffer = Offer(url: url, recordScope: nil) }
    /// An address taken from a guest record (`SenkoOpenRecord.acceptedURL`).
    /// A web address past the limit is dropped: nothing is published, so a
    /// page a record opened a moment ago stays where it is.
    /// `scope`: the chat (`chat:<id>`) or terminal (`terminal:<id>`) whose guest printed it.
    func offerRecord(_ url: URL, scope: String = SenkoOpenURLBroker.unscoped) {
        if Self.opensAPage(url) {
            var limit = limits[scope] ?? RecordedPageLimit()
            let admitted = limit.admit(at: clock())
            limits[scope] = limit
            droppedPages[scope] = limit.dropped
            guard admitted else {
                Self.log.notice("record not opened: \(limit.dropped, privacy: .public) dropped in this window")
                return
            }
        }
        pendingOffer = Offer(url: url, recordScope: scope)
    }

    /// Pages the scope's records asked for that were not opened since the last one that was.
    func droppedPageCount(_ scope: String?) -> Int { scope.flatMap { droppedPages[$0] } ?? 0 }

    /// Every window closed (tests start from here).
    func resetRecordLimits() { limits = [:]; droppedPages = [:] }
    func consume() { pendingOffer = nil }

    private static let log = Logger(subsystem: "com.usesenko.app", category: "SenkoOpenRecord")

    /// A record the limit counts: a web address, or a chat page (HTML, XHTML or
    /// SVG), which can run script and take its top level elsewhere.
    nonisolated static func opensAPage(_ url: URL) -> Bool {
        if isWebScheme(url.scheme) { return true }
        guard url.scheme?.lowercased() == "senko" else { return false }
        return ["html", "htm", "xhtml", "svg"].contains(url.pathExtension.lowercased())
    }

    nonisolated static func isWebScheme(_ scheme: String?) -> Bool {
        switch scheme?.lowercased() {
        case "http", "https", "about": return true
        default: return false
        }
    }

    nonisolated static func isSupportedScheme(_ scheme: String?) -> Bool {
        scheme?.lowercased() == "senko" || isWebScheme(scheme)
    }
}

/// A guest program (or the agent, steered by a page it read) can print web
/// records in a loop. One opens by itself; any other record that opens a page
/// (a web address or a chat page, `SenkoOpenURLBroker.opensAPage`) within the
/// next `window` seconds is dropped, not queued, and only counted. Other file
/// records and the user's own taps are not limited.
struct RecordedPageLimit {
    static let window: TimeInterval = 10
    private var opened: TimeInterval?
    /// Records dropped since the last one that opened.
    private(set) var dropped = 0

    /// `now`: a monotonic time in seconds (`SenkoOpenURLBroker.clock`).
    mutating func admit(at now: TimeInterval) -> Bool {
        if let opened, now - opened < Self.window, now >= opened {
            dropped += 1
            return false
        }
        opened = now
        dropped = 0
        return true
    }
}

/// What the host takes from a `senko-open` record. The guest script is not the
/// boundary: any guest process can print a record, so every reader of one
/// passes its payload through here.
enum SenkoOpenRecord {
    /// A longer payload is refused; no real address or chat path comes near it.
    static let maximumLength = 8192

    /// The address a record asks to open, or nil when it is refused: a control
    /// character anywhere (C0, DEL or C1: a record that holds one was cut short
    /// or carries a second one); longer than `maximumLength` bytes; not an
    /// address with an allowed scheme; and for `senko://`, anything but a chat
    /// resource (Settings, the terminal and the alarm list are not opened from a
    /// record), no first component, or a `.` or `..` component in its path,
    /// written plainly or percent-encoded.
    nonisolated static func acceptedURL(_ payload: String) -> URL? {
        guard !payload.isEmpty, payload.utf8.count <= maximumLength,
              !payload.unicodeScalars.contains(where: isControl),
              let url = URL(string: payload), SenkoOpenURLBroker.isSupportedScheme(url.scheme) else { return nil }
        guard url.scheme?.lowercased() == "senko" else { return url }
        guard ChatLinkRoute.classify(url) == .resource, let host = url.host, !host.isEmpty, host != ".", host != ".." else {
            return nil
        }
        let spellings = [url.path, URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""]
        for spelling in spellings {
            for component in spelling.split(separator: "/") {
                let name = component.removingPercentEncoding ?? String(component)
                if name == "." || name == ".." { return nil }
            }
        }
        return url
    }

    nonisolated static func isControl(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value < 0x20 || (0x7F...0x9F).contains(scalar.value)
    }

    /// The folders a chat's records may name: the chat's own folder and the
    /// shared ones every chat sees. Mounted folders are not here; they are the
    /// user's own and are resolved by name.
    nonisolated static func chatRoots(sessionID: String?) -> [URL] {
        var roots = [AIChatViewModel.senkoSkillsPersistentDir, AIChatViewModel.senkoMemoryPersistentDir,
                     AIChatViewModel.senkoSharedPersistentDir]
        if let sessionID, SenkoFsRouter.isValidSession(sessionID) {
            roots.insert(AIChatViewModel.senkoPersistentBase.appendingPathComponent(sessionID, isDirectory: true), at: 0)
        }
        return roots
    }

    /// What a record's chat file comes to.
    /// Also the failure of a no-follow open (`missing`, `refused`).
    enum RecordedFile: Error, Equatable {
        /// A private copy of the file, safe to preview by path: the kinds a copy
        /// cannot break (image, video, audio, plain text, a file to share).
        case copy(URL)
        /// The file itself, after the walk: a page or Markdown (which load
        /// what sits beside them), a file with an editor, an image project.
        case real(URL)
        /// Nothing is there.
        case missing
        /// Something is there but is not opened: a link on the way, not a
        /// regular file, or outside the chat's folders.
        case refused
    }

    /// Decides whether a record's file is opened, and how. Every kind is first
    /// walked from the root one name at a time with `O_NOFOLLOW`, so no link is
    /// followed anywhere on the way, the last name included, and the open file
    /// must be a regular file (`fstat`). Then a leaf kind is handed over as a
    /// private copy made from that open descriptor (swapping a name for a link
    /// afterwards changes nothing), and any other kind as the real path, the
    /// way a tapped link opens it, so a page keeps its folder (its styles,
    /// scripts and images, which load by their own paths: best effort) and an
    /// editable file opens in its editor. Runs off the main thread. For a
    /// mounted folder the mount's own folder is the root.
    @MainActor static func prepare(_ url: URL, sessionID: String?) async -> RecordedFile {
        guard ChatLinkRoute.classify(url) == .resource else { return .refused }
        guard let file = resolveSenkoFileURL(url: url, sessionID: sessionID) else { return .missing }
        var roots = chatRoots(sessionID: sessionID)
        if url.host == "mounts" {
            guard let name = url.path.split(separator: "/").first,
                  let mount = MountedFoldersManager.shared.resolvedURL(forName: String(name)) else { return .missing }
            roots = [mount]
        }
        let copyAllowed = copyAllowed(for: url, file: file)
        return await Task.detached(priority: .userInitiated) { accept(file, roots: roots, copyAllowed: copyAllowed) }.value
    }

    /// Whether a private copy can stand in for the file: only kinds that need
    /// nothing beside them and have no editor.
    @MainActor static func copyAllowed(for url: URL, file: URL) -> Bool {
        let leaf: Set<ChatFilePreview> = [.image, .video, .audio, .text, .share]
        guard leaf.contains(ChatFilePreview.forExtension(url.pathExtension.lowercased())) else { return false }
        if OfficeLinks.editableDocument(file) != nil { return false }
        // A file an Office app opens (a .csv, say): "Open in Sheets" closes the
        // preview, which deletes a copy, before the import reads it.
        if OfficeApp.of(file) != nil { return false }
        if (try? ImagesStore(root: ImagesStore.applicationRoot()).projectID(for: file)) != nil { return false }
        return true
    }

    /// Where private copies go, each in its own folder. A copy is deleted when
    /// its preview closes (`discardCopies`), and the folder is cleared at launch.
    nonisolated static var copiesFolder: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("senko-open-previews", isDirectory: true)
    }

    /// A byte copy (where a clone is not possible) is not made above this size;
    /// the file then opens by its real path after the walk.
    nonisolated static let byteCopyLimit: Int64 = 512 * 1024 * 1024

    /// Clears every copy; at launch, when no preview can be showing one.
    nonisolated static func clearCopies() {
        try? FileManager.default.removeItem(at: copiesFolder)
    }

    /// Deletes the copies among `urls` (previews that closed); other files are left alone.
    /// Deletes the copies among `urls` (previews that closed); other files are
    /// left alone. A copy an action still holds (`lease`) goes when it is released.
    nonisolated static func discardCopies(_ urls: some Sequence<URL>) {
        for url in urls {
            guard let own = copyFolder(of: url) else { continue }
            if !leases.deleteWhenFree(own) { try? FileManager.default.removeItem(atPath: own) }
        }
    }

    /// The copy's own folder, when `url` is a private copy.
    nonisolated static func copyFolder(of url: URL) -> String? {
        let folder = copiesFolder.standardizedFileURL.path + "/"
        let own = url.deletingLastPathComponent().standardizedFileURL
        guard own.path.hasPrefix(folder), own.deletingLastPathComponent().standardizedFileURL.path + "/" == folder else { return nil }
        return own.path
    }

    /// Holds a copy for an action that reads it after its preview may close (a
    /// save to Photos, a share in flight): the copy is not deleted before the
    /// lease is released. Nil for a file that is not a copy.
    nonisolated static func lease(_ url: URL) -> CopyLease? {
        copyFolder(of: url).map { folder in
            leases.take(folder)
            return CopyLease(folder: folder)
        }
    }

    final class CopyLease: @unchecked Sendable {
        private let folder: String
        private let lock = NSLock()
        private var released = false
        fileprivate init(folder: String) { self.folder = folder }
        /// Ends the hold; the copy goes now if its preview already closed.
        func release() {
            let first = lock.withLock { () -> Bool in defer { released = true }; return !released }
            if first { SenkoOpenRecord.leases.give(folder) }
        }
        deinit { release() }
    }

    fileprivate static let leases = CopyLeases()

    fileprivate final class CopyLeases: @unchecked Sendable {
        private let lock = NSLock()
        private var held: [String: Int] = [:]
        private var doomed: Set<String> = []
        func take(_ folder: String) { lock.withLock { held[folder, default: 0] += 1 } }
        func give(_ folder: String) {
            let delete = lock.withLock { () -> Bool in
                let left = (held[folder] ?? 1) - 1
                held[folder] = left > 0 ? left : nil
                return left <= 0 && doomed.remove(folder) != nil
            }
            if delete { try? FileManager.default.removeItem(atPath: folder) }
        }
        /// True when the folder is held: it is deleted on the last release instead.
        func deleteWhenFree(_ folder: String) -> Bool {
            lock.withLock {
                guard held[folder] != nil else { return false }
                doomed.insert(folder)
                return true
            }
        }
    }

    /// An open regular file reached from one of `roots` one name at a time
    /// with `O_NOFOLLOW` (no link anywhere on the way, the last name included),
    /// or why not. The caller closes the descriptor.
    nonisolated static func openWithoutFollowing(_ file: URL, roots: [URL]) -> Result<(Int32, stat), RecordedFile> {
        let path = file.path
        guard let root = roots.map({ $0.path.hasSuffix("/") && $0.path.count > 1 ? String($0.path.dropLast()) : $0.path })
                .first(where: { path.hasPrefix($0 + "/") }) else { return .failure(.refused) }
        let names = path.dropFirst(root.count + 1).split(separator: "/").map(String.init)
        guard !names.isEmpty, !names.contains(where: { $0 == "." || $0 == ".." }) else { return .failure(.refused) }
        var descriptor = Darwin.open(root, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return .failure(errno == ENOENT ? .missing : .refused) }
        for (index, name) in names.enumerated() {
            let last = index == names.count - 1
            let next = Darwin.openat(descriptor, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (last ? O_NONBLOCK : O_DIRECTORY))
            let failure = errno
            _ = Darwin.close(descriptor)
            guard next >= 0 else { return .failure(failure == ENOENT ? .missing : .refused) }
            descriptor = next
        }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else {
            _ = Darwin.close(descriptor)
            return .failure(.refused)
        }
        return .success((descriptor, info))
    }

    nonisolated static func accept(_ file: URL, roots: [URL], copyAllowed: Bool,
                                   byteCopyLimit: Int64 = byteCopyLimit, allowClone: Bool = true) -> RecordedFile {
        let opened = openWithoutFollowing(file, roots: roots)
        guard case .success(let (descriptor, info)) = opened else {
            if case .failure(let outcome) = opened { return outcome }
            return .refused
        }
        defer { _ = Darwin.close(descriptor) }
        let names = file.path.split(separator: "/").map(String.init)
        // A file not downloaded yet (a placeholder in a provider's folder) is not
        // read here, which would download it unasked: it opens as it did before.
        guard copyAllowed, (info.st_flags & UInt32(SF_DATALESS)) == 0 else { return .real(file) }
        switch copy(descriptor: descriptor, named: names[names.count - 1], size: Int64(info.st_size),
                    byteCopyLimit: byteCopyLimit, allowClone: allowClone) {
        case .made(let copy): return .copy(copy)
        case .tooLarge: return .real(file)
        case .failed: return .refused
        }
    }

    private enum CopyResult { case made(URL), tooLarge, failed }

    private nonisolated static func copy(descriptor: Int32, named name: String, size: Int64,
                                         byteCopyLimit: Int64, allowClone: Bool) -> CopyResult {
        let manager = FileManager.default
        let own = copiesFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard (try? manager.createDirectory(at: own, withIntermediateDirectories: true)) != nil else { return .failed }
        let target = own.appendingPathComponent(name)
        // A clone shares the blocks on the same volume; elsewhere the bytes are copied.
        if allowClone, fclonefileat(descriptor, AT_FDCWD, target.path, 0) == 0 { return .made(target) }
        guard size <= byteCopyLimit else { try? manager.removeItem(at: own); return .tooLarge }
        guard let made = byteCopy(descriptor: descriptor, to: target) else { try? manager.removeItem(at: own); return .failed }
        return .made(made)
    }

    private nonisolated static func byteCopy(descriptor: Int32, to target: URL) -> URL? {
        let output = Darwin.open(target.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard output >= 0 else { return nil }
        defer { _ = Darwin.close(output) }
        guard lseek(descriptor, 0, SEEK_SET) == 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: 256 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count < 0 { if errno == EINTR { continue }; return nil }
            if count == 0 { break }
            var written = 0
            while written < count {
                let step = buffer.withUnsafeBytes { Darwin.write(output, $0.baseAddress! + written, count - written) }
                if step < 0 { if errno == EINTR { continue }; return nil }
                written += step
            }
        }
        return target
    }
}

/// Extract the guest's OSC records without interpreting their URL payloads.
/// Validation belongs to the consumer, which chooses an allowed scheme.
enum SenkoURLMarker {
    static func extract(from input: String) -> (cleaned: String, urls: [String]) {
        let introducer = "\u{1B}]1337;SenkoOpenURL="
        guard input.contains("SenkoOpenURL=") else { return (input, []) }
        var search = input.startIndex
        var retained = input.startIndex
        var cleaned = ""
        var urls: [String] = []
        let scalars = input.unicodeScalars
        while let start = input.range(of: introducer, range: search..<input.endIndex) {
            var cursor = start.upperBound
            var ending: String.Index?
            while cursor < input.endIndex {
                let scalar = scalars[cursor]
                if scalar.value == 7 {
                    ending = scalars.index(after: cursor)
                    break
                }
                if scalar.value == 27 {
                    let next = scalars.index(after: cursor)
                    if next < input.endIndex, scalars[next].value == 92 {
                        ending = scalars.index(after: next)
                    }
                    break
                }
                cursor = scalars.index(after: cursor)
            }
            if let ending {
                cleaned += input[retained..<start.lowerBound]
                urls.append(String(input[start.upperBound..<cursor]))
                retained = ending
                search = ending
            } else {
                // A later valid record may follow a malformed introducer.
                search = start.upperBound
            }
        }
        cleaned += input[retained...]
        return (cleaned, urls)
    }
}

@MainActor
final class SpeechFinishedDelegate: NSObject, AVSpeechSynthesizerDelegate {
    var onIdle: (() -> Void)?

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        reconcile(synthesizer)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        reconcile(synthesizer)
    }

    private nonisolated func reconcile(_ synthesizer: AVSpeechSynthesizer) {
        Task { @MainActor [weak self] in
            guard !synthesizer.isSpeaking else { return }
            let support = BackgroundKeepAliveManager.shared
            if support.backgroundSpeakEnabled && support.isActive {
                support.evaluateSilentAudioFromDelegate()
            }
            self?.onIdle?()
        }
    }
}

/// Output of a conversation that owns its shell (Code), made plain: control records can't be read as markers (ESC and
/// BEL become visible ␛ ␇, so no OSC link or terminal sequence survives), and a card field (`"…_block": "```…"`) is
/// broken with a word joiner so Senko never draws it as a card. The text reads the same.
enum CodePlainOutput {
    static func plain(_ text: String) -> String {
        var out = text.replacingOccurrences(of: "\u{1B}", with: "␛").replacingOccurrences(of: "\u{07}", with: "␇")
        if out.contains("_block\"") {
            out = out.replacing(#/"([a-z]+)_block"/#) { "\"\($0.1)\u{2060}_block\"" }
        }
        return out
    }
}
