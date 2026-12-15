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
        FileProviderExtension.providerRoot = base.appendingPathComponent("SenkoFileProvider")
        let saved = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: base.appendingPathComponent("anchors.json")))
        var rows: [String: Any] = [:]
        for (name, id, recursive) in [("shared", NSFileProviderItemIdentifier("shared"), false), ("working", .rootContainer, true)] {
            let observer = Observer()
            let token = NSFileProviderSyncAnchor(Data(base64Encoded: saved[name]!)!)
            FileProviderEnumerator(containerItemIdentifier: id, recursive: recursive).enumerateChanges(for: observer, from: token)
            rows[name] = observer.record
        }
        try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted]).write(to: base.appendingPathComponent("observations.json"))
    }
}
