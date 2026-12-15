import Foundation
import UIKit
import XCTest
@testable import Senko

/// Pins SOUL.md bytes, parsing, the body token budget, and the soul icon
/// contract (session-stores spec §3; config-registry spec §4.2.1). The icon
/// half replaces the old standalone source-grep test with behaviour: what the
/// sniffing, host blocking, path containment and image normalisation do, and
/// what `senko-config` shows for `soul.icon`.
@MainActor
final class SoulCharacterizationTests: XCTestCase {

    private var savedSoul: Data?

    override func setUp() async throws {
        ConfigRegistry.shared.registerBuiltinsIfNeeded()
        SenkoConfigPermissionStore.shared.enabled = true
        savedSoul = try? Data(contentsOf: SoulStore.fileURL)
    }

    override func tearDown() async throws {
        if let savedSoul { try? savedSoul.write(to: SoulStore.fileURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: SoulStore.fileURL) }
        SoulStore.refreshCache()
    }

    // MARK: - File location and bytes

    func testFileLocation() {
        XCTAssertEqual(SoulStore.fileURL.path, SenkoPaths.memory.appendingPathComponent("SOUL.md").path)
    }

    func testDefaultContentBytes() {
        XCTAssertEqual(SoulStore.defaultContent, "---\nname: \"Senko\"\nstyle: \"\"\nlang: \"auto\"\n---\n")
        XCTAssertEqual(Array(SoulStore.defaultContent.utf8).count, 45)
    }

    func testSerializeBytes() {
        var meta = SoulMetadata.default
        meta.name = "Kit \"the\" \\ Fox"
        meta.style = "terse"
        meta.lang = "en"
        XCTAssertEqual(SoulMDParser.serialize(SoulFile(metadata: meta, body: "Be kind.")),
                       "---\nname: \"Kit \\\"the\\\" \\\\ Fox\"\nstyle: \"terse\"\nlang: \"en\"\n---\n\nBe kind.\n")
        meta.icon = "🦊"
        meta.emoji = "🐱"
        XCTAssertEqual(SoulMDParser.serialize(SoulFile(metadata: meta, body: "Line\n")),
                       "---\nname: \"Kit \\\"the\\\" \\\\ Fox\"\nicon: \"🦊\"\nstyle: \"terse\"\nlang: \"en\"\n---\n\nLine\n",
                       "icon line only when non-empty; emoji never written")
        XCTAssertEqual(SoulMDParser.serialize(SoulFile(metadata: .default, body: "")),
                       "---\nname: \"Senko\"\nstyle: \"\"\nlang: \"auto\"\n---\n\n")
    }

    func testSaveWritesSerializedBytes() throws {
        var meta = SoulMetadata.default
        meta.name = "Char"
        try SoulStore.save(SoulFile(metadata: meta, body: "Hello"))
        XCTAssertEqual(try String(contentsOf: SoulStore.fileURL, encoding: .utf8),
                       "---\nname: \"Char\"\nstyle: \"\"\nlang: \"auto\"\n---\n\nHello\n")
    }

    func testParse() {
        // Leading CR/LF lines are skipped. Changed in the clean-room rewrite: a
        // CRLF-led file now parses its frontmatter (it used to read as all-body).
        let crlf = SoulMDParser.parse("\r\n---\nname: \"X\"\n---\nb")
        XCTAssertEqual(crlf.metadata.name, "X")
        XCTAssertEqual(crlf.body, "b")
        let f = SoulMDParser.parse("\n\n---\nNAME: \"Quoted\"\nemoji: \"🐱\"\nicon: \"🦊\"\nstyle: say \"hi\": twice\nlang: zh\nunknown: x\n---\n\n\nBody line\n")
        XCTAssertEqual(f.metadata.name, "Quoted")
        XCTAssertEqual(f.metadata.emoji, "🐱")
        XCTAssertEqual(f.metadata.icon, "🦊")
        XCTAssertEqual(f.metadata.style, "say \"hi\": twice")
        XCTAssertEqual(f.metadata.lang, "zh")
        XCTAssertEqual(f.body, "Body line\n")

        let escaped = SoulMDParser.parse("---\nname: \"a\\\"b\"\n---\n")
        XCTAssertEqual(escaped.metadata.name, "a\\\"b", "escapes are not unescaped on read")

        let empty = SoulMDParser.parse("---\nname: \"\"\nlang: \nstyle: \"\"\n---\nb")
        XCTAssertEqual(empty.metadata.name, "Senko", "empty name ignored")
        XCTAssertEqual(empty.metadata.lang, "auto", "empty lang ignored")

        let noFront = SoulMDParser.parse("just a body\n---\nname: x")
        XCTAssertEqual(noFront.metadata, .default)
        XCTAssertEqual(noFront.body, "just a body\n---\nname: x")
    }

