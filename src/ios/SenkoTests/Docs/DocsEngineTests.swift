import CoreText
import XCTest
import SenkoDocs
@testable import Senko

/// The Swift wrapper over `wd_call` (Android: DocsEngineTest.kt). No UI uses it in D1.
final class DocsEngineTests: XCTestCase {
    private func shared(_ path: String) throws -> Data {
        try Data(contentsOf: DocsConformanceTests.root.appendingPathComponent(path))
    }

    private func code(_ work: () async throws -> Void) async -> String? {
        do {
            try await work()
            return nil
        } catch {
            return (error as? DocsEngine.BridgeError)?.code ?? "\(error)"
        }
    }

    private func object(_ output: DocsEngine.Output) throws -> [String: Any] {
        try XCTUnwrap(output.json() as? [String: Any])
    }

    private func text(_ engine: DocsEngine, revision: UInt64) async throws -> String {
        let ran = try await engine.run(Data(#"{"id":"document.text","params":{}}"#.utf8), revision: revision)
        return try XCTUnwrap((try object(ran)["result"] as? [String: Any])?["text"] as? String)
    }

    private func insert(_ text: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["id": "text.insert", "params": ["text": text]])
    }

    func testVersionNamesThePinnedWordCraft() async throws {
        let version = try object(try await DocsEngine.version())
        XCTAssertEqual(version["wordcraft"] as? String, "30993ffb3f3ec710e0a285865e4de731518687ae")
    }

    /// Work submitted from the main actor, or from a high-priority task, runs on the Docs queue
    /// (the predicate `perform` traps on) at default QoS, the core worker's own.
    @MainActor
    func testWorkRunsOnTheDocsQueueAtDefaultQoS() async throws {
        XCTAssertFalse(DocsEngine.isOnQueue)
        let fromMain = try await DocsEngine.onQueue { (DocsEngine.isOnQueue, qos_class_self().rawValue) }
        XCTAssertEqual(fromMain.0, true)
        XCTAssertEqual(fromMain.1, QOS_CLASS_DEFAULT.rawValue)
        let fromHigh = try await Task.detached(priority: .high) {
            try await DocsEngine.onQueue { (DocsEngine.isOnQueue, qos_class_self().rawValue) }
        }.value
        XCTAssertEqual(fromHigh.0, true)
        XCTAssertEqual(fromHigh.1, QOS_CLASS_DEFAULT.rawValue)
    }

    #if DEBUG
    /// An engine dropped without `close()` is closed by `deinit`, on the queue at default QoS. The
    /// core holds at most 4 documents, so 4 more open only if all 4 dropped ones were closed.
    func testDroppingAnUnclosedEngineClosesItAtDefaultQoS() async throws {
        let before = try await DocsEngine.onQueue { DocsEngine.closedOnDrop }
        try await Task.detached(priority: .high) {
            var dropped: [DocsEngine] = []
            for _ in 0..<4 { dropped.append(try await DocsEngine()) }
            dropped.removeAll()
        }.value
        var kept: [DocsEngine] = []
        for _ in 0..<4 { kept.append(try await DocsEngine()) }
        for engine in kept { try await engine.close() }
        let after = try await DocsEngine.onQueue { DocsEngine.closedOnDrop }
        XCTAssertEqual(after.count - before.count, 4)
        XCTAssertEqual(after.qos, QOS_CLASS_DEFAULT.rawValue)
    }
    #endif

    /// Every fixture and edge package opens (the legacy Word 2003 XML one is refused as
    /// `unsupported`), answers a command and lays out a first page.
    func testEveryFixtureAndEdgePackageOpens() async throws {
        let root = DocsConformanceTests.root
        var names: [String] = []
        for folder in ["fixtures", "edge"] {
            let files = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)
            names += files.filter { $0.hasSuffix(".docx") }.sorted().map { "\(folder)/\($0)" }
        }
        XCTAssertEqual(names.count, 21)
        for path in names {
            let name = (path as NSString).lastPathComponent
            if name == "19-legacy-word.docx" {
                let refused = await code { _ = try await DocsEngine(name: name, file: try self.shared(path)) }
                XCTAssertEqual(refused, "unsupported", path)
                continue
            }
            let engine = try await DocsEngine(name: name, file: try shared(path))
            XCTAssertFalse(engine.encrypted, path)
            _ = try await text(engine, revision: 1)
            let page = try object(try await engine.page(0))
            XCTAssertGreaterThanOrEqual(page["pages"] as? Int ?? 0, 1, path)
            XCTAssertNotNil(page["items"] as? [Any], path)
            try await engine.close()
        }
    }

