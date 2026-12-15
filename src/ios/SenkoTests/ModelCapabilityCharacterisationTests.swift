import XCTest
@testable import Senko

/// What the chat reports about the current model (reasoning toggle,
/// thinking info, output cap, context window, token stats), compared
/// against transcripts recorded before the view-model PR 7b rewrite.
@MainActor
final class ModelCapabilityCharacterisationTests: XCTestCase {
    private typealias G = ProviderGraph
    private let fx = SharedSessionFixture()
    private var swap: SharedProviderConfigSwap?

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
    }

    override func tearDown() async throws {
        await fx.cleanUp()
        swap?.restore()
        swap = nil
    }

    private func instance(_ type: ProviderType, base: String? = nil) -> ProviderInstance {
        var instance = G.instance("\(type.rawValue)-\(base ?? "none")", type: type)
        instance.customBaseURL = base
        return instance
    }

    private func entry(_ instance: ProviderInstance, _ id: String, reasoning: Bool? = nil, maxOutput: Int? = nil,
                       context: Int? = nil, efforts: [String]? = nil) -> ModelEntry {
        var model = LLMModel(id: id, displayName: "Display \(id)", provider: instance.providerType.rawValue)
        model.supportsReasoning = reasoning
        model.maxOutputTokens = maxOutput
        model.contextWindow = context
        model.reasoningEffortValues = efforts
        return ModelEntry(providerInstanceId: instance.id, model: model)
    }

    func testReasoningToggleRule() {
        var lines: [String] = []
        var instances: [ProviderInstance] = []
        var entries: [(String, ModelEntry)] = []
        for type in ProviderType.allCases {
            for base in [nil, "", "http://localhost:11434"] {
                let inst = instance(type, base: base)
                instances.append(inst)
                for reasoning in [true, false, nil] as [Bool?] {
                    entries.append(("\(type.rawValue) base=\(base.debugDescription) reasoning=\(reasoning.debugDescription)",
                                    G.entry(inst, model: "m-\(UUID().uuidString.prefix(6))", reasoning: reasoning)))
                }
            }
        }
        let orphan = ModelEntry(providerInstanceId: "missing", model: LLMModel(id: "orphan", displayName: "o", provider: "openAI"))
        var falseModel = LLMModel(id: "orphan", displayName: "o", provider: "openAI")
        falseModel.supportsReasoning = false
        let orphanFalse = ModelEntry(providerInstanceId: "missing", model: falseModel)
        swap = SharedProviderConfigSwap(G.config(instances: instances, entries: entries.map(\.1)))
        for (label, entry) in entries {
            lines.append("\(label) -> \(AIChatViewModel.entryAllowsReasoning(entry, store: .shared))")
        }
        lines.append("orphan nil -> \(AIChatViewModel.entryAllowsReasoning(orphan, store: .shared))")
        lines.append("orphan false -> \(AIChatViewModel.entryAllowsReasoning(orphanFalse, store: .shared))")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.reasoningGolden, "golden reasoning")
    }

    func testThinkingInfoAndOutputCap() async {
        let models: [(ProviderType, String, String?)] = [
            (.anthropic, "claude-sonnet-4-5", nil), (.gemini, "gemini-2.5-pro", nil), (.openAI, "gpt-5", nil),
            (.openAI, "o3", "http://local"), (.openAIResponses, "gpt-5-mini", nil), (.openRouter, "openai/gpt-5", nil),
            (.xAI, "grok-4", nil), (.kimiCode, "kimi-k2", nil), (.apple, "apple-on-device", nil),
            (.antigravity, "claude-opus-4", nil), (.antigravity, "gemini-3-pro", nil), (.unsupported, "x", nil),
        ]
        var instances: [ProviderInstance] = []
        var entries: [ModelEntry] = []
        for (type, model, base) in models {
            let inst = instance(type, base: base)
            instances.append(inst)
            entries.append(entry(inst, model, reasoning: type == .openAI && base == nil ? false : nil, maxOutput: 8192))
        }
        let staleGroup = G.group("Stale", members: [entries[0], entries[1]])
        swap = SharedProviderConfigSwap(G.config(instances: instances, entries: entries, groups: [staleGroup]))
        let store = ProviderConfigStore.shared
        var lines: [String] = []
        let vm = AIChatViewModel()
        lines.append("no session: info=\(describe(vm.currentModelThinkingInfo)) max=\(vm.currentModelMaxOutputTokens.debugDescription)")
        for (i, entry) in entries.enumerated() {
            let sid = await fx.makeSession(modelId: entry.model.id, title: "caps")
            vm.sessionId = sid
            lines.append("\(models[i].0.rawValue)/\(models[i].1) unbound: info=\(describe(vm.currentModelThinkingInfo))")
            store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: entry.id)), for: sid)
            for level in [ThinkingLevel.off, .low, .high, .max] {
                var cfg = SessionInferenceConfig()
                cfg.thinkingLevel = level
                store.setInferenceConfig(cfg, for: sid)
                lines.append("\(models[i].0.rawValue)/\(models[i].1) \(level): info=\(describe(vm.currentModelThinkingInfo)) max=\(vm.currentModelMaxOutputTokens.debugDescription)")
            }
        }
        let sid = await fx.makeSession(modelId: entries[0].model.id, title: "caps")
        vm.sessionId = sid
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .group(groupId: staleGroup.id, resolvedEntryId: "gone")), for: sid)
        lines.append("stale group: info=\(describe(vm.currentModelThinkingInfo)) max=\(vm.currentModelMaxOutputTokens.debugDescription)")
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .group(groupId: staleGroup.id, resolvedEntryId: entries[1].id)), for: sid)
        lines.append("resolved group: info=\(describe(vm.currentModelThinkingInfo)) max=\(vm.currentModelMaxOutputTokens.debugDescription)")
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: "gone")), for: sid)
        lines.append("missing entry: info=\(describe(vm.currentModelThinkingInfo)) max=\(vm.currentModelMaxOutputTokens.debugDescription)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.thinkingGolden, "golden thinking")
    }

    private func describe(_ info: (supported: Bool, enabled: Bool, level: String)?) -> String {
        info.map { "\($0.supported)/\($0.enabled)/\($0.level)" } ?? "nil"
    }

    func testToggleLevelsAndWindow() async {
        let apple = instance(.apple)
        let off = instance(.anthropic)
        let tiers = entry(apple, "tiered-\(UUID().uuidString.prefix(4))", reasoning: true, context: 123_000, efforts: ["low", "high", "max"])
        let none = entry(off, "plain-\(UUID().uuidString.prefix(4))", reasoning: false, context: 50_000)
        var group = G.group("Caps", members: [tiers, none])
        group.contextLimitTokens = 64_000
        swap = SharedProviderConfigSwap(G.config(instances: [apple, off], entries: [tiers, none], groups: [group], primary: group.id))
        let store = ProviderConfigStore.shared
        var lines: [String] = []
        let vm = AIChatViewModel()
        func line(_ label: String) {
            lines.append("\(label): reasoning=\(vm.currentModelSupportsReasoning) levels=\(vm.availableThinkingLevels.map(\.rawValue)) window=\(vm.currentModelContextWindow.debugDescription)")
        }
        line("draft, default group")
        let sid = await fx.makeSession(modelId: tiers.model.id, title: "caps")
        vm.sessionId = sid
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: none.id)), for: sid)
        line("bound plain")
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .directEntry(modelEntryId: tiers.id)), for: sid)
        line("bound tiered")
        store.setBinding(SessionModelBinding(sessionId: sid, primarySource: .group(groupId: group.id, resolvedEntryId: none.id)), for: sid)
        line("bound group resolved plain")
        swap?.restore()
        swap = SharedProviderConfigSwap(G.config(instances: [], entries: []))
        let empty = AIChatViewModel()
        lines.append("nothing configured: reasoning=\(empty.currentModelSupportsReasoning) levels=\(empty.availableThinkingLevels.map(\.rawValue)) window=\(empty.currentModelContextWindow.debugDescription)")
        empty.setThinkingLevel(.high)
        lines.append("nothing configured, pending high: reasoning=\(empty.currentModelSupportsReasoning)")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.togglesGolden, "golden toggles")
    }

    func testSessionTokenStats() {
        let vm = AIChatViewModel()
        var lines: [String] = []
        func line(_ label: String) {
            let s = vm.sessionTokenStats
            lines.append("\(label): in=\(s.input) out=\(s.output) read=\(s.cacheRead) write=\(s.cacheWrite) context=\(s.context) loops=\(s.loopCount) tps=\(vm.sessionOutputTokensPerSecond)")
        }
        line("empty")
        vm.sessionInputTokens = 100
        vm.sessionOutputTokens = 40
        vm.sessionCacheReadTokens = 7
        vm.sessionCacheWriteTokens = 3
        vm.sessionStreamOutputTokens = 90
        vm.sessionStreamDuration = 4
        let first = ChatMessage(role: .assistant, content: "", blocks: [
            AssistantBlock(kind: .text, content: "a"), AssistantBlock(kind: .shellTool(command: "ls"), content: ""),
            AssistantBlock(kind: .thinking, content: "t"), AssistantBlock(kind: .info, content: "i"),
        ])
        var usage = TokenUsage()
        usage.latestContextTokens = 900
        first.usage = usage
        let second = ChatMessage(role: .assistant, content: "")
        var zero = TokenUsage()
        zero.latestContextTokens = 0
        second.usage = zero
        let third = ChatMessage(role: .assistant, content: "")
        vm.messages = [ChatMessage(role: .user, content: "q"), first, second, third]
        line("three replies")
        vm.messages = [ChatMessage(role: .assistant, content: "", blocks: (0..<5).map { _ in AssistantBlock(kind: .fileReadTool(path: "/a"), content: "") })]
        line("tools outnumber replies")
        XCTAssertEqual(lines.joined(separator: "\n"), Self.statsGolden, "golden stats")
    }

    // MARK: Goldens

    static let reasoningGolden = """
        apple base=nil reasoning=Optional(true) -> true
        apple base=nil reasoning=Optional(false) -> false
        apple base=nil reasoning=nil -> true
        apple base=Optional("") reasoning=Optional(true) -> true
        apple base=Optional("") reasoning=Optional(false) -> false
        apple base=Optional("") reasoning=nil -> true
        apple base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        apple base=Optional("http://localhost:11434") reasoning=Optional(false) -> false
        apple base=Optional("http://localhost:11434") reasoning=nil -> true
        openAI base=nil reasoning=Optional(true) -> true
        openAI base=nil reasoning=Optional(false) -> false
        openAI base=nil reasoning=nil -> true
        openAI base=Optional("") reasoning=Optional(true) -> true
        openAI base=Optional("") reasoning=Optional(false) -> false
        openAI base=Optional("") reasoning=nil -> true
        openAI base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        openAI base=Optional("http://localhost:11434") reasoning=Optional(false) -> true
        openAI base=Optional("http://localhost:11434") reasoning=nil -> true
        anthropic base=nil reasoning=Optional(true) -> true
        anthropic base=nil reasoning=Optional(false) -> false
        anthropic base=nil reasoning=nil -> true
        anthropic base=Optional("") reasoning=Optional(true) -> true
        anthropic base=Optional("") reasoning=Optional(false) -> false
        anthropic base=Optional("") reasoning=nil -> true
        anthropic base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        anthropic base=Optional("http://localhost:11434") reasoning=Optional(false) -> false
        anthropic base=Optional("http://localhost:11434") reasoning=nil -> true
        gemini base=nil reasoning=Optional(true) -> true
        gemini base=nil reasoning=Optional(false) -> false
        gemini base=nil reasoning=nil -> true
        gemini base=Optional("") reasoning=Optional(true) -> true
        gemini base=Optional("") reasoning=Optional(false) -> false
        gemini base=Optional("") reasoning=nil -> true
        gemini base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        gemini base=Optional("http://localhost:11434") reasoning=Optional(false) -> false
        gemini base=Optional("http://localhost:11434") reasoning=nil -> true
        antigravity base=nil reasoning=Optional(true) -> true
        antigravity base=nil reasoning=Optional(false) -> false
        antigravity base=nil reasoning=nil -> true
        antigravity base=Optional("") reasoning=Optional(true) -> true
        antigravity base=Optional("") reasoning=Optional(false) -> false
        antigravity base=Optional("") reasoning=nil -> true
        antigravity base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        antigravity base=Optional("http://localhost:11434") reasoning=Optional(false) -> false
        antigravity base=Optional("http://localhost:11434") reasoning=nil -> true
        openRouter base=nil reasoning=Optional(true) -> true
        openRouter base=nil reasoning=Optional(false) -> true
        openRouter base=nil reasoning=nil -> true
        openRouter base=Optional("") reasoning=Optional(true) -> true
        openRouter base=Optional("") reasoning=Optional(false) -> true
        openRouter base=Optional("") reasoning=nil -> true
        openRouter base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        openRouter base=Optional("http://localhost:11434") reasoning=Optional(false) -> true
        openRouter base=Optional("http://localhost:11434") reasoning=nil -> true
        openAIResponses base=nil reasoning=Optional(true) -> true
        openAIResponses base=nil reasoning=Optional(false) -> false
        openAIResponses base=nil reasoning=nil -> true
        openAIResponses base=Optional("") reasoning=Optional(true) -> true
        openAIResponses base=Optional("") reasoning=Optional(false) -> false
        openAIResponses base=Optional("") reasoning=nil -> true
        openAIResponses base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        openAIResponses base=Optional("http://localhost:11434") reasoning=Optional(false) -> true
        openAIResponses base=Optional("http://localhost:11434") reasoning=nil -> true
        xAI base=nil reasoning=Optional(true) -> true
        xAI base=nil reasoning=Optional(false) -> true
        xAI base=nil reasoning=nil -> true
        xAI base=Optional("") reasoning=Optional(true) -> true
        xAI base=Optional("") reasoning=Optional(false) -> true
        xAI base=Optional("") reasoning=nil -> true
        xAI base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        xAI base=Optional("http://localhost:11434") reasoning=Optional(false) -> true
        xAI base=Optional("http://localhost:11434") reasoning=nil -> true
        kimiCode base=nil reasoning=Optional(true) -> true
        kimiCode base=nil reasoning=Optional(false) -> true
        kimiCode base=nil reasoning=nil -> true
        kimiCode base=Optional("") reasoning=Optional(true) -> true
        kimiCode base=Optional("") reasoning=Optional(false) -> true
        kimiCode base=Optional("") reasoning=nil -> true
        kimiCode base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        kimiCode base=Optional("http://localhost:11434") reasoning=Optional(false) -> true
        kimiCode base=Optional("http://localhost:11434") reasoning=nil -> true
        unsupported base=nil reasoning=Optional(true) -> true
        unsupported base=nil reasoning=Optional(false) -> false
        unsupported base=nil reasoning=nil -> true
        unsupported base=Optional("") reasoning=Optional(true) -> true
        unsupported base=Optional("") reasoning=Optional(false) -> false
        unsupported base=Optional("") reasoning=nil -> true
        unsupported base=Optional("http://localhost:11434") reasoning=Optional(true) -> true
        unsupported base=Optional("http://localhost:11434") reasoning=Optional(false) -> false
        unsupported base=Optional("http://localhost:11434") reasoning=nil -> true
        orphan nil -> true
        orphan false -> false
        """
    static let thinkingGolden = """
        no session: info=nil max=nil
        anthropic/claude-sonnet-4-5 unbound: info=nil
        anthropic/claude-sonnet-4-5 off: info=true/false/— max=Optional(8192)
        anthropic/claude-sonnet-4-5 low: info=true/true/budget: 0 max=Optional(8192)
        anthropic/claude-sonnet-4-5 high: info=true/true/budget: 0 max=Optional(8192)
        anthropic/claude-sonnet-4-5 max: info=true/true/budget: 0 max=Optional(8192)
        gemini/gemini-2.5-pro unbound: info=nil
        gemini/gemini-2.5-pro off: info=true/false/— max=Optional(8192)
        gemini/gemini-2.5-pro low: info=true/true/Low max=Optional(8192)
        gemini/gemini-2.5-pro high: info=true/true/High max=Optional(8192)
        gemini/gemini-2.5-pro max: info=true/true/Max max=Optional(8192)
        openAI/gpt-5 unbound: info=nil
        openAI/gpt-5 off: info=false/false/— max=Optional(8192)
        openAI/gpt-5 low: info=false/true/— max=Optional(8192)
        openAI/gpt-5 high: info=false/true/— max=Optional(8192)
        openAI/gpt-5 max: info=false/true/— max=Optional(8192)
        openAI/o3 unbound: info=nil
        openAI/o3 off: info=true/false/— max=Optional(8192)
        openAI/o3 low: info=true/true/— max=Optional(8192)
        openAI/o3 high: info=true/true/— max=Optional(8192)
        openAI/o3 max: info=true/true/— max=Optional(8192)
        openAIResponses/gpt-5-mini unbound: info=nil
        openAIResponses/gpt-5-mini off: info=true/false/— max=Optional(8192)
        openAIResponses/gpt-5-mini low: info=true/true/— max=Optional(8192)
        openAIResponses/gpt-5-mini high: info=true/true/— max=Optional(8192)
        openAIResponses/gpt-5-mini max: info=true/true/— max=Optional(8192)
        openRouter/openai/gpt-5 unbound: info=nil
        openRouter/openai/gpt-5 off: info=true/false/— max=Optional(8192)
        openRouter/openai/gpt-5 low: info=true/true/— max=Optional(8192)
        openRouter/openai/gpt-5 high: info=true/true/— max=Optional(8192)
        openRouter/openai/gpt-5 max: info=true/true/— max=Optional(8192)
        xAI/grok-4 unbound: info=nil
        xAI/grok-4 off: info=true/false/— max=Optional(8192)
        xAI/grok-4 low: info=true/true/— max=Optional(8192)
        xAI/grok-4 high: info=true/true/— max=Optional(8192)
        xAI/grok-4 max: info=true/true/— max=Optional(8192)
        kimiCode/kimi-k2 unbound: info=nil
        kimiCode/kimi-k2 off: info=true/false/— max=Optional(8192)
        kimiCode/kimi-k2 low: info=true/true/— max=Optional(8192)
        kimiCode/kimi-k2 high: info=true/true/— max=Optional(8192)
        kimiCode/kimi-k2 max: info=true/true/— max=Optional(8192)
        apple/apple-on-device unbound: info=nil
        apple/apple-on-device off: info=true/false/— max=Optional(8192)
        apple/apple-on-device low: info=true/true/— max=Optional(8192)
        apple/apple-on-device high: info=true/true/— max=Optional(8192)
        apple/apple-on-device max: info=true/true/— max=Optional(8192)
        antigravity/claude-opus-4 unbound: info=nil
        antigravity/claude-opus-4 off: info=true/false/— max=Optional(8192)
        antigravity/claude-opus-4 low: info=true/true/budget: 0 max=Optional(8192)
        antigravity/claude-opus-4 high: info=true/true/budget: 0 max=Optional(8192)
        antigravity/claude-opus-4 max: info=true/true/budget: 0 max=Optional(8192)
        antigravity/gemini-3-pro unbound: info=nil
        antigravity/gemini-3-pro off: info=true/false/— max=Optional(8192)
        antigravity/gemini-3-pro low: info=true/true/Low max=Optional(8192)
        antigravity/gemini-3-pro high: info=true/true/High max=Optional(8192)
        antigravity/gemini-3-pro max: info=true/true/Max max=Optional(8192)
        unsupported/x unbound: info=nil
        unsupported/x off: info=true/false/— max=Optional(8192)
        unsupported/x low: info=true/true/— max=Optional(8192)
        unsupported/x high: info=true/true/— max=Optional(8192)
        unsupported/x max: info=true/true/— max=Optional(8192)
        stale group: info=true/false/— max=nil
        resolved group: info=true/false/— max=Optional(8192)
        missing entry: info=nil max=nil
        """
    static let togglesGolden = """
        draft, default group: reasoning=true levels=["low", "high", "max"] window=Optional(123000)
        bound plain: reasoning=false levels=[] window=Optional(50000)
        bound tiered: reasoning=true levels=["low", "high", "max"] window=Optional(123000)
        bound group resolved plain: reasoning=true levels=["low", "high", "max"] window=Optional(64000)
        nothing configured: reasoning=false levels=["low", "medium", "high", "xhigh"] window=nil
        nothing configured, pending high: reasoning=true
        """
    static let statsGolden = """
        empty: in=0 out=0 read=0 write=0 context=0 loops=0 tps=0.0
        three replies: in=100 out=40 read=7 write=3 context=900 loops=3 tps=22.5
        tools outnumber replies: in=100 out=40 read=7 write=3 context=0 loops=5 tps=22.5
        """
}
