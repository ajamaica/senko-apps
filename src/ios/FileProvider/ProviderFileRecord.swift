import FileProvider
import Foundation
import UniformTypeIdentifiers

final class FileProviderItem: NSObject, NSFileProviderItem {
    private let location: URL
    private let rootRecord: Bool
    private let properties: [FileAttributeKey: Any]
    let parentItemIdentifier: NSFileProviderItemIdentifier

    init(url: URL, parentIdentifier: NSFileProviderItemIdentifier, isRoot: Bool = false) {
        location = url
        rootRecord = isRoot
        parentItemIdentifier = parentIdentifier
        properties = (try? FileManager.default.attributesOfItem(atPath: url.path)) ?? [:]
        super.init()
    }

    var itemIdentifier: NSFileProviderItemIdentifier {
        if rootRecord { return .rootContainer }
        let prefix = FileProviderExtension.providerRoot.path + "/"
        let path = location.path
        return .init(path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path)
    }
    var filename: String { rootRecord ? "Senko" : location.lastPathComponent }
    var contentType: UTType {
        if properties[.type] as? FileAttributeType == .typeDirectory { return .folder }
        return UTType(filenameExtension: location.pathExtension) ?? .data
    }
    var capabilities: NSFileProviderItemCapabilities {
        let path = itemIdentifier.rawValue
        let first = path.split(separator: "/").first.map(String.init)
        if rootRecord || first == "memory" || first == "skills" { return [.allowsReading] }
        if path == "shared" { return [.allowsReading, .allowsWriting] }
        return [.allowsReading, .allowsWriting, .allowsRenaming, .allowsReparenting, .allowsDeleting]
    }
    var documentSize: NSNumber? { properties[.size] as? NSNumber }
    var creationDate: Date? { properties[.creationDate] as? Date }
    var contentModificationDate: Date? { properties[.modificationDate] as? Date }
    var itemVersion: NSFileProviderItemVersion {
        .init(contentVersion: timestampBytes(), metadataVersion: timestampBytes())
    }
    private func timestampBytes() -> Data {
        Data(String((contentModificationDate ?? Date()).timeIntervalSince1970).utf8)
    }
}
