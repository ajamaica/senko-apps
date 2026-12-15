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
        let folder = root.appendingPathComponent("shared")
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var rows: [String: Any] = [:]
        var first: NSFileProviderSyncAnchor?
        let enumerator = FileProviderEnumerator(containerItemIdentifier: .init("shared"))
        for index in 1...150 {
            let file = folder.appendingPathComponent("data.txt")
            try Data(String(index).utf8).write(to: file)
            try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))], ofItemAtPath: file.path)
            let observer = Observer()
            enumerator.enumerateItems(for: observer, startingAt: .init(Data()))
            enumerator.currentSyncAnchor { if first == nil { first = $0 } }
            if [1, 16, 32, 64, 128, 150].contains(index) {
                let files = (fm.enumerator(at: base.appendingPathComponent("SenkoConfig/FileProviderSync"), includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "json" }
                rows["retained-\(index)"] = files.count
            }
        }
        let old = Observer(); enumerator.enumerateChanges(for: old, from: first!); rows["old-anchor"] = old.record
        try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted]).write(to: base.appendingPathComponent("observations.json"))
    }
}