    // MARK: - Body budget

    func testTokenCount() {
        XCTAssertEqual(SoulStore.tokenCount(""), 0)
        XCTAssertEqual(SoulStore.tokenCount("hello world"), 2)
        XCTAssertEqual(SoulStore.tokenCount("你好世界"), 4)
        XCTAssertEqual(SoulStore.tokenCount("hello，世界!"), 5)
        XCTAssertEqual(SoulStore.tokenCount("ひらがな カタカナ 한국어"), 11)
        XCTAssertEqual(SoulStore.tokenCount("a-b_c.d   e\n\nf"), 3)
        XCTAssertEqual(SoulStore.bodyTokenLimit, 2000)
        XCTAssertFalse(SoulStore.isOverLimit(String(repeating: "w ", count: 2000)).isOverLimit)
        XCTAssertTrue(SoulStore.isOverLimit(String(repeating: "w ", count: 2001)).isOverLimit)
        XCTAssertFalse(SoulStore.isOverLimit("   \n ").isOverLimit)
    }

    func testOverBudgetBodyIsRefusedByConfig() async {
        let body = String(repeating: "word ", count: 2001)
        let json = String(data: try! JSONSerialization.data(withJSONObject: body, options: .fragmentsAllowed), encoding: .utf8)!
        let r = await ConfigCLI.run(["set", "soul.body", json], sheet: .approveAll)
        XCTAssertEqual(r.exit, 2, r.stdout)
        XCTAssertTrue(r.stdout.contains("2001"), r.stdout)
        XCTAssertTrue(r.stdout.contains("2000"), r.stdout)
    }

    // MARK: - Icon: source sniffing

    func testLooksLikeImageSource() {
        let yes = ["data:image/png;base64,AAAA", "senko://shared/a.png", "http://example.com/a.png",
                   "https://example.com/a.png", "/var/mobile/a.png", "~/a.png",
                   String(repeating: "A", count: 65), "  https://padded.example/a.png  "]
        let no = ["⚡", "", "   ", "🇯🇵", "👩‍💻", "ab", String(repeating: "A", count: 64), "hello world!",
                  "ftp://example.com/a.png", String(repeating: "A", count: 64) + "!"]
        for s in yes { XCTAssertTrue(SoulIconSource.looksLikeImageSource(s), s) }
        for s in no { XCTAssertFalse(SoulIconSource.looksLikeImageSource(s), s) }
    }

    func testBlockedHosts() {
        let blocked = ["localhost", "LOCALHOST", "api.localhost", "printer.local", "::1", "[::1]",
                       "0:0:0:0:0:0:0:1", "fc00::1", "fd12:3456::1", "fe80::1", "0.0.0.0", "10.1.2.3",
                       "127.0.0.1", "169.254.169.254", "172.16.0.1", "172.31.255.255", "192.168.0.10",
                       "100.64.0.1", "100.127.255.255"]
        let allowed = ["example.com", "8.8.8.8", "172.15.0.1", "172.32.0.1", "192.169.0.1", "100.63.0.1",
                       "100.128.0.1", "11.0.0.1", "localhost.example.com", "local", "fe80.example.com"]
        for h in blocked { XCTAssertTrue(SoulIconSource.isBlockedHost(h), h) }
        for h in allowed { XCTAssertFalse(SoulIconSource.isBlockedHost(h), h) }
    }

    func testStoredSizeCapAndCornerRadius() {
        XCTAssertEqual(SoulIconSource.maxStoredChars, 65536)
        XCTAssertEqual(SoulIconView.cornerRadius(for: 18), 3.96, accuracy: 0.0001)
        XCTAssertEqual(SoulIconView.cornerRadius(for: 32), 7.04, accuracy: 0.0001)
        XCTAssertEqual(SoulMetadata.default.displayIcon, "✨")
    }

    // MARK: - Icon: resolving sources

