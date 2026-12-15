import Foundation

/// Assigned by the app session owner, never reconstructed from guest argv/env.
struct RustNativeScope {
    var sessionID: String?
    var runID: String?
    var fsContext: UInt64 = 0
    var backgroundCheck = false
    var mounts: [RustRuntimeSession.Mount] = []
    /// Set for a Code project's shell: the runtime confines its filesystem view (`CodeShellConfinement`).
    var confinement: RustRuntimeSession.Confinement? = nil
}

/// Explicit context carried into native/main-actor work. Thread-local storage is
/// only the synchronous Objective-C entry point; async work captures this object.
@objc(RustNativeInvocation)
public final class RustNativeInvocation: NSObject, @unchecked Sendable {
    private static let key = "senko.rust.native.invocation"
    private let scope: RustNativeScope
    private let job: RustRuntimeJob
    private let rootsLock = NSLock()
    private var roots: [String] = []
    private var paths: [String: String] = [:]
    @TaskLocal static var taskContext: RustNativeInvocation?
    init(scope: RustNativeScope, job: RustRuntimeJob) { self.scope = scope; self.job = job }

    @objc public static var current: RustNativeInvocation? { taskContext ?? Thread.current.threadDictionary[key] as? RustNativeInvocation }
    @objc public var sessionID: String? { scope.sessionID }
    @objc public var runID: String? { scope.runID }
    @objc public var fsContext: UInt64 { scope.fsContext }
    @objc public var backgroundCheck: Bool { scope.backgroundCheck }
    @objc public var isCancelled: Bool { job.isCancelled }

    func withCurrent<T>(_ body: () throws -> T) rethrows -> T {
        let dictionary = Thread.current.threadDictionary
        let previous = dictionary[Self.key]
        dictionary[Self.key] = self
        defer { if let previous { dictionary[Self.key] = previous } else { dictionary.removeObject(forKey: Self.key) } }
        return try Self.$taskContext.withValue(self, operation: body)
    }
    @objc public func perform(_ body: () -> Void) { withCurrent(body) }

    @objc(hostPath:writing:)
    public func hostPath(_ guest: String, writing: Bool) -> String? {
        guard let url = try? job.file(guest, write: writing) else { return nil }
        var directory = ObjCBool(false)
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
        let root = directory.boolValue ? url.path : url.deletingLastPathComponent().path
        // Paths returned by Rust are already anchored to canonical app-owned
        // directories. Do not canonicalize a new root through a swapped symlink.
        rootsLock.lock()
        if !roots.contains(root) { roots.append(root) }
        let logical = Self.normalized(guest.hasPrefix("/") ? guest : job.request.cwd + "/" + guest)
        paths[url.path] = logical
        // File output grants include the parent so sibling media files can be
        // reported using guest paths after a native writer creates them.
        if !directory.boolValue { paths[root] = (logical as NSString).deletingLastPathComponent }
        rootsLock.unlock()
        return url.path
    }
    func guestPath(_ host: String) -> String? {
        rootsLock.lock(); defer { rootsLock.unlock() }
        guard let prefix = paths.keys.filter({ host == $0 || host.hasPrefix($0 + "/") })
            .max(by: { $0.count < $1.count }), let guest = paths[prefix] else { return nil }
        return Self.normalized(guest + host.dropFirst(prefix.count))
    }
    /// The host folder mounted exactly at `target`, read from the app's own mount table. Unlike
    /// `hostPath`, nothing the guest wrote (a link, a renamed folder) takes part in the answer.
    func mountSource(_ target: String) -> URL? { scope.mounts.first { $0.target == target }?.source }
    /// The guest folder the command was run from.
    var workingDirectory: String { job.request.cwd }
    var allowedRoots: [String] { rootsLock.lock(); defer { rootsLock.unlock() }; return roots }
    func isLocked(_ guest: String) -> Bool {
        let path = Self.normalized(guest.hasPrefix("/") ? guest : job.request.cwd + "/" + guest)
        return scope.mounts.filter { path == $0.target || path.hasPrefix($0.target + "/") }
            .max(by: { $0.target.count < $1.target.count })?.readOnly == true
    }
    private static func normalized(_ path: String) -> String {
        var parts: [Substring] = []
        for part in path.split(separator: "/") {
            if part == "." { continue }
            if part == ".." { if !parts.isEmpty { parts.removeLast() } } else { parts.append(part) }
        }
        return "/" + parts.joined(separator: "/")
    }
}
