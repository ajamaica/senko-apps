#if !targetEnvironment(macCatalyst)
import Foundation
import FileProvider
import UIKit

final class AppGroupChangeWatcher {
    static let shared = AppGroupChangeWatcher()
    private let queue = DispatchQueue(label: "com.usesenko.provider.directory-events", qos: .utility)
    private let manager = FileManager.default
    private let log = AppLogger(category: "FileProvider watcher")
    private var started = false
    private var pendingSignals: Set<String> = []
    private var signalDelivery: DispatchWorkItem?

    private struct FolderWatch {
        let token: UUID
        let source: DispatchSourceFileSystemObject
        let url: URL
        let root: String
        let depth: Int
        var names: Set<String>
        var pending: DispatchWorkItem?
    }
    private var watches: [String: FolderWatch] = [:]
    private init() {}

    func start() {
        queue.async { [self] in
            guard !started else { return }
            started = true
            let roots: [(String, URL)] = [
                ("shared", AIChatViewModel.senkoSharedPersistentDir),
                ("skills", AIChatViewModel.senkoSkillsPersistentDir),
                ("memory", AIChatViewModel.senkoMemoryPersistentDir)
            ]
            for (key, url) in roots {
                try? manager.createDirectory(at: url, withIntermediateDirectories: true)
                let before = watches.count
                attach(url, root: key, depth: 0)
                let count = watches[url.path]?.names.count ?? 0
                log.info("[FPSyncTrace] root=\(key) path=\(url.path) watchesAttached=\(watches.count - before) topLevelChildren=\(count)")
            }
            log.info("started — watching \(watches.count) directories")
        }
    }
    private func attach(_ url: URL, root: String, depth: Int) {
        guard watches[url.path] == nil,
              let attributes = try? manager.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              let children = try? manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil) else { return }
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let token = UUID()
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
            eventMask: [.write, .delete, .rename, .revoke], queue: queue)
        watches[url.path] = FolderWatch(token: token, source: source, url: url, root: root, depth: depth,
            names: Set(children.map(\.lastPathComponent)))
        source.setCancelHandler { close(descriptor) }
        source.setEventHandler { [weak self] in
            guard let self, var entry = self.watches[url.path], entry.token == token else { return }
            entry.pending?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.refresh(url.path, token: token) }
            entry.pending = work
            self.watches[url.path] = entry
            self.queue.asyncAfter(deadline: .now() + .milliseconds(200), execute: work)
        }
        source.resume()
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            attach(child, root: root, depth: depth + 1)
        }
    }
    private func refresh(_ path: String, token: UUID) {
        guard var entry = watches[path], entry.token == token else { return }
        let children: [URL]
        do { children = try manager.contentsOfDirectory(at: entry.url, includingPropertiesForKeys: nil) }
        catch {
            if !manager.fileExists(atPath: path) { detach(path); signalParents(of: entry) }
            return
        }
        let names = Set(children.map(\.lastPathComponent))
        let added = names.subtracting(entry.names)
        let removed = entry.names.subtracting(names)
        entry.names = names
        entry.pending = nil
        watches[path] = entry
        for name in removed { detach(entry.url.appendingPathComponent(name).path) }
        for child in children where added.contains(child.lastPathComponent) {
            attach(child, root: entry.root, depth: entry.depth + 1)
        }
        log.info("[FPSyncTrace] reconcile rootKey=\(entry.root) depth=\(entry.depth) added=\(added.count) removed=\(removed.count)")
        signalParents(of: entry)
    }
    private func detach(_ path: String) {
        let keys = watches.keys.filter { $0 == path || $0.hasPrefix(path + "/") }
        for key in keys {
            guard let entry = watches.removeValue(forKey: key) else { continue }
            entry.pending?.cancel()
            entry.source.cancel()
        }
    }
    private func signalParents(of entry: FolderWatch) {
        var parts = Array(entry.url.pathComponents.suffix(entry.depth + 1))
        while !parts.isEmpty {
            pendingSignals.insert(parts.joined(separator: "/"))
            parts.removeLast()
        }
        signalDelivery?.cancel()
        let delivery = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let identifiers = self.pendingSignals.sorted {
                let left = $0.split(separator: "/").count
                let right = $1.split(separator: "/").count
                return left == right ? $0 < $1 : left > right
            }
            self.pendingSignals.removeAll()
            self.signalDelivery = nil
            for identifier in identifiers { self.signal(NSFileProviderItemIdentifier(identifier)) }
            self.signal(.workingSet)
        }
        signalDelivery = delivery
        queue.asyncAfter(deadline: .now() + .milliseconds(200), execute: delivery)
    }
    private func signal(_ identifier: NSFileProviderItemIdentifier) {
        let domain = NSFileProviderDomain(identifier: .init(rawValue: "com.usesenko.app.files"), displayName: "Senko")
        guard let provider = NSFileProviderManager(for: domain) else { return }
        provider.signalEnumerator(for: identifier) { [log] error in
            if let error { log.warning("[FPSyncTrace] signal failed id=\(identifier.rawValue): \(error.localizedDescription)") }
            else { log.debug("[FPSyncTrace] signalled id=\(identifier.rawValue)") }
        }
    }
}
#endif