    private func image(width: Int, height: Int, opaque: Bool) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
        }
    }

    private func pixelSize(_ dataURI: String) -> CGSize? {
        guard dataURI.hasPrefix("data:image/png;base64,"),
              let data = Data(base64Encoded: String(dataURI.dropFirst("data:image/png;base64,".count))),
              let img = UIImage(data: data) else { return nil }
        return CGSize(width: img.size.width * img.scale, height: img.size.height * img.scale)
    }

    func testDataURIIsNormalisedToSquarePNG() async throws {
        let png = image(width: 300, height: 200, opaque: false).pngData()!
        let out = try await SoulIconSource.resolveToDataURI("data:image/png;base64," + png.base64EncodedString())
        XCTAssertTrue(out.hasPrefix("data:image/png;base64,"))
        XCTAssertEqual(pixelSize(out), CGSize(width: 96, height: 96))
        XCTAssertLessThanOrEqual(out.count, 65536)

        let jpeg = image(width: 40, height: 60, opaque: true).jpegData(compressionQuality: 0.9)!
        let fromJpeg = try await SoulIconSource.resolveToDataURI("data:image/jpeg;base64," + jpeg.base64EncodedString())
        XCTAssertEqual(pixelSize(fromJpeg), CGSize(width: 40, height: 40), "small images are cropped, not upscaled")

        let bare = try await SoulIconSource.resolveToDataURI(png.base64EncodedString())
        XCTAssertEqual(pixelSize(bare), CGSize(width: 96, height: 96))
    }

    func testUnusableSourcesAreRefused() async {
        func refuses(_ s: String, _ label: String) async {
            do { _ = try await SoulIconSource.resolveToDataURI(s); XCTFail("accepted \(label)") } catch {}
        }
        await refuses("data:image/png;base64", "no comma")
        await refuses("data:image/png,rawbytes", "not base64")
        await refuses("data:text/plain;base64," + Data("hello".utf8).base64EncodedString(), "non-image bytes")
        await refuses("http://127.0.0.1:9/a.png", "loopback")
        await refuses("http://169.254.169.254/latest/meta-data", "metadata endpoint")
        await refuses("/etc/hosts", "outside allowed directories")
        await refuses(SenkoPaths.skills.appendingPathComponent("../../../etc/passwd").path, "traversal")
    }

    func testLocalPathContainment() async throws {
        let dir = SenkoPaths.shared.appendingPathComponent("char-soul-icon-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let inside = dir.appendingPathComponent("icon.png")
        try image(width: 50, height: 50, opaque: false).pngData()!.write(to: inside)
        let ok = try await SoulIconSource.resolveToDataURI(inside.path)
        XCTAssertEqual(pixelSize(ok), CGSize(width: 50, height: 50))

        let outsideDir = CharTemp.directory("soul-out")
        defer { try? FileManager.default.removeItem(at: outsideDir) }
        try image(width: 50, height: 50, opaque: false).pngData()!.write(to: outsideDir.appendingPathComponent("x.png"))
        let link = dir.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outsideDir)
        do {
            _ = try await SoulIconSource.resolveToDataURI(link.appendingPathComponent("x.png").path)
            XCTFail("a symlink out of the allowed roots must be refused")
        } catch {}

        // A sibling whose name merely starts with an allowed root is not inside it.
        let impostor = URL(fileURLWithPath: SenkoPaths.shared.path + "-evil/x.png")
        do { _ = try await SoulIconSource.resolveToDataURI(impostor.path); XCTFail("impostor accepted") } catch {}
    }

    // MARK: - Icon through senko-config

    func testSoulIconHelpTextAndRevertability() async {
        let r = await ConfigCLI.run(["topic-help", "soul"])
        let fields = (r.json?["data"] as? [String: Any])?["fields"] as? [[String: Any]] ?? []
        XCTAssertEqual(fields.compactMap { $0["path"] as? String },
                       ["soul.body", "soul.icon", "soul.lang", "soul.name", "soul.style"])
        let icon = fields.first { $0["path"] as? String == "soul.icon" }
        XCTAssertEqual(icon?["revertable"] as? Bool, false)
        XCTAssertEqual(icon?["risk"] as? String, "sensitive")
        let help = icon?["description"] as? String ?? ""
        for needle in ["data:image/png;base64,", "senko://", "https://", "TRANSPARENCY — not required",
                       "reads the JSON VALUE", "rounded corners", "image/jpeg", "<image>", "--file"] {
            XCTAssertTrue(help.contains(needle), "help is missing \(needle)")
        }
        XCTAssertFalse(help.lowercased().contains("image/svg"))
        let lang = fields.first { $0["path"] as? String == "soul.lang" }
        XCTAssertEqual(lang?["schema"] as? String, "one of: auto, zh, en")
    }

    func testSoulIconImageShowsAsImagePlaceholderEverywhere() async throws {
        let png = image(width: 120, height: 120, opaque: true).pngData()!
        let value = "\"data:image/png;base64,\(png.base64EncodedString())\""
        let r = await ConfigCLI.run(["set", "soul.icon", value], sheet: .approveAll, timeout: 60)
        XCTAssertEqual(r.exit, 0, r.stdout)
        XCTAssertEqual(r.sheetRows.first?.new, "<image>")
        let applied = (r.json?["applied"] as? [[String: Any]])?.first
        XCTAssertEqual(applied?["new"] as? String, "\"<image>\"", "the response quotes it like any string; the sheet does not")
        XCTAssertFalse(r.stdout.contains("base64"))
        let auditId = try XCTUnwrap((r.json?["audit_ids"] as? [String])?.first)
        let row = CharDB.rows("SELECT new_value FROM config_audit WHERE id='\(auditId)'", at: ConfigAuditDB.url).first
        XCTAssertEqual(row, ["\"<image>\""])

        let get = await ConfigCLI.run(["get", "soul.icon"])
        XCTAssertEqual(get.json?["value"] as? String, "\"<image>\"")
        let stored = SoulStore.load()?.metadata.icon ?? ""
        XCTAssertTrue(stored.hasPrefix("data:image/png;base64,"))
        XCTAssertEqual(pixelSize(stored), CGSize(width: 96, height: 96))
        let file = try String(contentsOf: SoulStore.fileURL, encoding: .utf8)
        XCTAssertTrue(file.contains("\nicon: \"data:image/png;base64,"))

        let revert = await ConfigCLI.run(["audit-revert", auditId])
        XCTAssertEqual(revert.json?["error"] as? String, "not_revertable")
    }

    func testSoulIconEmojiAndClear() async {
        let set = await ConfigCLI.run(["set", "soul.icon", "\"👩‍💻\""], sheet: .approveAll)
        XCTAssertEqual(set.exit, 0, set.stdout)
        XCTAssertEqual(SoulStore.load()?.metadata.icon, "👩‍💻")
        let get = await ConfigCLI.run(["get", "soul.icon"])
        XCTAssertEqual(get.json?["value"] as? String, "\"👩‍💻\"")
        let two = await ConfigCLI.run(["set", "soul.icon", "\"ab\""], sheet: .approveAll)
        XCTAssertEqual(two.exit, 2)
        XCTAssertEqual(SoulStore.load()?.metadata.icon, "👩‍💻")
        let clear = await ConfigCLI.run(["set", "soul.icon", "\"  \""], sheet: .approveAll)
        XCTAssertEqual(clear.exit, 0, clear.stdout)
        XCTAssertEqual(SoulStore.load()?.metadata.icon, "")
        let bad = await ConfigCLI.run(["set", "soul.icon", "\"http://127.0.0.1/a.png\""], sheet: .approveAll)
        XCTAssertEqual(bad.exit, 2)
        XCTAssertEqual(bad.json?["error"] as? String, "validation_failed")
        XCTAssertTrue((bad.json?["reason"] as? String ?? "").hasPrefix("Can't use that image:"),
                      bad.json?["reason"] as? String ?? "")
        XCTAssertTrue(bad.sheetRows.isEmpty, "image sources resolve before the sheet")
    }

    func testSoulNameStyleLangThroughConfig() async throws {
        try SoulStore.save(SoulFile(metadata: .default, body: "Body stays"))
        let r = await ConfigCLI.run(["set-batch"], stdin: """
            [{"path":"soul.name","value_json":"\\"  Kit  \\""},{"path":"soul.style","value_json":"\\"brief\\""},
             {"path":"soul.lang","value_json":"\\"zh\\""}]
            """, sheet: .approveAll)
        XCTAssertEqual(r.exit, 0, r.stdout)
        XCTAssertEqual(try String(contentsOf: SoulStore.fileURL, encoding: .utf8),
                       "---\nname: \"Kit\"\nstyle: \"brief\"\nlang: \"zh\"\n---\n\nBody stays\n")
        let blank = await ConfigCLI.run(["set", "soul.name", "\"   \""], sheet: .approveAll)
        XCTAssertEqual(blank.exit, 2)
        let lang = await ConfigCLI.run(["set", "soul.lang", "\"fr\""], sheet: .approveAll)
        XCTAssertEqual(lang.exit, 2)
        XCTAssertEqual(lang.json?["error"] as? String, "validation_failed")
        XCTAssertEqual(lang.json?["reason"] as? String, "invalid_value: must be one of: auto, zh, en")
    }
}
