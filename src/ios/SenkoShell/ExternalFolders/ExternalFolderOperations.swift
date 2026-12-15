import Foundation

enum MountedFolderCoordinator {
    struct Root: Sendable {
        let id: UUID
        let url: URL
        let path: String
        let readOnly: Bool
    }
    private static func roots() -> [Root] {
        let read: @MainActor () -> [Root] = {
            let manager = MountedFoldersManager.shared
            return manager.entries.compactMap { entry in
                guard case .active = manager.activationStates[entry.id],
                      let url = manager.resolvedURL(for: entry.id) else { return nil }
                let path = manager.canonicalPath(for: entry.id) ?? url.standardizedFileURL.path
                return Root(id: entry.id,url: url,path: path,readOnly: !entry.effectiveWritable)
            }
        }
        if Thread.isMainThread { return MainActor.assumeIsolated { read() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { read() } }
    }
    private static func paths(_ url: URL,resolvePath: (URL) -> String) -> [String] {
        let path = url.standardizedFileURL.path
        return Thread.isMainThread ? [path] : [path,resolvePath(url)]
    }
    private static func contains(_ path: String,root: String) -> Bool {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        return path == root || path.hasPrefix(prefix)
    }
    static func mountRoot(for url: URL,roots supplied: [Root]? = nil,
                          resolvePath: (URL) -> String = { $0.resolvingSymlinksInPath().standardizedFileURL.path }) -> URL? {
        let candidates = paths(url,resolvePath: resolvePath)
        return (supplied ?? roots()).first { root in candidates.contains { contains($0,root: root.path) } }?.url
    }
    static func isUnderMount(_ url: URL) -> Bool { mountRoot(for: url) != nil }
    static func isUnderReadOnlyMount(_ url: URL,roots supplied: [Root]? = nil) -> Bool {
        let candidates = paths(url,resolvePath: { $0.resolvingSymlinksInPath().standardizedFileURL.path })
        return (supplied ?? roots()).contains { root in root.readOnly && candidates.contains { contains($0,root: root.path) } }
    }
    static func isLinuxPathUnderReadOnlyMount(_ linuxPath: String) -> Bool {
        let prefix = AIChatViewModel.senkoMountsLinuxDir + "/"
        guard linuxPath.hasPrefix(prefix),let name = linuxPath.dropFirst(prefix.count).split(separator: "/").first else { return false }
        let read: @MainActor () -> Bool = { MountedFoldersManager.shared.entries.contains { $0.name == name && !$0.effectiveWritable } }
        if Thread.isMainThread { return MainActor.assumeIsolated { read() } }
        return DispatchQueue.main.sync { MainActor.assumeIsolated { read() } }
    }
    static func ensureDownloaded(_ url: URL) throws {
        let keys: Set<URLResourceKey> = [.isUbiquitousItemKey,.ubiquitousItemDownloadingStatusKey]
        let initial = try url.resourceValues(forKeys: keys)
        guard initial.isUbiquitousItem == true,initial.ubiquitousItemDownloadingStatus != .current else { return }
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
        guard !Thread.isMainThread else { return }
        let start = DispatchTime.now().uptimeNanoseconds
        while DispatchTime.now().uptimeNanoseconds - start < 8_000_000_000 {
            let fresh = URL(fileURLWithPath: url.path)
            if try fresh.resourceValues(forKeys: keys).ubiquitousItemDownloadingStatus == .current { return }
            Thread.sleep(forTimeInterval: 0.2)
        }
        throw NSError(domain: "Senko.ExternalFolders",code: 1,userInfo: [NSLocalizedDescriptionKey: AppLocalized("The file is still downloading. Try again shortly.")])
    }
    struct ReadOnlyMountError: LocalizedError {
        let name: String
        var errorDescription: String? { String(format: AppLocalized("This folder is read-only: %@."),name) }
    }
    static func requireWritable(_ url: URL,roots: [Root]? = nil) throws {
        if isUnderReadOnlyMount(url,roots: roots) { throw ReadOnlyMountError(name: url.lastPathComponent) }
    }
    static func remove(at url: URL) throws {
        let snapshot = roots()
        try requireWritable(url,roots: snapshot)
        guard mountRoot(for: url,roots: snapshot) != nil else { try FileManager.default.removeItem(at: url);return }
        var coordinationError: NSError?
        var operationError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url,options: .forDeleting,error: &coordinationError) { target in
            do { try FileManager.default.removeItem(at: target) } catch { operationError = error }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }
    static func move(from src: URL,to dst: URL,roots supplied: [Root]? = nil) throws {
        let snapshot = supplied ?? roots()
        try requireWritable(src,roots: snapshot);try requireWritable(dst,roots: snapshot)
        guard mountRoot(for: src,roots: snapshot) != nil || mountRoot(for: dst,roots: snapshot) != nil else {
            try FileManager.default.moveItem(at: src,to: dst);return
        }
        var coordinationError: NSError?
        var operationError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: src,options: .forMoving,writingItemAt: dst,options: .forReplacing,error: &coordinationError) { source,target in
            do { try FileManager.default.moveItem(at: source,to: target);coordinator.item(at: source,didMoveTo: target) }
            catch { operationError = error }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }
    static func copy(from src: URL,to dst: URL,roots supplied: [Root]? = nil) throws {
        let snapshot = supplied ?? roots()
        try requireWritable(dst,roots: snapshot)
        let sourceMounted = mountRoot(for: src,roots: snapshot) != nil
        if sourceMounted { try ensureDownloaded(src) }
        guard sourceMounted || mountRoot(for: dst,roots: snapshot) != nil else { try FileManager.default.copyItem(at: src,to: dst);return }
        var coordinationError: NSError?
        var operationError: Error?
        NSFileCoordinator().coordinate(readingItemAt: src,options: .withoutChanges,writingItemAt: dst,options: .forReplacing,error: &coordinationError) { source,target in
            do { try FileManager.default.copyItem(at: source,to: target) } catch { operationError = error }
        }
        if let coordinationError { throw coordinationError }
        if let operationError { throw operationError }
    }
}
