import Foundation
import XCTest
@testable import Senko

/// The holes of `docs/cleanroom/ios/native-tools-holes.md` that a test can reach: the legacy environment check and
/// installer, the help texts the agent reads (by what they name, never by their wording), and Review Focus 5 for
/// `senko-browser-use`. Each test names its hole, or "Kept" / "Focus5" when it pins code that stays in place and
/// that a hole's text has to describe truthfully.
///
/// Nothing here uses the network. The commands are run as the guest runs them (argv in, bytes on two descriptors
/// and an exit status out) but only down paths that end before anything is fetched: help, usage errors, and browser
/// actions that are refused or that work on a blank tab. The environment tests move the simulator's own
/// `Documents/alpine-rootfs` aside, work in its place and put it back.
@MainActor
final class NativeToolsHolesTests: XCTestCase {
    private struct Output {
        let exit: Int32
        let out: String
        let err: String
        var json: [String: Any]? { (try? JSONSerialization.jsonObject(with: Data(out.utf8))) as? [String: Any] }
        var error: [String: String]? { json?["error"] as? [String: String] }
        var data: [String: Any]? { json?["data"] as? [String: Any] }
    }

    private let freshInstallKey = "rootfs.freshInstall"
    private var scratch: [URL] = []
    private var borrowed: (folder: URL, aside: URL?, flag: Any?)?
    private var browserState: (fixture: SharedSessionFixture, mounted: String?, sentinel: Data?)?

    override func tearDown() async throws {
        if let borrowed {
            try? FileManager.default.removeItem(at: borrowed.folder)
            if let aside = borrowed.aside { try FileManager.default.moveItem(at: aside, to: borrowed.folder) }
            if let flag = borrowed.flag {
                UserDefaults.standard.set(flag, forKey: freshInstallKey)
            } else {
                UserDefaults.standard.removeObject(forKey: freshInstallKey)
            }
        }
        borrowed = nil
        if let browserState {
            BrowserUseOffloadBridge.releasePool(forSession: "__unmounted__")
            await Task.yield()
            BrowserTabPool.deletePersistedData(for: "__unmounted__")
            if let sentinel = browserState.sentinel {
                try FileManager.default.createDirectory(at: sentinelFile.deletingLastPathComponent(), withIntermediateDirectories: true)
                try sentinel.write(to: sentinelFile)
            }
            await browserState.fixture.cleanUp()
            if let mounted = browserState.mounted { await ExecutionCoordinator.shared.mountForSession(mounted) }
        }
        browserState = nil
        for url in scratch { try? FileManager.default.removeItem(at: url) }
        scratch = []
    }

