import AppIntents
import QuickLook
import SwiftUI
import UIKit
import UserNotifications
import WebKit
import XCTest
@testable import Senko

/// Contract tests for the browser, background, voice and remaining holes of
/// slice 7 (spec: `docs/cleanroom/ios/tail-browser-background.md`). Each test
/// name carries the hole number it pins. No network: the one request is
/// answered by an in-process stub. Every value here is made up.
@MainActor
final class TailBrowserBackgroundTests: XCTestCase {
    private var instanceIds: [String] = []
    private var groupIds: [String] = []

    override func tearDown() async throws {
        let store = ProviderConfigStore.shared
        for id in groupIds { store.removeGroup(id) }
        for id in instanceIds { store.removeInstance(id) }
        groupIds = []
        instanceIds = []
    }

    // MARK: Holes 2 and 3 — MCP debug methods

    #if DEBUG
    func testHole2_importNeedsANonEmptyJSONString() {
        for params: [String: Any] in [[:], ["json": ""], ["json": 3]] {
            XCTAssertThrowsError(try DebugRPCMCP.importJSON(params: params)) { error in
                XCTAssertEqual((error as? DebugRPCErr)?.code, -32602)
                XCTAssertTrue((error as? DebugRPCErr)?.message.contains("json") ?? false)
            }
        }
    }

    func testHole3_deleteNeedsAnIdAndReportsWhetherItExisted() throws {
        for params: [String: Any] in [[:], ["id": ""], ["id": 7]] {
            XCTAssertThrowsError(try DebugRPCMCP.delete(params: params)) { error in
                XCTAssertEqual((error as? DebugRPCErr)?.code, -32602)
                XCTAssertTrue((error as? DebugRPCErr)?.message.contains("id") ?? false)
            }
        }
        let reply = try DebugRPCMCP.delete(params: ["id": "tail-no-such-server"])
        XCTAssertEqual(reply["ok"] as? Bool, true)
        XCTAssertEqual(reply["id"] as? String, "tail-no-such-server")
        XCTAssertEqual(reply["deleted"] as? Bool, false)
    }

    func testHoles2and3_importedServerIsDeletedThroughTheDebugMethods() throws {
        let id = "tail-debug-\(UUID().uuidString.prefix(8).lowercased())"
        defer { if MCPStore.shared.servers.contains(where: { $0.id == id }) { MCPStore.shared.delete(id: id) } }
        let json = #"{"mcpServers":{"\#(id)":{"command":"tail-fixture-command","args":["--fixture"]}}}"#
        let imported = try DebugRPCMCP.importJSON(params: ["json": json])
        XCTAssertEqual(imported["ok"] as? Bool, true)
        XCTAssertEqual(imported["importedIds"] as? [String], [id])
        XCTAssertTrue((imported["allServerIds"] as? [String] ?? []).contains(id))
        let deleted = try DebugRPCMCP.delete(params: ["id": id])
        XCTAssertEqual(deleted["id"] as? String, id)
        XCTAssertEqual(deleted["deleted"] as? Bool, true, "the server existed")
        XCTAssertFalse((deleted["allServerIds"] as? [String] ?? []).contains(id))
        XCTAssertFalse(MCPStore.shared.servers.contains { $0.id == id })
    }
    #endif

    // MARK: Holes 6 and 7 — Office preview

