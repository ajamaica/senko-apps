import Foundation

/// A host file or folder that changed inside a writable mounted folder. No file contents are read to know it: the
/// runtime notes each change as it makes it (`RustRuntimeSession.mountChanges`).
struct RuntimeMountChange: Equatable {
    let path: String
    let deleted: Bool

    /// The host paths of `changes`, which name guest paths under `mounts`. A path belongs to the mount with the
    /// longest target that contains it; one in a read-only mount, or in no mount, is left out. Sorted by path.
    static func hostChanges(_ changes: [RustRuntimeSession.MountChange], mounts: [RustRuntimeSession.Mount]) -> [RuntimeMountChange] {
        // Longest target first: the first mount that contains a path is the one that holds it.
        let byDepth = mounts.sorted { $0.target.utf8.count > $1.target.utf8.count }
        var result: [String: Bool] = [:]
        for change in changes {
            guard let mount = byDepth.first(where: { change.path.hasPrefix($0.target + "/") }), !mount.readOnly else { continue }
            let root = mount.source.resolvingSymlinksInPath().standardizedFileURL.path
            result[root + change.path.dropFirst(mount.target.count)] = change.deleted
        }
        return result.sorted { $0.key < $1.key }.map { RuntimeMountChange(path: $0.key, deleted: $0.value) }
    }
}
