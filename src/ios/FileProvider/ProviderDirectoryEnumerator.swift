import CryptoKit
import FileProvider
import Foundation

final class FileProviderEnumerator: NSObject, NSFileProviderEnumerator {
    private let container: NSFileProviderItemIdentifier
    private let includesDescendants: Bool
    private let manager = FileManager.default

    init(containerItemIdentifier: NSFileProviderItemIdentifier, recursive: Bool = false) {
        container = containerItemIdentifier
        includesDescendants = recursive
        super.init()
    }
    func invalidate() {}

    func enumerateItems(for observer: NSFileProviderEnumerationObserver, startingAt page: NSFileProviderPage) {
        do {
            let entries = try listing()
            try persist(entries, at: anchor(for: entries))
            observer.didEnumerate(entries)
            observer.finishEnumerating(upTo: nil)
        } catch { observer.finishEnumeratingWithError(error) }
    }
    func enumerateChanges(for observer: NSFileProviderChangeObserver, from oldAnchor: NSFileProviderSyncAnchor) {
        do {
            let entries = try listing()
            let next = anchor(for: entries)
            if oldAnchor == next {
                try persist(entries, at: next)
                observer.finishEnumeratingChanges(upTo: next, moreComing: false)
                return
            }
            let previous: [String]
            do { previous = try JSONDecoder().decode([String].self, from: Data(contentsOf: snapshotURL(oldAnchor))) }
            catch { throw NSFileProviderError(.syncAnchorExpired) }
            let present = Set(entries.map { $0.itemIdentifier.rawValue })
            let deleted = previous.filter { !present.contains($0) }.sorted().map { NSFileProviderItemIdentifier($0) }
            try persist(entries, at: next)
            if !deleted.isEmpty { observer.didDeleteItems(withIdentifiers: deleted) }
            if !entries.isEmpty { observer.didUpdate(entries) }
            observer.finishEnumeratingChanges(upTo: next, moreComing: false)
        } catch { observer.finishEnumeratingWithError(error) }
    }
    func currentSyncAnchor(completionHandler: @escaping (NSFileProviderSyncAnchor?) -> Void) {
        do {
            let entries = try listing()
            let value = anchor(for: entries)
            try persist(entries, at: value)
            completionHandler(value)
        } catch { completionHandler(nil) }
    }

    private func listing() throws -> [FileProviderItem] {
        let root = FileProviderExtension.providerRoot
        let directory = container == .rootContainer ? root : root.appendingPathComponent(container.rawValue)
        guard manager.fileExists(atPath: directory.path) else { return [] }
        var entries: [FileProviderItem] = []
        func visit(_ folder: URL, parent: NSFileProviderItemIdentifier) throws {
            let children = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let name = child.lastPathComponent
                guard !FileProviderRules.isHiddenName(name, in: parent) else { continue }
                if parent == .rootContainer,
                   SharedFolderVisibility.allFolderNames.contains(name),
                   !SharedFolderVisibility.visibleFolderNames.contains(name) { continue }
                let item = FileProviderItem(url: child, parentIdentifier: parent)
                entries.append(item)
                let type = try manager.attributesOfItem(atPath: child.path)[.type] as? FileAttributeType
                if includesDescendants, type == .typeDirectory { try visit(child, parent: item.itemIdentifier) }
            }
        }
        try visit(directory, parent: container)
        return entries
    }
    private func anchor(for entries: [FileProviderItem]) -> NSFileProviderSyncAnchor {
        var digest = SHA256()
        for item in entries.sorted(by: { $0.itemIdentifier.rawValue < $1.itemIdentifier.rawValue }) {
            let id = Data(item.itemIdentifier.rawValue.utf8)
            let metadata = item.itemVersion.metadataVersion
            let size = item.documentSize?.stringValue ?? ""
            digest.update(data: Data("\(id.count):".utf8))
            digest.update(data: id)
            digest.update(data: Data("\(metadata.count):".utf8))
            digest.update(data: metadata)
            digest.update(data: Data("\(size.count):\(size)\n".utf8))
        }
        return .init(Data(digest.finalize().prefix(8)))
    }
    private var snapshotDirectory: URL {
        let scope = container.rawValue + "\n" + (includesDescendants ? "recursive" : "directory")
        let key = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
        return FileProviderExtension.providerRoot.deletingLastPathComponent()
            .appendingPathComponent("SenkoConfig/FileProviderSync", isDirectory: true)
            .appendingPathComponent(key, isDirectory: true)
    }
    private func snapshotURL(_ anchor: NSFileProviderSyncAnchor) -> URL {
        let key = anchor.rawValue.map { String(format: "%02x", $0) }.joined()
        return snapshotDirectory.appendingPathComponent(key + ".json")
    }
    private func persist(_ entries: [FileProviderItem], at anchor: NSFileProviderSyncAnchor) throws {
        let ids = entries.map { $0.itemIdentifier.rawValue }.sorted()
        try manager.createDirectory(at: snapshotDirectory, withIntermediateDirectories: true)
        try JSONEncoder().encode(ids).write(to: snapshotURL(anchor), options: .atomic)
        let saved = (try? manager.contentsOfDirectory(at: snapshotDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let ordered = saved.filter { $0.pathExtension == "json" }.sorted {
            let left = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left == right ? $0.lastPathComponent < $1.lastPathComponent : left > right
        }
        for stale in ordered.dropFirst(16) { try? manager.removeItem(at: stale) }
    }
}