    /// The revision goes up only when the document changes; a stale revision is refused; a batch
    /// is all or nothing, one undo step labelled "Senko Edit".
    func testRunAndEditFollowTheRevisionRules() async throws {
        let engine = try await DocsEngine(name: "01-plain.docx", file: try shared("fixtures/01-plain.docx"))
        let typed = try await engine.run(try insert("Hello "), revision: 1)
        XCTAssertEqual(typed.revision, 2)
        XCTAssertEqual(try object(typed)["revision"] as? Int, 2)
        let selected = try await engine.run(Data(#"{"id":"select.all","params":{}}"#.utf8), revision: 2)
        XCTAssertEqual(selected.revision, 2, "a selection keeps the revision")
        let stale = await code { _ = try await engine.run(try self.insert("late"), revision: 1) }
        XCTAssertEqual(stale, "stale")
        _ = try await engine.run(Data(#"{"id":"caret.docEnd","params":{}}"#.utf8), revision: 2)
        let batch = try JSONSerialization.data(withJSONObject: [
            ["id": "text.insert", "params": ["text": "a"]], ["id": "text.insert", "params": ["text": "b"]],
        ])
        let edited = try await engine.edit(batch, revision: 2)
        XCTAssertEqual(edited.revision, 3)
        XCTAssertEqual((try object(edited)["results"] as? [Any])?.count, 2)
        let before = try await text(engine, revision: 3)
        XCTAssertTrue(before.hasSuffix("ab"), before)
        let failing = try JSONSerialization.data(withJSONObject: [
            ["id": "text.insert", "params": ["text": "x"]], ["id": "no.such.command", "params": [:]],
        ])
        let refused = await code { _ = try await engine.edit(failing, revision: 3) }
        XCTAssertEqual(refused, "invalid")
        let after = try await text(engine, revision: 3)
        XCTAssertEqual(after, before, "a failed batch changes nothing")
        let inspected = try object(try await engine.inspect())
        XCTAssertEqual(inspected["revision"] as? Int, 3)
        XCTAssertEqual(inspected["undo"] as? String, "Senko Edit")
        let tooMany = try JSONSerialization.data(withJSONObject: Array(repeating: ["id": "select.all", "params": [:]], count: 257))
        let overLimit = await code { _ = try await engine.edit(tooMany, revision: 3) }
        XCTAssertEqual(overLimit, "invalid")
        try await engine.close()
    }

    /// A prepared edit returns the .docx to persist and blocks other writes until it is kept or
    /// discarded; discarding puts the document back at the same revision.
    func testPrepareCommitAndCancel() async throws {
        let engine = try await DocsEngine()
        let batch = Data(#"[{"id":"text.insert","params":{"text":"Agent text"}}]"#.utf8)
        let prepared = try await engine.prepareEdit(batch, revision: 1)
        XCTAssertTrue(prepared.bytes.starts(with: [0x50, 0x4B]), "a .docx package")
        let blocked = await code { _ = try await engine.run(try self.insert("user"), revision: 1) }
        XCTAssertEqual(blocked, "stale")
        let pending = try object(try await engine.inspect())
        XCTAssertEqual(pending["pending"] as? Bool, true)
        let kept = try await engine.commitEdit(revision: 1)
        XCTAssertEqual(kept.revision, 2)
        let afterCommit = try await text(engine, revision: 2)
        XCTAssertEqual(afterCommit, "Agent text")
        _ = try await engine.prepareEdit(Data(#"[{"id":"text.insert","params":{"text":" more"}}]"#.utf8), revision: 2)
        try await engine.cancelEdit()
        let afterCancel = try await text(engine, revision: 2)
        XCTAssertEqual(afterCancel, "Agent text")
        let reopened = try await DocsEngine(name: "prepared.docx", file: prepared.bytes)
        let persisted = try await text(reopened, revision: 1)
        XCTAssertEqual(persisted, "Agent text")
        try await reopened.close()
        try await engine.close()
    }

    func testPagesRastersAndHitTesting() async throws {
        let engine = try await DocsEngine(name: "01-plain.docx", file: try shared("fixtures/01-plain.docx"))
        let page = try object(try await engine.page(0))
        let width = try XCTUnwrap(page["width"] as? Double)
        let height = try XCTUnwrap(page["height"] as? Double)
        XCTAssertGreaterThan(width, 0)
        XCTAssertGreaterThan(height, width)
        let items = try XCTUnwrap(page["items"] as? [[String: Any]])
        XCTAssertTrue(items.contains { $0["t"] as? String == "glyphs" })
        let missing = await code { _ = try await engine.page(99) }
        XCTAssertEqual(missing, "invalid")

        let raster = try await engine.raster(page: 0, x: 0, y: 0, width: 100, height: 50, scale: 2)
        XCTAssertEqual(raster.width, 200)
        XCTAssertEqual(raster.height, 100)
        XCTAssertEqual(raster.pixels.count, 200 * 100 * 4)
        XCTAssertTrue(raster.premultiplied)
        XCTAssertEqual(raster.pages, page["pages"] as? Int)
        let tooLarge = await code { _ = try await engine.raster(page: 0, x: 0, y: 0, width: 600, height: 800, scale: 16) }
        XCTAssertEqual(tooLarge, "limit")

        let hit = try object(try await engine.hit(Data(#"{"page":0,"x":100,"y":80}"#.utf8)))
        XCTAssertNotNil(hit["pos"] as? [String: Any])
        let caret = try object(try await engine.hit(Data(#"{"pos":{"block":0,"off":0}}"#.utf8)))
        let rect = try XCTUnwrap(caret["caret"] as? [String: Any])
        XCTAssertEqual(rect["page"] as? Int, 0)
        XCTAssertGreaterThan(rect["height"] as? Double ?? 0, 0)
        try await engine.close()
    }

    /// Every save format, with its signature; the .docx reopens with the same text.
    func testSavesEveryFormatAndReopensTheDocx() async throws {
        let engine = try await DocsEngine(name: "06-table.docx", file: try shared("fixtures/06-table.docx"))
        let original = try await text(engine, revision: 1)
        let signatures: [String: (Data) -> Bool] = [
            "docx": { $0.starts(with: [0x50, 0x4B]) },
            "odt": { $0.starts(with: [0x50, 0x4B]) },
            "pdf": { $0.starts(with: Array("%PDF".utf8)) },
            "rtf": { $0.starts(with: Array("{\\rtf".utf8)) },
            "html": { String(decoding: $0, as: UTF8.self).lowercased().contains("<html") },
            "md": { String(decoding: $0, as: UTF8.self).contains("Victrola") },
            "txt": { String(decoding: $0, as: UTF8.self).contains("Victrola") },
        ]
        for format in DocsEngine.saveFormats {
            let saved = try await engine.save(as: format)
            XCTAssertEqual(saved.format, format)
            XCTAssertFalse(saved.encrypted)
            XCTAssertEqual(saved.warnings, [])
            XCTAssertTrue(try XCTUnwrap(signatures[format], format)(saved.bytes), format)
        }
        XCTAssertEqual(Set(DocsEngine.saveFormats), Set(signatures.keys))
        let unknown = await code { _ = try await engine.save(as: "xlsx") }
        XCTAssertEqual(unknown, "invalid")
        let docx = try await engine.save(as: "docx")
        try await engine.close()
        let again = try await DocsEngine(name: "06-table.docx", file: docx.bytes)
        let reread = try await text(again, revision: 1)
        XCTAssertEqual(reread, original)
        try await again.close()
    }

    /// A Word document opened with its password says so, and saves encrypted as .docx.
    func testAPasswordProtectedDocumentOpensWithItsPassword() async throws {
        let file = try shared("wordcraft/d02-encrypted.docx")
        let withoutPassword = await code { _ = try await DocsEngine(name: "d02-encrypted.docx", file: file) }
        XCTAssertEqual(withoutPassword, "encrypted")
        let engine = try await DocsEngine(name: "d02-encrypted.docx", file: file, password: "Senko-D1a")
        XCTAssertTrue(engine.encrypted)
        XCTAssertEqual(engine.openWarnings, ["This document is protected with a password. Saving it as a Word document keeps the password."])
        let saved = try await engine.save(as: "docx")
        XCTAssertTrue(saved.encrypted)
        try await engine.close()
        let locked = await code { _ = try await DocsEngine(name: "again.docx", file: saved.bytes) }
        XCTAssertEqual(locked, "encrypted")
    }

    func testErrorsCarryTheEngineCodeAndStatus() async throws {
        let engine = try await DocsEngine()
        let blocked = await code { _ = try await engine.run(Data(#"{"id":"review.readAloud","params":{}}"#.utf8), revision: 1) }
        XCTAssertEqual(blocked, "blocked")
        let path = await code { _ = try await engine.run(Data(#"{"id":"insert.picture","params":{"path":"/etc/hosts"}}"#.utf8), revision: 1) }
        XCTAssertEqual(path, "blocked")
        let badName = await code { _ = try await DocsEngine(name: "a/b.docx", file: Data([1])) }
        XCTAssertEqual(badName, "invalid")
        let emptyName = await code { _ = try await DocsEngine(name: "", file: Data([1])) }
        XCTAssertEqual(emptyName, "invalid")
        let notAZip = await code { _ = try await DocsEngine(name: "plain.docx", file: Data("not a zip".utf8)) }
        XCTAssertEqual(notAZip, "broken")
        let commands = try await engine.commands().json() as? [[String: Any]]
        let ids = Set((commands ?? []).compactMap { $0["id"] as? String })
        XCTAssertTrue(ids.contains("text.insert"))
        XCTAssertFalse(ids.contains("review.readAloud"))
        try await engine.close()
        do {
            _ = try await engine.inspect()
            XCTFail("a closed document answered")
        } catch let error as DocsEngine.BridgeError {
            XCTAssertEqual(error.status, UInt32(WD_HANDLE))
        }
    }

    /// The core holds at most 4 documents; a fifth is refused as `limit` until one closes.
    func testTheSessionLimit() async throws {
        var open: [DocsEngine] = []
        for _ in 0..<4 { open.append(try await DocsEngine()) }
        let fifth = await code { _ = try await DocsEngine() }
        XCTAssertEqual(fifth, "limit")
        try await open[0].close()
        let again = try await DocsEngine()
        try await again.close()
        for engine in open.dropFirst() { try await engine.close() }
    }

    /// The font feed ran before the first document (once per process) and fed readable files.
    /// With it, Latin text renders in a font a document names, and the scripts of Senko's
    /// languages have glyphs (glyph ids, not pixels). Prints the measurements for the report.
    func testTheFontFeedMakesTheScriptsOfSenkosLanguagesRender() async throws {
        let engine = try await DocsEngine()
        let feed = try await DocsEngine.fontFeed()
        XCTAssertGreaterThan(feed.files, 0)
        XCTAssertGreaterThan(feed.faces, 0)
        XCTAssertGreaterThan(feed.bytes, 0)
        print("SENKO-FONTS ios feed: \(feed.summary)")
        let again = try await DocsEngine.fontFeed()
        XCTAssertEqual(again.files, feed.files, "fed once per process")

        let samples = DocsFontFeed.scriptSamples
        // Every paragraph in the font the feed found for documents; the other scripts then come
        // from WordCraft's per-character fallback over the fed faces.
        var steps: [[String: Any]] = []
        for (index, sample) in samples.enumerated() {
            if index > 0 { steps.append(["id": "text.newParagraph", "params": [:]]) }
            steps.append(["id": "text.insert", "params": ["text": sample.text]])
        }
        steps.append(["id": "select.all", "params": [:]])
        steps.append(["id": "format.font", "params": ["name": DocsFontFeed.documentFontProbe]])
        _ = try await engine.edit(try JSONSerialization.data(withJSONObject: steps), revision: 1)
        // CJK beyond the user's languages is fed on demand (D2 gate a).
        let onDemand = try await engine.feedMissingFonts()
        print("SENKO-FONTS ios on demand: \(onDemand?.summary ?? "none")")
        let after = try await engine.fontNeeds()
        XCTAssertTrue(after.scripts.isEmpty, "every script of Senko's languages is covered after the on-demand feed: \(after.scripts.map(\.script))")
        let page = try object(try await engine.page(0))
        let runs = (page["items"] as? [[String: Any]] ?? []).filter { $0["t"] as? String == "glyphs" }
        var report: [String] = []
        for sample in samples {
            let mine = runs.filter { run in
                guard let shown = run["text"] as? String, !shown.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
                return sample.text.contains(shown.trimmingCharacters(in: .whitespaces))
            }
            let glyphs = mine.flatMap { $0["glyphs"] as? [[Double]] ?? [] }
            let families = Set(mine.compactMap { ($0["font"] as? [String: Any])?["family"] as? String })
            let missing = glyphs.filter { $0.first == 0 }.count
            report.append("\(sample.script)=\(families.sorted().joined(separator: "+"))(\(glyphs.count - missing)/\(glyphs.count))")
            XCTAssertFalse(glyphs.isEmpty, sample.script)
            XCTAssertEqual(missing, 0, "\(sample.script) has glyphs missing in \(families)")
        }
        print("SENKO-FONTS ios scripts: \(report.joined(separator: " "))")
        let latin = runs.first { ($0["text"] as? String)?.contains(samples[0].text.prefix(5)) == true }
        XCTAssertEqual((latin?["font"] as? [String: Any])?["family"] as? String, DocsFontFeed.documentFontProbe,
                       "a font the document names comes from the feed")
        try await engine.close()
    }

    /// The feed's choice of files: each file once, all admitted (readable, no emoji, within the
    /// core's cap), and every face of a document family before any other file.
    func testTheFontFeedChoosesAdmittedFilesOnceDocumentFamiliesFirst() throws {
        let files = DocsFontFeed.candidates()
        XCTAssertFalse(files.isEmpty)
        XCTAssertEqual(Set(files.map(\.path)).count, files.count)
        for file in files {
            XCTAssertTrue(DocsFontFeed.admits(file), file.path)
            XCTAssertTrue(FileManager.default.isReadableFile(atPath: file.path), file.path)
        }
        func family(_ file: URL) -> String? {
            let faces = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor] ?? []
            return faces.first.flatMap { CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }
        }
        let isDocument = files.map { DocsFontFeed.documentFamilies.contains(family($0) ?? "") }
        let firstOther = isDocument.firstIndex(of: false) ?? isDocument.count
        XCTAssertGreaterThan(firstOther, 0, "a document family comes first")
        XCTAssertFalse(isDocument[firstOther...].contains(true), "no document family after another file")
        XCTAssertTrue(files.prefix(firstOther).contains { family($0) == DocsFontFeed.documentFontProbe })
    }

    /// `admits` takes a readable font file within the cap, and nothing else.
    func testTheFontFeedAdmitsOnlyReadableFilesWithinTheCap() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("docs-font-feed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func file(_ name: String, size: Int) throws -> URL {
            let url = folder.appendingPathComponent(name)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(size)) // sparse: no bytes written
            try handle.close()
            return url
        }
        XCTAssertTrue(DocsFontFeed.admits(try file("Plain.ttf", size: 100)))
        XCTAssertTrue(DocsFontFeed.admits(try file("AtTheCap.otf", size: DocsFontFeed.maxFileBytes)))
        XCTAssertFalse(DocsFontFeed.admits(try file("OverTheCap.ttc", size: DocsFontFeed.maxFileBytes + 1)))
        XCTAssertFalse(DocsFontFeed.admits(try file("Empty.ttf", size: 0)))
        XCTAssertFalse(DocsFontFeed.admits(try file("Apple Color Emoji.ttc", size: 100)))
        XCTAssertFalse(DocsFontFeed.admits(folder.appendingPathComponent("Missing.ttf")))
        let locked = try file("Locked.ttf", size: 100)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        XCTAssertFalse(DocsFontFeed.admits(locked), "unreadable")
    }

    /// The script samples load in the order of the user's preferred languages, then Senko's.
    /// (Load order doesn't choose WordCraft's fallback face; see `DocsFontFeed`.)
    func testTheFontFeedLoadsThePreferredLanguagesScriptsFirst() {
        func order(_ preferred: [String]) -> [String] { DocsFontFeed.orderedSamples(preferred: preferred).map(\.script) }
        let senko = DocsFontFeed.scriptSamples.map(\.script)
        XCTAssertEqual(order(["en-US"]), senko)
        XCTAssertEqual(order([]), senko)
        XCTAssertEqual(order(["ko-KR", "en"]).first, "Korean")
        XCTAssertEqual(order(["zh-Hant-TW"]).first, "Traditional Chinese")
        XCTAssertEqual(order(["zh-TW"]).first, "Traditional Chinese")
        XCTAssertEqual(order(["zh-HK"]).first, "Traditional Chinese")
        XCTAssertEqual(order(["zh-Hans-CN"]).first, "Simplified Chinese")
        XCTAssertEqual(order(["zh-CN"]).first, "Simplified Chinese")
        XCTAssertEqual(Array(order(["ja-JP", "zh-HK", "th"]).prefix(3)), ["Japanese", "Traditional Chinese", "Thai"])
        XCTAssertEqual(order(["ja-JP"]).count, senko.count)
        XCTAssertEqual(Array(order(["ja-JP"]).dropFirst()), senko.filter { $0 != "Japanese" }, "the rest keep Senko's order")
    }

    /// D2 gate a: CJK fonts are fed at startup only for the user's languages; the rest, and every
    /// script a document needs later, by ISO code, with Han resolved by language.
    func testCJKFontsAreFedAtStartupOnlyForTheUsersLanguages() {
        let cjk = { (samples: [DocsFontFeed.Sample]) in samples.map(\.script).filter { DocsFontFeed.cjkScripts.contains($0) } }
        let english = DocsFontFeed.startupSamples(preferred: ["en-US"])
        XCTAssertEqual(cjk(english), [])
        XCTAssertTrue(english.map(\.script).contains("Thai"))
        XCTAssertEqual(cjk(DocsFontFeed.startupSamples(preferred: ["ja-JP", "en"])), ["Japanese"])
        XCTAssertEqual(cjk(DocsFontFeed.startupSamples(preferred: ["zh-TW"])), ["Traditional Chinese"])
        XCTAssertEqual(cjk(DocsFontFeed.startupSamples(preferred: ["ko-KR", "zh-Hans-CN"])), ["Korean", "Simplified Chinese"])
        XCTAssertEqual(DocsFontFeed.samples(forScript: "Hani", languages: ["en", "ko-KR"]).map(\.script), ["Korean"])
        XCTAssertEqual(DocsFontFeed.samples(forScript: "Hani", languages: ["zh-HK"]).map(\.script), ["Traditional Chinese"])
        XCTAssertEqual(DocsFontFeed.samples(forScript: "Hani", languages: []).map(\.script), ["Simplified Chinese"])
        XCTAssertEqual(DocsFontFeed.samples(forScript: "Jpan", languages: ["zh"]).map(\.script), ["Japanese"])
        XCTAssertEqual(DocsFontFeed.samples(forScript: "Arab", languages: []).map(\.script), ["Arabic"])
        XCTAssertTrue(DocsFontFeed.samples(forScript: "Zyyy", languages: []).isEmpty)
    }

    func testAddFontRefusesEmptyBytesAndAddsNoFaceForGarbage() async throws {
        let empty = await code { _ = try await DocsEngine.addFont(Data()) }
        XCTAssertEqual(empty, "invalid")
        let faces = try await DocsEngine.addFont(Data("not a font".utf8))
        XCTAssertEqual(faces, 0)
    }
}