    private var sentinelFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoChat/browser_tabs/__unmounted__.json")
    }

    private func scratchFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("native-tools-holes-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        scratch.append(folder)
        return folder
    }

    /// Runs a handler on the calling thread with files standing in for the guest's descriptors.
    private nonisolated static func invoke(_ handler: NativeTool.Handler, tool: String, _ arguments: [String],
                                           in folder: URL) -> Output {
        let outURL = folder.appendingPathComponent(UUID().uuidString + ".out")
        let errURL = folder.appendingPathComponent(UUID().uuidString + ".err")
        FileManager.default.createFile(atPath: outURL.path, contents: nil)
        FileManager.default.createFile(atPath: errURL.path, contents: nil)
        let outFD = open(outURL.path, O_WRONLY)
        let errFD = open(errURL.path, O_WRONLY)
        defer { close(outFD); close(errFD) }
        let status = handler(NativeToolCall(tool: tool, argv: [tool] + arguments, stdin: -1, stdout: outFD, stderr: errFD))
        return Output(exit: status,
                      out: (try? String(contentsOf: outURL, encoding: .utf8)) ?? "<unreadable>",
                      err: (try? String(contentsOf: errURL, encoding: .utf8)) ?? "<unreadable>")
    }

    private func run(_ handler: @escaping NativeTool.Handler, tool: String, _ arguments: String...) throws -> Output {
        Self.invoke(handler, tool: tool, arguments, in: try scratchFolder())
    }

    /// The lines of `text` with leading and trailing spaces removed.
    private func lines(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func assertNames(_ text: String, _ tokens: [String], _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        for token in tokens {
            XCTAssertTrue(text.contains(token), "\(what) must name \(token)", file: file, line: line)
        }
    }

    /// What every help constant is, whatever its wording: plain text that opens with the command's name, has
    /// several lines and ends with exactly one line feed.
    private func assertHelpShape(_ help: String, name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(help.hasPrefix(name), "\(name): the first line starts with the command's name", file: file, line: line)
        XCTAssertTrue(help.hasSuffix("\n"), "\(name): ends with a line feed", file: file, line: line)
        XCTAssertFalse(help.hasSuffix("\n\n"), "\(name): one line feed at the end, not two", file: file, line: line)
        XCTAssertGreaterThan(help.components(separatedBy: "\n").count, 5, "\(name): several lines", file: file, line: line)
        XCTAssertFalse(help.contains("\r"), "\(name): line feeds only", file: file, line: line)
        XCTAssertFalse(help.contains("\t"), "\(name): no tabs", file: file, line: line)
        XCTAssertFalse(help.contains("// HOLE"), "\(name): no marker left behind", file: file, line: line)
    }

    /// The three options every command takes, each on a line of its own that starts with the option.
    private func assertCommonOptions(_ help: String, name: String, file: StaticString = #filePath, line: UInt = #line) {
        let all = lines(help)
        XCTAssertTrue(all.contains { ($0.hasPrefix("--help") || $0.hasPrefix("-h")) && $0.contains("--help") && $0.contains("-h") },
                      "\(name): a line for --help and -h", file: file, line: line)
        XCTAssertTrue(all.contains { $0.hasPrefix("--compact") }, "\(name): a line for --compact", file: file, line: line)
        XCTAssertTrue(all.contains { ($0.hasPrefix("-q") || $0.hasPrefix("--quiet")) && $0.contains("-q") && $0.contains("--quiet") },
                      "\(name): a line for -q and --quiet", file: file, line: line)
    }

    // MARK: - Hole 1: the environment's legacy check and installer

    /// Moves the simulator's own folder aside for the length of one test and puts it back afterwards. The runtime is
    /// booted first so nothing else is reading the folder while it is away.
    private func borrowEnvironmentFolder() async throws -> URL {
        _ = try? await Task.detached(priority: .userInitiated) { try SandboxKernel.shared.boot() }.value
        let fm = FileManager.default
        let folder = RootfsManager.shared.rootfsPath
        XCTAssertEqual(folder.lastPathComponent, "alpine-rootfs")
        XCTAssertEqual(folder.deletingLastPathComponent().standardizedFileURL.path,
                       fm.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL.path)
        let aside = folder.deletingLastPathComponent().appendingPathComponent("alpine-rootfs.aside-" + UUID().uuidString)
        let had = fm.fileExists(atPath: folder.path)
        if had { try fm.moveItem(at: folder, to: aside) }
        borrowed = (folder, had ? aside : nil, UserDefaults.standard.object(forKey: freshInstallKey))
        return folder
    }

    /// Replaces the folder with one holding exactly the given pieces.
    private func stage(_ folder: URL, data: Bool, arch: Data?) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if data { try fm.createDirectory(at: folder.appendingPathComponent("data"), withIntermediateDirectories: true) }
        if let arch { try arch.write(to: folder.appendingPathComponent(".arch")) }
    }

    private func listing(_ folder: URL) -> [String] {
        (FileManager.default.subpaths(atPath: folder.path) ?? []).sorted()
    }

    func testH1_InstalledMeansADataFolderAndAMatchingTag() async throws {
        let folder = try await borrowEnvironmentFolder()
        let manager = RootfsManager.shared
        XCTAssertFalse(manager.isInstalled, "nothing on disk")

        try stage(folder, data: true, arch: Data("aarch64".utf8))
        XCTAssertTrue(manager.isInstalled)
        try stage(folder, data: true, arch: Data("  aarch64 \n\n".utf8))
        XCTAssertTrue(manager.isInstalled, "spaces and line ends around the tag are ignored")

        try stage(folder, data: true, arch: Data("x86_64\n".utf8))
        XCTAssertFalse(manager.isInstalled, "another tag")
        try stage(folder, data: true, arch: Data("AARCH64".utf8))
        XCTAssertFalse(manager.isInstalled, "the tag is compared as written")
        try stage(folder, data: true, arch: Data("aarch64 extra".utf8))
        XCTAssertFalse(manager.isInstalled, "the whole tag must match")
        try stage(folder, data: true, arch: Data())
        XCTAssertFalse(manager.isInstalled, "an empty tag")
        try stage(folder, data: true, arch: nil)
        XCTAssertFalse(manager.isInstalled, "no tag file")
        try stage(folder, data: true, arch: Data([0xff, 0xfe, 0xfd]))
        XCTAssertFalse(manager.isInstalled, "a tag that is not UTF-8")
        try stage(folder, data: false, arch: Data("aarch64".utf8))
        XCTAssertFalse(manager.isInstalled, "a tag without the data folder")

        // The data entry is only looked up by name: a plain file there counts.
        try stage(folder, data: false, arch: Data("aarch64".utf8))
        try Data("x".utf8).write(to: folder.appendingPathComponent("data"))
        XCTAssertTrue(manager.isInstalled)
    }

    func testH1_InstallRefusesAFolderItCannotValidateAndLeavesItAlone() async throws {
        let folder = try await borrowEnvironmentFolder()
        let manager = RootfsManager.shared
        UserDefaults.standard.removeObject(forKey: freshInstallKey)

        let cases: [(String, Bool, Data?, String)] = [
            ("empty folder", false, nil, "data-dir-missing"),
            ("tag but no data", false, Data("aarch64".utf8), "data-dir-missing"),
            ("data but no tag", true, nil, "arch-file-missing"),
            ("empty tag", true, Data(), "arch-file-empty"),
            ("blank tag", true, Data(" \n\t\n".utf8), "arch-file-empty"),
            ("another tag", true, Data(" x86_64\n".utf8), "arch-mismatch(found=x86_64 want=aarch64)"),
            ("tag that is not text", true, Data([0xff, 0xfe, 0xfd]), "arch-file-unreadable("),
        ]
        for (name, data, arch, diagnostic) in cases {
            try stage(folder, data: data, arch: arch)
            try Data("keep".utf8).write(to: folder.appendingPathComponent("sentinel"))
            let before = listing(folder)
            XCTAssertThrowsError(try manager.installIfNeeded(), name) { thrown in
                let error = thrown as NSError
                XCTAssertEqual(error.domain, "RootfsManager", name)
                XCTAssertEqual(error.code, 3, name)
                XCTAssertTrue(error.localizedDescription.contains("(" + diagnostic), "\(name): \(error.localizedDescription)")
                XCTAssertEqual(RootfsEnvironmentModel.reason(for: thrown),
                               AppLocalized("Saved environment files couldn't be checked. They were kept; use Erase and reset to start fresh."), name)
            }
            XCTAssertEqual(listing(folder), before, "\(name): nothing added or removed")
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("sentinel")), Data("keep".utf8), name)
            XCTAssertNil(UserDefaults.standard.object(forKey: freshInstallKey), "\(name): no fresh-install mark")
        }

        // A tag entry that exists but cannot be read as a file.
        try stage(folder, data: true, arch: nil)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(".arch"), withIntermediateDirectories: true)
        XCTAssertThrowsError(try manager.installIfNeeded()) { thrown in
            XCTAssertEqual((thrown as NSError).code, 3)
            XCTAssertTrue(thrown.localizedDescription.contains("(arch-file-unreadable("), thrown.localizedDescription)
            // Fixed after the rewrite (known bug 6): the read failure is named by its domain and code, not by
            // the system's text about the file.
            XCTAssertFalse(thrown.localizedDescription.contains(folder.path), thrown.localizedDescription)
            XCTAssertTrue(thrown.localizedDescription.contains("(arch-file-unreadable(NSCocoaErrorDomain "),
                          thrown.localizedDescription)
        }
    }

    func testH1_InstallLeavesAValidFolderUntouched() async throws {
        let folder = try await borrowEnvironmentFolder()
        try stage(folder, data: true, arch: Data("aarch64\n".utf8))
        try Data("keep".utf8).write(to: folder.appendingPathComponent("data/sentinel"))
        UserDefaults.standard.removeObject(forKey: freshInstallKey)
        let before = listing(folder)
        let tap = LogTap()
        XCTAssertNoThrow(try RootfsManager.shared.installIfNeeded())
        tap.stop()
        // Fixed after the rewrite (known bug 6): the line says what happened, not where.
        let lines = tap.lines.filter { $0.contains("Environment already installed") }
        XCTAssertFalse(lines.isEmpty, "the install was logged")
        XCTAssertFalse(lines.contains { $0.contains(folder.path) }, "\(lines)")
        XCTAssertEqual(listing(folder), before)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(".arch")), Data("aarch64\n".utf8))
        XCTAssertNil(UserDefaults.standard.object(forKey: freshInstallKey), "an install that did nothing leaves no mark")
    }

    func testH1_InstallUnpacksTheBundledSeedOnceAndMarksAFreshInstall() async throws {
        let folder = try await borrowEnvironmentFolder()
        let fm = FileManager.default
        let manager = RootfsManager.shared
        XCTAssertNotNil(Bundle.main.url(forResource: "alpine-rootfs", withExtension: "zip"), "the test host carries the seed")
        XCTAssertFalse(fm.fileExists(atPath: folder.path))
        UserDefaults.standard.removeObject(forKey: freshInstallKey)

        try manager.installIfNeeded()
        XCTAssertTrue(manager.isInstalled)
        for name in [".arch", "metadata.json", "data/bin/busybox"] {
            XCTAssertTrue(fm.fileExists(atPath: folder.appendingPathComponent(name).path), name)
        }
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent(".arch"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), "aarch64")
        XCTAssertEqual(UserDefaults.standard.object(forKey: freshInstallKey) as? Bool, true)
        let siblings = try fm.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path)
        XCTAssertFalse(siblings.contains { $0.hasPrefix(".senko-seed-") }, "no staging folder left beside it")

        // A second call finds it installed: nothing is unpacked again and the mark is not set again.
        UserDefaults.standard.set(false, forKey: freshInstallKey)
        try Data("mine".utf8).write(to: folder.appendingPathComponent("data/added-later"))
        let before = listing(folder)
        try manager.installIfNeeded()
        XCTAssertEqual(listing(folder), before)
        XCTAssertEqual(UserDefaults.standard.object(forKey: freshInstallKey) as? Bool, false)
    }

    // MARK: - Holes 2, 6, 7: whole help texts

    func testH2_TheBrowserHelpNamesEveryActionOptionValuePathAndOutputField() {
        let help = BrowserUseTool.help
        assertHelpShape(help, name: "senko-browser-use")
        assertNames(help, BrowserAction.allCases.map(\.rawValue), "the browser help")
        XCTAssertEqual(BrowserAction.allCases.count, 22)
        assertNames(help, ["--url", "--selector", "--coordinate-x", "--coordinate-y", "--text", "--direction", "--amount",
                           "--script", "--user-agent", "--width", "--height", "--reset", "--max-depth", "--tab-id",
                           "--keywords", "--fuzzy", "--cookies", "--cookies-file", "--scroll-count", "--item-selector",
                           "--timeout", "--full-page", "--json", "--with-base64"], "the browser help")
        assertNames(help, ["up", "down", "mobile_safari", "desktop_safari", "custom", "32768"], "the browser help")
        assertNames(help, ["/var/senko/browser/", "senko://browser/", "screenshot_"], "the browser help")
        assertNames(help, ["page_url", "image_path", "senko_url", "image_base64", "fetched_file", "fetched_path",
                           "fetched_senko_url", "success", "data"], "the browser help")
        assertNames(help, ["\"name\"", "\"value\"", "\"domain\"", "\"path\"", "\"secure\"", "\"http_only\"", "\"expires\"",
                           "httpOnly", "expirationDate", "sameSite", "Netscape", "cookies.txt"], "the browser help")
        assertCommonOptions(help, name: "senko-browser-use")
        // The prompt sends the agent here for "clicks and typing" and shows this example.
        XCTAssertTrue(lines(help).contains { $0.hasPrefix("senko-browser-use navigate --url ") }, "an example that navigates")
        XCTAssertTrue(lines(help).contains { $0.hasPrefix("senko-browser-use --json ") }, "an example of the JSON form")
    }

    /// The script is run as the body of a function, so only what it returns comes back: the example has to show that.
    func testH2_TheScriptExampleReturnsAValue() {
        let example = lines(BrowserUseTool.help).first { $0.hasPrefix("senko-browser-use execute_js --script ") }
        XCTAssertNotNil(example, "an example of execute_js")
        XCTAssertTrue(example?.contains("return ") == true, "the example script returns its value: \(example ?? "")")
    }

    func testH6_TheSessionsHelpNamesEveryCommandOptionLimitAndStatus() {
        let help = SessionsTool.help
        assertHelpShape(help, name: "senko-sessions-cli")
        assertNames(help, ["list", "search", "messages", "send", "retry", "status", "open"], "the sessions help")
        assertNames(help, ["--keywords", "--ids", "--id", "--offset", "--start", "--end", "--limit", "--full", "--session",
                           "--attach", "--model", "--source", "--message"], "the sessions help")
        assertNames(help, ["50", "100", "1000", "50000", "YYYY-MM-DD", "\"cli\"", "Running", "Queued", "Retrying",
                           "<session_id>"], "the sessions help")
        assertCommonOptions(help, name: "senko-sessions-cli")
        for command in ["list", "search", "messages", "send", "retry", "status", "open"] {
            XCTAssertTrue(lines(help).contains { $0.hasPrefix("senko-sessions-cli \(command)") }, "an example of \(command)")
        }
    }

    func testH7_TheSpeakHelpNamesEveryCommandOptionAndValue() {
        let help = SpeakTool.help
        assertHelpShape(help, name: "apple-speak")
        assertNames(help, ["speak", "voices", "stop"], "the speak help")
        assertNames(help, ["--text", "--voice", "--rate", "--pitch", "--volume", "--language", "--quality"], "the speak help")
        assertNames(help, ["stdin", "default", "enhanced", "premium", "en-US"], "the speak help")
        assertCommonOptions(help, name: "apple-speak")
        for command in ["speak", "voices", "stop"] {
            XCTAssertTrue(lines(help).contains { $0.hasPrefix("apple-speak \(command)") }, "an example of \(command)")
        }
        XCTAssertTrue(lines(help).contains { $0.contains("| apple-speak speak") }, "an example that pipes the text in")
    }

    // MARK: - Holes 3 to 5: three parts of the model help

    /// The text between two lines that stay in place around a hole.
    private func part(of help: String, after: String, before: String?, file: StaticString = #filePath, line: UInt = #line) -> String {
        guard let start = help.range(of: after) else {
            XCTFail("kept line not found: \(after)", file: file, line: line)
            return ""
        }
        let rest = help[start.upperBound...]
        guard let before else { return String(rest) }
        guard let end = rest.range(of: before) else {
            XCTFail("kept line not found: \(before)", file: file, line: line)
            return ""
        }
        return String(rest[..<end.lowerBound])
    }

    func testH3_TheModelHelpShowsAnAudioMessageAndSaysWhatTranscriptionServersNeed() {
        let help = ModelUseTool.help
        assertHelpShape(help, name: "senko-model-use")
        let text = part(of: help, after: "with an explicit modality error.", before: "Standard-mode extras")
        assertNames(text, ["\"messages\"", "\"role\"", "\"user\"", "\"content\"", "\"type\"", "\"text\"", "\"input_audio\"",
                           "\"data\"", "\"format\"", "\"wav\""], "the audio example")
        assertNames(text, ["/v1/audio/transcriptions", "multipart/form-data"], "the transcription note")
        XCTAssertTrue(text.hasSuffix("\n\n  "), "a blank line before the next sub-section, which keeps its indentation")
    }

    func testH4_TheModelHelpListsTheGeminiImageSettings() {
        let text = part(of: ModelUseTool.help, after: "quality   \"standard\" | \"hd\"", before: "Example (OpenAI image model):")
        assertNames(text, ["generation_config", "aspect_ratio", "image_size", "number_of_images", "person_generation"],
                    "the Gemini image settings")
        assertNames(text, ["\"1:1\"", "\"16:9\"", "\"9:16\"", "\"4:3\"", "\"3:4\"", "\"512px\"", "\"1K\"", "\"2K\"", "\"4K\"",
                           "\"DONT_ALLOW\"", "\"ALLOW_ADULT\""], "the Gemini image settings")
        XCTAssertTrue(text.contains("Gemini"), "says which providers these are for")
    }

    func testH5_TheModelHelpEndsWithTheCommonOptionsAndExamples() {
        let text = part(of: ModelUseTool.help,
                        after: "\"generation_config\":{\"aspect_ratio\":\"16:9\",\"image_size\":\"2K\"}}", before: nil)
        assertCommonOptions(text, name: "senko-model-use")
        let examples = lines(text).filter { $0.contains("senko-model-use ") }
        for start in ["senko-model-use list", "senko-model-use search ", "senko-model-use run --model "] {
            XCTAssertTrue(examples.contains { $0.hasPrefix(start) }, "an example that starts with \(start)")
        }
        for option in ["--modality ", "--prompt ", "--prompt-file ", "--input ", "--output /", "--provider ", "--system "] {
            XCTAssertTrue(examples.contains { $0.contains(option) }, "an example that uses \(option)")
        }
        XCTAssertTrue(examples.contains { $0.contains("| senko-model-use run --model ") }, "an example that pipes the message in")
        XCTAssertTrue(examples.contains { $0.contains("/") && $0.contains("run --model ") && $0.range(of: #"--model \S+/\S+"#, options: .regularExpression) != nil },
                      "an example of the qualified <label>/<model> form")
        XCTAssertTrue(text.hasSuffix("\n"))
    }

    // MARK: - Holes 8 to 27: the common options in the other commands' help

    private static let otherTools: [(String, String, NativeTool.Handler)] = [
        (AlarmTool.name, AlarmTool.help, AlarmTool.run), (BluetoothTool.name, BluetoothTool.help, BluetoothTool.run),
        (CalendarTool.name, CalendarTool.help, CalendarTool.run), (ClipboardTool.name, ClipboardTool.help, ClipboardTool.run),
        (ContactsTool.name, ContactsTool.help, ContactsTool.run), (DeviceTool.name, DeviceTool.help, DeviceTool.run),
        (HealthTool.name, HealthTool.help, HealthTool.run), (HomeKitTool.name, HomeKitTool.help, HomeKitTool.run),
        (LocationTool.name, LocationTool.help, LocationTool.run), (MapsTool.name, MapsTool.help, MapsTool.run),
        (MediaTool.name, MediaTool.help, MediaTool.run), (NLPTool.name, NLPTool.help, NLPTool.run),
        (NotificationTool.name, NotificationTool.help, NotificationTool.run), (OpenTool.name, OpenTool.help, OpenTool.run),
        (PhotosTool.name, PhotosTool.help, PhotosTool.run), (PlayerTool.name, PlayerTool.help, PlayerTool.run),
        (RemindersTool.name, RemindersTool.help, RemindersTool.run), (SpeechTool.name, SpeechTool.help, SpeechTool.run),
        (VisionTool.name, VisionTool.help, VisionTool.run), (WeatherTool.name, WeatherTool.help, WeatherTool.run),
    ]

    private static let wholeHelpTools: [(String, String, NativeTool.Handler)] = [
        (BrowserUseTool.name, BrowserUseTool.help, BrowserUseTool.run), (ModelUseTool.name, ModelUseTool.help, ModelUseTool.run),
        (SessionsTool.name, SessionsTool.help, SessionsTool.run), (SpeakTool.name, SpeakTool.help, SpeakTool.run),
    ]

    func testH8toH27_EveryOtherHelpListsTheThreeCommonOptionsOnLinesOfTheirOwn() {
        XCTAssertEqual(Self.otherTools.count, 20)
        XCTAssertEqual(Self.otherTools.map(\.0), [
            "apple-alarm", "apple-bluetooth", "apple-calendar", "apple-clipboard", "apple-contacts", "apple-device",
            "apple-healthkit", "apple-homekit", "apple-location", "apple-maps", "apple-media", "apple-nlp",
            "apple-notification", "apple-open", "apple-photos", "apple-player", "apple-reminders", "apple-speech",
            "apple-vision", "apple-weather",
        ])
        for (name, help, _) in Self.otherTools {
            assertHelpShape(help, name: name)
            assertCommonOptions(help, name: name)
        }
    }

    func testH8toH27_TheCommonOptionsSitWhereTheyWere() {
        // The line that follows the hole in each file stays; the options come before it.
        let next: [String: String] = [
            "apple-alarm": "SET OPTIONS:", "apple-bluetooth": "--duration <seconds>", "apple-calendar": "DATE OPTIONS:",
            "apple-clipboard": "EXAMPLES:", "apple-contacts": "CREATE / UPDATE OPTIONS:", "apple-device": "EXAMPLES:",
            "apple-healthkit": "DATE OPTIONS:", "apple-homekit": "LIST OPTIONS:", "apple-location": "--accuracy <level>",
            "apple-maps": "SEARCH OPTIONS:", "apple-media": "VOLUME OPTIONS:", "apple-nlp": "--text <string>",
            "apple-notification": "--title <text>", "apple-open": "EXAMPLES:", "apple-photos": "LIST OPTIONS:",
            "apple-player": "EXAMPLES:", "apple-reminders": "LIST OPTIONS:", "apple-speech": "--source <mic|path>",
            "apple-vision": "--lang <codes>", "apple-weather": "--lat <latitude>",
        ]
        for (name, help, _) in Self.otherTools {
            let all = lines(help)
            guard let anchor = next[name], let end = all.firstIndex(where: { $0.hasPrefix(anchor) }) else {
                XCTFail("\(name): the kept line after the hole is missing")
                continue
            }
            let before = all[..<end].joined(separator: "\n") + "\n"
            assertCommonOptions(before, name: name)
            XCTAssertFalse(all[end...].contains { $0.hasPrefix("--compact") }, "\(name): listed once, before \(anchor)")
        }
    }

    func testH25_TheSpeechHelpStillListsItsStatusCommand() {
        let all = lines(SpeechTool.help)
        let commands = all.filter { $0.hasPrefix("transcribe ") || $0.hasPrefix("languages ") || $0.hasPrefix("status ") }
        XCTAssertEqual(commands.map { String($0.prefix(while: { $0 != " " })) }, ["transcribe", "languages", "status"],
                       "the three commands, in this order")
        XCTAssertGreaterThan(commands.last?.count ?? 0, "status ".count + 8, "status has a description")
    }

    // MARK: - Kept code the help texts describe

    func testKept_HelpGoesToStandardErrorWithStatusZeroForEveryCommand() throws {
        for (name, help, handler) in Self.otherTools + Self.wholeHelpTools {
            for flag in ["--help", "-h"] {
                let result = try run(handler, tool: name, flag)
                XCTAssertEqual(result.exit, 0, "\(name) \(flag)")
                XCTAssertEqual(result.err, help + "\n", "\(name) \(flag)")
                XCTAssertEqual(result.out, "", "\(name) \(flag)")
            }
        }
        // The flag wins wherever it stands, also after a sub-command and after other options.
        let late = try run(SessionsTool.run, tool: SessionsTool.name, "search", "--keywords", "x", "-h")
        XCTAssertEqual(late.exit, 0)
        XCTAssertEqual(late.err, SessionsTool.help + "\n")
        XCTAssertEqual(late.out, "")
    }

    private func assertUsage(_ result: Output, tool: String, action: String, message: String, help: String?,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(result.exit, 2, file: file, line: line)
        XCTAssertEqual(result.err, help.map { $0 + "\n" } ?? "", file: file, line: line)
        XCTAssertEqual(result.json?["ok"] as? Bool, false, file: file, line: line)
        XCTAssertEqual(result.json?["tool"] as? String, tool, file: file, line: line)
        XCTAssertEqual(result.json?["action"] as? String, action, file: file, line: line)
        XCTAssertEqual(result.error, ["code": "invalid_args", "message": message], file: file, line: line)
        XCTAssertTrue(result.out.hasSuffix("\n}\n"), "pretty-printed, one line feed after it", file: file, line: line)
    }

    func testKept_TheSpeakCommandWithoutACommandOrTextPrintsItsHelpAndAUsageError() throws {
        let name = SpeakTool.name, help = SpeakTool.help
        assertUsage(try run(SpeakTool.run, tool: name), tool: name, action: "unknown",
                    message: "No command specified. Use --help for usage.", help: help)
        assertUsage(try run(SpeakTool.run, tool: name, "sing"), tool: name, action: "sing",
                    message: "Unknown command 'sing'. Valid commands: speak, stop, voices. Use --help for details.", help: help)
        assertUsage(try run(SpeakTool.run, tool: name, "speak"), tool: name, action: "speak",
                    message: "No text provided. Use --text or pipe text via stdin.", help: help)
        assertUsage(try run(SpeakTool.run, tool: name, "speak", "--text", ""), tool: name, action: "speak",
                    message: "No text provided. Use --text or pipe text via stdin.", help: help)
    }

    func testKept_TheSessionsCommandPrintsItsHelpBeforeEveryUsageError() throws {
        let name = SessionsTool.name, help = SessionsTool.help
        assertUsage(try run(SessionsTool.run, tool: name, "purge"), tool: name, action: "purge",
                    message: "Unknown command 'purge'. Valid commands: list, search, messages, send, retry, status, open. Use --help for details.",
                    help: help)
        assertUsage(try run(SessionsTool.run, tool: name, "search"), tool: name, action: "search",
                    message: "--keywords is required for search. Example: senko-sessions-cli search --keywords \"API error\"", help: help)
        assertUsage(try run(SessionsTool.run, tool: name, "messages"), tool: name, action: "messages",
                    message: "--id <session_id> is required. Use 'list' first to find session IDs.", help: help)
        assertUsage(try run(SessionsTool.run, tool: name, "send"), tool: name, action: "send",
                    message: "send requires a prompt argument. Example: senko-sessions-cli send \"hello\"", help: help)
        assertUsage(try run(SessionsTool.run, tool: name, "retry"), tool: name, action: "retry",
                    message: "--session <id> is required for retry. Use 'list' first to find a session ID.", help: help)
        assertUsage(try run(SessionsTool.run, tool: name, "status"), tool: name, action: "status",
                    message: "--id <session_id> is required for status.", help: help)
        assertUsage(try run(SessionsTool.run, tool: name, "open"), tool: name, action: "open",
                    message: "open requires a session id. Example: senko-sessions-cli open <session_id>", help: help)
    }

    func testKept_TheModelCommandPrintsItsHelpWhenTheCommandIsMissingOrUnknown() throws {
        let name = ModelUseTool.name, help = ModelUseTool.help
        assertUsage(try run(ModelUseTool.run, tool: name), tool: name, action: "unknown",
                    message: "No command specified. Use --help for usage.", help: help)
        assertUsage(try run(ModelUseTool.run, tool: name, "train"), tool: name, action: "train",
                    message: "Unknown command 'train'. Valid commands: list, search, run. Use --help for details.", help: help)
        assertUsage(try run(ModelUseTool.run, tool: name, "search"), tool: name, action: "search",
                    message: "No search query provided. Usage: senko-model-use search <query>", help: nil)
        assertUsage(try run(ModelUseTool.run, tool: name, "run"), tool: name, action: "run",
                    message: "--model is required. Usage: senko-model-use run --model <id_or_name>", help: nil)
        assertUsage(try run(ModelUseTool.run, tool: name, "run", "--model", "none-such"), tool: name, action: "run",
                    message: "No input provided. Use one of: --input <path>, --prompt <text>, --prompt-file <path>, or pipe text/JSON via stdin.",
                    help: nil)
    }

    // MARK: - Review Focus 5: the browser command

    /// The state `BrowserBridgeCharacterizationTests` works in: no chat mounted, so the command runs on the
    /// stand-in pool, with nothing saved for it that a new tab could reload.
    private func prepareBrowser() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        let fixture = SharedSessionFixture()
        browserState = (fixture, ExecutionCoordinator.mountedSessionIdSnapshot, try? Data(contentsOf: sentinelFile))
        BrowserUseOffloadBridge.releasePool(forSession: "__unmounted__")
        await Task.yield()
        BrowserTabPool.deletePersistedData(for: "__unmounted__")
        let reset = await fixture.makeSession()
        await ExecutionCoordinator.shared.mountForSession(reset)
        await ExecutionCoordinator.shared.sessionDidTerminate(sessionId: reset)
        XCTAssertNil(ExecutionCoordinator.mountedSessionIdSnapshot)
    }

    /// The command blocks its thread until the main actor has done the work, so it runs off the main actor.
    private func browser(_ arguments: String...) async throws -> Output {
        let folder = try scratchFolder()
        return await Task.detached(priority: .userInitiated) {
            Self.invoke(BrowserUseTool.run, tool: BrowserUseTool.name, arguments, in: folder)
        }.value
    }

    /// `tab` is the tab the action ran on: its number follows the message on a line of its own. Nil when the action
    /// was refused before it was given a tab.
    private func assertBrowserFailure(_ result: Output, action: String, message: String, tab: Int? = nil,
                                      file: StaticString = #filePath, line: UInt = #line) {
        let message = message + (tab.map { "\n  tab_id: \($0)" } ?? "")
        XCTAssertEqual(result.exit, 1, file: file, line: line)
        XCTAssertEqual(result.err, "", file: file, line: line)
        XCTAssertEqual(result.json?["ok"] as? Bool, false, file: file, line: line)
        XCTAssertEqual(result.json?["tool"] as? String, "senko-browser-use", file: file, line: line)
        XCTAssertEqual(result.json?["action"] as? String, action, file: file, line: line)
        XCTAssertEqual(result.error, ["code": "internal_error", "message": message], file: file, line: line)
    }

    private func openTabs() async throws -> String {
        let listed = try await browser("list_tabs")
        XCTAssertEqual(listed.exit, 0)
        XCTAssertEqual(listed.json?["action"] as? String, "list_tabs")
        XCTAssertEqual(listed.data?["success"] as? Bool, true)
        return listed.data?["text"] as? String ?? "<none>"
    }

    func testFocus5_NoArgumentsPrintsTheHelp() throws {
        let result = try run(BrowserUseTool.run, tool: BrowserUseTool.name)
        XCTAssertEqual(result.exit, 0)
        XCTAssertEqual(result.err, BrowserUseTool.help + "\n")
        XCTAssertEqual(result.out, "")
    }

    func testFocus5_OptionsWithoutAnActionAreAUsageError() throws {
        let name = BrowserUseTool.name
        for arguments in [["--bogus"], ["--bogus", "value"], ["--url", "https://example.invalid/"], ["--compact"], ["-x"]] {
            let result = Self.invoke(BrowserUseTool.run, tool: name, arguments, in: try scratchFolder())
            XCTAssertEqual(result.exit, 2, "\(arguments)")
            XCTAssertEqual(result.err, "", "\(arguments)")
            XCTAssertEqual(result.json?["action"] as? String, "execute", "\(arguments)")
            XCTAssertEqual(result.error, ["code": "invalid_args", "message": "missing <action>. Use --help for usage."], "\(arguments)")
        }
        assertUsage(try run(BrowserUseTool.run, tool: name, "--json", "[1]"), tool: name, action: "execute",
                    message: "--json is not a JSON object: unknown", help: nil)
        let broken = try run(BrowserUseTool.run, tool: name, "--json", "{nope")
        XCTAssertEqual(broken.exit, 2)
        XCTAssertEqual(broken.error?["code"], "invalid_args")
        XCTAssertTrue(broken.error?["message"]?.hasPrefix("--json is not a JSON object: ") == true)
        // Quiet prints the error object alone; compact puts it on one line.
        let quiet = try run(BrowserUseTool.run, tool: name, "--bogus", "-q", "--compact")
        XCTAssertEqual(quiet.exit, 2)
        XCTAssertEqual(quiet.json as? [String: String], ["code": "invalid_args", "message": "missing <action>. Use --help for usage."])
        XCTAssertFalse(quiet.out.dropLast().contains("\n"))
    }

    func testFocus5_AnUnknownActionIsRefusedBeforeAnyTabExists() async throws {
        try await prepareBrowser()
        assertBrowserFailure(try await browser("fly", "--url", "file:///etc/hosts"), action: "fly",
                             message: "Error: Invalid browser_use input. Required: 'action' parameter.")
        let tabs = try await openTabs()
        XCTAssertEqual(tabs, "No tabs open.")
    }

    func testFocus5_AnUnknownOptionAfterAnActionIsIgnored() async throws {
        try await prepareBrowser()
        let result = try await browser("list_tabs", "--bogus", "value", "--also-unknown")
        XCTAssertEqual(result.exit, 0)
        XCTAssertEqual(result.err, "")
        XCTAssertEqual(result.json?["ok"] as? Bool, true)
        XCTAssertEqual(result.json?["action"] as? String, "list_tabs")
        XCTAssertEqual(result.data as NSDictionary?, ["text": "No tabs open.", "success": true] as NSDictionary)
    }

    func testFocus5_FileAndAppSchemeAddressesAreRefusedAndNothingIsLoaded() async throws {
        try await prepareBrowser()
        // new_tab refuses before it makes a tab.
        for (address, scheme) in [("file:///etc/hosts", "file"), ("myapp://open?x=1", "myapp"), ("FILE:///etc/hosts", "file")] {
            assertBrowserFailure(try await browser("new_tab", "--url", address), action: "new_tab",
                                 message: "Error: Unsupported URL scheme '\(scheme)'. new_tab opens http, https and senko URLs only.")
        }
        let none = try await openTabs()
        XCTAssertEqual(none, "No tabs open.")

        // navigate takes the default tab, then refuses: the tab stays blank.
        for (address, scheme) in [("file:///etc/hosts", "file"), ("file:///private/tmp/a b\"c'.txt", "file"),
                                  ("myapp://open?x=1", "myapp"), ("tel://+15550100", "tel"), ("javascript://x", "javascript")] {
            guard let parsed = URL(string: address), parsed.scheme?.lowercased() == scheme else {
                XCTFail("\(address) no longer parses as a \(scheme) address; not sent to the browser")
                continue
            }
            assertBrowserFailure(try await browser("navigate", "--url", address), action: "navigate",
                                 message: "Error: Unsupported URL scheme '\(scheme)'. navigate opens http, https and senko URLs only.",
                                 tab: 0)
        }
        let blank = try await openTabs()
        XCTAssertEqual(blank, "Open tabs:\n  Tab 0: (untitled) — (blank) *")
    }

    func testFocus5_SpacesAndQuotesReachTheBrowserAsTyped() async throws {
        try await prepareBrowser()
        // Addresses that cannot be parsed are echoed back whole, so the echo shows what arrived.
        for address in ["ht tp://a b", "x\"y'z://a \"b\" 'c'"] {
            guard URL(string: address)?.scheme == nil else {
                XCTFail("\(address) has a scheme now; not sent to the browser")
                continue
            }
            assertBrowserFailure(try await browser("navigate", "--url", address), action: "navigate",
                                 message: "Error: Invalid URL: \(address)", tab: 0)
        }
        // An address without "://" is read as a web address: "https://" goes in front before it is parsed, so a
        // scheme written without slashes is not a scheme here. These do not parse and are refused.
        for address in ["tel:+15550100", "javascript:alert(1)", "data:text/html,hi", "about:blank"] {
            guard URL(string: "https://" + address) == nil else {
                XCTFail("https://\(address) parses now; not sent to the browser")
                continue
            }
            assertBrowserFailure(try await browser("navigate", "--url", address), action: "navigate",
                                 message: "Error: Invalid URL: https://\(address)", tab: 0)
        }
        assertBrowserFailure(try await browser("navigate", "--url", "   "), action: "navigate",
                             message: "Error: navigate requires 'url'", tab: 0)
        assertBrowserFailure(try await browser("navigate"), action: "navigate", message: "Error: navigate requires 'url'", tab: 0)
        let blank = try await openTabs()
        XCTAssertEqual(blank, "Open tabs:\n  Tab 0: (untitled) — (blank) *")
    }

    func testFocus5_TheJSONFormWinsOverTheOtherArguments() async throws {
        try await prepareBrowser()
        let result = try await browser("navigate", "--url", "file:///etc/hosts", "--json", #"{"action":"list_tabs"}"#, "--compact")
        XCTAssertEqual(result.exit, 0)
        XCTAssertEqual(result.json?["action"] as? String, "list_tabs")
        XCTAssertEqual(result.data?["text"] as? String, "No tabs open.")
        XCTAssertFalse(result.out.dropLast().contains("\n"), "compact output is one line")
        let quiet = try await browser("--json", #"{"action":"list_tabs"}"#, "-q", "--compact")
        XCTAssertEqual(quiet.json as NSDictionary?, ["text": "No tabs open.", "success": true] as NSDictionary)
    }

    func testFocus5_CookiesAreParsedBeforeTheBrowserIsAsked() async throws {
        try await prepareBrowser()
        let name = BrowserUseTool.name
        let rule = "--cookies (or --cookies-file content) must be a JSON ARRAY of cookie objects, or a Netscape cookies.txt file. "
            + "JSON object fields: name + value (required); optional domain (defaults to current page host), path (defaults to \"/\"), "
            + "secure (bool), http_only (bool, alias httpOnly), expires (unix seconds, alias expirationDate), sameSite. "
            + "e.g. '[{\"name\":\"sid\",\"value\":\"abc\",\"domain\":\".x.com\",\"secure\":true}]'. "
            + "If the shell is mangling the quotes, write the JSON array to a file and pass --cookies-file <path>."
        assertUsage(try await browser("set_cookies", "--cookies", "not json"), tool: name, action: "execute", message: rule, help: nil)
        assertUsage(try await browser("set_cookies", "--cookies", #"{"name":"a","value":"b"}"#), tool: name, action: "execute",
                    message: rule, help: nil)

        let folder = try scratchFolder()
        let missing = folder.appendingPathComponent("none.json").path
        let unread = try await browser("set_cookies", "--cookies-file", missing)
        XCTAssertEqual(unread.exit, 2)
        XCTAssertEqual(unread.json?["action"] as? String, "execute")
        XCTAssertTrue(unread.error?["message"]?.hasPrefix("--cookies-file: could not read '\(missing)': ") == true)
        let none = try await openTabs()
        XCTAssertEqual(none, "No tabs open.", "a parse failure never reaches the browser")

        // What parses goes on to the browser, which has no page to set cookies for.
        let json = folder.appendingPathComponent("cookies.json")
        try Data(#"[{"name":"sid","value":"abc"}]"#.utf8).write(to: json)
        let netscape = folder.appendingPathComponent("cookies.txt")
        try Data("# Netscape HTTP Cookie File\n#HttpOnly_.example.test\tTRUE\t/\tTRUE\t1893456000\tsid\tabc\n".utf8).write(to: netscape)
        for arguments in [["set_cookies", "--cookies", #"[{"name":"sid","value":"abc"}]"#],
                          ["set_cookies", "--cookies-file", json.path], ["set_cookies", "--cookies-file", netscape.path]] {
            let files = try scratchFolder()
            let result = await Task.detached(priority: .userInitiated) {
                Self.invoke(BrowserUseTool.run, tool: BrowserUseTool.name, arguments, in: files)
            }.value
            assertBrowserFailure(result, action: "set_cookies", message: "Error: set_cookies requires a loaded page (navigate first)",
                                 tab: 0)
        }
    }
}
