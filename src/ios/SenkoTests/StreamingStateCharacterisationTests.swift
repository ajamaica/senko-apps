import XCTest
import Combine
@testable import Senko

/// Streaming text while list updates are suspended (scrolling, sheets,
/// session switches), the thinking level, auto-play audio links and small
/// helpers, compared against transcripts recorded before the view-model
/// PR 7c-2 rewrite.
@MainActor
final class StreamingStateCharacterisationTests: XCTestCase {
    private typealias G = ProviderGraph
    private var vm: AIChatViewModel!
    private var bag: Set<AnyCancellable> = []
    private var events: [String] = []
    private var reply: ChatMessage!
    private var blocks: [AssistantBlock] = []

    override func setUp() async throws {
        vm = AIChatViewModel()
        blocks = [AssistantBlock(kind: .text, content: ""), AssistantBlock(kind: .shellTool(command: "ls"), content: "out"),
                  AssistantBlock(kind: .text, content: "old")]
        reply = ChatMessage(role: .assistant, content: "", blocks: blocks)
        vm.messages = [ChatMessage(role: .user, content: "q"), reply]
        vm.scrollToBottomSignal.sink { [weak self] in self?.events.append("scroll") }.store(in: &bag)
        vm.retrySnapshotReloadSignal.sink { [weak self] in self?.events.append("snapshot") }.store(in: &bag)
        vm.blockContentFilledSignal.sink { [weak self] filled in
            guard let self else { return }
            self.events.append("filled(\(self.blocks.firstIndex { $0.id == filled.blockId } ?? -1))")
        }.store(in: &bag)
        vm.objectWillChange.sink { [weak self] in self?.events.append("publish") }.store(in: &bag)
        vm.onStreamingUIUpdatesResumed = { [weak self] in self?.events.append("resumedHook") }
        // With a cloud reply voice configured, the speech observer publishes twice on the next run-loop turn.
        // That depends on the device's voice settings, not on these tests, so it is drained here.
        try await Task.sleep(nanoseconds: 50_000_000)
        events = []
    }

    override func tearDown() async throws {
        bag.removeAll()
        vm = nil
    }

    private func state() -> String {
        let shown = blocks.map { b in
            "\(b.content.debugDescription)\(b.cachedMarkdown == nil ? "" : "+md")\(b.cachedAttributedString == nil ? "" : "+attr")"
        }
        defer { events = [] }
        return "[\(events.joined(separator: ", "))] suspended=\(vm.streamingUIUpdatesSuspended) transition=\(vm.isTransitionSuspended) blocks=\(shown)"
    }

    private func stream(_ blockIdx: Int, _ text: String, cache: Bool = false, scroll: Bool = true, msgIdx: Int = 1) {
        vm.setStreamingTextBlockContent(msgIdx: msgIdx, blockIdx: blockIdx, text: text, parsedMarkdown: nil,
                                        cacheAttributedString: cache, requestScroll: scroll)
    }

    func testStreamingWhileSuspendedAndResumed() async {
        var lines: [String] = []
        stream(0, "Hel")
        lines.append("live first text: " + state())
        stream(0, "Hello", scroll: false)
        lines.append("live, no scroll requested: " + state())
        vm.isNearBottom = false
        stream(2, "new")
        lines.append("live, not near bottom: " + state())
        vm.isNearBottom = true
        stream(5, "x")
        stream(0, "x", msgIdx: 9)
        stream(0, "x", msgIdx: -1)
        lines.append("out of range: " + state())
        vm.setStreamingUIUpdatesSuspended(true)
        lines.append("suspend: " + state())
        vm.setStreamingUIUpdatesSuspended(true)
        lines.append("suspend again: " + state())
        stream(0, "Hello wor", cache: true)
        stream(0, "Hello world")
        stream(2, "newer")
        lines.append("deferred: " + state())
        vm.needsSnapshotReloadOnResume = true
        vm.setStreamingUIUpdatesSuspended(false)
        lines.append("resume: " + state())
        vm.setStreamingUIUpdatesSuspended(false)
        lines.append("resume again: " + state())
        vm.setStreamingUIUpdatesSuspended(true)
        stream(0, "gone")
        vm.messages = [ChatMessage(role: .user, content: "q")]
        vm.isNearBottom = false
        vm.flushDeferredStreamingTextUpdateIfNeeded()
        lines.append("flush after the reply left: " + state())
        vm.flushDeferredStreamingTextUpdateIfNeeded()
        lines.append("flush with nothing deferred: " + state())
        XCTAssertEqual(lines.joined(separator: "\n"), Self.suspendedGolden, "golden suspended")
    }

