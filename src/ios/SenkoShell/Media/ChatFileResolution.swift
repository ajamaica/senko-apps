import Foundation
import ImageIO
import UIKit

/// Memory-only media data. Fingerprints expire so an agent's in-place writes
/// refresh a preview without changing the link or the sheet's identity.
final class SenkoMediaCache {
    static let shared = SenkoMediaCache()
    private let images = NSCache<NSString, UIImage>()
    private let videos = NSCache<NSString, UIImage>()
    private let locations = NSCache<NSString, NSURL>()
    private let lock = NSLock()
    private var stamps: [String: (String, TimeInterval)] = [:]

    private init() { images.countLimit = 50; videos.countLimit = 30 }
    func image(for key: String) -> UIImage? { images.object(forKey: key as NSString) }
    func setImage(_ image: UIImage, for key: String) { images.setObject(image, forKey: key as NSString) }
    func thumbnail(for key: String) -> UIImage? { videos.object(forKey: key as NSString) }
    func setThumbnail(_ image: UIImage, for key: String) { videos.setObject(image, forKey: key as NSString) }
    func resolvedURL(for key: String) -> URL? { locations.object(forKey: key as NSString) as URL? }
    func setResolvedURL(_ url: URL, for key: String) { locations.setObject(url as NSURL, forKey: key as NSString) }
    func fingerprint(for path: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let entry = stamps[path] else { return nil }
        guard ProcessInfo.processInfo.systemUptime - entry.1 < 2 else {
            stamps.removeValue(forKey: path)
            return nil
        }
        return entry.0
    }
    func setFingerprint(_ value: String, for path: String) {
        lock.lock(); defer { lock.unlock() }
        stamps[path] = (value, ProcessInfo.processInfo.systemUptime)
    }
}

func downsampleImage(data: Data, maxPixelSize: CGFloat = 2048) -> UIImage? {
    guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
          ] as CFDictionary) else { return UIImage(data: data) }
    return UIImage(cgImage: thumbnail)
}

func resolveSenkoFileURL(url: URL) -> URL? {
    // The session-taking lookup already applies the boundary; one check is enough.
    resolveSenkoFileURL(url: url, sessionID: AIChatViewModel.activeSessionId)
}

func resolveSenkoFileURL(url: URL, sessionID: String?) -> URL? {
    let senkoBoundarySelectedSession = sessionID
    var senkoUnprobedMountResult = false
    let senkoBoundaryCandidate: URL? = {
    guard let host = url.host, !host.isEmpty else { return nil }
    let paths = SenkoURLPathDecoding.subPathCandidates(for: url)
    func firstExisting(_ directory: URL, climbingAllowed: Bool = true) -> URL? {
        for path in paths where climbingAllowed || senkoSubPathStaysBelowRoot(path) {
            let candidate = directory.appendingPathComponent(path)
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }
    if let session = sessionID,
       let hit = firstExisting(AIChatViewModel.senkoPersistentBase.appendingPathComponent(session, isDirectory: true).appendingPathComponent(host, isDirectory: true)) {
        return hit
    }
    let sharedFolders = ["skills": AIChatViewModel.senkoSkillsPersistentDir,
                         "memory": AIChatViewModel.senkoMemoryPersistentDir,
                         "shared": AIChatViewModel.senkoSharedPersistentDir]
    // A common folder serves only what lies below it; `..` may not climb out.
    if let root = sharedFolders[host], let hit = firstExisting(root, climbingAllowed: false) { return hit }
    guard host == "mounts" else { return nil }
    for path in paths {
        let components = path.split(separator: "/", maxSplits: 1)
        guard let name = components.first else { continue }
        let root: URL?
        if Thread.isMainThread {
            root = MainActor.assumeIsolated { MountedFoldersManager.shared.resolvedURL(forName: String(name)) }
        } else {
            root = DispatchQueue.main.sync { MountedFoldersManager.shared.resolvedURL(forName: String(name)) }
        }
        guard let root else { continue }
        // The same rule for a mounted folder: nothing above the mount is reachable.
        if components.count > 1, !senkoSubPathStaysBelowRoot(String(components[1])) { continue }
        let suffix = components.count > 1 ? "/" + components[1] : ""
        // Explicit isDirectory avoids a synchronous filesystem probe of a provider volume.
        let candidate = URL(fileURLWithPath: root.path + suffix, isDirectory: false)
        if Thread.isMainThread {
            senkoUnprobedMountResult = true
            return candidate
        }
        if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
    }
    return nil

    }()
    return senkoFileURLWithinSessionBoundary(senkoBoundaryCandidate, sessionID: senkoBoundarySelectedSession,
                                             withoutProbingProvider: senkoUnprobedMountResult)
}

func resolveSenkoFileURLCached(url: URL) -> URL? {
    resolveSenkoFileURLCached(url: url, sessionID: AIChatViewModel.activeSessionId)
}

func resolveSenkoFileURLCached(url: URL, sessionID: String?) -> URL? {
    let scope = sessionID ?? "<no-session>"
    let key = "\(scope)|\(url.absoluteString)"
    let mountOnMain = Thread.isMainThread && url.host == "mounts"
    if let hit = SenkoMediaCache.shared.resolvedURL(for: key) {
        // A remembered answer is checked again: its symlinks may have been retargeted.
        return senkoFileURLWithinSessionBoundary(hit, sessionID: sessionID, withoutProbingProvider: mountOnMain)
    }
    // A fresh answer was checked by the lookup that produced it.
    guard let result = resolveSenkoFileURL(url: url, sessionID: sessionID) else { return nil }
    if !mountOnMain {
        SenkoMediaCache.shared.setResolvedURL(result, for: key)
    }
    return result
}

/// The suffix is shared with local-file previews; the caller keeps its own URL identity.
func chatFileFingerprint(_ url: URL) -> String? {
    if let cached = SenkoMediaCache.shared.fingerprint(for: url.path) { return cached }
    var attributes = stat()
    guard stat(url.path, &attributes) == 0 else { return nil }
    let value = "\(attributes.st_size)|\(attributes.st_mtimespec.tv_sec).\(attributes.st_mtimespec.tv_nsec)"
    SenkoMediaCache.shared.setFingerprint(value, for: url.path)
    return value
}

func senkoMediaCacheKey(for source: String, sessionID: String? = nil) -> String {
    guard let url = URL(string: source) else { return source }
    return senkoMediaCacheKey(for: url, sessionID: sessionID)
}

/// With a `sessionID` the key belongs to that chat: the same link names a different file in
/// each chat, even at equal size and mtime. Without one it follows the active chat.
func senkoMediaCacheKey(for url: URL, sessionID: String? = nil) -> String {
    // A local file's picture belongs to the chat that read it, after that chat's folder check: another chat
    // with the same link does not take it from memory, and its refusal does not mark the link as failed here.
    if url.isFileURL { return "\(sessionID ?? AIChatViewModel.activeSessionId ?? "")|\(url.absoluteString)" }
    guard url.scheme == "senko" else { return url.absoluteString }
    let scoped = sessionID.map { "\($0)|\(url.absoluteString)" } ?? url.absoluteString
    guard let file = resolveSenkoFileURLCached(url: url, sessionID: sessionID ?? AIChatViewModel.activeSessionId),
          let fingerprint = chatFileFingerprint(file) else { return scoped }
    return scoped + "|" + fingerprint
}

let senkoAudioExtensions: Set<String> = ["mp3", "m4a", "wav", "aac", "ogg", "flac"]
let senkoVideoExtensions: Set<String> = ["mp4", "mov", "m4v", "avi", "mkv", "webm"]
let senkoImageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff"]
let senkoTextExtensions: Set<String> = ["txt", "log", "json", "yaml", "yml", "toml", "xml", "plist", "csv", "tsv", "py", "swift", "js", "ts", "jsx", "tsx", "c", "cpp", "h", "rs", "go", "java", "rb", "sh", "bash", "zsh", "css", "sql", "conf", "ini", "cfg", "env", "gitignore", "dockerfile"]
let senkoMarkdownExtensions: Set<String> = ["md", "markdown"]
let senkoHTMLExtensions: Set<String> = ["html", "htm", "svg"]
let senkoDocumentExtensions: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "rtfd"]

