import Combine
import SwiftUI
import UIKit
import UserNotifications
import WebKit
import XCTest
@testable import Senko

/// Contract tests for the shell, view, agent and shared holes of slice 7
/// (spec: `docs/cleanroom/ios/tail-shell.md`). Each test name carries the
/// hole number it pins. No network, no real keys; every value here is made up.
@MainActor
final class TailShellTests: XCTestCase {

    // MARK: Hole 1 — lenient wait decoding

    private func decodeWait(_ json: String) throws -> Wait {
        try JSONDecoder().decode(Wait.self, from: Data(json.utf8))
    }

    private static let fullWait = #"{"id":"w_1","sessionId":"s_1","kind":"watch","note":"n","createdAt":10,"nextAt":20,"deadline":30,"every":5,"until":"done","failures":2}"#

    func testHole1_everyStoredFieldIsRead() throws {
        let wait = try decodeWait(Self.fullWait)
        XCTAssertEqual(wait, Wait(id: "w_1", sessionId: "s_1", kind: .watch, note: "n", createdAt: 10, nextAt: 20,
                                  deadline: 30, every: 5, until: "done", failures: 2))
    }

    func testHole1_optionalFieldsMayBeMissing() throws {
        let wait = try decodeWait(#"{"id":"w_2","sessionId":"s","kind":"in","note":"","createdAt":1,"nextAt":2,"extra":true}"#)
        XCTAssertEqual(wait.kind, .wait)
        XCTAssertNil(wait.deadline)
        XCTAssertNil(wait.every)
        XCTAssertNil(wait.until)
        XCTAssertEqual(wait.failures, 0, "a stored wait without failures loads with none")
    }

    func testHole1_requiredFieldsAndTypesAreEnforced() {
        for key in ["id", "sessionId", "kind", "note", "createdAt", "nextAt"] {
            var object = try! JSONSerialization.jsonObject(with: Data(Self.fullWait.utf8)) as! [String: Any]
            object[key] = nil
            let data = try! JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try JSONDecoder().decode(Wait.self, from: data), "missing \(key)")
        }
        XCTAssertThrowsError(try decodeWait(Self.fullWait.replacingOccurrences(of: #""failures":2"#, with: #""failures":"2""#)))
        XCTAssertThrowsError(try decodeWait(Self.fullWait.replacingOccurrences(of: #""kind":"watch""#, with: #""kind":"later""#)))
    }

    // MARK: Hole 2 — wait notification requests

    private final class RecordingCenter: WaitNotificationCenter {
        var added: [UNNotificationRequest] = []
        func addRequest(_ request: UNNotificationRequest) { added.append(request) }
        func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {}
        func removeDeliveredNotifications(withIdentifiers identifiers: [String]) {}
    }

    private func wait(_ id: String) -> Wait {
        Wait(id: id, sessionId: "s_tail", kind: .wait, note: "", createdAt: 0, nextAt: 0,
             deadline: nil, every: nil, until: nil)
    }

    func testHole2_scheduledReminderCarriesTextSoundSessionAndInterval() throws {
        let center = RecordingCenter()
        LocalWaitNotifier(center: center).schedule(wait("w_a"), at: Date().addingTimeInterval(120),
                                                    title: "Title A", body: "Body A")
        let request = try XCTUnwrap(center.added.first)
        XCTAssertEqual(request.identifier, "wait-w_a")
        XCTAssertEqual(request.content.title, "Title A")
        XCTAssertEqual(request.content.body, "Body A")
        XCTAssertEqual(request.content.sound, .default)
        XCTAssertEqual(request.content.userInfo as? [String: String], ["sessionId": "s_tail"])
        let trigger = try XCTUnwrap(request.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.timeInterval, 120, accuracy: 5)
    }

    func testHole2_pastDateFiresAfterOneSecond() throws {
        let center = RecordingCenter()
        LocalWaitNotifier(center: center).schedule(wait("w_b"), at: Date().addingTimeInterval(-60), title: "t", body: "b")
        let trigger = try XCTUnwrap(center.added.first?.trigger as? UNTimeIntervalNotificationTrigger)
        XCTAssertEqual(trigger.timeInterval, 1)
    }

    func testHole2_resultIsPostedWithoutTrigger() throws {
        let center = RecordingCenter()
        LocalWaitNotifier(center: center).post(sessionId: "s_post", title: "Done", body: "All good")
        let request = try XCTUnwrap(center.added.first)
        XCTAssertNil(request.trigger)
        XCTAssertTrue(request.identifier.hasPrefix("wait-result-"))
        XCTAssertEqual(request.content.title, "Done")
        XCTAssertEqual(request.content.body, "All good")
        XCTAssertEqual(request.content.userInfo as? [String: String], ["sessionId": "s_post"])
    }

    // MARK: Holes 3–6 — saved web app screen

    private func hostWindow<V: View>(_ view: V) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        return window
    }

    private func find<T: UIView>(_ type: T.Type, in root: UIView, where match: (T) -> Bool) -> T? {
        if let view = root as? T, match(view) { return view }
        for sub in root.subviews { if let hit = find(type, in: sub, where: match) { return hit } }
        return nil
    }

    func testSavedAppActionsKeepThePageClearAndRespectTheSafeArea() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tail-shell-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let page = folder.appendingPathComponent("index.html")
        try Data("<p>tail</p>".utf8).write(to: page)
        let shortcut = WebAppShortcut(htmlPath: "index.html", pathScope: .shared, title: "Tail", iconRef: .preset("globe"))
        let resolved = WebAppPathResolver.Resolved(htmlURL: page, readAccessRoot: folder)
        let window = try hostWindow(WebAppWebViewScreen(shortcut: shortcut, resolved: resolved))
        defer { window.isHidden = true; window.rootViewController = nil }

        let more = NSLocalizedString("More", comment: "Saved web app actions")
        var button: UIButton?
        let deadline = Date().addingTimeInterval(5)
        while button == nil, Date() < deadline {
            window.layoutIfNeeded()
            button = find(UIButton.self, in: window) { $0.accessibilityLabel == more }
            if button == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        let found = try XCTUnwrap(button, "the saved app shows its actions button")
        let close = try XCTUnwrap(find(UIButton.self, in: window) { $0.accessibilityLabel == AppLocalized("Close") })
        let target = CGSize(width: SenkoControl.hitArea, height: SenkoControl.hitArea)
        XCTAssertEqual(found.bounds.size, target)
        XCTAssertEqual(close.bounds.size, target)
        let safe = window.safeAreaLayoutGuide.layoutFrame
        let left = close.convert(close.bounds, to: window)
        let right = found.convert(found.bounds, to: window)
        XCTAssertFalse(left.intersects(right))
        XCTAssertEqual(min(left.minX, right.minX), safe.minX + SenkoSpace.s16, accuracy: 1)
        XCTAssertEqual(max(left.maxX, right.maxX), safe.maxX - SenkoSpace.s16, accuracy: 1)
        XCTAssertEqual(left.minY, safe.minY + SenkoSpace.s8, accuracy: 1)
        XCTAssertEqual(left.minY, right.minY, accuracy: 1)
        XCTAssertTrue(found.showsMenuAsPrimaryAction)
        XCTAssertEqual(found.menu?.children.map(\.title), [AppLocalized("Reload"), AppLocalized("Share")])
    }

    // MARK: Hole 8 — launcher category names

    func testHole8_launcherCategoryLabels() {
        let expected: [LauncherCategory: String] = [
            .code: AppLocalized("Code"), .writing: AppLocalized("Writing"), .research: AppLocalized("Research"),
            .analysis: AppLocalized("Analysis"), .creative: AppLocalized("Creative"), .chat: AppLocalized("Chat"),
            .math: AppLocalized("Math"), .translation: AppLocalized("Translation"), .health: AppLocalized("Health"),
            .finance: AppLocalized("Finance"), .travel: AppLocalized("Travel"), .education: AppLocalized("Education"),
            .design: AppLocalized("Design"), .productivity: AppLocalized("Productivity"), .support: AppLocalized("Support"),
            .other: AppLocalized("Other"),
        ]
        XCTAssertEqual(LauncherCategory.allCases.count, expected.count)
        for category in LauncherCategory.allCases {
            XCTAssertEqual(category.label, expected[category], category.rawValue)
        }
    }

    // MARK: Hole 9 — preview web view settings

    func testHole9_previewWebViewIsClearAndSwipeable() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tail-\(UUID().uuidString).html")
        try Data("<p>x</p>".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        for holder in [WebViewHolder(url: file, localFile: true),
                       WebViewHolder(url: URL(string: "https://preview.invalid/")!, localFile: false)] {
            XCTAssertFalse(holder.webView.isOpaque)
            XCTAssertEqual(holder.webView.backgroundColor, .clear)
            XCTAssertEqual(holder.webView.scrollView.backgroundColor, .clear)
            XCTAssertTrue(holder.webView.allowsBackForwardNavigationGestures)
        }
    }

    // MARK: Hole 18 — Senko URL action

    func testHole18_senkoURLActionForwardsTheURL() {
        var seen: [URL] = []
        let action = SenkoURLAction { url in seen.append(url); return .discarded }
        let url = URL(string: "senko://s/tail/file.txt")!
        _ = action(url)
        XCTAssertEqual(seen, [url])
    }

    // MARK: Hole 22 — image-tap notification

    func testHole22_imageTapCarriesMessageAndSource() async {
        XCTAssertNotEqual(MarkdownImageTapRouter.messageIdKey, MarkdownImageTapRouter.sourceURLKey)
        let id = UUID()
        let posted = expectation(forNotification: MarkdownImageTapRouter.tappedNotification, object: nil) { note in
            note.userInfo?[MarkdownImageTapRouter.messageIdKey] as? UUID == id
                && note.userInfo?[MarkdownImageTapRouter.sourceURLKey] as? String == "senko://s/1.png"
        }
        MarkdownImageTapRouter.postTap(messageId: id, sourceURL: "senko://s/1.png")
        await fulfillment(of: [posted], timeout: 2)
    }

    // MARK: Hole 27 — pending share decoding

    private static let recordKey = "pendingShare"

    func testHole27_isoDatesDecodeAndUnreadableDataGivesNil() throws {
        let defaults = try XCTUnwrap(SharedContainerStore.sharedDefaults)
        let saved = defaults.object(forKey: Self.recordKey)
        defer { if let saved { defaults.set(saved, forKey: Self.recordKey) } else { defaults.removeObject(forKey: Self.recordKey) } }

        let json = #"{"items":[{"kind":"inlineText","value":"tail"}],"timestamp":"2026-01-02T03:04:05Z"}"#
        defaults.set(Data(json.utf8), forKey: Self.recordKey)
        let share = try XCTUnwrap(SharedContainerStore.loadPendingShare())
        XCTAssertEqual(share.items.map(\.value), ["tail"])
        XCTAssertEqual(share.timestamp, ISO8601DateFormatter().date(from: "2026-01-02T03:04:05Z"))

        let seconds = #"{"items":[],"timestamp":789000000}"#
        defaults.set(Data(seconds.utf8), forKey: Self.recordKey)
        XCTAssertNil(SharedContainerStore.loadPendingShare(), "dates are ISO-8601 text, not numbers")
        defaults.set(Data("not json".utf8), forKey: Self.recordKey)
        XCTAssertNil(SharedContainerStore.loadPendingShare())
    }

    // MARK: Holes 30 and 31 — speech state

    func testHole30_turningReadingAloudOffClearsMuteAndPersists() {
        let state = VoiceOutputState.shared
        let savedEnabled = VoiceOutputPreferences.isEnabled
        let savedMuted = VoiceOutputPreferences.isMuted
        let wasEnabled = state.isEnabled, wasMuted = state.isMuted
        defer {
            state.isEnabled = wasEnabled
            state.isMuted = wasMuted
            VoiceOutputPreferences.isEnabled = savedEnabled
            VoiceOutputPreferences.isMuted = savedMuted
        }
        state.isEnabled = true
        state.isMuted = true
        XCTAssertTrue(VoiceOutputPreferences.isEnabled)
        state.isEnabled = false
        XCTAssertFalse(VoiceOutputPreferences.isEnabled)
        XCTAssertFalse(state.isMuted, "turning reading aloud off also unmutes")
        XCTAssertFalse(VoiceOutputPreferences.isMuted)
        state.isEnabled = true
        XCTAssertTrue(VoiceOutputPreferences.isEnabled)
        XCTAssertFalse(state.isMuted, "turning it on leaves mute as it is")
    }

    func testHole30_settingTheSameValueWritesNothing() {
        let state = VoiceOutputState.shared
        let savedEnabled = VoiceOutputPreferences.isEnabled
        let wasEnabled = state.isEnabled
        defer { state.isEnabled = wasEnabled; VoiceOutputPreferences.isEnabled = savedEnabled }
        state.isEnabled = false
        VoiceOutputPreferences.isEnabled = true
        state.isEnabled = false
        XCTAssertTrue(VoiceOutputPreferences.isEnabled, "an unchanged value is not stored again")
    }

    func testHole31_syncPublishesOnlyWhatChanged() {
        let state = VoiceOutputState.shared
        let before = (state.isReadingAloud, state.speechPaused, state.speechSpeed)
        defer { state.syncState(reading: before.0, paused: before.1, speed: before.2) }
        state.syncState(reading: false, paused: false, speed: 1)
        var changes = 0
        let watch = state.objectWillChange.sink { changes += 1 }
        defer { watch.cancel() }
        state.syncState(reading: false, paused: false, speed: 1)
        XCTAssertEqual(changes, 0)
        state.syncState(reading: true, paused: false, speed: 1)
        XCTAssertEqual(changes, 1)
        state.syncState(reading: false, paused: true, speed: 1.5)
        XCTAssertEqual(changes, 4)
        XCTAssertFalse(state.isReadingAloud)
        XCTAssertTrue(state.speechPaused)
        XCTAssertEqual(state.speechSpeed, 1.5)
    }

    // MARK: Hole 32 — token count of a message part

    func testHole32_partCountsFollowTheirKinds() {
        let tokenizer = BPETokenizer.shared
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).pngData { context in
            UIColor.orange.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        XCTAssertEqual(tokenizer.countPartTokens(.text("hello tail world")), tokenizer.countTokens("hello tail world"))
        XCTAssertEqual(tokenizer.countPartTokens(.imageData(data: image, mimeType: "image/png")),
                       tokenizer.countImageTokens(image))
        XCTAssertEqual(tokenizer.countPartTokens(.toolUse(id: "c1", name: "ls", input: ["path": "/tmp"])),
                       tokenizer.countTokens("ls") + tokenizer.countTokens(#"{"path":"\/tmp"}"#) + 4)
        XCTAssertEqual(tokenizer.countPartTokens(.toolUse(id: "c1", name: "ls", input: [:])),
                       tokenizer.countTokens("ls") + tokenizer.countTokens("{}") + 4)
        XCTAssertEqual(tokenizer.countPartTokens(.toolResult(id: "c1", name: "cat", content: "abc def", isError: true)),
                       tokenizer.countTokens("cat") + tokenizer.countTokens("abc def") + 4)
        XCTAssertEqual(tokenizer.countPartTokens(.toolResult(id: "c1", name: "cat", content: "x", isError: false,
                                                             imageData: image, imageMimeType: "image/png")),
                       tokenizer.countTokens("cat") + tokenizer.countTokens("x") + tokenizer.countImageTokens(image) + 4)
    }

    func testHole32_inputThatIsNotJSONCountsAsEmptyText() {
        let tokenizer = BPETokenizer.shared
        XCTAssertEqual(tokenizer.countPartTokens(.toolUse(id: "c1", name: "ls", input: ["ratio": Double.nan])),
                       tokenizer.countTokens("ls") + tokenizer.countTokens("") + 4,
                       "an input JSON cannot encode counts as empty text, without raising")
    }

    // MARK: Holes 34 and 35 — environment variable names

    func testHoles34and35_namesStartWithAnASCIILetter() {
        let valid = ["A", "a", "PATH", "my_var_2", "X1_"]
        let invalid = ["", "_A", "1A", "A-B", "A B", "A\n", "Ä", "Aé", "A.B", " A", "A "]
        for name in valid {
            XCTAssertTrue(EnvVarStore.isValidKey(name), name)
            XCTAssertNotNil(name.wholeMatch(of: EnvVarStore.keyRegex), name)
        }
        for name in invalid {
            XCTAssertFalse(EnvVarStore.isValidKey(name), name.debugDescription)
            XCTAssertNil(name.wholeMatch(of: EnvVarStore.keyRegex), name.debugDescription)
        }
    }

    // MARK: Hole 38 — folder icon

    private func fittingSize<V: View>(_ view: V, width: CGFloat = 1000) -> CGSize {
        let host = UIHostingController(rootView: view)
        return host.sizeThatFits(in: CGSize(width: width, height: 1000))
    }

    func testHole38_iconIsExactlyItsDiameter() {
        let glyph = FolderGlyph(systemName: "doc", color: .blue)
        XCTAssertEqual(fittingSize(FolderComposedIcon(glyphs: [glyph], diameter: 40)), CGSize(width: 40, height: 40))
        XCTAssertEqual(fittingSize(FolderComposedIcon(glyphs: [], diameter: 64)), CGSize(width: 64, height: 64))
    }

    // MARK: Hole 43 — force-sync note
    // The force-sync banner is a SenkoPassingNote now (held while a pull runs); its replace, hold and dismiss are in
    // StyleComponentTests. Its size is pinned here. The old banner's 480 cap and two-line limit went with it: the
    // note's only width limit is its window less 24 (the presenter's constraint), and a long text wraps inside it.

    func testHole43_noteStaysInsideTheWidthItIsGiven() {
        let long = String(repeating: "Queued for sync ", count: 20)
        let narrow = fittingSize(PassingNoteView(text: long, systemImage: "icloud.and.arrow.up"), width: 320)
        XCTAssertLessThanOrEqual(narrow.width, 320.5)
        let oneLine = fittingSize(PassingNoteView(text: "Queued", systemImage: "icloud.and.arrow.up"), width: 320)
        XCTAssertGreaterThan(narrow.height, oneLine.height, "a long text wraps inside the capsule rather than leaving it")
        XCTAssertGreaterThan(oneLine.width, 2 * SenkoSpace.s16 + 2 * SenkoSpace.s8, "padding and margin around the content")
        XCTAssertGreaterThanOrEqual(oneLine.height, 2 * SenkoSpace.s10 + 2 * SenkoSpace.s8, "10 of padding and 8 of margin above and below")
    }

    func testHole43_noteIsItsContentPlusPaddingAndMargins() {
        let text = "Queued"
        // The note's content row, measured on its own.
        let content = HStack(spacing: SenkoSpace.s8) {
            Image(systemName: "icloud.and.arrow.up").font(.system(size: SenkoIconSize.inline, weight: .regular))
            Text(text).senkoType(.footnote, emphasis: true)
        }
        let bare = fittingSize(content.fixedSize())
        let note = fittingSize(PassingNoteView(text: text, systemImage: "icloud.and.arrow.up").fixedSize())
        XCTAssertEqual(note.width, bare.width + 2 * SenkoSpace.s16 + 2 * SenkoSpace.s8, accuracy: 0.5,
                       "16 of padding and 8 of margin a side")
        XCTAssertEqual(note.height, bare.height + 2 * SenkoSpace.s10 + 2 * SenkoSpace.s8, accuracy: 0.5,
                       "10 of padding and 8 of margin above and below")
    }

    // MARK: Hole 47 — attachment grid height

    func testHole47_theTallestReportedHeightWins() {
        for (start, next, expected) in [(CGFloat(0), CGFloat(30), CGFloat(30)), (40, 12, 40), (25, 25, 25), (0, 0, 0)] {
            var value = start
            AttachmentGridHeightKey.reduce(value: &value) { next }
            XCTAssertEqual(value, expected, "\(start) then \(next)")
        }
        XCTAssertEqual(AttachmentGridHeightKey.defaultValue, 0)
    }
}
