import XCTest
@testable import Senko

/// Chat spec part B (§B.1, §B.3.3, §B.3.5, §B.5, test gaps B.13 1, 2, 8–10):
/// the tool catalogue the model sees (names, parameter keys, types, enums,
/// `required` and `propertyOrdering` are a wire contract shared with stored
/// history and Android), argument repair, preflight, the OSC open-URL marker
/// and `senko://` sub-path candidates.
@MainActor
final class ChatToolCatalogueCharacterizationTests: XCTestCase {
    private typealias G = ProviderGraph
    private var swap: SharedProviderConfigSwap?

    override func setUp() async throws {
        await SharedProviderConfigSwap.settleLaunchBootstrap()
    }

    override func tearDown() async throws {
        swap?.restore()
        swap = nil
    }

    // MARK: - Catalogue

    /// One line per tool: `name required=[…] order=[…]`, then one indented
    /// line per property in ordering order: `key:type[enum…]`.
    private func schemaSnapshot(_ tools: [AgentToolDefinition]) -> String {
        tools.map { tool in
            var lines = ["\(tool.name) required=\(tool.required) order=\(tool.propertyOrdering ?? [])"]
            let keys = tool.propertyOrdering ?? tool.parameters.keys.sorted()
            for key in keys {
                guard let p = tool.parameters[key] else { lines.append("  \(key):MISSING"); continue }
                let e = p.enumValues.map { "\($0)" } ?? ""
                lines.append("  \(key):\(p.type.rawValue)\(e)")
            }
            let extra = Set(tool.parameters.keys).subtracting(keys)
            if !extra.isEmpty { lines.append("  unordered=\(extra.sorted())") }
            return lines.joined(separator: "\n")
        }.joined(separator: "\n")
    }

    private static let fullCatalogue = """
        shell_execute required=["tool_title", "command"] order=["tool_title", "command", "timeout", "delay"]
          tool_title:string
          command:string
          timeout:integer
          delay:integer
        file_read required=["tool_title", "path"] order=["tool_title", "path", "offset", "lines", "direction", "max_length"]
          tool_title:string
          path:string
          offset:integer
          lines:integer
          direction:string
          max_length:integer
        file_write required=["tool_title", "path", "content"] order=["tool_title", "path", "content", "append", "create_dirs"]
          tool_title:string
          path:string
          content:string
          append:boolean
          create_dirs:boolean
        file_edit required=["tool_title", "path", "old_string", "new_string"] order=["tool_title", "path", "old_string", "new_string", "replace_all"]
          tool_title:string
          path:string
          old_string:string
          new_string:string
          replace_all:boolean
        browser_use required=["tool_title", "action"] order=["tool_title", "action", "tab_id", "url", "selector", "text", "coordinate_x", "coordinate_y", "direction", "amount", "scroll_count", "item_selector", "script", "user_agent", "max_depth", "keywords", "fuzzy", "cookies", "timeout", "viewport_width", "viewport_height", "reset", "full_page"]
          tool_title:string
          action:string["navigate", "screenshot", "click", "type", "get_text", "scroll", "get_page_info", "execute_js", "find_elements", "hover", "get_readable", "set_user_agent", "set_viewport", "get_backbone", "fetch", "new_tab", "close_tab", "list_tabs", "get_cookies", "set_cookies", "scroll_and_collect", "wait_for_dom_stable"]
          tab_id:integer
          url:string
          selector:string
          text:string
          coordinate_x:integer
          coordinate_y:integer
          direction:string["up", "down"]
          amount:integer
          scroll_count:integer
          item_selector:string
          script:string
          user_agent:string["desktop_safari", "mobile_safari"]
          max_depth:integer
          keywords:string
          fuzzy:boolean
          cookies:string
          timeout:integer
          viewport_width:integer
          viewport_height:integer
          reset:boolean
          full_page:boolean
        memory_write required=["tool_title", "content"] order=["tool_title", "content"]
          tool_title:string
          content:string
        memory_get required=["tool_title"] order=["tool_title", "scope", "keywords"]
          tool_title:string
          scope:string["daily", "all"]
          keywords:string
        read_image required=["tool_title", "path"] order=["tool_title", "path", "prompt"]
          tool_title:string
          path:string
          prompt:string
        """

    private func configure(primaryModality: ModelModality, visionGroup: Bool) {
        let inst = G.instance("char-tools")
        let primary = G.entry(inst, model: "char-primary-\(UUID().uuidString.prefix(6))", modality: primaryModality)
        let seeing = G.entry(inst, model: "char-vision-\(UUID().uuidString.prefix(6))", modality: .vision)
        let main = G.group("Main", members: [primary])
        let vision = G.group("Vision", members: [seeing])
        var config = G.config(instances: [inst], entries: [primary, seeing], groups: [main, vision], primary: main.id)
        if visionGroup { config.visionGroupId = vision.id }
        swap?.restore()
        swap = SharedProviderConfigSwap(config)
    }

