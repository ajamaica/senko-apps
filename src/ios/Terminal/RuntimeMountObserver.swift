import Foundation

/// Metadata reconciliation for writable host mounts. Observers are shared by
/// canonical host root, so concurrent sessions never attribute a write to the
/// currently selected chat. No file contents or symlink targets are read.
final class RuntimeMountObserver: @unchecked Sendable {
    struct Change: Equatable { let path: String; let deleted: Bool }
    private struct Stamp: Equatable {
        let inode: UInt64
        let size: UInt64
        let modified: Int64
        let modifiedNS: Int64
        let changed: Int64
        let changedNS: Int64
        let mode: UInt16
    }
    private struct Watch { var users: Int; var files: [String: Stamp] }
    final class Lease {
        private let lock = NSLock()
        private var finish: (() -> Void)?
        init(_ finish: @escaping () -> Void) { self.finish = finish }
        func close() {
            lock.lock(); let action = finish; finish = nil; lock.unlock()
            action?()
        }
        deinit { close() }
    }
    private let queue = DispatchQueue(label: "senko.runtime.mount-observer", qos: .utility)
    private var watches: [String: Watch] = [:]
    private var timer: DispatchSourceTimer?
    private let receive: ([Change]) -> Void
    init(receive: @escaping ([Change]) -> Void) { self.receive = receive }

    func begin(_ mounts: [RustRuntimeSession.Mount]) throws -> Lease {
        let roots = Set(mounts.filter { !$0.readOnly }.map { $0.source.resolvingSymlinksInPath().standardizedFileURL.path })
        try queue.sync {
            // Prepare every new baseline before publishing any registrations.
            var baselines: [String: [String: Stamp]] = [:]
            for root in roots where watches[root] == nil { baselines[root] = try Self.snapshot(root) }
            for root in roots {
                if var watch = watches[root] { watch.users += 1; watches[root] = watch }
                else { watches[root] = Watch(users: 1, files: baselines[root]!) }
            }
            if !watches.isEmpty && timer == nil {
                let timer = DispatchSource.makeTimerSource(queue: queue)
                timer.schedule(deadline: .now() + 2, repeating: 2, leeway: .milliseconds(200))
                timer.setEventHandler { [weak self] in self?.poll() }
                self.timer = timer; timer.resume()
            }
        }
        return Lease { [self] in
            queue.sync {
                poll(roots)
                for root in roots {
                    guard var watch = watches[root] else { continue }
                    watch.users -= 1
                    if watch.users == 0 { watches.removeValue(forKey: root) } else { watches[root] = watch }
                }
                if watches.isEmpty { timer?.cancel(); timer = nil }
            }
        }
    }
    private func poll(_ roots: Set<String>? = nil) {
        var changes: [String: Bool] = [:]
        for root in roots ?? Set(watches.keys) {
            guard var watch = watches[root] else { continue }
            do {
                let current = try Self.snapshot(root)
                for (path, stamp) in current where watch.files[path] != stamp { changes[path] = false }
                for path in watch.files.keys where current[path] == nil { changes[path] = true }
                watch.files = current; watches[root] = watch
            } catch {
                // Retain the baseline on partial reads: an I/O failure must not
                // manufacture a batch of cloud deletions.
                NSLog("Runtime mount observation failed for %@: %@", root, error.localizedDescription)
            }
        }
        if !changes.isEmpty { receive(changes.sorted { $0.key < $1.key }.map { Change(path: $0.key, deleted: $0.value) }) }
    }
    private static func snapshot(_ root: String) throws -> [String: Stamp] {
        var result: [String: Stamp] = [:]
        func walk(_ directory: String, depth: Int) throws {
            guard depth <= 64 else { throw RustRuntimeSession.Failure(message: "Mount observation exceeds directory depth limit") }
            let names: [String]
            do { names = try FileManager.default.contentsOfDirectory(atPath: directory) }
            catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return }
            for name in names {
                let path = directory + "/" + name
                var metadata = stat()
                guard lstat(path, &metadata) == 0 else {
                    if errno == ENOENT { continue }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                guard result.count < 65536 else { throw RustRuntimeSession.Failure(message: "Mount observation exceeds entry limit") }
                result[path] = Stamp(inode: metadata.st_ino, size: UInt64(max(0, metadata.st_size)),
                    modified: Int64(metadata.st_mtimespec.tv_sec), modifiedNS: Int64(metadata.st_mtimespec.tv_nsec),
                    changed: Int64(metadata.st_ctimespec.tv_sec), changedNS: Int64(metadata.st_ctimespec.tv_nsec), mode: metadata.st_mode)
                if metadata.st_mode & S_IFMT == S_IFDIR { try walk(path, depth: depth + 1) }
            }
        }
        try walk(root, depth: 0)
        return result
    }
}