    func testSessionSwitchSuspension() async {
        var lines: [String] = []
        vm.publishUnlessTransitioning()
        lines.append("publish: " + state())
        vm.setSuspendedForTransition(true)
        lines.append("transition: " + state())
        vm.publishUnlessTransitioning()
        stream(0, "while switching", cache: true)
        lines.append("publish + stream while switching: " + state())
        vm.setStreamingUIUpdatesSuspended(false)
        lines.append("scroll resume during switch: " + state())
        vm.setSuspendedForTransition(true)
        lines.append("transition again: " + state())
        vm.setSuspendedForTransition(false)
        lines.append("transition ends: " + state())
        vm.setSuspendedForTransition(false)
        lines.append("transition ends again: " + state())
        vm.invalidateAttributedStringCaches()
        lines.append("invalidate caches: " + state())
        vm.consumeDeferredSnapshotIfNeeded()
        await Task.yield()
        lines.append("consume, nothing deferred: " + state())
        vm.needsSnapshotReloadOnResume = true
        vm.consumeDeferredSnapshotIfNeeded()
        lines.append("consume deferred, same turn: " + state())
        try? await Task.sleep(nanoseconds: 100_000_000)
        lines.append("consume deferred, next turn: " + state() + " flag=\(vm.needsSnapshotReloadOnResume)")
        let empty = AssistantBlock(kind: .text, content: "")
        vm.cacheAttributedString(for: empty)
        let filled = AssistantBlock(kind: .text, content: "**bold**")
        vm.cacheAttributedString(for: filled)
        lines.append("cache empty: md=\(empty.cachedMarkdown != nil) attr=\(empty.cachedAttributedString != nil); filled: md=\(filled.cachedMarkdown != nil) attr=\(filled.cachedAttributedString?.string.debugDescription ?? "nil")")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.transitionGolden, "golden transition")
    }

    func testThinkingLevel() async {
        let fx = SharedSessionFixture()
        await SharedProviderConfigSwap.settleLaunchBootstrap()
        let apple = G.instance("Think")
        func entry(_ id: String, efforts: [String]?) -> ModelEntry {
            var model = LLMModel(id: id, displayName: id, provider: "apple")
            model.reasoningEffortValues = efforts
            model.supportsReasoning = true
            return ModelEntry(providerInstanceId: apple.id, model: model)
        }
        let sparse = entry("sparse-\(UUID().uuidString.prefix(4))", efforts: ["high", "max"])
        let plain = entry("plain-\(UUID().uuidString.prefix(4))", efforts: nil)
        let group = G.group("Think", members: [sparse], thinking: .medium)
        var swap: SharedProviderConfigSwap? = SharedProviderConfigSwap(G.config(instances: [apple], entries: [sparse, plain], groups: [group], primary: group.id))
        let store = ProviderConfigStore.shared
        var lines: [String] = []
        func line(_ label: String) {
            let stored = vm.sessionId.flatMap { store.inferenceConfig(for: $0)?.thinkingLevel }
            lines.append("\(label): current=\(vm.currentThinkingLevel) pending=\(vm.pendingThinkingLevel.map { "\($0)" } ?? "nil") stored=\(stored.map { "\($0)" } ?? "nil") [\(events.joined(separator: ", "))]")
            events = []
        }
        line("draft, group default medium")
        vm.setThinkingLevel(.ultra)
        line("draft picks ultra")
        vm.setThinkingLevel(.low)
        line("draft picks low")
        vm.setSuspendedForTransition(true)
        events = []
        vm.setThinkingLevel(.off)
        line("draft picks off while switching")
        vm.setSuspendedForTransition(false)
        events = []
        lines.append("flush without session: \(vm.flushPendingThinkingLevel())")
        let sid = await fx.makeSession(modelId: sparse.model.id, title: "think")
        vm.sessionId = sid
        lines.append("flush off: \(vm.flushPendingThinkingLevel())")
        vm.setThinkingLevel(.high)
        line("session picks high")
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: plain.id)), for: sid)
        line("bound to plain")
        vm.setThinkingLevel(.ultra)
        line("plain picks ultra")
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: sparse.id)), for: sid)
        var cfg = SessionInferenceConfig()
        cfg.thinkingLevel = .medium
        store.setInferenceConfig(cfg, for: sid)
        line("sparse with stored medium")
        cfg.thinkingLevel = .low
        store.setInferenceConfig(cfg, for: sid)
        line("sparse with stored low")
        let fresh = AIChatViewModel()
        fresh.setThinkingLevel(.high)
        fresh.sessionId = sid
        lines.append("flush high: \(fresh.flushPendingThinkingLevel()) stored=\(store.inferenceConfig(for: sid)!.thinkingLevel) pending=\(fresh.pendingThinkingLevel.map { "\($0)" } ?? "nil")")
        swap?.restore()
        swap = SharedProviderConfigSwap(G.config(instances: [], entries: []))
        let lone = AIChatViewModel()
        lone.setThinkingLevel(.ultra)
        lines.append("no model configured: current=\(lone.currentThinkingLevel) pending=\(lone.pendingThinkingLevel.map { "\($0)" } ?? "nil")")
        await fx.cleanUp()
        swap?.restore()
        XCTAssertEqual(lines.joined(separator: "\n"), Self.thinkingGolden, "golden thinking")
    }

    func testAutoPlayAudioAndHelpers() throws {
        var played: [String] = []
        let saved = AIChatViewModel.autoPlayHandler
        let savedActive = AIChatViewModel.activeSessionId
        defer { AIChatViewModel.autoPlayHandler = saved; AIChatViewModel.activeSessionId = savedActive }
        let sharedRoot = AIChatViewModel.senkoSharedPersistentDir.path, sessionsRoot = AIChatViewModel.senkoPersistentBase.path
        AIChatViewModel.autoPlayHandler = { url in
            played.append(url.isFileURL ? "file:" + url.path.replacingOccurrences(of: sharedRoot, with: "<shared>")
                .replacingOccurrences(of: sessionsRoot, with: "<sessions>") : url.absoluteString)
        }
        let fm = FileManager.default
        let tag = UUID().uuidString.prefix(6)
        let shared = AIChatViewModel.senkoSharedPersistentDir.appendingPathComponent("autoplay-\(tag)")
        try fm.createDirectory(at: shared, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: shared) }
        try Data([1]).write(to: shared.appendingPathComponent("song one.mp3"))
        let sid = "autoplay-session-\(tag)"
        let attachments = AIChatViewModel.senkoPersistentBase.appendingPathComponent(sid).appendingPathComponent("attachments")
        try fm.createDirectory(at: attachments, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: AIChatViewModel.senkoPersistentBase.appendingPathComponent(sid)) }
        try Data([1]).write(to: attachments.appendingPathComponent("clip.m4a"))
        AIChatViewModel.activeSessionId = sid
        let texts = [
            "",
            "no links here",
            "![a](https://example.com/a.mp3?auto_play=true)",
            "![a](https://example.com/a.mp3?auto_play=false)",
            "![a](https://example.com/a.MP3?x=1&AUTO_PLAY=1) and ![b](https://example.com/b.wav?auto_play=true)",
            "[link](https://example.com/a.mp3?auto_play=true)",
            "![a](https://example.com/a.mp4?auto_play=true)",
            "![a](senko://shared/autoplay-\(tag)/song%20one.mp3?auto_play=true)",
            "![a](senko://shared/autoplay-\(tag)/song%2520one.mp3?auto_play=true)",
            "![a](senko://attachments/clip.m4a?auto_play=true)",
            "![a](senko://attachments/missing.m4a?auto_play=true)",
            "![a](senko://memory/none.ogg?auto_play=true)",
        ]
        var lines: [String] = []
        for text in texts {
            played = []
            AIChatViewModel.triggerAutoPlayAudio(in: text)
            lines.append("\(text.replacingOccurrences(of: String(tag), with: "<tag>").debugDescription) -> \(played.map { $0.replacingOccurrences(of: String(tag), with: "<tag>") })")
        }
        AIChatViewModel.activeSessionId = nil
        played = []
        AIChatViewModel.triggerAutoPlayAudio(in: "![a](senko://attachments/clip.m4a?auto_play=true)")
        lines.append("no session on screen -> \(played)")
        let mimes: [[UInt8]] = [[], [0x89, 0x50, 0x4E], [0x89, 0x50, 0x4E, 0x47], [0x47, 0x49, 0x46, 0x38], [0x52, 0x49, 0x46, 0x46], [0xFF, 0xD8, 0xFF, 0xE0]]
        lines.append("mimes: " + mimes.map { AIChatViewModel.detectImageMime(Data($0)) }.joined(separator: " "))
        vm.appendSystemInfo("Note", icon: "info.circle")
        let last = vm.messages.last!
        lines.append("system info: role=\(last.role) content=\(last.content) icon=\(last.systemIcon ?? "nil") count=\(vm.messages.count)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.autoPlayGolden, "golden autoPlay")
    }

    // MARK: Goldens

    static let suspendedGolden = """
        live first text: [filled(0), scroll] suspended=false transition=false blocks=["\\"Hel\\"+md", "\\"out\\"", "\\"old\\""]
        live, no scroll requested: [] suspended=false transition=false blocks=["\\"Hello\\"+md", "\\"out\\"", "\\"old\\""]
        live, not near bottom: [publish] suspended=false transition=false blocks=["\\"Hello\\"+md", "\\"out\\"", "\\"new\\"+md"]
        out of range: [publish] suspended=false transition=false blocks=["\\"Hello\\"+md", "\\"out\\"", "\\"new\\"+md"]
        suspend: [] suspended=true transition=false blocks=["\\"Hello\\"+md", "\\"out\\"", "\\"new\\"+md"]
        suspend again: [] suspended=true transition=false blocks=["\\"Hello\\"+md", "\\"out\\"", "\\"new\\"+md"]
        deferred: [] suspended=true transition=false blocks=["\\"Hello\\"+md", "\\"out\\"", "\\"new\\"+md"]
        resume: [scroll, resumedHook, snapshot, publish] suspended=false transition=false blocks=["\\"Hello world\\"+md+attr", "\\"out\\"", "\\"newer\\"+md"]
        resume again: [] suspended=false transition=false blocks=["\\"Hello world\\"+md+attr", "\\"out\\"", "\\"newer\\"+md"]
        flush after the reply left: [publish, publish] suspended=true transition=false blocks=["\\"Hello world\\"+md+attr", "\\"out\\"", "\\"newer\\"+md"]
        flush with nothing deferred: [] suspended=true transition=false blocks=["\\"Hello world\\"+md+attr", "\\"out\\"", "\\"newer\\"+md"]
        """
    static let transitionGolden = """
        publish: [publish] suspended=false transition=false blocks=["\\"\\"", "\\"out\\"", "\\"old\\""]
        transition: [] suspended=true transition=true blocks=["\\"\\"", "\\"out\\"", "\\"old\\""]
        publish + stream while switching: [] suspended=true transition=true blocks=["\\"\\"", "\\"out\\"", "\\"old\\""]
        scroll resume during switch: [filled(0), scroll, resumedHook, publish] suspended=false transition=true blocks=["\\"while switching\\"+md+attr", "\\"out\\"", "\\"old\\""]
        transition again: [] suspended=false transition=true blocks=["\\"while switching\\"+md+attr", "\\"out\\"", "\\"old\\""]
        transition ends: [publish] suspended=false transition=false blocks=["\\"while switching\\"+md+attr", "\\"out\\"", "\\"old\\""]
        transition ends again: [] suspended=false transition=false blocks=["\\"while switching\\"+md+attr", "\\"out\\"", "\\"old\\""]
        invalidate caches: [publish] suspended=false transition=false blocks=["\\"while switching\\"+md", "\\"out\\"", "\\"old\\""]
        consume, nothing deferred: [] suspended=false transition=false blocks=["\\"while switching\\"+md", "\\"out\\"", "\\"old\\""]
        consume deferred, same turn: [] suspended=false transition=false blocks=["\\"while switching\\"+md", "\\"out\\"", "\\"old\\""]
        consume deferred, next turn: [snapshot] suspended=false transition=false blocks=["\\"while switching\\"+md", "\\"out\\"", "\\"old\\""] flag=false
        cache empty: md=false attr=false; filled: md=true attr="bold"
        """
    static let thinkingGolden = """
        draft, group default medium: current=high pending=nil stored=nil []
        draft picks ultra: current=max pending=max stored=nil [publish]
        draft picks low: current=high pending=low stored=nil [publish]
        draft picks off while switching: current=off pending=off stored=nil []
        flush without session: false
        flush off: false
        session picks high: current=high pending=off stored=high [publish]
        bound to plain: current=high pending=off stored=high []
        plain picks ultra: current=xhigh pending=off stored=xhigh [publish]
        sparse with stored medium: current=high pending=off stored=medium []
        sparse with stored low: current=high pending=off stored=low []
        flush high: true stored=high pending=nil
        no model configured: current=xhigh pending=xhigh
        """
    static let autoPlayGolden = """
        "" -> []
        "no links here" -> []
        "![a](https://example.com/a.mp3?auto_play=true)" -> ["https://example.com/a.mp3"]
        "![a](https://example.com/a.mp3?auto_play=false)" -> []
        "![a](https://example.com/a.MP3?x=1&AUTO_PLAY=1) and ![b](https://example.com/b.wav?auto_play=true)" -> ["https://example.com/a.MP3"]
        "[link](https://example.com/a.mp3?auto_play=true)" -> []
        "![a](https://example.com/a.mp4?auto_play=true)" -> []
        "![a](senko://shared/autoplay-<tag>/song%20one.mp3?auto_play=true)" -> ["file:<shared>/autoplay-<tag>/song one.mp3"]
        "![a](senko://shared/autoplay-<tag>/song%2520one.mp3?auto_play=true)" -> ["file:<shared>/autoplay-<tag>/song one.mp3"]
        "![a](senko://attachments/clip.m4a?auto_play=true)" -> ["file:<sessions>/autoplay-session-<tag>/attachments/clip.m4a"]
        "![a](senko://attachments/missing.m4a?auto_play=true)" -> []
        "![a](senko://memory/none.ogg?auto_play=true)" -> []
        no session on screen -> []
        mimes: image/jpeg image/jpeg image/png image/gif image/webp image/jpeg
        system info: role=systemInfo content=Note icon=info.circle count=3
        """
}