    private func tools(memory: Bool) -> [AgentToolDefinition] {
        let vm = AIChatViewModel()
        vm.memoryEnabled = memory
        return vm.makeAgentTools()
    }

    func testFullCatalogueWithMemoryAndNativeVision() {
        configure(primaryModality: .vision, visionGroup: false)
        let catalogue = tools(memory: true)
        XCTAssertEqual(catalogue.map(\.name), ["shell_execute", "file_read", "file_write", "file_edit",
                                              "browser_use", "memory_write", "memory_get", "read_image"])
        XCTAssertEqual(schemaSnapshot(catalogue), Self.fullCatalogue)
        for tool in catalogue {
            XCTAssertEqual(tool.propertyOrdering?.first, "tool_title", tool.name)
            XCTAssertEqual(tool.required.first, "tool_title", tool.name)
        }
    }

    func testBrowserActionsComeFromTheBrowserActionEnum() {
        configure(primaryModality: .vision, visionGroup: false)
        let browser = tools(memory: true).first { $0.name == "browser_use" }
        XCTAssertEqual(browser?.parameters["action"]?.enumValues, BrowserAction.allCases.map(\.rawValue))
    }

    func testMemoryOffDropsBothMemoryTools() {
        configure(primaryModality: .vision, visionGroup: false)
        XCTAssertEqual(tools(memory: false).map(\.name),
                       ["shell_execute", "file_read", "file_write", "file_edit", "browser_use", "read_image"])
    }

    func testReadImageNeedsNativeVisionOrAVisionGroupAndDescribesWhatTheModelGets() throws {
        configure(primaryModality: .textOnly, visionGroup: false)
        XCTAssertEqual(tools(memory: true).map(\.name),
                       ["shell_execute", "file_read", "file_write", "file_edit", "browser_use", "memory_write", "memory_get"])
        XCTAssertFalse(VisionGroupResolver.isConfiguredCached, "the catalogue build refreshes the off-main mirror")

        configure(primaryModality: .textOnly, visionGroup: true)
        let viaGroup = try XCTUnwrap(tools(memory: true).first { $0.name == "read_image" })
        XCTAssertTrue(VisionGroupResolver.isConfiguredCached)

        configure(primaryModality: .vision, visionGroup: true)
        let native = try XCTUnwrap(tools(memory: true).first { $0.name == "read_image" })
        XCTAssertTrue(VisionGroupResolver.isConfiguredCached, "probed even when native vision is already true")

        XCTAssertNotEqual(viaGroup.description, native.description)
        XCTAssertNotEqual(viaGroup.parameters["prompt"]?.description, native.parameters["prompt"]?.description)
        XCTAssertEqual(schemaSnapshot([viaGroup]), schemaSnapshot([native]), "only the wording differs")
        XCTAssertTrue(native.description.contains("returned directly"), native.description)
        XCTAssertTrue(viaGroup.description.contains("cannot see images"), viaGroup.description)
        XCTAssertTrue(viaGroup.description.contains("prompt"), "the follow-up lever is named")
        XCTAssertTrue(native.parameters["path"]?.description.contains("senko://") ?? false)
    }

    /// The facts each model-facing description must convey (§B.1). Wording
    /// may change; these facts may not.
    func testDescriptionsConveyTheirContractFacts() {
        configure(primaryModality: .vision, visionGroup: false)
        let byName = Dictionary(uniqueKeysWithValues: tools(memory: true).map { ($0.name, $0) })
        func has(_ tool: String, _ needles: [String], param: String? = nil, line: UInt = #line) {
            let text = param.flatMap { byName[tool]?.parameters[$0]?.description } ?? byName[tool]?.description ?? ""
            for needle in needles {
                XCTAssertTrue(text.contains(needle), "\(tool)\(param.map { ".\($0)" } ?? "") lacks “\(needle)”", line: line)
            }
        }
        has("shell_execute", ["/bin/sh -c", "15 minutes"])
        has("shell_execute", ["900"], param: "timeout")
        has("shell_execute", ["1000"], param: "command")
        has("file_read", ["binary"])
        has("file_read", ["next_offset", "tail"], param: "offset")
        has("file_read", ["15000"], param: "max_length")
        has("file_read", ["head", "tail"], param: "direction")
        has("file_edit", ["old_string"])
        has("browser_use", ["3 tabs", "senko://", "/var/senko/offloads/env_cookies_", "0.5s", "10s"])
        has("browser_use", ["keyword"], param: nil)
        has("browser_use", ["name", "value", "http_only", "expires", "httpOnly", "expirationDate"], param: "cookies")
        has("memory_write", ["GLOBAL.md"])
        has("memory_get", ["GLOBAL.md"], param: "scope")
        for (name, tool) in byName {
            XCTAssertFalse(tool.parameters["tool_title"]?.description.isEmpty ?? true, name)
        }
    }

