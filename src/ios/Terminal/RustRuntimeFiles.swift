import Foundation
import SenkoRuntime

/// Worker-only file view into the shared store. Checkout URLs belong to this
/// object; finish all host I/O before commit/close. Failed saves retain the handle.
final class RustRuntimeFiles {
    struct Info: Decodable {
        let path: String
        let mode: UInt32
        let size: UInt64
        let modified: [UInt64]
        var isDirectory: Bool { mode & 0o170000 == 0o040000 }
    }
    private let lock = NSLock()
    private var handle: UInt64 = 0
    init(rootfs: URL, storage: URL, nativeDirectory: URL, legacyMetadata: URL? = nil,
         mounts: [RustRuntimeSession.Mount] = []) throws {
        var config: [String: Any] = ["rootfs": rootfs.path, "storage": storage.path,
            "native_directory": nativeDirectory.path, "create_mount_targets": true,
            "mounts": mounts.map { ["source": $0.source.path, "target": $0.target, "read_only": $0.readOnly] as [String: Any] }]
        if let legacyMetadata { config["legacy_metadata"] = legacyMetadata.path }
        let data = try JSONSerialization.data(withJSONObject: config)
        let result = data.withUnsafeBytes { sr_call(UInt32(SR_FILES_OPEN), 0, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        let reply = RustRuntimeSession.consume(result)
        guard reply.status == SR_READY else { throw RustRuntimeSession.Failure(message: reply.error) }
        handle = result.session
    }
    deinit {
        do { try close() }
        catch { NSLog("Rust file view save failed; handle retained in runtime: %@", error.localizedDescription) }
    }
    func stat(_ path: String, follow: Bool = true) throws -> Info {
        try JSONDecoder().decode(Info.self, from: operation(["op": "stat", "path": path, "follow": follow]))
    }
    func list(_ path: String) throws -> [Info] {
        try JSONDecoder().decode([Info].self, from: operation(["op": "list", "path": path]))
    }
    func read(_ path: String, offset: UInt64 = 0, maximum: Int = 65536) throws -> Data {
        try operation(["op": "read", "path": path, "offset": offset, "maximum": maximum])
    }
    func path(_ path: String, writing: Bool = false) throws -> URL {
        let data = try operation(["op": "path", "path": path, "write": writing])
        guard let value = String(data: data, encoding: .utf8), value.hasPrefix("/") else {
            throw RustRuntimeSession.Failure(message: "Invalid file checkout path")
        }
        return URL(fileURLWithPath: value)
    }
    func mkdir(_ path: String, parents: Bool = true) throws { _ = try operation(["op": "mkdir", "path": path, "parents": parents]) }
    /// Removes one entry; a directory must be empty.
    func remove(_ path: String, directory: Bool = false) throws {
        _ = try operation(["op": "remove", "path": path, "directory": directory])
    }
    /// Why `renameExclusive` declined. Other failures throw as usual.
    enum RenameRefusal: Error { case targetExists, crossesMount }
    /// Renames only if nothing has the new path, checked in the same step, so a running guest
    /// can't create the target in between. Never replaces, not even a dangling link.
    func renameExclusive(_ old: String, to new: String) throws {
        do {
            _ = try operation(["op": "rename", "old": old, "new": new, "exclusive": true])
        } catch let failure as RustRuntimeSession.Failure {
            if failure.message.hasSuffix(": -17") { throw RenameRefusal.targetExists }
            if failure.message.hasSuffix(": -18") { throw RenameRefusal.crossesMount }
            throw failure
        }
    }
    func commit() throws { _ = try operation(["op": "commit"]) }
    /// What changed in this view's mounted folders since the last call, or since it opened
    /// (`RustRuntimeSession.mountChanges`). A view that handed out host paths looks at its folders again first.
    func changes() throws -> [RustRuntimeSession.MountChange] {
        try JSONDecoder().decode([RustRuntimeSession.MountChange].self, from: operation(["op": "changes"]))
    }
    func close() throws {
        lock.lock(); defer { lock.unlock() }
        guard handle != 0 else { return }
        let reply = RustRuntimeSession.consume(sr_call(UInt32(SR_FILES_CLOSE), handle, nil, 0))
        guard reply.status == SR_READY else { throw RustRuntimeSession.Failure(message: reply.error) }
        handle = 0
    }
    private func operation(_ request: [String: Any]) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: request)
        lock.lock(); defer { lock.unlock() }
        guard handle != 0 else { throw RustRuntimeSession.Failure(message: "File view is closed") }
        let reply = data.withUnsafeBytes {
            RustRuntimeSession.consume(sr_call(UInt32(SR_FILES_OPERATION), handle, $0.bindMemory(to: UInt8.self).baseAddress, $0.count))
        }
        guard reply.status == SR_READY else { throw RustRuntimeSession.Failure(message: reply.error) }
        return reply.stdout
    }
}
