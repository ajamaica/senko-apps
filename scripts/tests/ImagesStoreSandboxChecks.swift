import Foundation
import Darwin

enum AIChatViewModel {
    static var senkoSharedPersistentDir: URL { URL(fileURLWithPath: CommandLine.arguments[1]) }
}
enum SharedContainerStore { static let appGroupID = "unused-in-store-checks" }
struct PhotoCraftSession {
    init(bytes: Data, native: Bool) throws { throw ImagesFailure.corrupt }
    func close() throws {}
    func inspect() throws -> (bytes: Data, unused: Bool) { throw ImagesFailure.corrupt }
}

@main
enum ImagesStoreSandboxChecks {
    static func rejects(_ action: () throws -> Void) {
        do { try action(); fatalError("Unsafe path was accepted") } catch {}
    }

    static func main() throws {
        let container = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let ancestor = container.deletingLastPathComponent()
        let descriptor = open(ancestor.path, O_RDONLY | O_DIRECTORY)
        precondition(descriptor < 0 && (errno == EPERM || errno == EACCES), "Sandbox did not deny the ancestor")

        let root = container.appendingPathComponent("SenkoFileProvider/shared/Images")
        // Reproduce the old filesystem-root walk's failure under this sandbox.
        rejects { _ = try ImagesStore(root: root).list() }
        let store = ImagesStore(root: root, trustedContainer: container)
        let empty = try store.list()
        precondition(empty.projects.isEmpty)
        let item = ImagesStore.Record(id: ImagesProjectID(), title: "Sandbox", modified: Date(), native: Data([1, 2, 3]), thumbnail: Data())
        try store.write(item)
        let reopened = ImagesStore(root: root, trustedContainer: container)
        let loaded = try reopened.load(item.id)
        let listing = try reopened.list()
        precondition(loaded.native == item.native)
        precondition(listing.projects.map(\.id) == [item.id])
        // The OS may grant a container through /var's system alias. The app
        // must not need to canonicalize or read any parent of that grant.
        if container.path.hasPrefix("/private/var/") {
            let alias = URL(fileURLWithPath: String(container.path.dropFirst("/private".count)), isDirectory: true)
            let aliasedStore = ImagesStore(root: alias.appendingPathComponent("SenkoFileProvider/shared/Images"), trustedContainer: alias)
            let aliasedRecord = try aliasedStore.load(item.id)
            precondition(aliasedRecord.native == item.native)
        }
        try reopened.delete(item.id)

        let outside = container.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let link = container.appendingPathComponent("linked")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        rejects { _ = try ImagesStore(root: link.appendingPathComponent("Images"), trustedContainer: container).list() }
        precondition(!FileManager.default.fileExists(atPath: outside.appendingPathComponent("Images").path))
        rejects { _ = try ImagesStore(root: ancestor, trustedContainer: container).list() }
        rejects { _ = try ImagesStore(root: URL(fileURLWithPath: container.path + "-sibling"), trustedContainer: container).list() }
        rejects { _ = try ImagesStore(root: URL(string: container.absoluteString + "../escape")!, trustedContainer: container).list() }

        try store.write(item)
        let project = store.projectURL(item.id)
        try FileManager.default.linkItem(at: project, to: root.appendingPathComponent("hardlink"))
        rejects { _ = try store.load(item.id) }
        rejects { try store.write(item) }
        rejects { try store.delete(item.id) }
        try FileManager.default.removeItem(at: root.appendingPathComponent("hardlink"))
        try store.delete(item.id)
        try FileManager.default.createSymbolicLink(at: project, withDestinationURL: outside.appendingPathComponent("target"))
        rejects { _ = try store.load(item.id) }
        rejects { try store.write(item) }
        rejects { try store.delete(item.id) }
        print("PASS: restricted ancestor reproduced; anchored create/list/save/reopen/delete and path protections verified")
    }
}
