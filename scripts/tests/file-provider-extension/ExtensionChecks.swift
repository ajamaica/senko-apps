import FileProvider
import UniformTypeIdentifiers
import XCTest
@testable import FileProviderHost

private typealias ID = NSFileProviderItemIdentifier

private final class Template: NSObject, NSFileProviderItem {
    let itemIdentifier: NSFileProviderItemIdentifier
    let parentItemIdentifier: NSFileProviderItemIdentifier
    let filename: String
    let contentType: UTType

    init(_ id: String = "new", parent: NSFileProviderItemIdentifier, name: String, type: UTType = .plainText) {
        itemIdentifier = NSFileProviderItemIdentifier(id)
        parentItemIdentifier = parent
        filename = name
        contentType = type
    }

    var itemVersion: NSFileProviderItemVersion {
        NSFileProviderItemVersion(contentVersion: Data([1]), metadataVersion: Data([1]))
    }
}

/// A template that leaves out the optional content type.
private final class UntypedTemplate: NSObject, NSFileProviderItem {
    let itemIdentifier = NSFileProviderItemIdentifier("new")
    let parentItemIdentifier: NSFileProviderItemIdentifier
    let filename: String

    init(parent: NSFileProviderItemIdentifier, name: String) {
        parentItemIdentifier = parent
        filename = name
    }

    var itemVersion: NSFileProviderItemVersion {
        NSFileProviderItemVersion(contentVersion: Data([1]), metadataVersion: Data([1]))
    }
}

/// Counts how often a completion runs, because "exactly once" is a contract.
private final class Calls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(item: NSFileProviderItem?, url: URL?, error: Error?, fields: NSFileProviderItemFields, fetch: Bool)] = []
    let done = DispatchSemaphore(value: 0)

    func record(item: NSFileProviderItem? = nil, url: URL? = nil, error: Error?,
                fields: NSFileProviderItemFields = [], fetch: Bool = false) {
        lock.withLock { calls.append((item, url, error, fields, fetch)) }
        done.signal()
    }

    var count: Int { lock.withLock { calls.count } }
    var last: (item: NSFileProviderItem?, url: URL?, error: Error?, fields: NSFileProviderItemFields, fetch: Bool) {
        lock.withLock { calls[calls.count - 1] }
    }
}

class ExtensionFixture: XCTestCase {
    fileprivate var sut: FileProviderExtension!
    fileprivate let domain = NSFileProviderDomain(identifier: .init("checks"), displayName: "Checks")
    fileprivate var root: URL { FileProviderExtension.providerRoot }
    fileprivate var version: NSFileProviderItemVersion {
        NSFileProviderItemVersion(contentVersion: Data([1]), metadataVersion: Data([1]))
    }

    override func setUpWithError() throws {
        // Never let these checks reach a real App Group.
        let home = try XCTUnwrap(ProcessInfo.processInfo.environment["FP_HOST_HOME"])
        guard root.resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath: home).resolvingSymlinksInPath().path + "/") else {
            fatalError("Provider root escaped the scratch home: \(root.path)")
        }
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
        sut = FileProviderExtension(domain: domain)
    }

    fileprivate func put(_ text: String, at relative: String) throws {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    fileprivate func text(_ relative: String) -> String? {
        (try? Data(contentsOf: root.appendingPathComponent(relative))).map { String(decoding: $0, as: UTF8.self) }
    }

    fileprivate func incoming(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try data.write(to: url)
        return url
    }

    @discardableResult
    fileprivate func create(_ name: String, parent: ID = ID("shared"), type: UTType? = .plainText, contents: URL? = nil,
                            options: NSFileProviderCreateItemOptions = [], calls: Calls = Calls()) -> (Progress, Calls) {
        let template: NSFileProviderItem = type.map { Template(parent: parent, name: name, type: $0) }
            ?? UntypedTemplate(parent: parent, name: name)
        let progress = sut.createItem(basedOn: template, fields: [.filename, .contents],
                                      contents: contents, options: options, request: NSFileProviderRequest()) { item, fields, fetch, error in
            calls.record(item: item, error: error, fields: fields, fetch: fetch)
        }
        return (progress, calls)
    }

    @discardableResult
    fileprivate func fetch(_ id: ID, calls: Calls = Calls()) -> (Progress, Calls) {
        let progress = sut.fetchContents(for: id, version: nil, request: NSFileProviderRequest()) { url, item, error in
            calls.record(item: item, url: url, error: error)
        }
        return (progress, calls)
    }

    @discardableResult
    fileprivate func delete(_ id: ID, options: NSFileProviderDeleteItemOptions = [], calls: Calls = Calls()) -> (Progress, Calls) {
        let progress = sut.deleteItem(identifier: id, baseVersion: version, options: options, request: NSFileProviderRequest()) { error in
            calls.record(error: error)
        }
        return (progress, calls)
    }

    fileprivate func finish(_ calls: Calls, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(calls.done.wait(timeout: .now() + 60), .success, file: file, line: line)
    }

    /// Everything queued before this has completed.
    fileprivate func drain() {
        let (_, calls) = delete(ID("shared/.drain"))
        finish(calls)
    }

    /// Runs `body` while the operation queue is held by a completion that hasn't returned.
    fileprivate func whileQueueIsBusy(_ body: () -> Void) {
        try? put("busy", at: "shared/.busy")
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        _ = sut.fetchContents(for: ID("shared/.busy"), version: nil, request: NSFileProviderRequest()) { url, _, _ in
            entered.signal()
            release.wait()
            url.map { try? FileManager.default.removeItem(at: $0) }
        }
        entered.wait()
        body()
        release.signal()
    }

    fileprivate func modify(_ id: String, parent: ID, name: String, fields: NSFileProviderItemFields, contents: URL? = nil,
                            calls: Calls = Calls()) -> (Progress, Calls) {
        let progress = sut.modifyItem(Template(id, parent: parent, name: name), baseVersion: version, changedFields: fields,
                                      contents: contents, request: NSFileProviderRequest()) { item, fields, fetch, error in
            calls.record(item: item, error: error, fields: fields, fetch: fetch)
        }
        return (progress, calls)
    }

    fileprivate func XCTAssertCode(_ error: Error?, _ expected: Error, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual((error as NSError?)?.domain, (expected as NSError).domain, file: file, line: line)
        XCTAssertEqual((error as NSError?)?.code, (expected as NSError).code, file: file, line: line)
    }
}

