#if !targetEnvironment(macCatalyst)
import FileProvider
import UniformTypeIdentifiers
import XCTest
@testable import Senko

final class FileProviderRulesTests: XCTestCase {
    private typealias ID = NSFileProviderItemIdentifier

    private var base: URL!
    private var root: URL { base.appendingPathComponent("SenkoFileProvider", isDirectory: true) }
    private var config: URL { base.appendingPathComponent("SenkoConfig", isDirectory: true) }
    private var fakeTrash: URL { root.appendingPathComponent(FileProviderRecovery.fakeTrashName, isDirectory: true) }
    private var refuge: URL { root.appendingPathComponent("shared/_recovered_trash", isDirectory: true) }

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("fp-rules-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: base)
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func exists(_ url: URL) -> Bool {
        FileProviderDisk.kind(at: url) != .missing
    }

    // MARK: Denials

    func testCreateIsDeniedInEveryProtectedParent() {
        let denied: [ID] = [.rootContainer, .trashContainer, ID("memory"), ID("memory/a"), ID("memory/a/b"),
                            ID("skills"), ID("skills/a"), ID("skills/a/b")]
        for parent in denied {
            XCTAssertTrue(FileProviderRules.deny(create: parent), parent.rawValue)
        }
        for parent in [ID("shared"), ID("shared/a"), ID("memory-old"), ID("memory-old/a"), ID("skills2"), ID("shared/memory")] {
            XCTAssertFalse(FileProviderRules.deny(create: parent), parent.rawValue)
        }
    }

    func testFixedFoldersCannotBeRenamedOrMoved() {
        for id in [ID("memory"), ID("skills"), ID("shared"), .rootContainer] {
            XCTAssertTrue(FileProviderRules.deny(modify: id, fields: .filename, destination: .rootContainer), id.rawValue)
            XCTAssertTrue(FileProviderRules.deny(modify: id, fields: .parentItemIdentifier, destination: ID("shared/a")), id.rawValue)
        }
    }

    func testAMetadataChangeOnAFixedFolderIsNotARenameOrMove() {
        XCTAssertFalse(FileProviderRules.deny(modify: ID("shared"), fields: .contentModificationDate, destination: .rootContainer))
        XCTAssertFalse(FileProviderRules.deny(modify: ID("shared"), fields: .parentItemIdentifier, destination: .rootContainer))
    }

    func testNameParentAndContentChangesUnderAReadOnlyTreeAreDenied() {
        for id in [ID("memory/a"), ID("memory/a/b"), ID("skills/a"), ID("skills/a/b")] {
            for field in [.filename, .parentItemIdentifier, .contents, [.lastUsedDate, .contents]] as [NSFileProviderItemFields] {
                XCTAssertTrue(FileProviderRules.deny(modify: id, fields: field, destination: ID("shared")), id.rawValue)
            }
        }
    }

    func testMetadataUnderAReadOnlyTreeIsAccepted() {
        for id in [ID("memory/a"), ID("skills/a/b")] {
            let metadata: NSFileProviderItemFields = [.lastUsedDate, .tagData, .favoriteRank, .contentModificationDate]
            XCTAssertFalse(FileProviderRules.deny(modify: id, fields: metadata, destination: FileProviderRules.parent(of: id)))
            XCTAssertFalse(FileProviderRules.deny(modify: id, fields: .parentItemIdentifier, destination: FileProviderRules.parent(of: id)))
        }
    }

    func testHiddenNames() {
        let shared = NSFileProviderItemIdentifier("shared/project")
        for name in [".env", ".", "NSFileProviderWorkingSetContainerItemIdentifier"] {
            XCTAssertTrue(FileProviderRules.isHiddenName(name, in: .rootContainer), name)
            XCTAssertTrue(FileProviderRules.isHiddenName(name, in: shared), name)
        }
        for name in ["log", "logs.txt", "my.env", "mounted-folders.json.bak", "NSFileProvider", "notes"] {
            XCTAssertFalse(FileProviderRules.isHiddenName(name, in: .rootContainer), name)
        }
        // Old app data only ever sat at the top level; a user's own folder of that name is shown.
        for name in ["logs", "mounted-folders.json"] {
            XCTAssertTrue(FileProviderRules.isHiddenName(name, in: .rootContainer), name)
            XCTAssertFalse(FileProviderRules.isHiddenName(name, in: shared), name)
            XCTAssertFalse(FileProviderRules.isHiddenName(name, in: NSFileProviderItemIdentifier("shared")), name)
        }
    }

    func testMovesIntoProtectedPlacesAreDenied() {
        for destination in [.trashContainer, .rootContainer, ID("memory"), ID("memory/a"), ID("skills"), ID("skills/a")] as [ID] {
            XCTAssertTrue(FileProviderRules.deny(modify: ID("shared/a"), fields: .parentItemIdentifier, destination: destination),
                          destination.rawValue)
        }
    }

    func testOrdinaryChangesAreAllowed() {
        XCTAssertFalse(FileProviderRules.deny(modify: ID("shared/a"), fields: .filename, destination: ID("shared")))
        XCTAssertFalse(FileProviderRules.deny(modify: ID("shared/a"), fields: .contents, destination: ID("shared")))
        XCTAssertFalse(FileProviderRules.deny(modify: ID("shared/a"), fields: .parentItemIdentifier, destination: ID("shared/b")))
        XCTAssertFalse(FileProviderRules.deny(modify: ID("memory-old/a"), fields: [.filename, .contents], destination: ID("shared")))
        XCTAssertFalse(FileProviderRules.deny(modify: ID("top.txt"), fields: .filename, destination: .rootContainer))
    }

    func testAParentFieldThatDoesNotChangeIsNotAMove() {
        XCTAssertFalse(FileProviderRules.deny(modify: ID("top.txt"), fields: [.filename, .parentItemIdentifier], destination: .rootContainer))
    }

    func testDeleteIsDeniedForFixedFoldersAndReadOnlyTrees() {
        for id in [.rootContainer, ID("memory"), ID("skills"), ID("shared"), ID("memory/a"), ID("memory/a/b"), ID("skills/a")] as [ID] {
            XCTAssertTrue(FileProviderRules.deny(delete: id), id.rawValue)
        }
        for id in [ID("shared/a"), ID("memory-old"), ID("memory-old/a"), ID("skills2/a"), ID("shared/memory")] {
            XCTAssertFalse(FileProviderRules.deny(delete: id), id.rawValue)
        }
    }

    func testACombiningMarkDoesNotHideTheSlashOfAReadOnlyTree() {
        let id = ID("memory/\u{301}note")
        XCTAssertTrue(FileProviderRules.deny(delete: id))
        XCTAssertTrue(FileProviderRules.deny(create: id))
        XCTAssertEqual(FileProviderRules.parent(of: id), ID("memory"))
    }

    // MARK: Names and identifiers

    func testUnsafeNames() {
        for name in ["", ".", "..", "/", "a/b", "/a", "a/", "../a", "a/\u{301}b", "a\0b"] {
            XCTAssertFalse(FileProviderRules.isSafeName(name), name)
        }
        for name in ["a", ".hidden", "..a", "a..b", "...", "a b", "résumé.txt", "a\\b", "日本語"] {
            XCTAssertTrue(FileProviderRules.isSafeName(name), name)
        }
    }

    func testUnsafeIdentifiers() {
        for raw in ["..", "../a", "a/..", "a/../b", "shared/..", "shared/../memory/a", "a//b", "/a", "a/", "./a", "../\u{301}a"] {
            XCTAssertFalse(FileProviderRules.isSafeIdentifier(ID(raw)), raw)
        }
        for raw in ["a", "shared/a", "shared/..a/b", "shared/a..", "shared/a b/c"] {
            XCTAssertTrue(FileProviderRules.isSafeIdentifier(ID(raw)), raw)
        }
    }

    func testParentIsTheIdentifierMinusItsLastComponent() {
        XCTAssertEqual(FileProviderRules.parent(of: ID("shared")), .rootContainer)
        XCTAssertEqual(FileProviderRules.parent(of: ID("shared/a")), ID("shared"))
        XCTAssertEqual(FileProviderRules.parent(of: ID("shared/a/b.txt")), ID("shared/a"))
        XCTAssertEqual(FileProviderRules.parent(of: ID("/a")), .rootContainer)
        XCTAssertEqual(FileProviderRules.parent(of: .rootContainer), .rootContainer)
    }

    func testChildJoinsWithASlashExceptAtTheRoot() {
        XCTAssertEqual(FileProviderRules.child(named: "a", in: .rootContainer), ID("a"))
        XCTAssertEqual(FileProviderRules.child(named: "b", in: ID("shared/a")), ID("shared/a/b"))
    }

    func testSignalsNameEachChangedContainerOnce() {
        XCTAssertEqual(FileProviderRules.signals(from: ID("shared"), to: ID("shared")), [ID("shared")])
        XCTAssertEqual(FileProviderRules.signals(from: ID("shared/a"), to: ID("shared/b")), [ID("shared/a"), ID("shared/b")])
    }

    func testRecoveredNamesGoBeforeTheExtension() {
        XCTAssertEqual(FileProviderRules.recoveredName("report.txt", attempt: 0), "report.txt")
        XCTAssertEqual(FileProviderRules.recoveredName("report.txt", attempt: 1), "report (1).txt")
        XCTAssertEqual(FileProviderRules.recoveredName("report.txt", attempt: 2), "report (2).txt")
        XCTAssertEqual(FileProviderRules.recoveredName("archive.tar.gz", attempt: 1), "archive.tar (1).gz")
        XCTAssertEqual(FileProviderRules.recoveredName("notes", attempt: 3), "notes (3)")
        XCTAssertEqual(FileProviderRules.recoveredName(".env", attempt: 1), ".env (1)")
    }

    func testNewItemKinds() {
        XCTAssertEqual(FileProviderRules.newItem(contentType: .folder, hasContents: false), .folder)
        XCTAssertEqual(FileProviderRules.newItem(contentType: .directory, hasContents: false), .folder)
        XCTAssertEqual(FileProviderRules.newItem(contentType: nil, hasContents: false), .folder)
        XCTAssertEqual(FileProviderRules.newItem(contentType: nil, hasContents: true), .file)
        XCTAssertEqual(FileProviderRules.newItem(contentType: .symbolicLink, hasContents: false), .symbolicLink)
        XCTAssertEqual(FileProviderRules.newItem(contentType: .plainText, hasContents: false), .file)
        XCTAssertEqual(FileProviderRules.newItem(contentType: .package, hasContents: true), .file)
        XCTAssertEqual(FileProviderRules.newItem(contentType: .bundle, hasContents: true), .file)
    }

    func testPackagesAreKnownByTypeOrByExtension() {
        XCTAssertTrue(FileProviderRules.isPackage(contentType: .package, filename: "x"))
        XCTAssertTrue(FileProviderRules.isPackage(contentType: .rtfd, filename: "doc"))
        XCTAssertTrue(FileProviderRules.isPackage(contentType: nil, filename: "doc.rtfd"))
        for generic in [UTType.item, .data, .content, .directory, .folder] {
            XCTAssertTrue(FileProviderRules.isPackage(contentType: generic, filename: "doc.rtfd"), generic.identifier)
        }
        XCTAssertTrue(FileProviderRules.isPackage(contentType: UTType(filenameExtension: "zzqq-unknown"), filename: "doc.rtfd"))
        XCTAssertFalse(FileProviderRules.isPackage(contentType: .plainText, filename: "doc.rtfd"))
        XCTAssertFalse(FileProviderRules.isPackage(contentType: .folder, filename: "photos"))
        XCTAssertFalse(FileProviderRules.isPackage(contentType: nil, filename: "notes.zzqq-unknown"))
        XCTAssertFalse(FileProviderRules.isPackage(contentType: nil, filename: "notes"))
    }

    func testFileSystemErrorsBecomeErrorsTheSystemKnows() {
        func check(_ error: Error, _ domain: String, _ code: Int, file: StaticString = #filePath, line: UInt = #line) {
            let mapped = FileProviderFailure.boundary(error) as NSError
            XCTAssertEqual(mapped.domain, domain, file: file, line: line)
            XCTAssertEqual(mapped.code, code, file: file, line: line)
        }
        let provider = NSFileProviderErrorDomain
        check(POSIXError(.ENOENT), provider, NSFileProviderError.noSuchItem.rawValue)
        check(POSIXError(.ENOTDIR), provider, NSFileProviderError.noSuchItem.rawValue)
        check(POSIXError(.EEXIST), provider, NSFileProviderError.filenameCollision.rawValue)
        check(POSIXError(.ENOTEMPTY), provider, NSFileProviderError.directoryNotEmpty.rawValue)
        check(POSIXError(.ENOSPC), NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)
        check(POSIXError(.EDQUOT), NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)
        check(POSIXError(.ENAMETOOLONG), NSCocoaErrorDomain, NSFileWriteInvalidFileNameError)
        check(POSIXError(.EACCES), NSCocoaErrorDomain, NSFileWriteNoPermissionError)
        check(POSIXError(.EPERM), NSCocoaErrorDomain, NSFileWriteNoPermissionError)
        check(POSIXError(.ECANCELED), NSCocoaErrorDomain, NSUserCancelledError)
        check(POSIXError(.EIO), NSCocoaErrorDomain, NSFileWriteUnknownError)
        check(CocoaError(.fileNoSuchFile), provider, NSFileProviderError.noSuchItem.rawValue)
        check(CocoaError(.fileReadNoSuchFile), provider, NSFileProviderError.noSuchItem.rawValue)
        check(CocoaError(.fileWriteOutOfSpace), NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)
        check(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                      userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC) as NSError]), NSCocoaErrorDomain, NSFileWriteOutOfSpaceError)
        check(FileProviderFailure.denied, NSCocoaErrorDomain, NSFileWriteNoPermissionError)
        check(FileProviderFailure.collision, provider, NSFileProviderError.filenameCollision.rawValue)
        check(NSError(domain: "Other", code: 7), NSCocoaErrorDomain, NSFileWriteUnknownError)

        let underlying = (FileProviderFailure.boundary(POSIXError(.EIO)) as NSError).userInfo[NSUnderlyingErrorKey] as? NSError
        XCTAssertEqual(underlying?.domain, NSPOSIXErrorDomain)
        XCTAssertEqual(underlying?.code, Int(EIO))
    }

    // MARK: Contracts

    func testErrorsAreTheOnesFilesReactsTo() {
        func check(_ error: Error, _ domain: String, _ code: Int) {
            XCTAssertEqual((error as NSError).domain, domain)
            XCTAssertEqual((error as NSError).code, code)
        }
        check(FileProviderFailure.denied, NSCocoaErrorDomain, 513)
        check(FileProviderFailure.invalidName, NSCocoaErrorDomain, NSFileWriteInvalidFileNameError)
        check(FileProviderFailure.unsupported, NSCocoaErrorDomain, NSFeatureUnsupportedError)
        check(FileProviderFailure.cancelled, NSCocoaErrorDomain, NSUserCancelledError)
        check(FileProviderFailure.noSuchItem, NSFileProviderErrorDomain, NSFileProviderError.noSuchItem.rawValue)
        check(FileProviderFailure.collision, NSFileProviderErrorDomain, NSFileProviderError.filenameCollision.rawValue)
        check(FileProviderFailure.notEmpty, NSFileProviderErrorDomain, NSFileProviderError.directoryNotEmpty.rawValue)
    }

    func testFixedFolderNamesAndTrashNameAreStable() {
        XCTAssertEqual(FileProviderRules.fixedFolders, ["memory", "skills", "shared"])
        XCTAssertEqual(FileProviderRecovery.fakeTrashName, NSFileProviderItemIdentifier.trashContainer.rawValue)
    }

    func testRootSitsInTheContainerAndMatchesSenkoPaths() {
        let container = URL(fileURLWithPath: "/group", isDirectory: true)
        let temporary = URL(fileURLWithPath: "/temp", isDirectory: true)
        XCTAssertEqual(FileProviderRules.providerRoot(container: container, temporary: temporary).path, "/group/SenkoFileProvider")
        XCTAssertEqual(FileProviderRules.providerRoot(container: nil, temporary: temporary).path, "/temp/SenkoFileProvider")
        XCTAssertEqual(SenkoPaths.filesRoot.lastPathComponent, "SenkoFileProvider")
    }

    func testTraceLineHasEveryFieldOnOneLine() {
        let line = FileProviderRules.traceLine(FileProviderRules.Launch(
            domain: "com.usesenko.app.files", version: "2.0.3", build: "2800",
            executableDate: Date(timeIntervalSince1970: 0), runsOnMac: true, root: URL(fileURLWithPath: "/Absent/SenkoFileProvider"),
            folderCounts: [("memory", 2), ("skills", -1), ("shared", 0)]))
        XCTAssertEqual(line, "init domain=com.usesenko.app.files ver=2.0.3(2800) exec=1970-01-01T00:00:00Z mac=true "
            + "providerRoot=/Absent/SenkoFileProvider resolved=/Absent/SenkoFileProvider [memory=2 skills=-1 shared=0]")
    }

    func testTraceLineMarksAnUnknownExecutableDate() {
        let line = FileProviderRules.traceLine(FileProviderRules.Launch(
            domain: "d", version: nil, build: nil, executableDate: nil, runsOnMac: false,
            root: URL(fileURLWithPath: "/x"), folderCounts: []))
        XCTAssertTrue(line.hasPrefix("init domain=d ver=?(?) exec=? mac=false providerRoot=/x"), line)
    }

    // MARK: Fake trash recovery

    func testFakeTrashEntriesMoveToSharedAndTheFolderGoes() throws {
        try write("one", to: fakeTrash.appendingPathComponent("a.txt"))
        try write("two", to: fakeTrash.appendingPathComponent("folder/b.txt"))

        FileProviderRecovery(root: root).recoverFakeTrash()

        XCTAssertFalse(exists(fakeTrash))
        XCTAssertEqual(try read(refuge.appendingPathComponent("a.txt")), "one")
        XCTAssertEqual(try read(refuge.appendingPathComponent("folder/b.txt")), "two")
    }

    func testRecoveryNeverOverwritesAnExistingName() throws {
        try write("old", to: refuge.appendingPathComponent("a.txt"))
        try write("older", to: refuge.appendingPathComponent("a (1).txt"))
        try write("new", to: fakeTrash.appendingPathComponent("a.txt"))

        FileProviderRecovery(root: root).recoverFakeTrash()

        XCTAssertEqual(try read(refuge.appendingPathComponent("a.txt")), "old")
        XCTAssertEqual(try read(refuge.appendingPathComponent("a (1).txt")), "older")
        XCTAssertEqual(try read(refuge.appendingPathComponent("a (2).txt")), "new")
        XCTAssertFalse(exists(fakeTrash))
    }

    func testRecoveryTreatsADanglingLinkAsATakenName() throws {
        try FileManager.default.createDirectory(at: refuge, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: refuge.appendingPathComponent("a.txt").path, withDestinationPath: "gone")
        try write("new", to: fakeTrash.appendingPathComponent("a.txt"))

        FileProviderRecovery(root: root).recoverFakeTrash()

        XCTAssertEqual(FileProviderDisk.kind(at: refuge.appendingPathComponent("a.txt")), .link)
        XCTAssertEqual(try read(refuge.appendingPathComponent("a (1).txt")), "new")
    }

    func testAFailedMoveKeepsTheFolderAndItsEntry() throws {
        try write("keep", to: fakeTrash.appendingPathComponent("a.txt"))
        var messages: [String] = []
        var recovery = FileProviderRecovery(root: root)
        recovery.move = { _, _ in throw POSIXError(.EACCES) }
        recovery.log = { messages.append($0) }

        recovery.recoverFakeTrash()

        XCTAssertEqual(try read(fakeTrash.appendingPathComponent("a.txt")), "keep")
        XCTAssertFalse(messages.isEmpty)
    }

    func testOneFailedMoveStillMovesTheOtherEntries() throws {
        try write("keep", to: fakeTrash.appendingPathComponent("stuck.txt"))
        try write("go", to: fakeTrash.appendingPathComponent("free.txt"))
        var recovery = FileProviderRecovery(root: root)
        recovery.move = { source, destination in
            if source.lastPathComponent == "stuck.txt" { throw POSIXError(.EPERM) }
            try FileProviderDisk(root: self.root).move(source, into: FileProviderRecovery.refuge, named: destination.lastPathComponent)
        }

        recovery.recoverFakeTrash()

        XCTAssertEqual(try read(fakeTrash.appendingPathComponent("stuck.txt")), "keep")
        XCTAssertEqual(try read(refuge.appendingPathComponent("free.txt")), "go")
    }

    func testALaterLaunchFinishesAFailedRecovery() throws {
        try write("keep", to: fakeTrash.appendingPathComponent("a.txt"))
        var failing = FileProviderRecovery(root: root)
        failing.move = { _, _ in throw POSIXError(.EIO) }
        failing.recoverFakeTrash()

        FileProviderRecovery(root: root).recoverFakeTrash()

        XCTAssertFalse(exists(fakeTrash))
        XCTAssertEqual(try read(refuge.appendingPathComponent("a.txt")), "keep")
    }

    func testRecoveryStopsWhenTheDestinationCannotBeMade() throws {
        try write("in the way", to: refuge)
        try write("keep", to: fakeTrash.appendingPathComponent("a.txt"))

        FileProviderRecovery(root: root).recoverFakeTrash()

        XCTAssertEqual(try read(fakeTrash.appendingPathComponent("a.txt")), "keep")
        XCTAssertEqual(try read(refuge), "in the way")
    }

    func testRecoveryWithNoFakeTrashDoesNothing() {
        FileProviderRecovery(root: root).recoverFakeTrash()
        XCTAssertFalse(exists(refuge))
    }

    func testRecoveryLeavesALinkOfTheSameNameAlone() throws {
        let target = base.appendingPathComponent("elsewhere", isDirectory: true)
        try write("safe", to: target.appendingPathComponent("a.txt"))
        try FileManager.default.createSymbolicLink(at: fakeTrash, withDestinationURL: target)

        FileProviderRecovery(root: root).recoverFakeTrash()

        XCTAssertEqual(FileProviderDisk.kind(at: fakeTrash), .link)
        XCTAssertEqual(try read(target.appendingPathComponent("a.txt")), "safe")
    }

    // MARK: Old logs

    func testRecoveryNeverMovesIntoARefugeSwappedForALink() throws {
        try write("lost", to: fakeTrash.appendingPathComponent("lost.txt"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("memory"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: refuge.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: refuge, withDestinationURL: root.appendingPathComponent("memory"))
        var logs: [String] = []

        FileProviderRecovery(root: root, log: { logs.append($0) }).recoverFakeTrash()

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("memory").path), [])
        XCTAssertEqual(try read(fakeTrash.appendingPathComponent("lost.txt")), "lost")
        XCTAssertFalse(logs.isEmpty)
    }

    func testOldLogFoldersGo() throws {
        try write("x", to: root.appendingPathComponent("logs/a.log"))
        try write("y", to: config.appendingPathComponent("logs/b.log"))

        FileProviderRecovery(root: root).removeOldLogFolders()

        XCTAssertFalse(exists(root.appendingPathComponent("logs")))
        XCTAssertFalse(exists(config.appendingPathComponent("logs")))
    }

    func testOnlyDirectoriesCountAsOldLogs() throws {
        try write("a user's file", to: root.appendingPathComponent("logs"))
        let target = base.appendingPathComponent("target", isDirectory: true)
        try write("safe", to: target.appendingPathComponent("a.log"))
        try FileManager.default.createSymbolicLink(at: config.appendingPathComponent("logs"), withDestinationURL: target)

        FileProviderRecovery(root: root).removeOldLogFolders()

        XCTAssertEqual(try read(root.appendingPathComponent("logs")), "a user's file")
        XCTAssertEqual(FileProviderDisk.kind(at: config.appendingPathComponent("logs")), .link)
        XCTAssertEqual(try read(target.appendingPathComponent("a.log")), "safe")
    }

    // MARK: Folder list

    func testOldFolderListGoesOnceTheCanonicalCopyExists() throws {
        try write("old", to: root.appendingPathComponent("mounted-folders.json"))
        try write("new", to: config.appendingPathComponent("mounted-folders.json"))

        FileProviderRecovery(root: root).removeMovedFolderList()

        XCTAssertFalse(exists(root.appendingPathComponent("mounted-folders.json")))
        XCTAssertEqual(try read(config.appendingPathComponent("mounted-folders.json")), "new")
    }

    func testOldFolderListStaysWhenItIsTheOnlyCopy() throws {
        try write("only", to: root.appendingPathComponent("mounted-folders.json"))

        FileProviderRecovery(root: root).removeMovedFolderList()

        XCTAssertEqual(try read(root.appendingPathComponent("mounted-folders.json")), "only")
    }

    func testADanglingCanonicalLinkIsNotACopy() throws {
        try write("only", to: root.appendingPathComponent("mounted-folders.json"))
        try FileManager.default.createSymbolicLink(atPath: config.appendingPathComponent("mounted-folders.json").path,
                                                   withDestinationPath: "gone")

        FileProviderRecovery(root: root).removeMovedFolderList()

        XCTAssertEqual(try read(root.appendingPathComponent("mounted-folders.json")), "only")
    }
}
#endif