    private func hostWindow<V: View>(_ view: V) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        return window
    }

    private func previewController(in controller: UIViewController?) -> QLPreviewController? {
        guard let controller else { return nil }
        if let preview = controller as? QLPreviewController { return preview }
        for child in controller.children { if let hit = previewController(in: child) { return hit } }
        return previewController(in: controller.presentedViewController)
    }

    func testHoles6and7_officePreviewShowsOneItemForTheFile() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tail-\(UUID().uuidString).txt")
        try Data("tail".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let window = try hostWindow(OfficePreview(url: file))
        defer { window.isHidden = true; window.rootViewController = nil }
        var preview: QLPreviewController?
        let deadline = Date().addingTimeInterval(5)
        while preview == nil, Date() < deadline {
            window.layoutIfNeeded()
            preview = previewController(in: window.rootViewController)
            if preview == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        }
        let controller = try XCTUnwrap(preview)
        let source = try XCTUnwrap(controller.dataSource)
        XCTAssertEqual(source.numberOfPreviewItems(in: controller), 1)
        XCTAssertEqual(source.previewController(controller, previewItemAt: 0).previewItemURL, file)
    }

    // MARK: Holes 8 and 9 — Anthropic error mapping

    func testHole8_cancellationAndNetworkErrorsLeaveTheBodyAlone() {
        var taken = 0
        let take: () -> String? = { taken += 1; return "body" }
        guard case .cancelled = AnthropicErrorPolicy.map(CancellationError(), takeBody: take) else {
            return XCTFail("CancellationError is a cancellation")
        }
        guard case .cancelled = AnthropicErrorPolicy.map(URLError(.cancelled), takeBody: take) else {
            return XCTFail("a cancelled URL request is a cancellation")
        }
        let lost = URLError(.networkConnectionLost)
        guard case .networkError(let underlying) = AnthropicErrorPolicy.map(lost, takeBody: take) else {
            return XCTFail("other URL errors are network errors")
        }
        XCTAssertEqual((underlying as? URLError)?.code, .networkConnectionLost)
        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        guard case .networkError = AnthropicErrorPolicy.map(timeout, takeBody: take) else {
            return XCTFail("any NSURLErrorDomain error is a network error")
        }
        XCTAssertEqual(taken, 0, "none of these reads the stored body")
        _ = AnthropicErrorPolicy.map(NSError(domain: "tail", code: 1), takeBody: take)
        XCTAssertEqual(taken, 1, "other errors read it exactly once")
    }

    func testHole9_descriptionWithoutAResponseIsReturnedUnchanged() {
        for text in ["plain failure", "", "responseUnsuccessful(description: missing quotes)"] {
            XCTAssertEqual(AnthropicErrorPolicy.message(fromSDKDescription: text), text)
        }
    }

    func testHole9_theQuotedResponseIsWhatGetsParsed() {
        let inner = "no status prefix here"
        XCTAssertEqual(AnthropicErrorPolicy.message(fromSDKDescription: #"x responseUnsuccessful(description: "\#(inner)") y"#),
                       inner)
        let multiline = AnthropicErrorPolicy.message(fromSDKDescription: "responseUnsuccessful(description:\n \"line one\nline two\")")
        XCTAssertEqual(multiline, "line one\nline two")
        let first = AnthropicErrorPolicy.message(fromSDKDescription:
            #"responseUnsuccessful(description: "first") responseUnsuccessful(description: "second")"#)
        XCTAssertEqual(first, "first", "the first match, shortest capture")
    }

    // MARK: Hole 10 — assistant name on the Live Activity

    func testHole10_soulNameIsTrimmedAndNeverEmpty() {
        let name = AgentLiveActivityManager.currentSoulName()
        let cached = SoulStore.cachedMetadata.name.trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(name, cached.isEmpty ? "Senko" : cached)
        XCTAssertFalse(name.isEmpty)
    }

    // MARK: Hole 11 — stamping the Live Activity state

    private func snapshot(_ id: String, done: Bool) -> LiveSessionSnapshot {
        LiveSessionSnapshot(sessionId: id, title: "Secret title \(id)", toolIcon: "terminal", toolStatus: "Running ls",
                            loopIteration: 3, isCompleted: done, lastMessage: "Private reply \(id)")
    }

    private func state(allCompleted: Bool = false) -> AgentActivityAttributes.ContentState {
        var state = AgentActivityAttributes.ContentState(activeSessionCount: 2,
            sessions: [snapshot("a", done: false), snapshot("b", done: true)], carouselIndex: 1, soulName: "Tail")
        state.latestToolIcon = "terminal"
        state.minimalShowsTool = true
        state.allCompleted = allCompleted
        return state
    }

    func testHole11_withoutPrivacyOnlyAudioAndTheFlagChange() {
        let audio = LiveActivityContent.AudioStamp(isPlaying: true, isLoaded: true, title: "Narration")
        let stamped = LiveActivityContent.stamped(state(), audio: audio, privacy: false)
        var expected = state()
        expected.isAudioPlaying = true
        expected.isAudioLoaded = true
        expected.audioTitle = "Narration"
        expected.privacyMode = false
        XCTAssertEqual(stamped, expected)
    }

    func testHole11_privacyRedactsEverySession() {
        let stamped = LiveActivityContent.stamped(state(), audio: .init(), privacy: true)
        XCTAssertTrue(stamped.privacyMode)
        XCTAssertEqual(stamped.latestToolIcon, LiveActivityContent.neutralSymbol)
        XCTAssertFalse(stamped.minimalShowsTool)
        XCTAssertEqual(stamped.activeSessionCount, 2)
        XCTAssertEqual(stamped.carouselIndex, 1)
        XCTAssertEqual(stamped.soulName, "Tail")
        XCTAssertEqual(stamped.sessions.map(\.sessionId), ["a", "b"])
        let running = stamped.sessions[0], done = stamped.sessions[1]
        XCTAssertEqual(running.title, AppLocalized("Agent Task"))
        XCTAssertEqual(running.toolIcon, LiveActivityContent.neutralSymbol)
        XCTAssertEqual(running.toolStatus, AppLocalized("Working…"))
        XCTAssertEqual(running.lastMessage, "")
        XCTAssertEqual(running.loopIteration, 3)
        XCTAssertEqual(done.title, AppLocalized("Agent Task"))
        XCTAssertEqual(done.toolIcon, LiveActivityContent.completedSymbol)
        XCTAssertEqual(done.toolStatus, "")
        XCTAssertEqual(done.lastMessage, AppLocalized("Completed"))
        let completed = LiveActivityContent.stamped(state(allCompleted: true), audio: .init(), privacy: true)
        XCTAssertEqual(completed.latestToolIcon, LiveActivityContent.completedSymbol)
    }

    func testHole11_privacyKeepsTheAudioFieldsWhileRedacting() {
        let audio = LiveActivityContent.AudioStamp(isPlaying: true, isLoaded: true, title: "Narration")
        let stamped = LiveActivityContent.stamped(state(), audio: audio, privacy: true)
        XCTAssertTrue(stamped.isAudioPlaying)
        XCTAssertTrue(stamped.isAudioLoaded)
        XCTAssertEqual(stamped.audioTitle, "Narration")
        XCTAssertTrue(stamped.privacyMode)
        XCTAssertEqual(stamped.sessions.map(\.title), [AppLocalized("Agent Task"), AppLocalized("Agent Task")])
        XCTAssertFalse(stamped.sessions.contains { $0.lastMessage.contains("Private") || $0.toolStatus.contains("ls") })
    }

    func testHole11_stampingIsIdempotent() {
        let audio = LiveActivityContent.AudioStamp(isPlaying: false, isLoaded: true, title: "t")
        for privacy in [false, true] {
            let once = LiveActivityContent.stamped(state(), audio: audio, privacy: privacy)
            XCTAssertEqual(LiveActivityContent.stamped(once, audio: audio, privacy: privacy), once)
        }
    }

    // MARK: Holes 12 to 14 — model choices in Shortcuts

    private func addInstance(_ suffix: String) -> String {
        let id = "tail-bb-\(suffix)"
        instanceIds.append(id)
        ProviderConfigStore.shared.removeInstance(id)
        ProviderConfigStore.shared.addInstance(ProviderInstance(id: id, label: "Tail \(suffix)", providerType: .openAI,
                                                                credentialType: .apiKey, customBaseURL: "https://\(suffix).invalid/v1"))
        return id
    }

    private func addEntry(_ instance: String, _ id: String, name: String) -> ModelEntry {
        let entry = ModelEntry(providerInstanceId: instance, model: LLMModel(id: id, displayName: name, provider: "Fixture"))
        XCTAssertTrue(ProviderConfigStore.shared.addEntry(entry))
        return entry
    }

    func testHole12_displayShowsNameAndSubtitleAsTheyAre() {
        let entity = ModelSelectionEntity(entry: ModelEntry(providerInstanceId: "i",
            model: LLMModel(id: "zq-model", displayName: "Zq Model", provider: "Fixture")))
        let representation = entity.displayRepresentation
        XCTAssertEqual(String(localized: representation.title), "Zq Model")
        XCTAssertEqual(representation.subtitle.map { String(localized: $0) }, "Fixture · zq-model")
    }

    private func ids(_ collection: IntentItemCollection<ModelSelectionEntity>) -> [[String]] {
        collection.sections.map { $0.items.map(\.value.id) }
    }

    func testHoles13and14_matchingFindsGroupsThenEntriesAndIdentifiersResolve() async throws {
        let first = addInstance("zqone")
        let second = addInstance("zqtwo")
        let a = addEntry(first, "zqtail-alpha", name: "Alpha")
        let b = addEntry(second, "beta", name: "Zqtail Beta")
        let group = ModelGroup(name: "ZQTAIL group", memberEntryIds: [a.id, b.id])
        groupIds.append(group.id)
        ProviderConfigStore.shared.addGroup(group)
        let query = ModelSelectionEntityQuery()

        let matched = try await query.entities(matching: "zqTail")
        let found = ids(matched).flatMap { $0 }
        XCTAssertEqual(found, ["group:" + group.id, "entry:" + a.compositeKey, "entry:" + b.compositeKey],
                       "groups first, then entries by name or id, ignoring case")
        let empty = try await query.entities(matching: "")
        XCTAssertEqual(ids(empty).flatMap { $0 }, [])
        let byId = try await query.entities(matching: "entry:" + b.compositeKey)
        XCTAssertEqual(ids(byId).flatMap { $0 }, ["entry:" + b.compositeKey])
        let unknown = try await query.entities(matching: "group:tail-no-such-group")
        XCTAssertEqual(ids(unknown).flatMap { $0 }, [])

        let suggested = try await query.suggestedEntities()
        let flat = ids(suggested).flatMap { $0 }
        XCTAssertTrue(flat.contains("group:" + group.id))
        XCTAssertTrue(flat.contains("entry:" + a.compositeKey))
        let sections = ids(suggested)
        let groupSection = try XCTUnwrap(sections.firstIndex { $0.contains("group:" + group.id) })
        let firstEntries = try XCTUnwrap(sections.firstIndex { $0.contains("entry:" + a.compositeKey) })
        let secondEntries = try XCTUnwrap(sections.firstIndex { $0.contains("entry:" + b.compositeKey) })
        XCTAssertEqual(groupSection, 0, "the groups section comes first")
        XCTAssertTrue(sections[groupSection].allSatisfy { $0.hasPrefix("group:") })
        XCTAssertNotEqual(firstEntries, secondEntries, "one section per provider instance")
        XCTAssertTrue(sections[firstEntries].allSatisfy { $0.hasPrefix("entry:" + first + "/") })
    }

    func testHole14_sectionTitlesAndItemSubtitles() async throws {
        let instance = addInstance("zqthree")
        let entry = addEntry(instance, "zqtail-gamma", name: "Gamma")
        let group = ModelGroup(name: "ZQTAIL titles", memberEntryIds: [entry.id])
        groupIds.append(group.id)
        ProviderConfigStore.shared.addGroup(group)
        let suggested = try await ModelSelectionEntityQuery().suggestedEntities()
        let titles = suggested.sections.map { $0.description.map { String(localized: $0.title) } }
        XCTAssertEqual(titles.first, AppLocalized("Model Groups"), "the groups section comes first, under its title")
        let entrySection = try XCTUnwrap(suggested.sections.firstIndex {
            $0.items.contains { $0.value.id == "entry:" + entry.compositeKey }
        })
        XCTAssertEqual(titles[entrySection], "Tail zqthree", "an entry section is titled with its instance's label")
        let item = try XCTUnwrap(suggested.sections[entrySection].items.first { $0.value.id == "entry:" + entry.compositeKey })
        XCTAssertEqual(String(localized: item.description.title), "Gamma")
        XCTAssertEqual(item.description.subtitle.map { String(localized: $0) }, "zqtail-gamma", "subtitled with the model id")
    }

    // MARK: Hole 15 — notification authorisation cache

    func testHole15_authorisationIsCachedAsOneOfTheKnownNames() async throws {
        let key = "shortcutDiag.notificationAuthCache.v1"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        UserDefaults.standard.set("tail-marker", forKey: key)
        ShortcutRunTracker.logPerformEntry(intent: "tail", sessionId: "tail-session", eagerKeepAliveArmed: false,
                                           eagerKeepAliveSkippedReason: nil)
        let deadline = Date().addingTimeInterval(5)
        while UserDefaults.standard.string(forKey: key) == "tail-marker", Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        let value = UserDefaults.standard.string(forKey: key)
        XCTAssertTrue(["notDetermined", "denied", "authorized", "provisional", "ephemeral", "unknown"].contains(value ?? ""),
                      value ?? "nil")
    }

    func testHole15_cachedNameMatchesTheCurrentStatus() async throws {
        let key = "shortcutDiag.notificationAuthCache.v1"
        let saved = UserDefaults.standard.object(forKey: key)
        defer { if let saved { UserDefaults.standard.set(saved, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        let expected: String
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: expected = "notDetermined"
        case .denied: expected = "denied"
        case .authorized: expected = "authorized"
        case .provisional: expected = "provisional"
        case .ephemeral: expected = "ephemeral"
        @unknown default: expected = "unknown"
        }
        UserDefaults.standard.set("tail-marker", forKey: key)
        ShortcutRunTracker.logPerformEntry(intent: "tail", sessionId: "tail-session", eagerKeepAliveArmed: false,
                                           eagerKeepAliveSkippedReason: nil)
        let deadline = Date().addingTimeInterval(5)
        while UserDefaults.standard.string(forKey: key) == "tail-marker", Date() < deadline {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertEqual(UserDefaults.standard.string(forKey: key), expected)
    }

    // MARK: Hole 16 — default viewport

    func testHole16_defaultViewports() {
        XCTAssertEqual(UserAgentProfile.desktopSafari.viewportSize.width, 1280)
        XCTAssertEqual(UserAgentProfile.desktopSafari.viewportSize.height, 800)
        for profile in [UserAgentProfile.mobileSafari, .custom] {
            XCTAssertEqual(profile.viewportSize.width, 390)
            XCTAssertEqual(profile.viewportSize.height, 844)
        }
    }

    // MARK: Holes 17 and 18 — weak script message forwarder

    private final class Target: NSObject, WKScriptMessageHandler {
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
    }

    func testHoles17and18_forwarderDoesNotRetainItsTarget() {
        weak var released: Target?
        var forwarder: WeakScriptMessageHandler?
        autoreleasepool {
            let target = Target()
            released = target
            forwarder = WeakScriptMessageHandler(target)
            XCTAssertNotNil(released)
        }
        XCTAssertNotNil(forwarder)
        XCTAssertNil(released, "the forwarder holds its target weakly")
    }

    // MARK: Hole 20 — file extension for a media type

    func testHole20_mediaTypeTable() {
        let table: [(String, String)] = [
            ("text/html", "html"), ("text/plain", "txt"), ("text/css", "css"), ("text/csv", "csv"),
            ("application/json", "json"), ("application/xml", "xml"), ("text/xml", "xml"), ("application/pdf", "pdf"),
            ("image/png", "png"), ("image/jpeg", "jpg"), ("image/gif", "gif"), ("image/webp", "webp"),
            ("image/svg+xml", "svg"), ("application/zip", "zip"), ("application/gzip", "gz"), ("application/x-gzip", "gz"),
            ("application/octet-stream", "bin"), ("", "bin"), ("image/jpg", "bin"),
            ("Text/HTML; charset=utf-8", "html"), ("  application/json ;x=y", "json"), ("text/plain;", "txt"),
        ]
        for (mime, ext) in table {
            XCTAssertEqual(BrowserUseManager.fileExtension(forMIME: mime), ext, mime)
        }
    }

    func testHole20_emptyLeadingPartsAreSkipped() {
        XCTAssertEqual(BrowserUseManager.fileExtension(forMIME: ";text/html"), "html")
        XCTAssertEqual(BrowserUseManager.fileExtension(forMIME: ";;image/png; q=1"), "png")
        XCTAssertEqual(BrowserUseManager.fileExtension(forMIME: ";"), "bin")
    }

    // MARK: Hole 23 — text size names in the settings tool

    func testHole23_textSizeNamesThroughTheSettingsTool() {
        ConfigRegistry.shared.registerBuiltinsIfNeeded()
        let keys = ["permissions.senkoConfig.enabled", "fontSettings.appBaseScale"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        SenkoConfigPermissionStore.shared.enabled = true
        let names = ["xSmall", "small", "default", "medium", "large", "extraLarge"]
        for (raw, name) in zip(-2...3, names) {
            UserDefaults.standard.set(raw, forKey: "fontSettings.appBaseScale")
            let out = ConfigService.read(path: "appearance.appFontSize", filter: nil, page: 0, pageSize: 0)
            XCTAssertEqual(out["value"] as? String, "\"\(name)\"", "\(out)")
        }
    }

    // MARK: Hole 26 — memory footprint

    func testHole26_footprintIsAPositiveWholeNumberOfMiB() {
        let footprint = ProcessMemory.footprintMB
        XCTAssertGreaterThan(footprint, 0)
        XCTAssertLessThan(footprint, 64 * 1024)
    }

    func testHole26_footprintMatchesTheTaskVMInfo() throws {
        guard let info = Self.taskVMInfo() else { throw XCTSkip("task_info is unavailable") }
        let expected = Int(info.phys_footprint >> 20)
        XCTAssertEqual(Double(ProcessMemory.footprintMB), Double(expected), accuracy: 8)
    }

    /// This process's `TASK_VM_INFO`, read straight from the kernel as the reference value.
    private static func taskVMInfo() -> task_vm_info_data_t? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let status = withUnsafeMutableBytes(of: &info) { bytes in
            bytes.withMemoryRebound(to: integer_t.self) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0.baseAddress, &count) }
        }
        return status == KERN_SUCCESS ? info : nil
    }

    // MARK: Hole 28 — a failed mirror request

    private final class RefusingProtocol: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost)) }
        override func stopLoading() {}
    }

    func testHole28_failedRequestReportsTheErrorText() async throws {
        let mirror = try XCTUnwrap(MirrorEntry.allMirrors.first)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusingProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let result = await MirrorSpeedTestViewModel.measure(mirror, session: session)
        XCTAssertEqual(result.mirror, mirror)
        XCTAssertNil(result.latencyMs)
        let text = result.error ?? ""
        XCTAssertFalse(text.isEmpty)
        XCTAssertFalse(text.hasPrefix("HTTP "))
        XCTAssertNotEqual(text, AppLocalized("Invalid address"))
    }

    func testHole28_errorTextIsTheErrorsLocalisedDescription() async throws {
        let mirror = try XCTUnwrap(MirrorEntry.allMirrors.first)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RefusingProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let result = await MirrorSpeedTestViewModel.measure(mirror, session: session)
        XCTAssertEqual(result.error, URLError(.cannotConnectToHost).localizedDescription)
    }

    // MARK: Hole 30 — terminal colours

    private func rgba(_ color: UIColor) -> [CGFloat] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a]
    }

    func testHole30_paletteResolution() {
        XCTAssertEqual(TerminalPalette.resolve(.default, isForeground: true), TerminalPalette.defaultForeground)
        XCTAssertEqual(TerminalPalette.resolve(.default, isForeground: false), TerminalPalette.defaultBackground)
        XCTAssertEqual(TerminalPalette.resolve(.default, isForeground: true, bold: true), TerminalPalette.defaultForeground)
        for index in UInt8(0)..<8 {
            XCTAssertEqual(TerminalPalette.resolve(.indexed(index), isForeground: true, bold: true),
                           TerminalPalette.colors[Int(index) + 8])
            XCTAssertEqual(TerminalPalette.resolve(.indexed(index), isForeground: true), TerminalPalette.colors[Int(index)])
            XCTAssertEqual(TerminalPalette.resolve(.indexed(index), isForeground: false, bold: true),
                           TerminalPalette.colors[Int(index)])
        }
        XCTAssertEqual(TerminalPalette.resolve(.indexed(9), isForeground: true, bold: true), TerminalPalette.colors[9])
        XCTAssertEqual(TerminalPalette.resolve(.indexed(200), isForeground: false), TerminalPalette.colors[200])
        let rgb = rgba(TerminalPalette.resolve(.rgb(255, 0, 51), isForeground: true))
        XCTAssertEqual(rgb[0], 1, accuracy: 0.001)
        XCTAssertEqual(rgb[1], 0, accuracy: 0.001)
        XCTAssertEqual(rgb[2], 0.2, accuracy: 0.001)
        XCTAssertEqual(rgb[3], 1, accuracy: 0.001)
    }

    // MARK: Hole 31 — conversation context equality

    func testHole31_equalityIgnoresTheMiningDetails() {
        var a = ConversationContext(lastUserMessage: "u", lastAgentReply: "r", rareTermsDigest: "d", recentExcerpts: ["e"])
        var b = a
        b.mining.scannedMessageCount = 42
        b.mining.buildMs = 9
        XCTAssertEqual(a, b)
        for change in [{ (c: inout ConversationContext) in c.lastUserMessage = "u2" },
                       { $0.lastAgentReply = nil }, { $0.rareTermsDigest = "d2" }, { $0.recentExcerpts = ["e", "f"] }] {
            var c = a
            change(&c)
            XCTAssertNotEqual(a, c)
        }
        a.lastUserMessage = nil
        b = a
        XCTAssertEqual(a, b)
    }

    // MARK: Hole 32 — typed vocabulary weight

    func testHole32_sourceWeights() {
        XCTAssertEqual(TypedVocabularySource().defaultWeight, 0.6)
        XCTAssertEqual(ConfusionDictionarySource().defaultWeight, 1.0)
        XCTAssertEqual(TypedVocabularySource().sourceIdentifier, "typed_vocabulary")
    }

    // MARK: Hole 39 — terminal key input geometry

    func testHole39_keyInputReportsNoGeometry() throws {
        let input = TerminalKeyInputView(frame: CGRect(x: 10, y: 20, width: 300, height: 40))
        let start = input.beginningOfDocument
        let range = try XCTUnwrap(input.textRange(from: start, to: input.endOfDocument))
        XCTAssertEqual(input.firstRect(for: range), .zero)
        XCTAssertEqual(input.caretRect(for: start), .zero)
        XCTAssertTrue(input.selectionRects(for: range).isEmpty)
    }
}