final class ExtensionChecks: ExtensionFixture {
    func testStartupRepairsAndTraces() throws {
        let fake = root.appendingPathComponent("NSFileProviderTrashContainerItemIdentifier/lost.txt")
        try FileManager.default.createDirectory(at: fake.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("lost".utf8).write(to: fake)
        let staging = root.deletingLastPathComponent().appendingPathComponent("SenkoConfig/FileProviderStaging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try Data("crash".utf8).write(to: staging.appendingPathComponent("left"))

        sut = FileProviderExtension(domain: domain)

        XCTAssertEqual(text("shared/_recovered_trash/lost.txt"), "lost")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fake.deletingLastPathComponent().path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        for name in FileProviderExtension.topLevelSubdirs {
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path))
        }

        let trace = root.deletingLastPathComponent().appendingPathComponent("SenkoConfig/fp-sync-trace.log")
        let deadline = Date().addingTimeInterval(5)
        var log = ""
        while Date() < deadline, !log.contains("init domain=checks") {
            log = (try? String(contentsOf: trace, encoding: .utf8)) ?? ""
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(log.contains("init domain=checks ver="), log)
        XCTAssertTrue(log.contains(" providerRoot=\(root.path) resolved="), log)
    }

    func testItemLookups() throws {
        try put("x", at: "shared/a/b.txt")
        let found = Calls()
        _ = sut.item(for: ID("shared/a/b.txt"), request: NSFileProviderRequest()) { item, error in found.record(item: item, error: error) }
        finish(found)
        XCTAssertEqual(found.last.item?.parentItemIdentifier, ID("shared/a"))
        XCTAssertEqual(found.last.item?.itemIdentifier, ID("shared/a/b.txt"))

        for id in [.trashContainer, ID("shared/none"), ID("../x")] as [ID] {
            let calls = Calls()
            _ = sut.item(for: id, request: NSFileProviderRequest()) { item, error in calls.record(item: item, error: error) }
            finish(calls)
            XCTAssertNil(calls.last.item)
            XCTAssertCode(calls.last.error, FileProviderFailure.noSuchItem)
        }

        let rootCalls = Calls()
        _ = sut.item(for: .rootContainer, request: NSFileProviderRequest()) { item, error in rootCalls.record(item: item, error: error) }
        finish(rootCalls)
        XCTAssertEqual(rootCalls.last.item?.itemIdentifier, .rootContainer)
        XCTAssertEqual(rootCalls.last.item?.filename, "Senko")
    }

    func testEnumerators() throws {
        XCTAssertNoThrow(try sut.enumerator(for: .rootContainer, request: NSFileProviderRequest()))
        XCTAssertNoThrow(try sut.enumerator(for: .workingSet, request: NSFileProviderRequest()))
        XCTAssertNoThrow(try sut.enumerator(for: .trashContainer, request: NSFileProviderRequest()))
        XCTAssertNoThrow(try sut.enumerator(for: ID("shared"), request: NSFileProviderRequest()))
        XCTAssertThrowsError(try sut.enumerator(for: ID("shared/../.."), request: NSFileProviderRequest()))
    }

    func testWritesReturnNoRemainingFieldsAndCompleteOnce() throws {
        let (progress, calls) = create("a.txt", contents: try incoming(Data("hello".utf8)))
        finish(calls)
        drain()
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls.last.error)
        XCTAssertEqual(calls.last.fields, [])
        XCTAssertFalse(calls.last.fetch)
        XCTAssertEqual(calls.last.item?.itemIdentifier, ID("shared/a.txt"))
        XCTAssertEqual(progress.completedUnitCount, 1)
        XCTAssertEqual(text("shared/a.txt"), "hello")
    }

