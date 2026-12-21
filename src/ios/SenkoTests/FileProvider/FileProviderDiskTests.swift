#if !targetEnvironment(macCatalyst)
import FileProvider
import XCTest
@testable import Senko

/// Runs every operation against a real temporary tree. A failure here can mean lost user files.
final class FileProviderDiskTests: XCTestCase {
    private typealias ID = NSFileProviderItemIdentifier

    private var base: URL!
    private var disk: FileProviderDisk!
    private var root: URL { disk.root }
    private var outside: URL { base.appendingPathComponent("outside", isDirectory: true) }
    private var incoming: URL { base.appendingPathComponent("incoming", isDirectory: true) }
    private var locked: [URL] = []

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("fp-disk-\(UUID().uuidString)", isDirectory: true)
        disk = FileProviderDisk(root: base.appendingPathComponent("SenkoFileProvider", isDirectory: true))
        try disk.createFixedFolders()
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for url in locked {
            try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: url.path)
        }
        locked = []
        try FileManager.default.removeItem(at: base)
    }

    // MARK: Helpers

    private func path(_ relative: String) -> URL { root.appendingPathComponent(relative) }

    private func put(_ text: String, at relative: String) throws {
        try write(text, to: path(relative))
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ relative: String) throws -> String {
        try read(url: path(relative))
    }

    private func read(url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func link(_ relative: String, to target: URL) throws {
        try FileManager.default.createSymbolicLink(at: path(relative), withDestinationURL: target)
    }

    private func dangling(_ relative: String) throws {
        try FileManager.default.createSymbolicLink(atPath: path(relative).path, withDestinationPath: "nowhere")
    }

    private func contents(_ text: String) throws -> URL {
        let url = incoming.appendingPathComponent(UUID().uuidString)
        try write(text, to: url)
        return url
    }

    private func kind(_ relative: String) -> FileProviderDisk.Kind {
        FileProviderDisk.kind(at: path(relative))
    }

    private func stagedFiles() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: disk.stagingFolder.path)) ?? []
    }

    private func XCTAssertFails(_ expected: Error,
                                file: StaticString = #filePath,
                                line: UInt = #line,
                                _ body: () throws -> some Any) {
        do {
            _ = try body()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual((error as NSError).domain, (expected as NSError).domain, file: file, line: line)
            XCTAssertEqual((error as NSError).code, (expected as NSError).code, file: file, line: line)
        }
    }

    private func XCTAssertRejected(file: StaticString = #filePath,
                                   line: UInt = #line,
                                   _ body: () throws -> some Any) {
        do {
            _ = try body()
            XCTFail("Expected a rejected deletion", file: file, line: line)
        } catch {
            XCTAssertTrue(error is FileProviderFailure.DeletionRejected, "\(error)", file: file, line: line)
        }
    }

    private func names(_ relative: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: path(relative).path).sorted()
    }

    /// A change that went through but can't be reported as asked: kept, never undone.
    private func XCTAssertCommitted(_ expected: Error,
                                    signals: [ID],
                                    landed: String? = nil,
                                    file: StaticString = #filePath,
                                    line: UInt = #line,
                                    _ body: () throws -> some Any) {
        do {
            _ = try body()
            XCTFail("Expected a kept change", file: file, line: line)
        } catch let committed as FileProviderFailure.Committed {
            XCTAssertEqual((committed.error as NSError).domain, (expected as NSError).domain, file: file, line: line)
            XCTAssertEqual((committed.error as NSError).code, (expected as NSError).code, file: file, line: line)
            XCTAssertEqual(committed.signals, signals, file: file, line: line)
            if let landed { XCTAssertTrue(committed.landed.hasSuffix(landed), committed.landed, file: file, line: line) }
        } catch {
            XCTFail("Unexpected \(error)", file: file, line: line)
        }
    }

    private func createFile(_ name: String,
                            in parent: ID = ID("shared"),
                            contents: URL? = nil,
                            mayAlreadyExist: Bool = false) throws -> FileProviderDisk.Outcome {
        try disk.create(named: name, in: parent, as: .file, contents: contents, mayAlreadyExist: mayAlreadyExist)
    }

    private func createFolder(_ name: String, in parent: ID = ID("shared"), mayAlreadyExist: Bool = false) throws -> FileProviderDisk.Outcome {
        try disk.create(named: name, in: parent, as: .folder, contents: nil, mayAlreadyExist: mayAlreadyExist)
    }

    private func rename(_ id: String, to name: String) throws -> FileProviderDisk.Outcome {
        let identifier = ID(id)
        return try disk.modify(identifier, .init(fields: .filename, filename: name,
                                                 parent: FileProviderRules.parent(of: identifier), contents: nil))
    }

    private func move(_ id: String, to parent: ID) throws -> FileProviderDisk.Outcome {
        try disk.modify(ID(id), .init(fields: .parentItemIdentifier,
                                      filename: path(id).lastPathComponent, parent: parent, contents: nil))
    }

    private func replace(_ id: String, with url: URL?) throws -> FileProviderDisk.Outcome {
        let identifier = ID(id)
        return try disk.modify(identifier, .init(fields: .contents, filename: path(id).lastPathComponent,
                                                 parent: FileProviderRules.parent(of: identifier), contents: url))
    }

    // MARK: Entries

    func testRootEntry() throws {
        let entry = try disk.entry(for: .rootContainer)
        XCTAssertTrue(entry.isRoot)
        XCTAssertEqual(entry.url, root)
    }

    func testEntryParentComesFromTheIdentifier() throws {
        try put("x", at: "shared/a/b.txt")
        XCTAssertEqual(try disk.entry(for: ID("shared/a/b.txt")).parent, ID("shared/a"))
        XCTAssertEqual(try disk.entry(for: ID("shared")).parent, .rootContainer)
    }

    func testMissingAndContainerEntries() {
        for id in [ID("shared/none"), .trashContainer, .workingSet, ID("../outside"), ID("shared/../memory")] {
            XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.entry(for: id) }
        }
    }

    func testALookupThroughALinkLeavingTheRootIsMissing() throws {
        try write("private", to: outside.appendingPathComponent("a.txt"))
        try link("shared/out", to: outside)
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.entry(for: ID("shared/out/a.txt")) }
        XCTAssertNoThrow(try disk.entry(for: ID("shared/out")))
    }

    func testADanglingLinkIsPresent() throws {
        try dangling("shared/broken")
        XCTAssertEqual(try disk.entry(for: ID("shared/broken")).parent, ID("shared"))
    }

    func testIdentifierWithURLCharactersMapsToTheLiteralPath() throws {
        let url = try disk.url(for: ID("shared/a b#c%20?.txt"))
        XCTAssertEqual(url.path, root.path + "/shared/a b#c%20?.txt")
    }

    // MARK: Fetch

    func testFetchCopiesToAFreshFile() throws {
        try put("hello", at: "shared/a.txt")
        let first = try disk.fetch(ID("shared/a.txt"), into: incoming)
        let second = try disk.fetch(ID("shared/a.txt"), into: incoming)

        XCTAssertNotEqual(first.copy, second.copy)
        XCTAssertEqual(first.copy.pathExtension, "txt")
        XCTAssertEqual(first.copy.deletingLastPathComponent().path, incoming.path)
        XCTAssertEqual(try read(url: first.copy), "hello")
        XCTAssertEqual(first.entry.parent, ID("shared"))
        XCTAssertEqual(try read("shared/a.txt"), "hello")
    }

    func testFetchMakesNoFolderPerCall() throws {
        try put("hello", at: "shared/a.txt")
        _ = try disk.fetch(ID("shared/a.txt"), into: incoming)
        _ = try disk.fetch(ID("shared/a.txt"), into: incoming)
        let isDirectory = try FileManager.default.contentsOfDirectory(at: incoming, includingPropertiesForKeys: nil)
            .map { FileProviderDisk.kind(at: $0) }
        XCTAssertEqual(isDirectory, [.file, .file])
    }

    func testFetchOfAMissingItem() {
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.fetch(ID("shared/none"), into: incoming) }
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.fetch(ID("../outside/a"), into: incoming) }
    }

    func testFetchFollowsALinkInsideTheRoot() throws {
        try put("real", at: "shared/real.txt")
        try link("shared/alias.txt", to: path("shared/real.txt"))

        let fetched = try disk.fetch(ID("shared/alias.txt"), into: incoming)

        XCTAssertEqual(FileProviderDisk.kind(at: fetched.copy), .file)
        XCTAssertEqual(try read(url: fetched.copy), "real")
    }

    func testFetchRefusesALinkLeavingTheRoot() throws {
        try write("private", to: outside.appendingPathComponent("secret.txt"))
        try link("shared/escape.txt", to: outside.appendingPathComponent("secret.txt"))
        try link("shared/escape", to: outside)

        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.fetch(ID("shared/escape.txt"), into: incoming) }
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.fetch(ID("shared/escape/secret.txt"), into: incoming) }
    }

    func testFetchOfADanglingLinkIsMissing() throws {
        try dangling("shared/broken")
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.fetch(ID("shared/broken"), into: incoming) }
    }

    func testFetchOfALinkLoopIsMissing() throws {
        try FileManager.default.createSymbolicLink(atPath: path("shared/loop").path, withDestinationPath: "loop")
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.fetch(ID("shared/loop"), into: incoming) }
    }

    func testFetchRefusesASpecialFile() throws {
        XCTAssertEqual(mkfifo(path("shared/pipe").path, 0o644), 0)
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.fetch(ID("shared/pipe"), into: incoming) }
    }

    func testAFailedFetchCopyLeavesNothingBehind() throws {
        try put("hello", at: "shared/a.txt")
        let missingFolder = incoming.appendingPathComponent("missing", isDirectory: true)
        XCTAssertThrowsError(try disk.fetch(ID("shared/a.txt"), into: missingFolder))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: incoming.path), [])
    }

    // MARK: Create

    func testCreateCopiesTheContents() throws {
        let source = try contents("data")
        let outcome = try createFile("a.txt", contents: source)

        XCTAssertEqual(try read("shared/a.txt"), "data")
        XCTAssertEqual(try read(url: source), "data")
        XCTAssertEqual(outcome.entry.url.path, path("shared/a.txt").path)
        XCTAssertEqual(outcome.entry.parent, ID("shared"))
        XCTAssertEqual(outcome.signals, [ID("shared")])
        XCTAssertEqual(stagedFiles(), [])
    }

    func testCreateKeepsTheSourceModificationDate() throws {
        let source = try contents("data")
        let date = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)

        _ = try createFile("a.txt", contents: source)

        let attributes = try FileManager.default.attributesOfItem(atPath: path("shared/a.txt").path)
        XCTAssertEqual(attributes[.modificationDate] as? Date, date)
    }

    func testCreateWithNoContentsMakesAnEmptyFile() throws {
        _ = try createFile("empty.txt")
        XCTAssertEqual(kind("shared/empty.txt"), .file)
        XCTAssertEqual(try Data(contentsOf: path("shared/empty.txt")).count, 0)
    }

    func testCreateFolder() throws {
        let outcome = try createFolder("new")
        XCTAssertEqual(kind("shared/new"), .directory)
        XCTAssertEqual(outcome.signals, [ID("shared")])
    }

    func testCreateCopiesAPackageDirectory() throws {
        let package = incoming.appendingPathComponent("doc.pages", isDirectory: true)
        try write("inside", to: package.appendingPathComponent("index.xml"))
        _ = try createFile("doc.pages", contents: package)
        XCTAssertEqual(try read("shared/doc.pages/index.xml"), "inside")
    }

    func testCreateOntoAnExistingFileIsACollisionAndLeavesItAlone() throws {
        try put("written by the shell", at: "shared/a.txt")
        let source = try contents("from files")

        XCTAssertFails(FileProviderFailure.collision) { try createFile("a.txt", contents: source) }

        XCTAssertEqual(try read("shared/a.txt"), "written by the shell")
        XCTAssertEqual(stagedFiles(), [])
    }

    func testCreateFolderOntoAnExistingNameIsACollision() throws {
        try put("keep", at: "shared/a/b.txt")
        try put("file", at: "shared/c")

        XCTAssertFails(FileProviderFailure.collision) { try createFolder("a") }
        XCTAssertFails(FileProviderFailure.collision) { try createFolder("c") }
        XCTAssertFails(FileProviderFailure.collision) { try createFile("a") }

        XCTAssertEqual(try read("shared/a/b.txt"), "keep")
        XCTAssertEqual(try read("shared/c"), "file")
    }

    func testMayAlreadyExistWithTheSameContentsReturnsTheExistingItem() throws {
        try put("same", at: "shared/a.txt")
        try put("keep", at: "shared/folder/b.txt")

        let file = try createFile("a.txt", contents: try contents("same"), mayAlreadyExist: true)
        let dataless = try createFile("a.txt", contents: nil, mayAlreadyExist: true)
        let folder = try createFolder("folder", mayAlreadyExist: true)

        XCTAssertEqual(try names("shared"), ["a.txt", "folder"])
        XCTAssertEqual(file.entry.url.path, path("shared/a.txt").path)
        XCTAssertEqual(file.signals, [])
        XCTAssertFalse(file.fetch)
        XCTAssertEqual(dataless.entry.url.path, path("shared/a.txt").path)
        XCTAssertEqual(try read("shared/folder/b.txt"), "keep")
        XCTAssertEqual(folder.signals, [])
        XCTAssertEqual(stagedFiles(), [])
    }

    func testMayAlreadyExistWithOtherContentsKeepsBoth() throws {
        try put("on disk", at: "shared/a.txt")
        try put("taken", at: "shared/a (1).txt")

        let outcome = try createFile("a.txt", contents: try contents("incoming"), mayAlreadyExist: true)

        XCTAssertEqual(try read("shared/a.txt"), "on disk")
        XCTAssertEqual(try read("shared/a (1).txt"), "taken")
        XCTAssertEqual(try read("shared/a (2).txt"), "incoming")
        XCTAssertEqual(outcome.entry.url.lastPathComponent, "a (2).txt")
        XCTAssertEqual(outcome.signals, [ID("shared")])
    }

    func testMayAlreadyExistComparesBytesNotJustSizes() throws {
        try put("abcd", at: "shared/a.txt")
        let outcome = try createFile("a.txt", contents: try contents("abce"), mayAlreadyExist: true)
        XCTAssertEqual(outcome.entry.url.lastPathComponent, "a (1).txt")
        XCTAssertEqual(try read("shared/a.txt"), "abcd")
    }

    func testMayAlreadyExistWithAFolderWhereAFileIsKeepsBoth() throws {
        try put("file", at: "shared/thing")
        let outcome = try createFolder("thing", mayAlreadyExist: true)
        XCTAssertEqual(try read("shared/thing"), "file")
        XCTAssertEqual(kind("shared/thing (1)"), .directory)
        XCTAssertEqual(outcome.entry.url.lastPathComponent, "thing (1)")
    }

    func testMayAlreadyExistComparesAPackageTree() throws {
        try put("inside", at: "shared/doc.pages/index.xml")
        let same = incoming.appendingPathComponent("same.pages", isDirectory: true)
        try write("inside", to: same.appendingPathComponent("index.xml"))
        let other = incoming.appendingPathComponent("other.pages", isDirectory: true)
        try write("changed", to: other.appendingPathComponent("index.xml"))

        XCTAssertEqual(try createFile("doc.pages", contents: same, mayAlreadyExist: true).entry.url.lastPathComponent, "doc.pages")
        XCTAssertEqual(try createFile("doc.pages", contents: other, mayAlreadyExist: true).entry.url.lastPathComponent, "doc (1).pages")
        XCTAssertEqual(try read("shared/doc.pages/index.xml"), "inside")
        XCTAssertEqual(try read("shared/doc (1).pages/index.xml"), "changed")
    }

    func testReimportsOfFixedFoldersAndReadOnlyTreesReturnTheExistingEntry() throws {
        try put("note", at: "memory/note.md")
        try put("skill", at: "skills/a/SKILL.md")

        for name in FileProviderRules.fixedFolders {
            let outcome = try disk.create(named: name, in: .rootContainer, as: .folder, contents: nil, mayAlreadyExist: true)
            XCTAssertEqual(outcome.entry.url.lastPathComponent, name)
            XCTAssertEqual(outcome.signals, [])
        }
        let same = try createFile("note.md", in: ID("memory"), contents: try contents("note"), mayAlreadyExist: true)
        XCTAssertFalse(same.fetch)
        let folder = try createFolder("a", in: ID("skills"), mayAlreadyExist: true)
        XCTAssertEqual(folder.entry.url.path, path("skills/a").path)

        // A stale copy in a tree only Senko writes: Senko's copy stands and the system fetches it.
        let stale = try createFile("SKILL.md", in: ID("skills/a"), contents: try contents("edited"), mayAlreadyExist: true)
        XCTAssertTrue(stale.fetch)
        XCTAssertEqual(stale.signals, [])
        XCTAssertEqual(try read("skills/a/SKILL.md"), "skill")
        XCTAssertEqual(try names("skills/a"), ["SKILL.md"])
    }

    func testANameTakenDuringAReimportKeepsBoth() throws {
        let outcome = try disk.create(named: "a.txt", in: ID("shared"), as: .file, contents: try contents("files"),
                                      mayAlreadyExist: true, checkpoint: {
                                          if self.kind("shared/a.txt") == .missing { try self.put("shell", at: "shared/a.txt") }
                                      })
        XCTAssertEqual(try read("shared/a.txt"), "shell")
        XCTAssertEqual(try read("shared/a (1).txt"), "files")
        XCTAssertEqual(outcome.entry.url.lastPathComponent, "a (1).txt")
    }

    func testReimportIntoTheTrashIsStillThePolicyDenial() {
        XCTAssertFails(FileProviderFailure.denied) {
            try createFile("a.txt", in: .trashContainer, contents: try contents("x"), mayAlreadyExist: true)
        }
    }

    func testReimportStillDeniesWhenNothingIsThere() {
        XCTAssertFails(FileProviderFailure.denied) {
            try createFile("new.md", in: ID("memory"), contents: try contents("x"), mayAlreadyExist: true)
        }
        XCTAssertFails(FileProviderFailure.denied) {
            try disk.create(named: "other", in: .rootContainer, as: .folder, contents: nil, mayAlreadyExist: true)
        }
        XCTAssertEqual(kind("memory/new.md"), .missing)
    }

    func testAHiddenNameIsNeverMadeByAReimport() throws {
        try put("SECRET=1", at: "shared/.env")

        XCTAssertFails(FileProviderFailure.invalidName) {
            try createFile(".env", contents: try contents("SECRET=2"), mayAlreadyExist: true)
        }
        XCTAssertFails(FileProviderFailure.invalidName) { try createFolder(".env", mayAlreadyExist: true) }
        let same = try createFile(".env", contents: try contents("SECRET=1"), mayAlreadyExist: true)

        XCTAssertEqual(same.entry.url.lastPathComponent, ".env")
        XCTAssertEqual(try names("shared"), [".env"])
        XCTAssertEqual(try read("shared/.env"), "SECRET=1")
    }

    func testHiddenNamesAreRefused() throws {
        for name in [".env", ".DS_Store", "NSFileProviderTrashContainerItemIdentifier"] {
            XCTAssertFails(FileProviderFailure.invalidName) { try createFile(name, contents: try contents("x")) }
            XCTAssertFails(FileProviderFailure.invalidName) { try createFolder(name) }
        }
        try put("data", at: "shared/a.txt")
        XCTAssertFails(FileProviderFailure.invalidName) { try rename("shared/a.txt", to: ".a.txt") }
        XCTAssertEqual(try names("shared"), ["a.txt"])
        XCTAssertNoThrow(try createFile("catalog.json", contents: try contents("x")))
    }

    /// `logs` and `mounted-folders.json` are only hidden at the top level, where old app data
    /// lived. Inside shared/ they are ordinary names the user can create and rename to.
    func testOldMetadataNamesAreOrdinaryBelowTheTop() throws {
        XCTAssertNoThrow(try createFolder("logs"))
        XCTAssertNoThrow(try createFile("mounted-folders.json", contents: try contents("x")))
        try put("data", at: "shared/a.txt")
        try put("data", at: "shared/project/b.txt")
        XCTAssertNoThrow(try rename("shared/project/b.txt", to: "logs"))
        XCTAssertEqual(try names("shared"), ["a.txt", "logs", "mounted-folders.json", "project"])
        XCTAssertEqual(try names("shared/project"), ["logs"])
    }

    func testADanglingLinkHoldsItsName() throws {
        try dangling("shared/broken")
        XCTAssertFails(FileProviderFailure.collision) { try createFile("broken", contents: try contents("x")) }
        XCTAssertFails(FileProviderFailure.collision) { try createFolder("broken") }
        XCTAssertEqual(kind("shared/broken"), .link)
    }

    func testCreateIsDeniedInProtectedParents() {
        for parent in [.rootContainer, .trashContainer, ID("memory"), ID("memory/a"), ID("skills"), ID("skills/a")] as [ID] {
            XCTAssertFails(FileProviderFailure.denied) { try createFile("a.txt", in: parent) }
            XCTAssertFails(FileProviderFailure.denied) { try createFolder("a", in: parent) }
        }
    }

    func testCreateRejectsUnsafeNames() {
        for name in ["", ".", "..", "a/b", "../a", "a\0b"] {
            XCTAssertFails(FileProviderFailure.invalidName) { try createFile(name) }
            XCTAssertFails(FileProviderFailure.invalidName) { try createFolder(name) }
        }
    }

    func testSymbolicLinkTemplateIsUnsupported() {
        XCTAssertFails(FileProviderFailure.unsupported) {
            try disk.create(named: "l", in: ID("shared"), as: .symbolicLink, contents: nil, mayAlreadyExist: false)
        }
    }

    func testCreateInAMissingOrFileParent() throws {
        try put("file", at: "shared/file")
        XCTAssertFails(FileProviderFailure.noSuchItem) { try createFile("a", in: ID("shared/none")) }
        XCTAssertFails(FileProviderFailure.noSuchItem) { try createFile("a", in: ID("shared/file")) }
        XCTAssertFails(FileProviderFailure.noSuchItem) { try createFile("a", in: ID("shared/../shared")) }
    }

    func testCreateThroughALinkCannotReachAReadOnlyTreeOrLeaveTheRoot() throws {
        try link("shared/to-memory", to: path("memory"))
        try link("shared/to-root", to: root)
        try link("shared/out", to: outside)

        XCTAssertFails(FileProviderFailure.denied) { try createFile("a", in: ID("shared/to-memory")) }
        XCTAssertFails(FileProviderFailure.denied) { try createFile("a", in: ID("shared/to-root")) }
        XCTAssertFails(FileProviderFailure.denied) { try createFile("a", in: ID("shared/out")) }

        XCTAssertEqual(kind("memory/a"), .missing)
        XCTAssertEqual(FileProviderDisk.kind(at: outside.appendingPathComponent("a")), .missing)
    }

    func testCreateThroughALinkInsideSharedKeepsTheIdentifierPath() throws {
        try FileManager.default.createDirectory(at: path("shared/real"), withIntermediateDirectories: true)
        try link("shared/alias", to: path("shared/real"))

        let outcome = try createFile("a.txt", in: ID("shared/alias"), contents: try contents("x"))

        XCTAssertEqual(try read("shared/real/a.txt"), "x")
        XCTAssertEqual(outcome.entry.parent, ID("shared/alias"))
    }

    func testCancellationAfterStagingCreatesNothing() throws {
        XCTAssertFails(FileProviderFailure.cancelled) {
            try disk.create(named: "a.txt", in: ID("shared"), as: .file, contents: try contents("x"),
                            mayAlreadyExist: false, checkpoint: { throw FileProviderFailure.cancelled })
        }
        XCTAssertEqual(kind("shared/a.txt"), .missing)
        XCTAssertEqual(stagedFiles(), [])
    }

    func testStagingIsOutsideTheRootOnTheSameParent() {
        XCTAssertFalse(disk.stagingFolder.path.hasPrefix(root.path + "/"))
        XCTAssertTrue(disk.stagingFolder.path.hasPrefix(root.deletingLastPathComponent().path + "/"))
    }

    // MARK: Modify

    func testRenameKeepsContentsAndSignalsTheParent() throws {
        try put("data", at: "shared/a.txt")

        let outcome = try rename("shared/a.txt", to: "b.txt")

        XCTAssertEqual(kind("shared/a.txt"), .missing)
        XCTAssertEqual(try read("shared/b.txt"), "data")
        XCTAssertEqual(outcome.entry.url.path, path("shared/b.txt").path)
        XCTAssertEqual(outcome.signals, [ID("shared")])
    }

    func testMoveSignalsBothParents() throws {
        try put("data", at: "shared/one/a.txt")
        try FileManager.default.createDirectory(at: path("shared/two"), withIntermediateDirectories: true)

        let outcome = try move("shared/one/a.txt", to: ID("shared/two"))

        XCTAssertEqual(try read("shared/two/a.txt"), "data")
        XCTAssertEqual(outcome.entry.parent, ID("shared/two"))
        XCTAssertEqual(outcome.signals, [ID("shared/one"), ID("shared/two")])
    }

    func testMovingAFolderThatHoldsAClimbingLinkIsDenied() throws {
        try put("data", at: "shared/one/deep/a.txt")
        try FileManager.default.createSymbolicLink(atPath: path("shared/one/deep/up").path, withDestinationPath: "../../../outside")
        try FileManager.default.createDirectory(at: path("shared/two"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try move("shared/one/deep", to: ID("shared")))
        XCTAssertThrowsError(try move("shared/one/deep/up", to: ID("shared/two")))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: path("shared/one/deep/up").path), "../../../outside")
        // A rename in place keeps the link at its depth.
        _ = try rename("shared/one/deep", to: "renamed")
        XCTAssertEqual(FileProviderDisk.kind(at: path("shared/one/renamed/up")), .link)
        // A link that only goes down moves.
        try FileManager.default.createSymbolicLink(atPath: path("shared/one/down").path, withDestinationPath: "renamed/a.txt")
        _ = try move("shared/one/down", to: ID("shared/two"))
        XCTAssertEqual(FileProviderDisk.kind(at: path("shared/two/down")), .link)
    }

    func testAProjectWithPackageLinksMovesBetweenSharedSubfolders() throws {
        // node_modules/.bin/x -> ../pkg/bin/x keeps the runtime's rule at any depth inside shared.
        try put("tool", at: "shared/a/proj/node_modules/pkg/bin/x")
        try FileManager.default.createDirectory(at: path("shared/a/proj/node_modules/.bin"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: path("shared/a/proj/node_modules/.bin").path + "/x", withDestinationPath: "../pkg/bin/x")
        try FileManager.default.createDirectory(at: path("shared/b"), withIntermediateDirectories: true)
        _ = try move("shared/a/proj", to: ID("shared/b"))
        XCTAssertEqual(try read("shared/b/proj/node_modules/.bin/x"), "tool")
        _ = try move("shared/b/proj", to: ID("shared"))
        XCTAssertEqual(try read("shared/proj/node_modules/.bin/x"), "tool")
        // A link that climbs further than its new depth allows is still refused: in shared/b/proj/node_modules
        // it sits three folders below shared, so four `..` would leave the mount.
        try FileManager.default.createSymbolicLink(atPath: path("shared/proj/node_modules/up").path, withDestinationPath: "../../../..")
        XCTAssertThrowsError(try move("shared/proj", to: ID("shared/b")))
    }

    func testAMoveIsDeniedWhenASubfolderCannotBeRead() throws {
        try put("data", at: "shared/a/proj/closed/inner.txt")
        try FileManager.default.createDirectory(at: path("shared/b"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path("shared/a/proj/closed").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path("shared/a/proj/closed").path) }
        XCTAssertThrowsError(try move("shared/a/proj", to: ID("shared/b")))
        XCTAssertEqual(FileProviderDisk.kind(at: path("shared/a/proj")), .directory)
    }

    func testImportingContentsThatHoldAClimbingLinkIsDenied() throws {
        let source = incoming.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("escape").path, withDestinationPath: "../../outside")
        XCTAssertTrue(FileProviderDisk.holdsClimbingLink(source, inFolderAtDepth: 0))
        XCTAssertThrowsError(try createFile("a.txt", contents: source.appendingPathComponent("escape")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: path("shared/a.txt").path))
        XCTAssertEqual(stagedFiles(), [])
    }

    func testMoveAndRenameTogether() throws {
        try put("data", at: "shared/one/a.txt")
        try FileManager.default.createDirectory(at: path("shared/two"), withIntermediateDirectories: true)

        _ = try disk.modify(ID("shared/one/a.txt"), .init(fields: [.filename, .parentItemIdentifier], filename: "b.txt",
                                                          parent: ID("shared/two"), contents: nil))

        XCTAssertEqual(try read("shared/two/b.txt"), "data")
    }

    func testRenameFolderKeepsChildren() throws {
        try put("data", at: "shared/old/a.txt")
        _ = try rename("shared/old", to: "new")
        XCTAssertEqual(try read("shared/new/a.txt"), "data")
    }

    func testACaseOnlyRenameNeverReplacesAFileWrittenInBetween() throws {
        let caseSensitive = try root.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames
        try XCTSkipIf(caseSensitive == true, "Only a case-insensitive volume has this path")
        try put("mine", at: "shared/report.txt")

        let shared = try disk.folder(path("shared"))
        XCTAssertThrowsError(try FileProviderDisk.renameThroughAside("report.txt", to: "Report.txt", in: shared,
                                                                     afterSteppingAside: { try? self.put("shell", at: "shared/Report.txt") })) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EEXIST)
        }

        XCTAssertEqual(try read("shared/Report.txt"), "shell")
        XCTAssertEqual(try read("shared/report (1).txt"), "mine")
        XCTAssertEqual(try names("shared").filter { $0.hasPrefix(".") }, [])
    }

    func testACaseOnlyRenameThroughAsideWithNothingInTheWay() throws {
        try put("mine", at: "shared/report.txt")
        try FileProviderDisk.renameThroughAside("report.txt", to: "Report.txt", in: try disk.folder(path("shared")))
        XCTAssertEqual(try names("shared"), ["Report.txt"])
        XCTAssertEqual(try read("shared/Report.txt"), "mine")
    }

    func testCaseOnlyRename() throws {
        try put("data", at: "shared/report.txt")
        let outcome = try rename("shared/report.txt", to: "Report.txt")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: path("shared").path), ["Report.txt"])
        XCTAssertEqual(outcome.entry.url.lastPathComponent, "Report.txt")
    }

    func testRenameOntoAnExistingNameIsACollisionAndChangesNothing() throws {
        try put("mine", at: "shared/a.txt")
        try put("theirs", at: "shared/b.txt")

        XCTAssertFails(FileProviderFailure.collision) { try rename("shared/a.txt", to: "b.txt") }

        XCTAssertEqual(try read("shared/a.txt"), "mine")
        XCTAssertEqual(try read("shared/b.txt"), "theirs")
    }

    func testMoveOntoAnExistingNameIsACollision() throws {
        try put("mine", at: "shared/a.txt")
        try put("theirs", at: "shared/sub/a.txt")

        XCTAssertFails(FileProviderFailure.collision) { try move("shared/a.txt", to: ID("shared/sub")) }

        XCTAssertEqual(try read("shared/a.txt"), "mine")
        XCTAssertEqual(try read("shared/sub/a.txt"), "theirs")
    }

    func testRenameRejectsUnsafeNames() throws {
        try put("data", at: "shared/a.txt")
        for name in ["", ".", "..", "a/b", "../memory/x"] {
            XCTAssertFails(FileProviderFailure.invalidName) { try rename("shared/a.txt", to: name) }
        }
        XCTAssertEqual(try read("shared/a.txt"), "data")
    }

    func testContentsAreReplaced() throws {
        try put("old", at: "shared/a.txt")

        let outcome = try replace("shared/a.txt", with: try contents("new"))

        XCTAssertEqual(try read("shared/a.txt"), "new")
        XCTAssertEqual(kind("shared/a.txt"), .file)
        XCTAssertEqual(outcome.signals, [ID("shared")])
        XCTAssertEqual(stagedFiles(), [])
    }

    func testAContentsSwapKeepsTheCreationDate() throws {
        try put("old", at: "shared/a.txt")
        let date = Date(timeIntervalSince1970: 1_000_000)
        try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: path("shared/a.txt").path)

        _ = try replace("shared/a.txt", with: try contents("new"))

        let attributes = try FileManager.default.attributesOfItem(atPath: path("shared/a.txt").path)
        XCTAssertEqual(attributes[.creationDate] as? Date, date)
    }

    func testAContentsChangeWithNoURLIsIgnored() throws {
        try put("old", at: "shared/a.txt")

        let outcome = try replace("shared/a.txt", with: nil)

        XCTAssertEqual(try read("shared/a.txt"), "old")
        XCTAssertEqual(outcome.signals, [])
    }

    func testContentsURLWithoutTheContentsFieldIsIgnored() throws {
        try put("old", at: "shared/a.txt")
        _ = try disk.modify(ID("shared/a.txt"), .init(fields: .lastUsedDate, filename: "a.txt", parent: ID("shared"),
                                                      contents: try contents("new")))
        XCTAssertEqual(try read("shared/a.txt"), "old")
    }

    func testAMetadataChangeTouchesNothingAndSignalsNothing() throws {
        try put("old", at: "shared/a.txt")
        let outcome = try disk.modify(ID("shared/a.txt"), .init(fields: .contentModificationDate, filename: "a.txt",
                                                                parent: ID("shared"), contents: nil))
        XCTAssertEqual(outcome.signals, [])
        XCTAssertEqual(outcome.entry.url.path, path("shared/a.txt").path)
    }

    func testRenameWithContentsAppliesBoth() throws {
        try put("old", at: "shared/a.txt")

        _ = try disk.modify(ID("shared/a.txt"), .init(fields: [.filename, .contents], filename: "b.txt",
                                                      parent: ID("shared"), contents: try contents("new")))

        XCTAssertEqual(kind("shared/a.txt"), .missing)
        XCTAssertEqual(try read("shared/b.txt"), "new")
    }

    func testAFailedRenameLeavesContentsUntouched() throws {
        try put("mine", at: "shared/a.txt")
        try put("theirs", at: "shared/b.txt")

        XCTAssertFails(FileProviderFailure.collision) {
            try disk.modify(ID("shared/a.txt"), .init(fields: [.filename, .contents], filename: "b.txt",
                                                      parent: ID("shared"), contents: try contents("new")))
        }

        XCTAssertEqual(try read("shared/a.txt"), "mine")
        XCTAssertEqual(try read("shared/b.txt"), "theirs")
        XCTAssertEqual(stagedFiles(), [])
    }

    func testUnreadableNewContentsChangeNothing() throws {
        try put("old", at: "shared/a.txt")
        let gone = incoming.appendingPathComponent("gone")

        XCTAssertThrowsError(try disk.modify(ID("shared/a.txt"), .init(fields: [.filename, .contents], filename: "b.txt",
                                                                       parent: ID("shared"), contents: gone)))

        XCTAssertEqual(try read("shared/a.txt"), "old")
        XCTAssertEqual(kind("shared/b.txt"), .missing)
    }

    func testAFailedSwapKeepsTheRenameAndTheOldContents() throws {
        try put("real", at: "shared/real.txt")
        try link("shared/alias.txt", to: path("shared/real.txt"))
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path("shared/real.txt").path)
        locked.append(path("shared/real.txt"))

        XCTAssertCommitted(POSIXError(.EPERM), signals: [ID("shared")]) {
            try disk.modify(ID("shared/alias.txt"), .init(fields: [.filename, .contents], filename: "moved.txt",
                                                          parent: ID("shared"), contents: try contents("new")))
        }

        // The rename went through and stands; nothing is moved back.
        XCTAssertEqual(kind("shared/alias.txt"), .missing)
        XCTAssertEqual(kind("shared/moved.txt"), .link)
        XCTAssertEqual(try read("shared/real.txt"), "real")
        XCTAssertEqual(stagedFiles(), [])
    }

    func testCancellationBeforeTheCommitChangesNothing() throws {
        try put("old", at: "shared/a.txt")

        XCTAssertFails(FileProviderFailure.cancelled) {
            try disk.modify(ID("shared/a.txt"), .init(fields: [.filename, .contents], filename: "b.txt", parent: ID("shared"),
                                                      contents: try contents("new")),
                            checkpoint: { throw FileProviderFailure.cancelled })
        }

        XCTAssertEqual(try read("shared/a.txt"), "old")
        XCTAssertEqual(stagedFiles(), [])
    }

    func testModifyDenials() throws {
        try put("note", at: "memory/note.md")
        try put("skill", at: "skills/a/SKILL.md")
        try put("data", at: "shared/a.txt")

        XCTAssertFails(FileProviderFailure.denied) { try rename("shared", to: "other") }
        XCTAssertFails(FileProviderFailure.denied) { try rename("memory", to: "other") }
        XCTAssertFails(FileProviderFailure.denied) { try move("skills", to: ID("shared")) }
        XCTAssertFails(FileProviderFailure.denied) { try rename("memory/note.md", to: "b.md") }
        XCTAssertFails(FileProviderFailure.denied) { try replace("skills/a/SKILL.md", with: try contents("x")) }
        XCTAssertFails(FileProviderFailure.denied) { try move("memory/note.md", to: ID("shared")) }
        XCTAssertFails(FileProviderFailure.denied) { try move("shared/a.txt", to: .trashContainer) }
        XCTAssertFails(FileProviderFailure.denied) { try move("shared/a.txt", to: .rootContainer) }
        XCTAssertFails(FileProviderFailure.denied) { try move("shared/a.txt", to: ID("memory")) }
        XCTAssertFails(FileProviderFailure.denied) { try move("shared/a.txt", to: ID("skills/a")) }

        XCTAssertEqual(try read("shared/a.txt"), "data")
        XCTAssertEqual(try read("memory/note.md"), "note")
        XCTAssertEqual(try read("skills/a/SKILL.md"), "skill")
    }

    func testMoveThroughALinkIntoAReadOnlyTreeIsDenied() throws {
        try put("data", at: "shared/a.txt")
        try link("shared/to-memory", to: path("memory"))
        try link("shared/out", to: outside)

        XCTAssertFails(FileProviderFailure.denied) { try move("shared/a.txt", to: ID("shared/to-memory")) }
        XCTAssertFails(FileProviderFailure.denied) { try move("shared/a.txt", to: ID("shared/out")) }

        XCTAssertEqual(try read("shared/a.txt"), "data")
    }

    func testChangingAReadOnlyEntryThroughALinkIsDenied() throws {
        try put("note", at: "memory/note.md")
        try write("private", to: outside.appendingPathComponent("a.txt"))
        try link("shared/to-memory", to: path("memory"))
        try link("shared/out", to: outside)

        XCTAssertFails(FileProviderFailure.denied) { try rename("shared/to-memory/note.md", to: "b.md") }
        XCTAssertFails(FileProviderFailure.denied) { try rename("shared/out/a.txt", to: "b.txt") }

        XCTAssertEqual(try read("memory/note.md"), "note")
        XCTAssertEqual(try read(url: outside.appendingPathComponent("a.txt")), "private")
    }

    func testMetadataUnderAReadOnlyTreeIsAccepted() throws {
        try put("note", at: "memory/note.md")
        let outcome = try disk.modify(ID("memory/note.md"), .init(fields: [.lastUsedDate, .tagData, .favoriteRank], filename: "note.md",
                                                                  parent: ID("memory"), contents: nil))
        XCTAssertEqual(outcome.signals, [])
        XCTAssertEqual(outcome.entry.url.path, path("memory/note.md").path)
        XCTAssertEqual(try read("memory/note.md"), "note")
    }

    func testModifyOfAMissingItem() {
        XCTAssertFails(FileProviderFailure.noSuchItem) { try rename("shared/none", to: "b") }
        XCTAssertFails(FileProviderFailure.noSuchItem) { try rename("shared/../shared/a", to: "b") }
        XCTAssertFails(FileProviderFailure.noSuchItem) {
            try disk.modify(.trashContainer, .init(fields: .filename, filename: "b", parent: .rootContainer, contents: nil))
        }
    }

    func testMoveToAMissingParent() throws {
        try put("data", at: "shared/a.txt")
        XCTAssertFails(FileProviderFailure.noSuchItem) { try move("shared/a.txt", to: ID("shared/none")) }
        XCTAssertEqual(try read("shared/a.txt"), "data")
    }

    func testAPackageTakesNewPackageContents() throws {
        try put("old", at: "shared/doc.pages/index.xml")
        try put("old", at: "shared/doc.pages/Data/old.png")
        let update = incoming.appendingPathComponent("doc.pages", isDirectory: true)
        try write("new", to: update.appendingPathComponent("index.xml"))

        let outcome = try disk.modify(ID("shared/doc.pages"), .init(fields: .contents, filename: "doc.pages", parent: ID("shared"),
                                                                    contents: update, isPackage: true))

        XCTAssertEqual(try read("shared/doc.pages/index.xml"), "new")
        XCTAssertEqual(kind("shared/doc.pages/Data"), .missing)
        XCTAssertEqual(outcome.signals, [ID("shared")])
        XCTAssertEqual(stagedFiles(), [])
    }

    private func package(_ name: String, _ text: String) throws -> URL {
        let url = incoming.appendingPathComponent(UUID().uuidString).appendingPathComponent(name, isDirectory: true)
        try write(text, to: url.appendingPathComponent("TXT.rtf"))
        return url
    }

    private func savePackage(_ id: String, _ text: String) throws -> FileProviderDisk.Outcome {
        let identifier = ID(id)
        return try disk.modify(identifier, .init(fields: .contents, filename: path(id).lastPathComponent,
                                                 parent: FileProviderRules.parent(of: identifier),
                                                 contents: try package(path(id).lastPathComponent, text), isPackage: true))
    }

    func testAPackageInASharedSubfolderTakesNewContents() throws {
        try put("v1", at: "shared/a/b/doc.rtfd/TXT.rtf")
        let outcome = try savePackage("shared/a/b/doc.rtfd", "v2")
        XCTAssertEqual(try read("shared/a/b/doc.rtfd/TXT.rtf"), "v2")
        XCTAssertEqual(outcome.signals, [ID("shared/a/b")])
    }

    func testAPackageReachedThroughALinkTakesNewContents() throws {
        try put("v1", at: "shared/real/doc.rtfd/TXT.rtf")
        try link("shared/alias.rtfd", to: path("shared/real/doc.rtfd"))

        let outcome = try savePackage("shared/alias.rtfd", "v2")

        XCTAssertEqual(kind("shared/alias.rtfd"), .link)
        XCTAssertEqual(try read("shared/real/doc.rtfd/TXT.rtf"), "v2")
        XCTAssertEqual(outcome.signals, [ID("shared"), ID("shared/real")])
    }

    func testAPackageTakesEachNewerVersion() throws {
        try put("v1", at: "shared/doc.rtfd/TXT.rtf")
        try put("old", at: "shared/doc.rtfd/old.png")
        for version in ["v2", "v3", "v4"] {
            _ = try savePackage("shared/doc.rtfd", version)
            XCTAssertEqual(try read("shared/doc.rtfd/TXT.rtf"), version)
        }
        XCTAssertEqual(try names("shared/doc.rtfd"), ["TXT.rtf"])
        XCTAssertEqual(stagedFiles(), [])
    }

    func testAFileNeverBecomesAFolder() throws {
        try put("flat", at: "shared/doc.rtfd")
        for isPackage in [true, false] {
            XCTAssertFails(FileProviderFailure.denied) {
                try disk.modify(ID("shared/doc.rtfd"), .init(fields: .contents, filename: "doc.rtfd", parent: ID("shared"),
                                                             contents: try package("doc.rtfd", "v2"), isPackage: isPackage))
            }
        }
        XCTAssertEqual(try read("shared/doc.rtfd"), "flat")
    }

    func testAPackageNeverTakesAFileAndAFolderNeverTakesAPackage() throws {
        try put("keep", at: "shared/doc.pages/index.xml")
        try put("keep", at: "shared/folder/a.txt")
        let update = incoming.appendingPathComponent("u.pages", isDirectory: true)
        try write("new", to: update.appendingPathComponent("index.xml"))

        XCTAssertFails(FileProviderFailure.denied) {
            try disk.modify(ID("shared/doc.pages"), .init(fields: .contents, filename: "doc.pages", parent: ID("shared"),
                                                          contents: try contents("flat"), isPackage: true))
        }
        XCTAssertFails(FileProviderFailure.denied) {
            try disk.modify(ID("shared/folder"), .init(fields: .contents, filename: "folder", parent: ID("shared"),
                                                       contents: update, isPackage: false))
        }
        XCTAssertEqual(try read("shared/doc.pages/index.xml"), "keep")
        XCTAssertEqual(try read("shared/folder/a.txt"), "keep")
    }

    func testAFolderNeverTakesFileContents() throws {
        try put("keep", at: "shared/folder/a.txt")

        XCTAssertFails(FileProviderFailure.denied) { try replace("shared/folder", with: try contents("x")) }
        XCTAssertFails(FileProviderFailure.denied) { try replace("shared", with: try contents("x")) }

        XCTAssertEqual(try read("shared/folder/a.txt"), "keep")
    }

    func testMovingAFolderIntoItselfFailsAndKeepsIt() throws {
        try put("keep", at: "shared/a/sub/b.txt")
        XCTAssertThrowsError(try move("shared/a", to: ID("shared/a/sub")))
        XCTAssertEqual(try read("shared/a/sub/b.txt"), "keep")
    }

    func testRenamingALinkKeepsItsTarget() throws {
        try put("real", at: "shared/real.txt")
        try link("shared/alias.txt", to: path("shared/real.txt"))

        _ = try rename("shared/alias.txt", to: "other.txt")

        XCTAssertEqual(kind("shared/other.txt"), .link)
        XCTAssertEqual(kind("shared/real.txt"), .file)
    }

    func testRenamingADanglingLinkWorks() throws {
        try dangling("shared/broken")
        _ = try rename("shared/broken", to: "still-broken")
        XCTAssertEqual(kind("shared/still-broken"), .link)
    }

    func testEditingALinkWritesItsTargetInsideTheRoot() throws {
        try put("real", at: "shared/real.txt")
        try link("shared/alias.txt", to: path("shared/real.txt"))

        _ = try replace("shared/alias.txt", with: try contents("edited"))

        XCTAssertEqual(kind("shared/alias.txt"), .link)
        XCTAssertEqual(try read("shared/real.txt"), "edited")
    }

    func testEditingALinkSignalsTheLinkAndTheTargetFolders() throws {
        try put("real", at: "shared/docs/real.txt")
        try link("shared/alias.txt", to: path("shared/docs/real.txt"))

        let outcome = try replace("shared/alias.txt", with: try contents("edited"))

        XCTAssertEqual(outcome.signals, [ID("shared"), ID("shared/docs")])
        XCTAssertEqual(try read("shared/docs/real.txt"), "edited")
    }

    func testEditingALinkNeverWritesOutsideTheRootOrIntoAReadOnlyTree() throws {
        try write("private", to: outside.appendingPathComponent("a.txt"))
        try put("note", at: "memory/note.md")
        try link("shared/out.txt", to: outside.appendingPathComponent("a.txt"))
        try link("shared/note.md", to: path("memory/note.md"))

        XCTAssertFails(FileProviderFailure.denied) { try replace("shared/out.txt", with: try contents("x")) }
        XCTAssertFails(FileProviderFailure.denied) { try replace("shared/note.md", with: try contents("x")) }

        XCTAssertEqual(try read(url: outside.appendingPathComponent("a.txt")), "private")
        XCTAssertEqual(try read("memory/note.md"), "note")
    }

    func testEditingADanglingLinkIsMissing() throws {
        try dangling("shared/broken")
        XCTAssertFails(FileProviderFailure.noSuchItem) { try replace("shared/broken", with: try contents("x")) }
    }

    // MARK: Delete

    func testDeleteFile() throws {
        try put("x", at: "shared/a.txt")
        let outcome = try disk.delete(ID("shared/a.txt"), recursive: false)
        XCTAssertEqual(kind("shared/a.txt"), .missing)
        XCTAssertEqual(outcome.signals, [ID("shared")])
    }

    func testDeleteOfAGonePathSucceedsAndSignalsTheParent() throws {
        XCTAssertEqual(try disk.delete(ID("shared/none"), recursive: false).signals, [ID("shared")])
    }

    func testDeleteOfAnEmptyFolderNeedsNoRecursion() throws {
        try FileManager.default.createDirectory(at: path("shared/empty"), withIntermediateDirectories: true)
        _ = try disk.delete(ID("shared/empty"), recursive: false)
        XCTAssertEqual(kind("shared/empty"), .missing)
    }

    func testDeleteOfAFullFolderNeedsRecursion() throws {
        try put("keep", at: "shared/full/a.txt")

        XCTAssertFails(FileProviderFailure.notEmpty) { try disk.delete(ID("shared/full"), recursive: false) }
        XCTAssertEqual(try read("shared/full/a.txt"), "keep")

        _ = try disk.delete(ID("shared/full"), recursive: true)
        XCTAssertEqual(kind("shared/full"), .missing)
    }

    func testDeletingALinkLeavesItsTarget() throws {
        try put("real", at: "shared/real.txt")
        try put("inner", at: "shared/folder/a.txt")
        try write("private", to: outside.appendingPathComponent("a.txt"))
        try link("shared/alias.txt", to: path("shared/real.txt"))
        try link("shared/alias-folder", to: path("shared/folder"))
        try link("shared/out", to: outside)

        _ = try disk.delete(ID("shared/alias.txt"), recursive: false)
        _ = try disk.delete(ID("shared/alias-folder"), recursive: true)
        _ = try disk.delete(ID("shared/out"), recursive: false)

        XCTAssertEqual(kind("shared/alias.txt"), .missing)
        XCTAssertEqual(kind("shared/alias-folder"), .missing)
        XCTAssertEqual(kind("shared/out"), .missing)
        XCTAssertEqual(try read("shared/real.txt"), "real")
        XCTAssertEqual(try read("shared/folder/a.txt"), "inner")
        XCTAssertEqual(try read(url: outside.appendingPathComponent("a.txt")), "private")
    }

    func testDeletingADanglingLinkRemovesIt() throws {
        try dangling("shared/broken")
        _ = try disk.delete(ID("shared/broken"), recursive: false)
        XCTAssertEqual(kind("shared/broken"), .missing)
    }

    func testRecursiveDeleteDoesNotFollowLinksInside() throws {
        try write("private", to: outside.appendingPathComponent("a.txt"))
        try FileManager.default.createDirectory(at: path("shared/folder"), withIntermediateDirectories: true)
        try link("shared/folder/out", to: outside)

        _ = try disk.delete(ID("shared/folder"), recursive: true)

        XCTAssertEqual(kind("shared/folder"), .missing)
        XCTAssertEqual(try read(url: outside.appendingPathComponent("a.txt")), "private")
    }

    func testDeleteDenials() throws {
        try put("note", at: "memory/note.md")
        try put("skill", at: "skills/a/SKILL.md")

        for id in [.rootContainer, ID("memory"), ID("skills"), ID("shared"), ID("memory/note.md"), ID("skills/a")] as [ID] {
            XCTAssertRejected { try disk.delete(id, recursive: true) }
        }
        XCTAssertEqual(try disk.delete(ID("memory/gone.md"), recursive: false).signals, [ID("memory")])

        XCTAssertEqual(try read("memory/note.md"), "note")
        XCTAssertEqual(try read("skills/a/SKILL.md"), "skill")
    }

    func testDeleteThroughALinkCannotReachAReadOnlyTreeOrLeaveTheRoot() throws {
        try put("note", at: "memory/note.md")
        try write("private", to: outside.appendingPathComponent("a.txt"))
        try link("shared/to-memory", to: path("memory"))
        try link("shared/out", to: outside)

        XCTAssertRejected { try disk.delete(ID("shared/to-memory/note.md"), recursive: false) }
        XCTAssertRejected { try disk.delete(ID("shared/out/a.txt"), recursive: false) }

        XCTAssertEqual(try read("memory/note.md"), "note")
        XCTAssertEqual(try read(url: outside.appendingPathComponent("a.txt")), "private")
    }

    /// Swaps `relative` for a link to `target`, keeping the real folder at `aside`.
    private func swapForLink(_ relative: String, to target: URL, aside: String) throws {
        try FileManager.default.moveItem(at: path(relative), to: path(aside))
        try link(relative, to: target)
    }

    func testARecursiveDeleteNeverFollowsAFolderSwappedForALink() throws {
        try write("private", to: outside.appendingPathComponent("sentinel.txt"))
        try put("note", at: "memory/note.md")
        try put("x", at: "shared/full/a/x.txt")
        try put("y", at: "shared/full/z/y.txt")
        try put("w", at: "shared/full/m/w.txt")
        var swapped = false

        _ = try disk.delete(ID("shared/full"), recursive: true, shouldStop: {
            if !swapped {
                swapped = true
                try? self.swapForLink("shared/full/z", to: self.outside, aside: "shared/z-aside")
                try? self.swapForLink("shared/full/m", to: self.path("memory"), aside: "shared/m-aside")
            }
            return false
        })

        XCTAssertTrue(swapped)
        XCTAssertEqual(kind("shared/full"), .missing)
        XCTAssertEqual(try read(url: outside.appendingPathComponent("sentinel.txt")), "private")
        XCTAssertEqual(try read("memory/note.md"), "note")
        XCTAssertEqual(try read("shared/z-aside/y.txt"), "y")
        XCTAssertEqual(try read("shared/m-aside/w.txt"), "w")
    }

    func testADeleteOfAFolderSwappedForALinkRemovesOnlyTheLink() throws {
        try write("private", to: outside.appendingPathComponent("sentinel.txt"))
        try put("x", at: "shared/target/x.txt")

        _ = try disk.delete(ID("shared/target"), recursive: true, checkpoint: {
            try? self.swapForLink("shared/target", to: self.outside, aside: "shared/target-aside")
        })

        XCTAssertEqual(try read(url: outside.appendingPathComponent("sentinel.txt")), "private")
        XCTAssertEqual(kind("shared/target"), .missing)
    }

    func testACreateLandsInTheFolderThatWasCheckedEvenIfItsPathIsSwapped() throws {
        try FileManager.default.createDirectory(at: path("shared/sub"), withIntermediateDirectories: true)

        let outcome = try disk.create(named: "a.txt", in: ID("shared/sub"), as: .file, contents: try contents("files"),
                                      mayAlreadyExist: false, checkpoint: {
                                          try? self.swapForLink("shared/sub", to: self.path("memory"), aside: "shared/sub-real")
                                      })

        XCTAssertEqual(kind("memory/a.txt"), .missing)
        XCTAssertEqual(try read("shared/sub-real/a.txt"), "files")
        XCTAssertEqual(outcome.entry.url.path, path("shared/sub-real/a.txt").path)
        XCTAssertEqual(outcome.entry.parent, ID("shared/sub-real"))
        XCTAssertEqual(outcome.signals, [ID("shared/sub-real"), ID("shared/sub")])
    }

    func testACreateIsRefusedBeforeItsCommitWhenItsFolderIsInAProtectedTree() throws {
        try FileManager.default.createDirectory(at: path("shared/sub"), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: path("shared/sub"), to: path("memory/sub"))
        try link("shared/sub", to: path("memory/sub"))

        XCTAssertFails(FileProviderFailure.denied) {
            try disk.create(named: "a.txt", in: ID("shared/sub"), as: .file, contents: try contents("files"), mayAlreadyExist: false)
        }

        XCTAssertEqual(try names("memory/sub"), [])
        XCTAssertEqual(stagedFiles(), [])
    }

    func testACreateWhoseFolderMovesIntoAProtectedTreeIsKeptWhereItLanded() throws {
        try FileManager.default.createDirectory(at: path("shared/sub"), withIntermediateDirectories: true)

        XCTAssertCommitted(FileProviderFailure.noSuchItem, signals: [ID("memory/sub")], landed: "memory/sub/a.txt") {
            try disk.create(named: "a.txt", in: ID("shared/sub"), as: .file, contents: try contents("files"), mayAlreadyExist: false,
                            afterCommit: { try? FileManager.default.moveItem(at: self.path("shared/sub"), to: self.path("memory/sub")) })
        }

        XCTAssertEqual(try read("memory/sub/a.txt"), "files")
        XCTAssertEqual(stagedFiles(), [])
    }

    /// Race (a): the shell replaces the new entry before the place is checked. The replacement
    /// is someone else's only copy and must stay.
    func testAReplacementOfANewEntryIsNeverTouched() throws {
        try FileManager.default.createDirectory(at: path("shared/sub"), withIntermediateDirectories: true)

        XCTAssertCommitted(FileProviderFailure.noSuchItem, signals: [ID("memory/sub")]) {
            try disk.create(named: "a.txt", in: ID("shared/sub"), as: .file, contents: try contents("files"), mayAlreadyExist: false,
                            afterCommit: {
                                try? FileManager.default.moveItem(at: self.path("shared/sub"), to: self.path("memory/sub"))
                                try? Data("shell".utf8).write(to: self.path("memory/sub/a.txt"), options: .atomic)
                            })
        }

        XCTAssertEqual(try read("memory/sub/a.txt"), "shell")
        XCTAssertEqual(try names("memory/sub"), ["a.txt"])
        XCTAssertEqual(stagedFiles(), [])
    }

    func testACreateWhoseFolderLeavesTheRootIsKeptWhereItLanded() throws {
        try FileManager.default.createDirectory(at: path("shared/sub"), withIntermediateDirectories: true)

        XCTAssertCommitted(FileProviderFailure.noSuchItem, signals: [], landed: "outside/sub/new") {
            try disk.create(named: "new", in: ID("shared/sub"), as: .folder, contents: nil, mayAlreadyExist: false, afterCommit: {
                try? FileManager.default.moveItem(at: self.path("shared/sub"), to: self.outside.appendingPathComponent("sub"))
            })
        }

        XCTAssertEqual(FileProviderDisk.kind(at: outside.appendingPathComponent("sub/new")), .directory)
    }

    func testAMoveLandsInTheFolderThatWasCheckedEvenIfItsPathIsSwapped() throws {
        try put("data", at: "shared/a.txt")
        try FileManager.default.createDirectory(at: path("shared/dest"), withIntermediateDirectories: true)

        let outcome = try disk.modify(ID("shared/a.txt"), .init(fields: .parentItemIdentifier, filename: "a.txt",
                                                                parent: ID("shared/dest"), contents: nil),
                                      checkpoint: { try? self.swapForLink("shared/dest", to: self.outside, aside: "shared/dest-real") })

        XCTAssertEqual(FileProviderDisk.kind(at: outside.appendingPathComponent("a.txt")), .missing)
        XCTAssertEqual(try read("shared/dest-real/a.txt"), "data")
        XCTAssertEqual(outcome.entry.url.path, path("shared/dest-real/a.txt").path)
        XCTAssertEqual(outcome.entry.parent, ID("shared/dest-real"))
        XCTAssertEqual(outcome.signals, [ID("shared"), ID("shared/dest-real"), ID("shared/dest")])
    }

    /// Race (b): the destination leaves the root during the move and the shell takes the old
    /// name. The moved file stays where it landed and the shell's file stays too.
    func testAMoveWhoseFolderLeavesTheRootIsKeptWhereItLanded() throws {
        try put("data", at: "shared/a.txt")
        try FileManager.default.createDirectory(at: path("shared/dest"), withIntermediateDirectories: true)

        XCTAssertCommitted(FileProviderFailure.noSuchItem, signals: [ID("shared")], landed: "outside/dest/a.txt") {
            try disk.modify(ID("shared/a.txt"), .init(fields: .parentItemIdentifier, filename: "a.txt",
                                                      parent: ID("shared/dest"), contents: nil),
                            afterCommit: {
                                try? FileManager.default.moveItem(at: self.path("shared/dest"), to: self.outside.appendingPathComponent("dest"))
                                try? self.put("shell", at: "shared/a.txt")
                            })
        }

        XCTAssertEqual(try read(url: outside.appendingPathComponent("dest/a.txt")), "data")
        XCTAssertEqual(try read("shared/a.txt"), "shell")
    }

    func testAMoveIsRefusedBeforeItsCommitWhenItsFolderHasLeftTheRoot() throws {
        try put("data", at: "shared/a.txt")
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("dest"), withIntermediateDirectories: true)
        try link("shared/dest", to: outside.appendingPathComponent("dest"))

        XCTAssertFails(FileProviderFailure.denied) {
            try disk.modify(ID("shared/a.txt"), .init(fields: .parentItemIdentifier, filename: "a.txt",
                                                      parent: ID("shared/dest"), contents: nil))
        }

        XCTAssertEqual(try read("shared/a.txt"), "data")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.appendingPathComponent("dest").path), [])
    }

    func testANewContentsSwapLandsOnTheEntryThatWasChecked() throws {
        try put("old", at: "shared/sub/a.txt")
        try write("private", to: outside.appendingPathComponent("a.txt"))

        _ = try replace("shared/sub/a.txt", with: try contents("new"))
        let outcome = try disk.modify(ID("shared/sub/a.txt"), .init(fields: .contents, filename: "a.txt", parent: ID("shared/sub"),
                                                                    contents: try contents("newer")),
                                      checkpoint: { try? self.swapForLink("shared/sub", to: self.outside, aside: "shared/sub-real") })

        XCTAssertEqual(try read(url: outside.appendingPathComponent("a.txt")), "private")
        XCTAssertEqual(try read("shared/sub-real/a.txt"), "newer")
        XCTAssertEqual(outcome.entry.url.path, path("shared/sub-real/a.txt").path)
        XCTAssertEqual(outcome.entry.parent, ID("shared/sub-real"))
        XCTAssertEqual(outcome.signals, [ID("shared/sub-real"), ID("shared/sub")])
    }

    func testAnUnreadableEmptyFolderIsDeleted() throws {
        for (name, recursive) in [("plain", false), ("deep", true)] {
            try FileManager.default.createDirectory(at: path("shared/\(name)"), withIntermediateDirectories: true)
            try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: path("shared/\(name)").path)
            _ = try disk.delete(ID("shared/\(name)"), recursive: recursive)
            XCTAssertEqual(kind("shared/\(name)"), .missing, name)
        }
    }

    func testAnUnreadableFullFolderStaysAndFails() throws {
        try put("keep", at: "shared/locked/a.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: path("shared/locked").path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path("shared/locked").path) }

        XCTAssertThrowsError(try disk.delete(ID("shared/locked"), recursive: true))
        XCTAssertFails(FileProviderFailure.notEmpty) { try disk.delete(ID("shared/locked"), recursive: false) }

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path("shared/locked").path)
        XCTAssertEqual(try read("shared/locked/a.txt"), "keep")
    }

    func testARefusedDeleteNamesTheEntry() throws {
        do {
            _ = try disk.delete(ID("shared"), recursive: true)
            XCTFail("Expected a rejected deletion")
        } catch let rejected as FileProviderFailure.DeletionRejected {
            XCTAssertEqual(rejected.entry.url.path, path("shared").path)
            XCTAssertEqual(rejected.entry.parent, .rootContainer)
        }
    }

    func testARecursiveDeleteStopsBetweenEntriesAndKeepsTheFolder() throws {
        for index in 0..<40 { try put("x", at: "shared/full/f\(index)") }
        var checks = 0

        XCTAssertFails(FileProviderFailure.cancelled) {
            try disk.delete(ID("shared/full"), recursive: true, shouldStop: {
                checks += 1
                return checks > 10
            })
        }

        XCTAssertEqual(kind("shared/full"), .directory)
        XCTAssertEqual(try names("shared/full").count, 30)
    }

    func testACancelBeforeTheCommitKeepsTheEntry() throws {
        try put("x", at: "shared/a.txt")
        try put("x", at: "shared/full/b.txt")
        XCTAssertFails(FileProviderFailure.cancelled) {
            try disk.delete(ID("shared/a.txt"), recursive: false, checkpoint: { throw FileProviderFailure.cancelled })
        }
        XCTAssertFails(FileProviderFailure.cancelled) {
            try disk.delete(ID("shared/full"), recursive: true, checkpoint: { throw FileProviderFailure.cancelled })
        }
        XCTAssertEqual(kind("shared/a.txt"), .file)
        XCTAssertEqual(kind("shared/full"), .directory)
    }

    func testDeleteOfAnUnsafeIdentifierIsNotSuccess() throws {
        try put("keep", at: "shared/a.txt")
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.delete(ID("shared/../shared/a.txt"), recursive: false) }
        XCTAssertFails(FileProviderFailure.noSuchItem) { try disk.delete(ID("memory/../shared/a.txt"), recursive: false) }
        XCTAssertEqual(try read("shared/a.txt"), "keep")
    }

    // MARK: Startup and atomic steps

    func testClearStagingEmptiesOnlyTheStagingFolder() throws {
        try write("left by a crash", to: disk.stagingFolder.appendingPathComponent("x"))
        try put("keep", at: "shared/a.txt")

        try disk.clearStaging()
        try disk.clearStaging()

        XCTAssertEqual(FileProviderDisk.kind(at: disk.stagingFolder), .missing)
        XCTAssertEqual(try read("shared/a.txt"), "keep")
    }

    func testACopyStopsWhenAskedAndLeavesNothing() throws {
        let source = incoming.appendingPathComponent("big")
        try Data(repeating: 1, count: 32 * 1024 * 1024).write(to: source)
        let destination = base.appendingPathComponent("copy")
        var checks = 0

        XCTAssertFails(FileProviderFailure.cancelled) {
            try FileProviderDisk.copy(source, to: destination, clone: false, shouldStop: {
                checks += 1
                return checks > 1
            })
        }
        XCTAssertGreaterThan(checks, 1)
        XCTAssertEqual(FileProviderDisk.kind(at: destination), .missing)

        try FileProviderDisk.copy(source, to: destination, clone: false)
        XCTAssertEqual(try Data(contentsOf: destination).count, 32 * 1024 * 1024)
    }

    func testACopyNeverReplacesTheDestination() throws {
        let destination = incoming.appendingPathComponent("taken")
        try write("theirs", to: destination)
        XCTAssertThrowsError(try FileProviderDisk.copy(try contents("mine"), to: destination))
        XCTAssertEqual(try read(url: destination), "theirs")
    }

    func testFetchCopiesAreNamedAndClearedLater() throws {
        try put("x", at: "shared/a.txt")
        let fetched = try disk.fetch(ID("shared/a.txt"), into: outside)
        try write("someone else's", to: outside.appendingPathComponent("other"))

        XCTAssertTrue(fetched.copy.lastPathComponent.hasPrefix(FileProviderDisk.fetchPrefix))
        FileProviderDisk.clearFetchCopies(in: [outside, base.appendingPathComponent("absent")])

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), ["other"])
    }

    func testAFetchStopsWhenAsked() throws {
        try put("x", at: "shared/a.txt")
        XCTAssertFails(FileProviderFailure.cancelled) { try disk.fetch(ID("shared/a.txt"), into: outside, shouldStop: { true }) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
    }

    func testFolderCountsMarkAnUnreadableFolder() throws {
        try put("x", at: "shared/a.txt")
        try FileManager.default.removeItem(at: path("skills"))

        let counts = disk.folderCounts()

        XCTAssertEqual(counts.map(\.name), ["memory", "skills", "shared"])
        XCTAssertEqual(counts.map(\.count), [0, -1, 1])
    }

    func testMoveNoClobberRefusesEveryExistingKind() throws {
        try put("mine", at: "shared/a")
        try put("file", at: "shared/file")
        try FileManager.default.createDirectory(at: path("shared/folder"), withIntermediateDirectories: true)
        try dangling("shared/broken")

        for name in ["file", "folder", "broken"] {
            XCTAssertThrowsError(try disk.move(path("shared/a"), into: ID("shared"), named: name)) { error in
                XCTAssertEqual((error as? POSIXError)?.code, .EEXIST)
            }
        }
        XCTAssertEqual(try read("shared/a"), "mine")
    }

    func testKindDoesNotFollowLinks() throws {
        try put("x", at: "shared/a")
        try link("shared/alias", to: path("shared"))
        try dangling("shared/broken")

        XCTAssertEqual(kind("shared/a"), .file)
        XCTAssertEqual(kind("shared"), .directory)
        XCTAssertEqual(kind("shared/alias"), .link)
        XCTAssertEqual(kind("shared/broken"), .link)
        XCTAssertEqual(kind("shared/none"), .missing)
        XCTAssertEqual(kind("shared/a/b"), .missing)
    }
}
#endif