// Validate session-backed URLs on every lookup, including cache hits. Keep the
// original URL spelling for callers, but evaluate the actual filesystem target.
func senkoFileURLWithinSessionBoundary(_ candidate: URL?, sessionID: String?, withoutProbingProvider: Bool = false) -> URL? {
    guard let candidate else { return nil }
    let base = AIChatViewModel.senkoPersistentBase
    // A mounted Files or iCloud folder can block on any filesystem call, so on the main
    // thread its result is judged by spelling alone. Its path cannot contain a climbing
    // `..` (the resolver refuses those), so a spelling outside chat storage is outside it.
    if withoutProbingProvider, candidate.path != base.path, !candidate.path.hasPrefix(base.path + "/") {
        return candidate
    }
    let canonicalBase = base.resolvingSymlinksInPath().standardizedFileURL
    let canonicalCandidate = candidate.resolvingSymlinksInPath().standardizedFileURL
    func contains(_ path: String, in root: String) -> Bool {
        path == root || path.hasPrefix(root + "/")
    }

    // Global memory/skills files are deliberately independent of the active chat.
    // A session route cannot escape that namespace, and a global route cannot
    // enter a different chat through a symlink or a parent-directory component.
    let startsInSessions = contains(candidate.path, in: base.path)
        || contains(candidate.path, in: canonicalBase.path)
    let endsInSessions = contains(canonicalCandidate.path, in: canonicalBase.path)
    guard startsInSessions || endsInSessions else { return candidate }

    guard let sessionID, SenkoFsRouter.isValidSession(sessionID) else { return nil }
    let scope = canonicalBase.appendingPathComponent(sessionID, isDirectory: true).standardizedFileURL
    guard scope.deletingLastPathComponent().path == canonicalBase.path,
          scope.lastPathComponent == sessionID,
          contains(canonicalCandidate.path, in: scope.path) else { return nil }
    return candidate
}

/// Spelling only, no filesystem access: false once a `..` in `subPath` would step above
/// the folder the path is appended to. `a/../b` stays below; `../b` and `a/../../b` do not.
func senkoSubPathStaysBelowRoot(_ subPath: String) -> Bool {
    var depth = 0
    for component in subPath.split(separator: "/") where component != "." {
        depth += component == ".." ? -1 : 1
        if depth < 0 { return false }
    }
    return true
}