    func testAFailedCallCompletesOnceWithThePolicyError() {
        let (_, calls) = create("a.txt", parent: ID("memory"))
        finish(calls)
        drain()
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls.last.item)
        XCTAssertCode(calls.last.error, FileProviderFailure.denied)
    }

    func testFolderAndSymlinkTemplates() {
        let (_, folder) = create("sub", type: .folder)
        finish(folder)
        XCTAssertNil(folder.last.error)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("shared/sub").path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)

        let (_, link) = create("l", type: .symbolicLink)
        finish(link)
        XCTAssertCode(link.last.error, FileProviderFailure.unsupported)

        for (name, type) in [("untyped", nil), ("directory", UTType.directory)] as [(String, UTType?)] {
            let (_, made) = create(name, type: type)
            finish(made)
            XCTAssertNil(made.last.error)
            var isFolder: ObjCBool = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("shared/\(name)").path, isDirectory: &isFolder))
            XCTAssertTrue(isFolder.boolValue, name)
        }
    }

    func testHiddenNamesAreRefusedThroughTheFramework() {
        let (_, calls) = create(".hidden", contents: nil)
        finish(calls)
        XCTAssertCode(calls.last.error, FileProviderFailure.invalidName)
    }

    func testMayAlreadyExistOptionReachesTheDisk() throws {
        try put("existing", at: "shared/a.txt")
        let (_, collision) = create("a.txt", contents: try incoming(Data("new".utf8)))
        finish(collision)
        XCTAssertCode(collision.last.error, FileProviderFailure.collision)

        let (_, same) = create("a.txt", contents: try incoming(Data("existing".utf8)), options: .mayAlreadyExist)
        finish(same)
        XCTAssertNil(same.last.error)
        XCTAssertEqual(same.last.item?.itemIdentifier, ID("shared/a.txt"))
        XCTAssertFalse(same.last.fetch)

        let (_, differing) = create("a.txt", contents: try incoming(Data("new".utf8)), options: .mayAlreadyExist)
        finish(differing)
        XCTAssertNil(differing.last.error)
        XCTAssertEqual(differing.last.item?.itemIdentifier, ID("shared/a (1).txt"))
        XCTAssertEqual(text("shared/a.txt"), "existing")
        XCTAssertEqual(text("shared/a (1).txt"), "new")

        // Reimports of trees only Senko writes return what is there instead of failing for ever.
        try put("skill", at: "skills/s/SKILL.md")
        let (_, folder) = create("memory", parent: .rootContainer, type: .folder, options: .mayAlreadyExist)
        finish(folder)
        XCTAssertNil(folder.last.error)
        XCTAssertEqual(folder.last.item?.itemIdentifier, ID("memory"))
        let (_, stale) = create("SKILL.md", parent: ID("skills/s"), contents: try incoming(Data("edited".utf8)), options: .mayAlreadyExist)
        finish(stale)
        XCTAssertNil(stale.last.error)
        XCTAssertTrue(stale.last.fetch)
        XCTAssertEqual(text("skills/s/SKILL.md"), "skill")
    }

    func testRefusedDeletesAreRejectedDeletionsAndModifiesKeepThePolicyCode() throws {
        try put("note", at: "memory/note.md")
        for id in [ID("shared"), ID("memory/note.md"), .rootContainer] {
            let (_, calls) = delete(id, options: .recursive)
            finish(calls)
            XCTAssertCode(calls.last.error, NSFileProviderError(.deletionRejected))
        }
        XCTAssertEqual(text("memory/note.md"), "note")

        let (_, rename) = modify("memory/note.md", parent: ID("memory"), name: "b.md", fields: .filename)
        finish(rename)
        XCTAssertCode(rename.last.error, FileProviderFailure.denied)

        let (_, metadata) = modify("memory/note.md", parent: ID("memory"), name: "note.md", fields: [.lastUsedDate, .tagData])
        finish(metadata)
        XCTAssertNil(metadata.last.error)
        XCTAssertEqual(metadata.last.item?.itemIdentifier, ID("memory/note.md"))
    }

    func testPackageSavesThroughTheFramework() throws {
        func package(_ text: String) throws -> URL {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("doc.rtfd")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url.appendingPathComponent("TXT.rtf"))
            return url
        }
        try put("v1", at: "shared/a/doc.rtfd/TXT.rtf")
        for (type, version) in [(UTType.rtfd, "v2"), (.package, "v3"), (.data, "v4"), (.folder, "v5")] {
            let calls = Calls()
            _ = sut.modifyItem(Template("shared/a/doc.rtfd", parent: ID("shared/a"), name: "doc.rtfd", type: type), baseVersion: self.version,
                               changedFields: .contents, contents: try package(version), request: NSFileProviderRequest()) { item, fields, fetch, error in
                calls.record(item: item, error: error, fields: fields, fetch: fetch)
            }
            finish(calls)
            XCTAssertNil(calls.last.error, type.identifier)
            XCTAssertEqual(text("shared/a/doc.rtfd/TXT.rtf"), version)
        }
        let refused = Calls()
        _ = sut.modifyItem(Template("shared/a/doc.rtfd", parent: ID("shared/a"), name: "doc.rtfd", type: .plainText), baseVersion: self.version,
                           changedFields: .contents, contents: try package("v6"), request: NSFileProviderRequest()) { item, fields, fetch, error in
            refused.record(item: item, error: error, fields: fields, fetch: fetch)
        }
        finish(refused)
        XCTAssertCode(refused.last.error, FileProviderFailure.denied)
        XCTAssertEqual(text("shared/a/doc.rtfd/TXT.rtf"), "v5")
    }

    func testFileSystemErrorsReachTheSystemAsKnownErrors() throws {
        // The contents URL vanished: a POSIX or Cocoa "no such file" must not reach the system raw.
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString)")
        let (_, calls) = create("a.txt", contents: gone)
        finish(calls)
        let error = try XCTUnwrap(calls.last.error as NSError?)
        XCTAssertTrue([NSCocoaErrorDomain, NSFileProviderErrorDomain].contains(error.domain), "\(error)")
        XCTAssertNil(text("shared/a.txt"))
    }

    func testModifyThroughTheFramework() throws {
        try put("old", at: "shared/a.txt")
        let calls = Calls()
        _ = sut.modifyItem(Template("shared/a.txt", parent: ID("shared"), name: "b.txt"), baseVersion: version,
                           changedFields: [.filename, .contents], contents: try incoming(Data("new".utf8)),
                           request: NSFileProviderRequest()) { item, fields, fetch, error in
            calls.record(item: item, error: error, fields: fields, fetch: fetch)
        }
        finish(calls)
        XCTAssertNil(calls.last.error)
        XCTAssertEqual(calls.last.fields, [])
        XCTAssertFalse(calls.last.fetch)
        XCTAssertEqual(calls.last.item?.itemIdentifier, ID("shared/b.txt"))
        XCTAssertEqual(text("shared/b.txt"), "new")
        XCTAssertNil(text("shared/a.txt"))
    }

    func testMoveToTrashIsRefusedWithThePolicyError() throws {
        try put("data", at: "shared/a.txt")
        let calls = Calls()
        _ = sut.modifyItem(Template("shared/a.txt", parent: .trashContainer, name: "a.txt"), baseVersion: version,
                           changedFields: .parentItemIdentifier, contents: nil, request: NSFileProviderRequest()) { item, fields, fetch, error in
            calls.record(item: item, error: error, fields: fields, fetch: fetch)
        }
        finish(calls)
        XCTAssertCode(calls.last.error, FileProviderFailure.denied)
        XCTAssertEqual(text("shared/a.txt"), "data")
    }

    func testRecursiveOptionReachesTheDisk() throws {
        try put("keep", at: "shared/full/a.txt")
        let (_, refused) = delete(ID("shared/full"))
        finish(refused)
        XCTAssertCode(refused.last.error, FileProviderFailure.notEmpty)
        XCTAssertEqual(text("shared/full/a.txt"), "keep")

        let (_, allowed) = delete(ID("shared/full"), options: .recursive)
        finish(allowed)
        XCTAssertNil(allowed.last.error)
        XCTAssertNil(text("shared/full/a.txt"))
    }

    func testFetchUsesAFreshFileAndKeepsTheOriginal() throws {
        try put("hello", at: "shared/a.txt")
        let (_, calls) = fetch(ID("shared/a.txt"))
        finish(calls)
        let url = try XCTUnwrap(calls.last.url)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "hello")
        XCTAssertNotEqual(url.path, root.appendingPathComponent("shared/a.txt").path)
        XCTAssertEqual(calls.last.item?.itemIdentifier, ID("shared/a.txt"))
    }

    // MARK: Cancellation

    func testCancelBeforeWorkStartsDoesNoWorkAndCompletesOnce() throws {
        try put("keep", at: "shared/a.txt")
        var requests: [(Progress, Calls)] = []
        let source = try incoming(Data("x".utf8))
        whileQueueIsBusy {
            requests.append(fetch(ID("shared/a.txt")))
            requests.append(create("new.txt", contents: source))
            requests.append(delete(ID("shared/a.txt")))
            for (progress, _) in requests { progress.cancel() }
            // The replies come from the cancellation handler, while the queue is still held.
            for (_, calls) in requests { finish(calls) }
        }
        drain()
        for (_, calls) in requests {
            XCTAssertEqual(calls.count, 1)
            XCTAssertCode(calls.last.error, FileProviderFailure.cancelled)
        }
        XCTAssertEqual(text("shared/a.txt"), "keep")
        XCTAssertNil(text("shared/new.txt"))
    }

    func testCancelAfterCompletionChangesNothing() throws {
        let (progress, calls) = create("a.txt", contents: try incoming(Data("x".utf8)))
        finish(calls)
        progress.cancel()
        drain()
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls.last.error)
        XCTAssertEqual(text("shared/a.txt"), "x")
    }

    func testCancelledWriteOfALargeFileLeavesNoPartialFile() throws {
        let source = try incoming(Data(repeating: 7, count: 64 * 1024 * 1024))
        for attempt in 0..<20 {
            let name = "large-\(attempt).bin"
            let (progress, calls) = create(name, contents: source)
            // Race the staging step on purpose: either outcome is fine, a partial file is not.
            DispatchQueue.global().asyncAfter(deadline: .now() + .microseconds(attempt * 500)) { progress.cancel() }
            finish(calls)
            let target = root.appendingPathComponent("shared/\(name)")
            if calls.last.error == nil {
                XCTAssertEqual(try Data(contentsOf: target).count, 64 * 1024 * 1024)
            } else {
                XCTAssertCode(calls.last.error, FileProviderFailure.cancelled)
                XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
            }
        }
        drain()
        let staging = root.deletingLastPathComponent().appendingPathComponent("SenkoConfig/FileProviderStaging")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [], [])
    }

    func testLookupsDoNotWaitForTheWriteQueue() throws {
        try put("x", at: "shared/a.txt")
        whileQueueIsBusy {
            let calls = Calls()
            _ = sut.item(for: ID("shared/a.txt"), request: NSFileProviderRequest()) { item, error in calls.record(item: item, error: error) }
            XCTAssertEqual(calls.done.wait(timeout: .now() + 5), .success)
            XCTAssertEqual(calls.last.item?.itemIdentifier, ID("shared/a.txt"))
        }
    }

    func testCancelDuringARecursiveDeleteRepliesAtOnceAndKeepsTheFolder() throws {
        let folder = root.appendingPathComponent("shared/many")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for index in 0..<20_000 { FileManager.default.createFile(atPath: folder.appendingPathComponent("f\(index)").path, contents: nil) }

        let (progress, calls) = delete(ID("shared/many"), options: .recursive)
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, ((try? FileManager.default.contentsOfDirectory(atPath: folder.path).count) ?? 0) > 19_000 {
            usleep(200)
        }
        progress.cancel()
        finish(calls)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "the cancel replies before the delete ends")
        XCTAssertCode(calls.last.error, FileProviderFailure.cancelled)
        drain()
        XCTAssertEqual(calls.count, 1)
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
        XCTAssertGreaterThan(left, 0)
        XCTAssertLessThan(left, 20_000)

        let (_, again) = delete(ID("shared/many"), options: .recursive)
        finish(again)
        XCTAssertNil(again.last.error)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testCancelDuringAFetchLeavesNoCopy() throws {
        try Data(repeating: 4, count: 64 * 1024 * 1024).write(to: root.appendingPathComponent("shared/big.bin"))
        for attempt in 0..<20 {
            let (progress, calls) = fetch(ID("shared/big.bin"))
            DispatchQueue.global().asyncAfter(deadline: .now() + .microseconds(attempt * 300)) { progress.cancel() }
            finish(calls)
            drain()
            XCTAssertEqual(calls.count, 1)
            if let url = calls.last.url {
                XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? UInt64, 64 * 1024 * 1024)
                try FileManager.default.removeItem(at: url)
            } else {
                XCTAssertCode(calls.last.error, FileProviderFailure.cancelled)
            }
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)
                .filter { $0.hasPrefix(FileProviderDisk.fetchPrefix) }
            XCTAssertEqual(leftovers, [])
        }
    }

    // MARK: Races

    func testDeleteRacingAReadThroughTheQueueNeverGivesAPartialCopy() throws {
        let body = Data(repeating: 3, count: 4 * 1024 * 1024)
        for round in 0..<100 {
            let id = ID("shared/race-\(round)")
            try body.write(to: root.appendingPathComponent(id.rawValue))
            let reads = Calls(), deletes = Calls()
            DispatchQueue.concurrentPerform(iterations: 2) { side in
                if side == 0 { fetch(id, calls: reads) } else { delete(id, calls: deletes) }
            }
            finish(reads)
            finish(deletes)
            XCTAssertEqual(reads.count, 1)
            XCTAssertEqual(deletes.count, 1)
            XCTAssertNil(deletes.last.error)
            if let url = reads.last.url {
                XCTAssertEqual(try Data(contentsOf: url), body)
                try FileManager.default.removeItem(at: url)
            } else {
                XCTAssertCode(reads.last.error, FileProviderFailure.noSuchItem)
            }
        }
    }

    func testShellDeleteRacingAReadNeverGivesAPartialCopy() throws {
        let body = Data(repeating: 5, count: 8 * 1024 * 1024)
        for round in 0..<100 {
            let id = ID("shared/shell-\(round)")
            let url = root.appendingPathComponent(id.rawValue)
            try body.write(to: url)
            let (_, reads) = fetch(id)
            DispatchQueue.global().async { unlink(url.path) }
            finish(reads)
            XCTAssertEqual(reads.count, 1)
            if let copy = reads.last.url {
                XCTAssertEqual(try Data(contentsOf: copy), body)
                try FileManager.default.removeItem(at: copy)
            } else {
                XCTAssertNotNil(reads.last.error)
            }
        }
    }

    func testShellDeleteRacingADeleteStillSucceeds() throws {
        for round in 0..<200 {
            let id = ID("shared/both-\(round)")
            let url = root.appendingPathComponent(id.rawValue)
            try Data("x".utf8).write(to: url)
            DispatchQueue.global().async { unlink(url.path) }
            let (_, calls) = delete(id)
            finish(calls)
            XCTAssertNil(calls.last.error)
        }
    }

    func testConcurrentCreatesOfOneNameLeaveExactlyOneWinner() throws {
        let sources = try (0..<64).map { try incoming(Data("writer \($0)".utf8)) }
        let results = (0..<64).map { _ in Calls() }
        DispatchQueue.concurrentPerform(iterations: 64) { index in
            create("same.txt", contents: sources[index], calls: results[index])
        }
        results.forEach { finish($0) }
        let winners = results.filter { $0.last.error == nil }
        XCTAssertEqual(winners.count, 1)
        for loser in results where loser.last.error != nil {
            XCTAssertCode(loser.last.error, FileProviderFailure.collision)
        }
        let content = text("shared/same.txt")
        XCTAssertTrue(content?.hasPrefix("writer ") == true)
    }

    func testAShellWriteRacingACreateIsNeverOverwritten() throws {
        for round in 0..<200 {
            let name = "contest-\(round).txt"
            let url = root.appendingPathComponent("shared/\(name)")
            let shell = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                let descriptor = open(url.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
                if descriptor >= 0 {
                    _ = "shell".withCString { write(descriptor, $0, 5) }
                    close(descriptor)
                }
                shell.signal()
            }
            let (_, calls) = create(name, contents: try incoming(Data("files".utf8)))
            finish(calls)
            shell.wait()
            if calls.last.error == nil {
                // Files won the name, so the shell's exclusive open lost.
                XCTAssertEqual(text("shared/\(name)"), "files")
            } else {
                XCTAssertCode(calls.last.error, FileProviderFailure.collision)
                XCTAssertEqual(text("shared/\(name)"), "shell")
            }
        }
    }

    func testAShellWriteRacingAReimportKeepsBoth() throws {
        for round in 0..<200 {
            let name = "reimport-\(round).txt"
            let url = root.appendingPathComponent("shared/\(name)")
            DispatchQueue.global().async { try? Data("shell".utf8).write(to: url, options: .withoutOverwriting) }
            let (_, calls) = create(name, contents: try incoming(Data("files".utf8)), options: .mayAlreadyExist)
            finish(calls)
            XCTAssertNil(calls.last.error)
            let placed = try XCTUnwrap(calls.last.item?.itemIdentifier.rawValue)
            XCTAssertEqual(text(placed), "files")
            if placed != "shared/\(name)" {
                for _ in 0..<100 where text("shared/\(name)") == nil { usleep(1000) }
                XCTAssertEqual(text("shared/\(name)"), "shell")
            }
        }
    }

    func testFoldersSwappedForLinksDuringADeleteNeverReachOutsideFiles() throws {
        let sentinel = root.deletingLastPathComponent().appendingPathComponent("sentinel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sentinel, withIntermediateDirectories: true)
        for index in 0..<100 { FileManager.default.createFile(atPath: sentinel.appendingPathComponent("s\(index)").path, contents: Data("keep".utf8)) }
        let subfolders = (0..<12).map { "sub\($0)" }
        for round in 0..<6 {
            let tree = root.appendingPathComponent("shared/tree-\(round)")
            for sub in subfolders {
                let folder = tree.appendingPathComponent(sub)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for index in 0..<600 { FileManager.default.createFile(atPath: folder.appendingPathComponent("f\(index)").path, contents: nil) }
            }
            let swapping = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                for sub in subfolders.shuffled() {
                    let folder = tree.appendingPathComponent(sub)
                    let aside = self.root.appendingPathComponent("shared/aside-\(round)-\(sub)")
                    if rename(folder.path, aside.path) == 0 { _ = symlink(sentinel.path, folder.path) }
                    usleep(500)
                }
                swapping.signal()
            }
            let (_, calls) = delete(ID("shared/tree-\(round)"), options: .recursive)
            finish(calls)
            swapping.wait()
            if let error = calls.last.error { XCTAssertCode(error, FileProviderFailure.notEmpty) }
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sentinel.path).count, 100, "round \(round)")
            XCTAssertEqual(try String(contentsOf: sentinel.appendingPathComponent("s0"), encoding: .utf8), "keep")
        }
    }

    /// Race (a) through the real class: the shell moves the folder into a protected tree and
    /// replaces the new file. Whatever the timing, the shell's file survives and Files' copy
    /// is never deleted by the extension.
    func testAReplacementDuringACreateIsNeverDestroyed() throws {
        for round in 0..<100 {
            let folder = root.appendingPathComponent("shared/sub-\(round)")
            let moved = root.appendingPathComponent("memory/sub-\(round)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let shell = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                usleep(UInt32.random(in: 0...400))
                if rename(folder.path, moved.path) == 0 {
                    try? Data("shell".utf8).write(to: moved.appendingPathComponent("a.txt"), options: .atomic)
                }
                shell.signal()
            }
            let (_, calls) = create("a.txt", parent: ID("shared/sub-\(round)"), contents: try incoming(Data("files".utf8)))
            finish(calls)
            shell.wait()
            XCTAssertEqual(text("memory/sub-\(round)/a.txt"), "shell", "round \(round)")
            if calls.last.error != nil {
                let error = calls.last.error! as NSError
                // The shell may publish a.txt before the exclusive create reaches it.
                // A collision is a safe refusal; the content and staging checks stay strict.
                let providerRefusal = error.domain == NSFileProviderErrorDomain &&
                    [NSFileProviderError.noSuchItem.rawValue, NSFileProviderError.filenameCollision.rawValue].contains(error.code)
                let permissionRefusal = error.domain == NSCocoaErrorDomain && error.code == NSFileWriteNoPermissionError
                XCTAssertTrue(providerRefusal || permissionRefusal, "\(error)")
            }
        }
        let staging = root.deletingLastPathComponent().appendingPathComponent("SenkoConfig/FileProviderStaging")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [], [])
    }

    /// Race (b) through the real class: the destination leaves the root during a move and the
    /// shell takes the old name. Files' file is never lost and never moved back over anything.
    func testAMoveWhoseFolderLeavesTheRootNeverLosesAFile() throws {
        let away = root.deletingLastPathComponent().appendingPathComponent("away-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
        for round in 0..<100 {
            let dest = root.appendingPathComponent("shared/dest-\(round)")
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            try put("files", at: "shared/mv-\(round)")
            let source = root.appendingPathComponent("shared/mv-\(round)")
            let shell = DispatchSemaphore(value: 0)
            DispatchQueue.global().async {
                usleep(UInt32.random(in: 0...400))
                _ = rename(dest.path, away.appendingPathComponent("dest-\(round)").path)
                let descriptor = open(source.path, O_CREAT | O_EXCL | O_WRONLY, 0o644)
                if descriptor >= 0 {
                    _ = "shell".withCString { write(descriptor, $0, 5) }
                    close(descriptor)
                }
                shell.signal()
            }
            let (_, calls) = modify("shared/mv-\(round)", parent: ID("shared/dest-\(round)"), name: "mv-\(round)",
                                    fields: .parentItemIdentifier)
            finish(calls)
            shell.wait()
            let places = [source.path, away.appendingPathComponent("dest-\(round)/mv-\(round)").path,
                          dest.appendingPathComponent("mv-\(round)").path]
            let contents = places.compactMap { try? String(contentsOfFile: $0, encoding: .utf8) }
            XCTAssertEqual(contents.filter { $0 == "files" }.count, 1, "round \(round): \(contents)")
        }
    }

    func testOperationsRunInTheOrderTheyArrive() throws {
        for round in 0..<100 {
            let name = "order-\(round).txt"
            let source = try incoming(Data("x".utf8))
            create(name, contents: source)
            let (_, removal) = delete(ID("shared/\(name)"))
            finish(removal)
            XCTAssertNil(removal.last.error)
            XCTAssertNil(text("shared/\(name)"))
        }
    }

    func testMoveRacingAShellWriteToTheDestinationNeverOverwrites() throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent("shared/to"), withIntermediateDirectories: true)
        for round in 0..<200 {
            try put("files", at: "shared/mv-\(round)")
            let target = root.appendingPathComponent("shared/to/mv-\(round)")
            DispatchQueue.global().async { try? Data("shell".utf8).write(to: target, options: .withoutOverwriting) }
            let calls = Calls()
            _ = sut.modifyItem(Template("shared/mv-\(round)", parent: ID("shared/to"), name: "mv-\(round)"), baseVersion: version,
                               changedFields: .parentItemIdentifier, contents: nil, request: NSFileProviderRequest()) { item, fields, fetch, error in
                calls.record(item: item, error: error, fields: fields, fetch: fetch)
            }
            finish(calls)
            if calls.last.error == nil {
                XCTAssertEqual(text("shared/to/mv-\(round)"), "files")
                XCTAssertNil(text("shared/mv-\(round)"))
            } else {
                XCTAssertCode(calls.last.error, FileProviderFailure.collision)
                XCTAssertEqual(text("shared/mv-\(round)"), "files")
            }
        }
    }
}

