import Foundation
import FileProvider
import UniformTypeIdentifiers
enum FixtureClock { static let now = Date(timeIntervalSince1970: 1_700_000_000) }

@main struct Probe {
    static func main() throws {
        let base = URL(fileURLWithPath: CommandLine.arguments[1]).resolvingSymlinksInPath()
        FileProviderExtension.providerRoot = base.appendingPathComponent("SenkoFileProvider")
        let fm = FileManager.default
        let root = FileProviderExtension.providerRoot
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let paths = ["memory", "skills", "shared", "other", "shared/sub", "shared/Bundle.app", "shared/Folder.pages"]
        for name in paths { try fm.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true) }
        for name in ["memory/note.md", "skills/tool.txt", "shared/file.txt", "shared/file.bin", "shared/.hidden", "other/x", "shared/sub/hello 😀.json"] {
            try Data("example".utf8).write(to: root.appendingPathComponent(name))
        }
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("shared/link").path, withDestinationPath: "file.txt")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        for url in [root] + (fm.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []) {
            try? fm.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        }
        var output: [[String: Any]] = []
        func append(_ path: String, parent: NSFileProviderItemIdentifier, isRoot: Bool = false) {
            let item = FileProviderItem(url: path.isEmpty ? root : root.appendingPathComponent(path), parentIdentifier: parent, isRoot: isRoot)
            var row: [String: Any] = ["path": path, "root": isRoot, "id": item.itemIdentifier.rawValue,
                "parent": item.parentItemIdentifier.rawValue, "name": item.filename,
                "type": item.contentType.identifier, "capabilities": item.capabilities.rawValue]
            let protocolItem: NSFileProviderItem = item
            row["size"] = (protocolItem.documentSize ?? nil)?.intValue ?? -1
            row["created"] = (protocolItem.creationDate ?? nil)?.timeIntervalSince1970 ?? -1
            row["modified"] = (protocolItem.contentModificationDate ?? nil)?.timeIntervalSince1970 ?? -1
            row["versionContent"] = protocolItem.itemVersion?.contentVersion.base64EncodedString() ?? "nil"
            row["versionMetadata"] = protocolItem.itemVersion?.metadataVersion.base64EncodedString() ?? "nil"
            row["downloaded"] = protocolItem.isDownloaded.map { $0 as Any } ?? NSNull()
            row["uploaded"] = protocolItem.isUploaded.map { $0 as Any } ?? NSNull()
            if path == "shared/link", let attributes = try? fm.attributesOfItem(atPath: root.appendingPathComponent(path).path) {
                let created = (attributes[.creationDate] as? Date)?.timeIntervalSince1970
                let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970
                row["created"] = (row["created"] as? Double) == created ? "matches-lstat" : "mismatch"
                row["modified"] = (row["modified"] as? Double) == modified ? "matches-lstat" : "mismatch"
                let version = Data(String(modified!).utf8).base64EncodedString()
                row["versionContent"] = (row["versionContent"] as? String) == version ? "matches-lstat" : "mismatch"
                row["versionMetadata"] = (row["versionMetadata"] as? String) == version ? "matches-lstat" : "mismatch"
            }
            output.append(row)
        }
        append("", parent: .rootContainer, isRoot: true)
        for path in paths + ["memory/note.md", "skills/tool.txt", "shared/file.txt", "shared/file.bin", "shared/.hidden", "other/x", "shared/sub/hello 😀.json", "shared/link", "shared/missing"] {
            let parent = (path as NSString).deletingLastPathComponent
            append(path, parent: parent.isEmpty ? .rootContainer : .init(parent))
        }
        let changingURL = root.appendingPathComponent("shared/file.txt")
        let changing = FileProviderItem(url: changingURL, parentIdentifier: .init("shared"))
        let before = (changing as NSFileProviderItem).documentSize ?? nil
        try Data("a longer changed file".utf8).write(to: changingURL)
        let after = (changing as NSFileProviderItem).documentSize ?? nil
        output.append(["case": "metadata-after-initialization", "before": before?.intValue ?? -1, "after": after?.intValue ?? -1])
        try JSONSerialization.data(withJSONObject: output, options: [.sortedKeys, .prettyPrinted]).write(to: base.appendingPathComponent("observations.json"))
    }
}
