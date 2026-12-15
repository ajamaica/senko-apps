import CryptoKit
import Security
import XCTest
@testable import Senko

/// The ZIP writer and reader: compression choice, round trips, ZIP64 parsing,
/// hostile input, and extraction containment.
final class BackupArchiveTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("archive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func jsonl(_ records: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        let words = ["analysis", "config", "request", "retry", "session", "分析", "配置", "网络"]
        var text = ""
        for i in 0..<records {
            let sentence = (0..<30).map { _ in words[Int(generator.next() % UInt64(words.count))] }.joined(separator: " ")
            text += #"{"t":"MessageV2","v":1,"d":{"id":"\#(i)","parts":[{"type":"text","value":"\#(sentence)"}]}}"# + "\n"
        }
        return Data(text.utf8)
    }

    private func random(_ count: Int) -> Data {
        var data = Data(count: count)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        return data
    }

    private func archive(_ entries: [(String, Data)], name: String = "test.zip") throws -> URL {
        let url = dir.appendingPathComponent(name)
        let writer = try BackupZipWriter(url: url)
        for (entryName, data) in entries {
            if entryName.hasSuffix("/") { try writer.addDirectory(name: entryName) } else { try writer.addData(data, name: entryName) }
        }
        try writer.finish()
        return url
    }

    // MARK: - Compression choice

    func testCompressionDecisions() {
        XCTAssertTrue(BackupZipWriter.shouldDeflate(prefix: jsonl(200).prefix(65_536), totalSize: 200_000))
        XCTAssertTrue(BackupZipWriter.shouldDeflate(prefix: Data(count: 65_536), totalSize: 65_536))
        XCTAssertFalse(BackupZipWriter.shouldDeflate(prefix: random(65_536), totalSize: 200_000), "high entropy stays stored")
        XCTAssertFalse(BackupZipWriter.shouldDeflate(prefix: Data(), totalSize: 0))
        XCTAssertFalse(BackupZipWriter.shouldDeflate(prefix: Data(count: 1024), totalSize: BackupZipWriter.maxDeflateSize + 1),
                       "large members stay stored")
        let signatures = ["ffd8ff", "89504e47", "47494638", "52494646", "504b0304", "25504446", "494433", "fffb", "4f676753",
                          "664c6143", "1a45dfa3", "425a68", "1f8b", "fd377a585a", "377abcaf271c", "52617221"]
        for signature in signatures {
            var bytes = Data(count: 4096)
            let prefix = stride(from: 0, to: signature.count, by: 2).map {
                UInt8(signature[signature.index(signature.startIndex, offsetBy: $0)...].prefix(2), radix: 16)!
            }
            bytes.replaceSubrange(0..<prefix.count, with: prefix)
            XCTAssertTrue(BackupZipWriter.hasCompressedSignature(bytes), signature)
            XCTAssertFalse(BackupZipWriter.shouldDeflate(prefix: bytes, totalSize: bytes.count), signature)
        }
        var mp4 = Data(count: 64)
        mp4.replaceSubrange(4..<8, with: Array("ftyp".utf8))
        XCTAssertTrue(BackupZipWriter.hasCompressedSignature(mp4))
    }

    // MARK: - Round trips

    func testMixedArchiveRoundTripsByteForByte() throws {
        var jpeg = random(200_000)
        jpeg.replaceSubrange(0..<3, with: [0xFF, 0xD8, 0xFF])
        let text = jsonl(1200)
        let url = try archive([("data/", Data()), ("data/messages.jsonl", text), ("blobs/ff/\(String(repeating: "f", count: 64))", jpeg),
                               ("empty.txt", Data()), ("名前.txt", Data("utf8".utf8))])
        let reader = try BackupZipReader(url: url)
        let byName = Dictionary(uniqueKeysWithValues: reader.entries.map { ($0.name, $0) })
        XCTAssertEqual(byName["data/messages.jsonl"]?.method, 8)
        XCTAssertEqual(byName["blobs/ff/\(String(repeating: "f", count: 64))"]?.method, 0)
        XCTAssertEqual(byName["empty.txt"]?.method, 0)
        XCTAssertEqual(byName["名前.txt"]?.flags, 0x0800, "non-ASCII names set the UTF-8 flag")
        XCTAssertEqual(byName["data/messages.jsonl"]?.flags, 0, "bit 3 (data descriptor) is never set")
        XCTAssertLessThan(try BackupZipWriter.fileSize(url), UInt64(text.count + jpeg.count) - UInt64(text.count / 2))

        let out = dir.appendingPathComponent("out")
        try reader.extractAll(to: out)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("data/messages.jsonl")), text)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("blobs/ff/\(String(repeating: "f", count: 64))")), jpeg)
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("empty.txt")), Data())
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("名前.txt")), Data("utf8".utf8))
    }

    func testAddFileMatchesAddData() throws {
        let source = dir.appendingPathComponent("big.bin")
        let content = random(BackupZipWriter.maxDeflateSize + 10)
        try content.write(to: source)
        let url = dir.appendingPathComponent("files.zip")
        let writer = try BackupZipWriter(url: url)
        let written = try XCTUnwrap(try writer.addFile(at: source, name: "big.bin"))
        try writer.finish()
        XCTAssertEqual(written.sha256, BackupZipWriter.hex(CryptoKitDigest.sha256(content)))
        let reader = try BackupZipReader(url: url)
        XCTAssertEqual(try reader.data(of: reader.entries[0], limit: .max), content)
    }

    func testDuplicateNamesKeepTheFirstAndFailurePoisonsTheWriter() throws {
        let url = dir.appendingPathComponent("dup.zip")
        let writer = try BackupZipWriter(url: url)
        XCTAssertNotNil(try writer.addData(Data("first".utf8), name: "a.txt"))
        XCTAssertNil(try writer.addData(Data("second".utf8), name: "a.txt"))
        XCTAssertThrowsError(try writer.addFile(at: dir.appendingPathComponent("missing"), name: "b.txt"))
        XCTAssertThrowsError(try writer.addData(Data("x".utf8), name: "c.txt"), "a failed writer refuses further work")
        XCTAssertThrowsError(try BackupZipWriter(url: url).addData(Data(), name: String(repeating: "n", count: 70_000)))
    }

    func testEmptyArchiveIsJustAnEndRecord() throws {
        let url = try archive([])
        XCTAssertEqual(try BackupZipWriter.fileSize(url), 22)
        XCTAssertTrue(try BackupZipReader(url: url).entries.isEmpty)
    }

    // MARK: - Hostile input

    private func readError(_ data: Data) -> String? {
        let url = dir.appendingPathComponent("hostile-\(UUID().uuidString).zip")
        try? data.write(to: url)
        do {
            _ = try BackupZipReader(url: url)
            return nil
        } catch BackupError.cannotReadPackage(let detail) {
            return detail
        } catch {
            return "\(error)"
        }
    }

    func testNotAZipAndTruncatedAreDistinct() throws {
        XCTAssertEqual(readError(Data()), "not a ZIP archive")
        XCTAssertEqual(readError(random(4096)), "not a ZIP archive")
        let good = try Data(contentsOf: try archive([("a.txt", Data("hello".utf8))]))
        XCTAssertEqual(readError(good.prefix(good.count - 30)), "the archive is truncated")
        XCTAssertEqual(readError(good.prefix(10)), "the archive is truncated")
    }

    func testFalseSignatureInsideCommentIsIgnored() throws {
        var data = try Data(contentsOf: try archive([("a.txt", Data("hello".utf8))]))
        // Rewrite the comment length and append a comment that contains a fake EOCD.
        let fake = Data([0x50, 0x4B, 0x05, 0x06]) + Data(count: 18) + Data("trailer".utf8)
        data[data.count - 2] = UInt8(fake.count)
        data.append(fake)
        let url = dir.appendingPathComponent("comment.zip")
        try data.write(to: url)
        XCTAssertEqual(try BackupZipReader(url: url).entries.map(\.name), ["a.txt"])
    }

    func testCorruptedPayloadFailsItsCRC() throws {
        var data = try Data(contentsOf: try archive([("a.bin", random(1000))]))
        data[40] ^= 0xFF
        let url = dir.appendingPathComponent("crc.zip")
        try data.write(to: url)
        let reader = try BackupZipReader(url: url)
        XCTAssertThrowsError(try reader.data(of: reader.entries[0]))
    }

    /// One stored entry whose central sizes and offset are ZIP64 sentinels.
    private func zip64Archive(includeExtra: Bool) -> Data {
        let payload = Data("hello zip64".utf8)
        let name = Data("a.txt".utf8)
        let crc = BackupDeflate.crc32(payload)
        var w = ByteWriter()
        w.u32(0x0403_4B50); w.u16(45); w.u16(0); w.u16(0); w.u16(0); w.u16(0); w.u32(crc)
        w.u32(0xFFFF_FFFF); w.u32(0xFFFF_FFFF); w.u16(UInt16(name.count)); w.u16(20); w.bytes(name)
        w.u16(1); w.u16(16); w.u64(UInt64(payload.count)); w.u64(UInt64(payload.count))
        w.bytes(payload)
        let directoryStart = UInt64(w.data.count)
        w.u32(0x0201_4B50); w.u16(45); w.u16(45); w.u16(0); w.u16(0); w.u16(0); w.u16(0); w.u32(crc)
        w.u32(0xFFFF_FFFF); w.u32(0xFFFF_FFFF); w.u16(UInt16(name.count)); w.u16(includeExtra ? 28 : 0)
        w.u16(0); w.u16(0); w.u16(0); w.u32(0); w.u32(0xFFFF_FFFF); w.bytes(name)
        if includeExtra {
            w.u16(1); w.u16(24); w.u64(UInt64(payload.count)); w.u64(UInt64(payload.count)); w.u64(0)
        }
        let directorySize = UInt64(w.data.count) - directoryStart
        let recordOffset = UInt64(w.data.count)
        w.u32(0x0606_4B50); w.u64(44); w.u16(45); w.u16(45); w.u32(0); w.u32(0)
        w.u64(1); w.u64(1); w.u64(directorySize); w.u64(directoryStart)
        w.u32(0x0706_4B50); w.u32(0); w.u64(recordOffset); w.u32(1)
        w.u32(0x0605_4B50); w.u16(0); w.u16(0); w.u16(0xFFFF); w.u16(0xFFFF); w.u32(0xFFFF_FFFF); w.u32(0xFFFF_FFFF); w.u16(0)
        return w.data
    }

    func testZip64FieldsResolveInFixedOrder() throws {
        let url = dir.appendingPathComponent("z64.zip")
        try zip64Archive(includeExtra: true).write(to: url)
        let reader = try BackupZipReader(url: url)
        XCTAssertEqual(reader.entries.count, 1)
        XCTAssertEqual(String(data: try reader.data(of: reader.entries[0]), encoding: .utf8), "hello zip64")
        XCTAssertEqual(readError(zip64Archive(includeExtra: false)), "malformed archive (missing zip64 field)")
    }

    // MARK: - Containment

    private func rawArchive(_ names: [String]) throws -> URL {
        // Built by hand so names the writer would never produce can be tested.
        var w = ByteWriter()
        var central = ByteWriter()
        for name in names {
            let bytes = Data(name.utf8), payload = Data("x".utf8)
            let offset = UInt32(w.data.count), crc = BackupDeflate.crc32(payload)
            w.u32(0x0403_4B50); w.u16(20); w.u16(0); w.u16(0); w.u16(0); w.u16(0); w.u32(crc)
            w.u32(1); w.u32(1); w.u16(UInt16(bytes.count)); w.u16(0); w.bytes(bytes); w.bytes(payload)
            central.u32(0x0201_4B50); central.u16(20); central.u16(20); central.u16(0); central.u16(0); central.u16(0); central.u16(0)
            central.u32(crc); central.u32(1); central.u32(1); central.u16(UInt16(bytes.count)); central.u16(0); central.u16(0)
            central.u16(0); central.u16(0); central.u32(0); central.u32(offset); central.bytes(bytes)
        }
        let start = UInt32(w.data.count)
        w.bytes(central.data)
        w.u32(0x0605_4B50); w.u16(0); w.u16(0); w.u16(UInt16(names.count)); w.u16(UInt16(names.count))
        w.u32(UInt32(central.data.count)); w.u32(start); w.u16(0)
        let url = dir.appendingPathComponent("raw-\(UUID().uuidString).zip")
        try w.data.write(to: url)
        return url
    }

    func testTraversalAndAbsoluteNamesAreRefusedBeforeWriting() throws {
        for name in ["../escape", "/absolute", "\\absolute", "a/../../escape", "a\\..\\escape", "../"] {
            let destination = dir.appendingPathComponent("dest-\(UUID().uuidString)")
            XCTAssertThrowsError(try BackupZipReader(url: rawArchive([name])).extractAll(to: destination), name)
            XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: destination.path))?.count ?? 0, 0, name)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("escape").path))
    }

    func testExistingSymlinkCannotRedirectExtraction() throws {
        let outside = dir.appendingPathComponent("outside", isDirectory: true)
        let destination = dir.appendingPathComponent("dest", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: destination.appendingPathComponent("link"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(at: destination.appendingPathComponent("dangling"),
                                                   withDestinationURL: outside.appendingPathComponent("nowhere"))
        XCTAssertThrowsError(try BackupZipReader(url: rawArchive(["link/escape"])).extractAll(to: destination))
        XCTAssertThrowsError(try BackupZipReader(url: rawArchive(["dangling"])).extractAll(to: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("escape").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: outside.appendingPathComponent("nowhere").path))
    }

    func testSeparatorsAreNormalised() throws {
        let destination = dir.appendingPathComponent("norm")
        try BackupZipReader(url: rawArchive(["dir\\one", "a//two", "./three"])).extractAll(to: destination)
        for path in ["dir/one", "a/two", "three"] {
            XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent(path)), Data("x".utf8), path)
        }
    }

    func testContainmentTreatsPrivateVarAsVar() {
        let root = URL(fileURLWithPath: "/var/tmp")
        XCTAssertTrue(BackupPaths.isContained(URL(fileURLWithPath: "/private/var/tmp/x/y"), in: root))
        XCTAssertFalse(BackupPaths.isContained(URL(fileURLWithPath: "/var/tmpfoo"), in: root), "the prefix test needs a trailing slash")
    }

    func testManifestLookupAcceptsBareAndWrappedNames() throws {
        let wrapped = try BackupZipReader(url: archive([("senkobak-abcd/", Data()), ("senkobak-abcd/manifest.json", Data("{}".utf8))]))
        XCTAssertEqual(wrapped.entry(named: "manifest.json")?.name, "senkobak-abcd/manifest.json")
        let both = try BackupZipReader(url: archive([("wrapper/manifest.json", Data("inner".utf8)), ("manifest.json", Data("bare".utf8))]))
        XCTAssertEqual(String(data: try both.data(of: XCTUnwrap(both.entry(named: "manifest.json"))), encoding: .utf8), "bare")
        let deep = try BackupZipReader(url: archive([("a/b/manifest.json", Data("{}".utf8))]))
        XCTAssertNil(deep.entry(named: "manifest.json"))
    }
}

enum CryptoKitDigest {
    static func sha256(_ data: Data) -> [UInt8] { Array(SHA256.hash(data: data)) }
}