/// Needs the small volume from `run.sh`, where HOME sits on a full disk.
final class FullDiskChecks: ExtensionFixture {
    private func fill() throws {
        let filler = root.deletingLastPathComponent().appendingPathComponent("filler")
        let handle = try { () -> FileHandle in
            FileManager.default.createFile(atPath: filler.path, contents: nil)
            return try FileHandle(forWritingTo: filler)
        }()
        defer { try? handle.close() }
        let block = Data(repeating: 1, count: 256 * 1024)
        do {
            while true { try handle.write(contentsOf: block) }
        } catch {}
        let small = Data(repeating: 1, count: 4096)
        do {
            while true { try handle.write(contentsOf: small) }
        } catch {}
    }

    func testNoSpaceLeavesEveryFileIntactAndNoStagingBehind() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["FP_FULL_DISK"] == "1")
        try put("the user's only copy", at: "shared/a.txt")
        try put("keep", at: "shared/folder/b.txt")
        let large = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TMPDIR"]!).appendingPathComponent("large-\(UUID().uuidString)")
        try Data(repeating: 9, count: 8 * 1024 * 1024).write(to: large)
        // On a device the system hands over contents on the same volume, where a copy is a clone.
        let local = root.deletingLastPathComponent().appendingPathComponent("local-\(UUID().uuidString)")
        try Data(repeating: 8, count: 4 * 1024 * 1024).write(to: local)
        try fill()

        let (_, cloned) = create("cloned.bin", contents: local)
        finish(cloned)
        print("full disk clone create:", cloned.last.error as NSError? as Any)
        let clonedURL = root.appendingPathComponent("shared/cloned.bin")
        if cloned.last.error == nil {
            XCTAssertEqual(try Data(contentsOf: clonedURL).count, 4 * 1024 * 1024)
        } else {
            XCTAssertCode(cloned.last.error, FileProviderFailure.outOfSpace)
            XCTAssertFalse(FileManager.default.fileExists(atPath: clonedURL.path))
        }

        let (_, created) = create("new.bin", contents: large)
        finish(created)
        XCTAssertCode(created.last.error, FileProviderFailure.outOfSpace)
        print("full disk create:", created.last.error as NSError? as Any)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("shared/new.bin").path))

        let replaced = Calls()
        _ = sut.modifyItem(Template("shared/a.txt", parent: ID("shared"), name: "a.txt"), baseVersion: version, changedFields: .contents,
                           contents: large, request: NSFileProviderRequest()) { item, fields, fetch, error in
            replaced.record(item: item, error: error, fields: fields, fetch: fetch)
        }
        finish(replaced)
        XCTAssertCode(replaced.last.error, FileProviderFailure.outOfSpace)
        print("full disk modify:", replaced.last.error as NSError? as Any)
        XCTAssertEqual(text("shared/a.txt"), "the user's only copy")

        let renamed = Calls()
        _ = sut.modifyItem(Template("shared/a.txt", parent: ID("shared"), name: "c.txt"), baseVersion: version, changedFields: [.filename, .contents],
                           contents: large, request: NSFileProviderRequest()) { item, fields, fetch, error in
            renamed.record(item: item, error: error, fields: fields, fetch: fetch)
        }
        finish(renamed)
        XCTAssertNotNil(renamed.last.error)
        XCTAssertEqual(text("shared/a.txt"), "the user's only copy")
        XCTAssertNil(text("shared/c.txt"))

        let staging = root.deletingLastPathComponent().appendingPathComponent("SenkoConfig/FileProviderStaging")
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: staging.path)) ?? [], [])
        XCTAssertEqual(text("shared/folder/b.txt"), "keep")
    }
}
