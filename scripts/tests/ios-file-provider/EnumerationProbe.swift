import Foundation
import FileProvider

final class Observer: NSObject, NSFileProviderEnumerationObserver, NSFileProviderChangeObserver {
    var items: [String] = []
    var updated: [String] = []
    var deleted: [String] = []
    var error: NSError?
    var anchor: NSFileProviderSyncAnchor?
    var more = false
    func didEnumerate(_ values: [NSFileProviderItem]) { items += values.map { $0.itemIdentifier.rawValue } }
    func finishEnumerating(upTo nextPage: NSFileProviderPage?) {}
    func finishEnumeratingWithError(_ error: Error) { self.error = error as NSError }
    func didUpdate(_ values: [NSFileProviderItem]) { updated += values.map { $0.itemIdentifier.rawValue } }
    func didDeleteItems(withIdentifiers identifiers: [NSFileProviderItemIdentifier]) { deleted += identifiers.map(\.rawValue) }
    func finishEnumeratingChanges(upTo syncAnchor: NSFileProviderSyncAnchor, moreComing: Bool) { anchor = syncAnchor; more = moreComing }
    var record: [String: Any] {
        ["items": items.sorted(), "updated": updated.sorted(), "deleted": deleted.sorted(), "more": more,
         "errorDomain": error?.domain ?? "", "errorCode": error?.code ?? 0,
         "anchorPresent": anchor != nil]
    }
}
@main struct Probe {
    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        let root = base.appendingPathComponent("SenkoFileProvider")
        FileProviderExtension.providerRoot = root
        let fm = FileManager.default
        var rows: [String: Any] = [:]
        func write(_ path: String) throws {
            let url = root.appendingPathComponent(path)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: url)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)], ofItemAtPath: url.path)
        }
        for name in ["memory/note.md", "skills/tool.txt", "shared/a.txt", "shared/sub/b.txt", "shared/.hidden", "shared/logs/visible.txt", "shared/mounted-folders.json", "logs/hidden.txt", "mounted-folders.json", "other/x.txt", ".hidden/x", "NSFileProviderTrashContainerItemIdentifier/x", "shared/NSFileProviderWorkingSetContainerItemIdentifier/x"] { try write(name) }
        var anchors: [String: String] = [:]
        for (name, id, recursive) in [("root", NSFileProviderItemIdentifier.rootContainer, false), ("working", .rootContainer, true), ("shared", .init("shared"), false), ("nested", .init("shared/sub"), false), ("missing", .init("shared/missing"), false)] {
            let enumerator = FileProviderEnumerator(containerItemIdentifier: id, recursive: recursive)
            let observer = Observer()
            enumerator.enumerateItems(for: observer, startingAt: NSFileProviderPage(Data()))
            rows[name] = observer.record
            enumerator.currentSyncAnchor { if let anchor = $0 { anchors[name] = anchor.rawValue.base64EncodedString() } }
        }
        try JSONSerialization.data(withJSONObject: anchors, options: [.sortedKeys, .prettyPrinted]).write(to: base.appendingPathComponent("anchors.json"))
        let enumerator = FileProviderEnumerator(containerItemIdentifier: .init("shared"))
        let originalAnchor = NSFileProviderSyncAnchor(Data(base64Encoded: anchors["shared"]!)!)
        let unchanged = Observer(); enumerator.enumerateChanges(for: unchanged, from: originalAnchor); rows["unchanged"] = unchanged.record
        try fm.removeItem(at: root.appendingPathComponent("shared/a.txt"))
        try write("shared/new.txt")
        let changed = Observer(); enumerator.enumerateChanges(for: changed, from: originalAnchor); rows["changed"] = changed.record
        let unknown = Observer(); enumerator.enumerateChanges(for: unknown, from: NSFileProviderSyncAnchor(Data([1, 2, 3]))); rows["unknown"] = unknown.record
        SharedFolderVisibility.visibleFolderNames = ["memory"]
        let hidden = Observer(); FileProviderEnumerator(containerItemIdentifier: .rootContainer, recursive: true).enumerateChanges(for: hidden, from: NSFileProviderSyncAnchor(Data(base64Encoded: anchors["working"]!)!)); rows["visibility"] = hidden.record
        try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted]).write(to: base.appendingPathComponent("observations.json"))
        let generated = (fm.enumerator(at: base, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { !["probe", "observations.json", "compile.log", "receipt.json", "run.log"].contains($0.lastPathComponent) }.map { $0.path.replacingOccurrences(of: base.path + "/", with: "") }.sorted()
        try JSONSerialization.data(withJSONObject: generated, options: [.prettyPrinted]).write(to: base.appendingPathComponent("files.json"))
    }
}
