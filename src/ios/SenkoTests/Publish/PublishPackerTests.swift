import XCTest
@testable import Senko

final class PublishPackerTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("publish-pack-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func write(_ text: String, _ name: String, in folder: URL) throws {
        let url = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func code(_ body: @autoclosure () throws -> PublishPackage, file: StaticString = #filePath, line: UInt = #line) -> String? {
        do {
            _ = try body()
            XCTFail("The pack was not refused", file: file, line: line)
            return nil
        } catch { return (error as? PublishError)?.code }
    }

    func testEveryFixtureFolderPacksAsExpected() throws {
        let expected = try PublishFixtures.json("pack/expected.json")
        XCTAssertEqual(Set(expected.keys), ["nested", "no-index", "plain", "with-hidden", "with-link"])
        for (name, value) in expected {
            let want = try XCTUnwrap(value as? [String: Any], name)
            if let error = want["error"] as? String {
                XCTAssertEqual(code(try PublishPacker.pack(folder: PublishFixtures.pack(name))), error, name)
                continue
            }
            let package = try PublishPacker.pack(folder: PublishFixtures.pack(name))
            XCTAssertEqual(package.files.map(\.path), want["files"] as? [String], name)
            XCTAssertEqual(package.bytes, want["bytes"] as? Int, name)
            XCTAssertEqual(package.files.reduce(0) { $0 + $1.data.count }, package.bytes, name)
            XCTAssertEqual(package.name, want["name"] as? String, name)
            XCTAssertEqual(package.skipped, want["skipped"] as? [String], name)
        }
    }

    func testFileBytesAreTheFilesOwn() throws {
        let package = try PublishPacker.pack(folder: PublishFixtures.pack("plain"))
        let index = try XCTUnwrap(package.files.first { $0.path == "index.html" })
        XCTAssertEqual(index.data, try Data(contentsOf: PublishFixtures.pack("plain").appendingPathComponent("index.html")))
        XCTAssertEqual(package.manifestName, "Trip planner")
    }

    func testLinkToAFolderIsSkippedAndNothingUnderItIsRead() throws {
        let folder = try temporaryFolder()
        let outside = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        try write("secret", "notes.txt", in: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("memory"), withDestinationURL: outside)
        let package = try PublishPacker.pack(folder: folder)
        XCTAssertEqual(package.files.map(\.path), ["index.html"])
        XCTAssertEqual(package.skipped, ["memory"])
    }

    func testLinkNamedIndexDoesNotCountAsTheIndex() throws {
        let folder = try temporaryFolder()
        let outside = try temporaryFolder()
        try write("<p>other</p>", "index.html", in: outside)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("index.html"),
                                                   withDestinationURL: outside.appendingPathComponent("index.html"))
        XCTAssertEqual(code(try PublishPacker.pack(folder: folder)), "missing_index")
    }

    func testFileWrittenDuringThePackRefusesIt() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        try write("let a = 1", "app.js", in: folder)
        let result = code(try PublishPacker.pack(folder: folder) {
            try? Data("let a = 1; let b = 2".utf8).write(to: folder.appendingPathComponent("app.js"))
        })
        XCTAssertEqual(result, "folder_changed")
    }

    func testFileAddedDuringThePackRefusesIt() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        let result = code(try PublishPacker.pack(folder: folder) {
            try? Data("late".utf8).write(to: folder.appendingPathComponent("late.js"))
        })
        XCTAssertEqual(result, "folder_changed")
    }

    func testFileSwappedForALinkDuringThePackRefusesIt() throws {
        let folder = try temporaryFolder()
        let outside = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        try write("12345", "data.txt", in: folder)
        try write("54321", "data.txt", in: outside)
        let result = code(try PublishPacker.pack(folder: folder) {
            let url = folder.appendingPathComponent("data.txt")
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.createSymbolicLink(at: url, withDestinationURL: outside.appendingPathComponent("data.txt"))
        })
        XCTAssertEqual(result, "folder_changed")
    }

    func testMoreThanAThousandFilesIsRefused() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        for index in 0..<PublishPacker.maxFiles { try write("", "f\(index).txt", in: folder) }
        XCTAssertEqual(code(try PublishPacker.pack(folder: folder)), "too_many_files")
    }

    func testMoreThanTwentyMegabytesIsRefusedBeforeReading() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        // A file with a large size and no stored bytes: only its listed size counts.
        let big = folder.appendingPathComponent("big.bin").path
        XCTAssertTrue(FileManager.default.createFile(atPath: big, contents: nil))
        XCTAssertEqual(truncate(big, off_t(PublishPacker.maxBytes)), 0)
        XCTAssertEqual(code(try PublishPacker.pack(folder: folder)), "too_large")
    }

    func testManifestThatIsNotAnObjectFallsBackToTheFolderName() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        try write("[\"Trip\"]", "senko.app.json", in: folder)
        let package = try PublishPacker.pack(folder: folder)
        XCTAssertNil(package.manifestName)
        XCTAssertEqual(package.name, folder.lastPathComponent)
    }

    func testNameIsCleanedToOnePlainLine() {
        XCTAssertEqual(PublishPacker.cleanName("  Trip\n\tplanner\u{202E}\u{07} 2  "), "Trip planner 2")
        XCTAssertEqual(PublishPacker.cleanName("Trip"), "Trip")
        // A zero-width space is formatting, not white space: it goes without leaving a gap.
        XCTAssertEqual(PublishPacker.cleanName("a\u{200B}b\u{00A0}\u{3000}c"), "ab c")
        XCTAssertNil(PublishPacker.cleanName(" \n\u{07}\u{202E} "))
        XCTAssertNil(PublishPacker.cleanName(nil))
        XCTAssertEqual(PublishPacker.cleanName(String(repeating: "a", count: 200))?.count, 80)
        // Counted in Unicode scalars, as the backend does: a flag is two.
        XCTAssertEqual(PublishPacker.cleanName(String(repeating: "🇲🇽", count: 60))?.unicodeScalars.count, 80)
    }

    func testNameIsTrimmedAgainAfterTheCut() {
        // The 80th scalar is the space between two words.
        let name = String(repeating: "a", count: 79) + " b"
        XCTAssertEqual(PublishPacker.cleanName(name), String(repeating: "a", count: 79))
    }

    func testPathForTheSheetLosesInvisibleCharactersOnly() {
        XCTAssertEqual(PublishPacker.withoutInvisibles("/var/senko/workspace/tr\u{202E}ip\u{07}\u{200B} x"), "/var/senko/workspace/trip x")
    }

    func testMissingIndexIsReportedBeforeTheCountAndTheCountBeforeTheSize() throws {
        let folder = try temporaryFolder()
        for index in 0...PublishPacker.maxFiles { try write("", "assets/f\(index).txt", in: folder) }
        let big = folder.appendingPathComponent("big.bin").path
        XCTAssertTrue(FileManager.default.createFile(atPath: big, contents: nil))
        XCTAssertEqual(truncate(big, off_t(PublishPacker.maxBytes + 1)), 0)
        XCTAssertEqual(code(try PublishPacker.pack(folder: folder)), "missing_index")
        try write("<p>hi</p>", "index.html", in: folder)
        XCTAssertEqual(code(try PublishPacker.pack(folder: folder)), "too_many_files")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("assets"))
        XCTAssertEqual(code(try PublishPacker.pack(folder: folder)), "too_large")
    }

    func testVeryDeepFolderPacksWithoutHoldingEveryLevelOpen() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        // Built one level at a time through descriptors: the whole path is longer than a path may be.
        let depth = 300
        var current = open(folder.path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(current, 0)
        for level in 0..<depth {
            XCTAssertEqual(mkdirat(current, "d", 0o755), 0, "level \(level)")
            let next = openat(current, "d", O_RDONLY | O_DIRECTORY)
            close(current)
            current = next
            XCTAssertGreaterThanOrEqual(current, 0, "level \(level)")
        }
        let file = openat(current, "leaf.txt", O_WRONLY | O_CREAT, 0o644)
        XCTAssertEqual(Darwin.write(file, "leaf", 4), 4)
        close(file)
        close(current)
        // With few descriptors to spare, one per level would run out long before the bottom.
        var limit = rlimit()
        XCTAssertEqual(getrlimit(RLIMIT_NOFILE, &limit), 0)
        let before = limit
        limit.rlim_cur = min(before.rlim_cur, 128)
        XCTAssertEqual(setrlimit(RLIMIT_NOFILE, &limit), 0)
        defer { var restore = before; setrlimit(RLIMIT_NOFILE, &restore) }

        let package = try PublishPacker.pack(folder: folder)
        let leaf = Array(repeating: "d", count: depth).joined(separator: "/") + "/leaf.txt"
        XCTAssertEqual(package.files.map(\.path), [leaf, "index.html"])
        XCTAssertEqual(package.files.first?.data, Data("leaf".utf8))
    }

    func testManifestNameIsCleanedAndAnEmptyOneFallsThrough() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        try write("{\"name\": \" My\\n app \"}", "senko.app.json", in: folder)
        XCTAssertEqual(try PublishPacker.pack(folder: folder).name, "My app")
        try write("{\"name\": \"\\u0007\"}", "senko.app.json", in: folder)
        let package = try PublishPacker.pack(folder: folder, fallbackName: "trip")
        XCTAssertNil(package.manifestName)
        XCTAssertEqual(package.name, "trip")
        XCTAssertEqual(try PublishPacker.pack(folder: folder, fallbackName: "\u{07}").name, "App")
    }

    func testFolderPacksTwiceFromOneOpenFolder() throws {
        // The listing must not depend on where an earlier listing stopped reading.
        let folder = PublishFixtures.pack("nested")
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }
        for _ in 0..<2 {
            let package = try PublishPacker.pack(directory: descriptor, fallbackName: "nested")
            XCTAssertEqual(package.files.map(\.path), ["a/b/two.txt", "a/one.txt", "index.html"])
        }
    }

    func testAtMostAHundredSkippedPathsAreListed() throws {
        let folder = try temporaryFolder()
        try write("<p>hi</p>", "index.html", in: folder)
        for index in 0..<150 { try write("x", ".git/objects/\(String(format: "%03d", index))", in: folder) }
        let package = try PublishPacker.pack(folder: folder)
        XCTAssertEqual(package.skipped.count, PublishPacker.skippedLimit)
        XCTAssertEqual(package.skipped.first, ".git/objects/000")
        XCTAssertEqual(package.files.map(\.path), ["index.html"])
    }

    func testMissingFolderIsAUsageError() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("publish-none-\(UUID().uuidString)")
        XCTAssertEqual(code(try PublishPacker.pack(folder: missing)), "usage")
    }
}