    // MARK: - Argument repair

    private var catalogue: [AgentToolDefinition] {
        configure(primaryModality: .vision, visionGroup: false)
        return tools(memory: true)
    }

    private func repair(_ name: String, _ args: [String: Any], raw: String? = nil,
                        tools: [AgentToolDefinition]) -> (args: [String: Any], tags: [String]) {
        let out = AIChatViewModel.repairToolArgs(name: name, args: args, rawTail: raw, tools: tools)
        return (out.args, out.repairs)
    }

    func testTruncatedRawStreamIsAutoClosed() {
        let tools = catalogue
        let shell = repair("shell_execute", [:], raw: "{\"tool_title\":\"x\",\"command\":\"ls", tools: tools)
        XCTAssertEqual(shell.args["command"] as? String, "ls")
        XCTAssertEqual(shell.args["tool_title"] as? String, "x")
        XCTAssertEqual(shell.tags, ["truncation+\"}"])

        let arrayTail = repair("shell_execute", [:], raw: "{\"a\":[1", tools: tools)
        XCTAssertEqual(arrayTail.tags.first, "truncation+]}")

        let complete = repair("shell_execute", [:], raw: "{\"tool_title\":\"t\",\"command\":\"pwd\"}", tools: tools)
        XCTAssertEqual(complete.tags.first, "truncation+noop")
        XCTAssertEqual(complete.args["command"] as? String, "pwd")
    }

    func testRequiredScalarsAreCoercedToStrings() {
        let tools = catalogue
        let number = repair("shell_execute", ["tool_title": "t", "command": 123], tools: tools)
        XCTAssertEqual(number.args["command"] as? String, "123")
        XCTAssertEqual(number.tags, ["type-coerce:command"])

        let bool = repair("shell_execute", ["tool_title": "t", "command": true], tools: tools)
        XCTAssertEqual(bool.args["command"] as? String, "true", "a CF boolean must not render as 1")

        let null = repair("shell_execute", ["tool_title": "t", "command": NSNull()], tools: tools)
        XCTAssertNil(null.args["command"])
        XCTAssertTrue(null.tags.contains("null-strip:command"), "\(null.tags)")
    }

    func testNearMissKeysAreRenamedInSortedOrderWithoutStealingSchemaKeys() {
        let tools = catalogue
        let typo = repair("shell_execute", ["tool_title": "t", "comand": "ls"], tools: tools)
        XCTAssertEqual(typo.args["command"] as? String, "ls")
        XCTAssertNil(typo.args["comand"])
        XCTAssertEqual(typo.tags, ["fuzzy:comand->command"])

        let two = repair("shell_execute", ["tool_title": "t", "comand": "b", "cmmand": "a"], tools: tools)
        XCTAssertEqual(two.args["command"] as? String, "a", "cmmand sorts first")
        XCTAssertEqual(two.tags, ["fuzzy:cmmand->command"])

        // `path` is missing; `paths` is close but `text`-like schema keys are never taken.
        let sibling = repair("file_write", ["tool_title": "t", "content": "x", "path ": "/a"], tools: tools)
        XCTAssertEqual(sibling.args["path"] as? String, "/a")
        let noSteal = repair("file_edit", ["tool_title": "t", "path": "/a", "old_string": "x", "replace_all": true],
                             tools: tools)
        XCTAssertNil(noSteal.args["new_string"], "replace_all is a schema property and is never renamed")
    }

    func testUnknownToolAndHealthyArgsAreUntouched() {
        let tools = catalogue
        XCTAssertEqual(repair("nope", ["x": 1], raw: "{", tools: tools).tags, [])
        XCTAssertEqual(repair("shell_execute", ["tool_title": "t", "command": "ls"], tools: tools).tags, [])
    }

    // MARK: - Preflight

    func testPreflightMessages() {
        let tools = catalogue
        XCTAssertNil(AIChatViewModel.preflightValidateToolCall(name: "nope", args: [:], tools: tools))
        XCTAssertEqual(AIChatViewModel.preflightValidateToolCall(name: "file_write", args: [:], tools: tools),
                       "Tool 'file_write' was called with empty arguments {} but requires: path, content.")
        XCTAssertEqual(AIChatViewModel.preflightValidateToolCall(name: "file_write", args: ["tool_title": "t", "path": ""], tools: tools),
                       "Tool 'file_write' is missing required parameter(s): path, content.")
        XCTAssertNil(AIChatViewModel.preflightValidateToolCall(name: "file_edit",
                                                               args: ["path": "/a", "old_string": "x", "new_string": ""], tools: tools),
                     "file_edit may delete with an empty new_string")
        XCTAssertNil(AIChatViewModel.preflightValidateToolCall(name: "shell_execute", args: ["command": "  "], tools: tools),
                     "whitespace passes preflight; tool_title is never enforced")
        XCTAssertEqual(AIChatViewModel.preflightValidateToolCall(name: "shell_execute", args: ["command": NSNull()], tools: tools),
                       "Tool 'shell_execute' is missing required parameter(s): command.")
    }

    // MARK: - OSC open-URL marker

    func testOpenURLMarkerExtraction() {
        let bel = SenkoURLMarker.extract(from: "a\u{1B}]1337;SenkoOpenURL=https://x.y/\u{07}b")
        XCTAssertEqual(bel.cleaned, "ab")
        XCTAssertEqual(bel.urls, ["https://x.y/"])

        let st = SenkoURLMarker.extract(from: "a\u{1B}]1337;SenkoOpenURL=https://x.y/\u{1B}\\b")
        XCTAssertEqual(st.cleaned, "ab")
        XCTAssertEqual(st.urls, ["https://x.y/"])

        let two = SenkoURLMarker.extract(from: "\u{1B}]1337;SenkoOpenURL=senko://workspace/a.html\u{07}mid\u{1B}]1337;SenkoOpenURL=http://b\u{07}")
        XCTAssertEqual(two.cleaned, "mid")
        XCTAssertEqual(two.urls, ["senko://workspace/a.html", "http://b"])

        let ftp = SenkoURLMarker.extract(from: "\u{1B}]1337;SenkoOpenURL=ftp://x/\u{07}")
        XCTAssertEqual(ftp.urls, ["ftp://x/"], "the parser captures it")
        XCTAssertFalse(SenkoOpenURLBroker.isSupportedScheme(URL(string: ftp.urls[0])?.scheme), "but it is not offered")

        let plain = "no marker \u{1B}]0;title\u{07}"
        XCTAssertEqual(SenkoURLMarker.extract(from: plain).cleaned, plain)
        XCTAssertEqual(SenkoURLMarker.extract(from: plain).urls, [])
    }

    func testBrokerSchemesAndOfferConsume() {
        for s in ["http", "HTTPS", "about", "Senko"] { XCTAssertTrue(SenkoOpenURLBroker.isSupportedScheme(s), s) }
        for s in ["ftp", "file", "mailto", ""] { XCTAssertFalse(SenkoOpenURLBroker.isSupportedScheme(s), s) }
        XCTAssertFalse(SenkoOpenURLBroker.isSupportedScheme(nil))
        XCTAssertTrue(SenkoOpenURLBroker.isWebScheme("https"))
        XCTAssertTrue(SenkoOpenURLBroker.isWebScheme("about"))
        XCTAssertFalse(SenkoOpenURLBroker.isWebScheme("senko"))

        let broker = SenkoOpenURLBroker.shared
        let saved = broker.pendingURL
        defer { broker.pendingURL = saved }
        broker.offer(URL(string: "https://example.com")!)
        XCTAssertEqual(broker.pendingURL?.absoluteString, "https://example.com")
        broker.consume()
        XCTAssertNil(broker.pendingURL)
    }

    // MARK: - senko:// sub-path candidates

    func testSubPathCandidates() throws {
        func candidates(_ s: String) throws -> [String] {
            SenkoURLPathDecoding.subPathCandidates(for: try XCTUnwrap(URL(string: s)))
        }
        // Candidates are paths below the host (the host names the folder).
        XCTAssertEqual(try candidates("senko://workspace/%E6%96%87.txt"), ["文.txt"])
        XCTAssertEqual(try candidates("senko://workspace/%25E6%2596%2587.txt"), ["%E6%96%87.txt", "文.txt"])
        XCTAssertEqual(try candidates("senko://attachments/100%25.txt"), ["100%.txt"],
                       "a literal % that does not decode again yields one candidate")
        XCTAssertEqual(try candidates("senko://attachments/my%2520file.png"), ["my%20file.png", "my file.png"])
        XCTAssertEqual(try candidates("senko://workspace/sub/dir/a.txt"), ["sub/dir/a.txt"])
    }

    // MARK: - Title eligibility

    func testTitleEligibilityExcludesNonTextModels() {
        let inst = G.instance("char-title")
        func eligible(_ id: String, _ modality: ModelModality? = nil) -> Bool {
            AIChatViewModel.isTitleEligible(G.entry(inst, model: id, modality: modality))
        }
        XCTAssertTrue(eligible("gpt-4o"))
        for id in ["tts-1", "text-embedding-3", "whisper-1", "gpt-image-1", "veo-video", "qwen-voiceclone", "x-voicedesign", "embed-v3"] {
            XCTAssertFalse(eligible(id), id)
        }
        XCTAssertFalse(eligible("plain-model", [.textInput, .imageOutput]), "no text output")
    }
}
