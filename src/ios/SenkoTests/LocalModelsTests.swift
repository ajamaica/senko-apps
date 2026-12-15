import XCTest
@testable import Senko

final class LocalModelsTests: XCTestCase {
    func testCatalogIdsAreUniqueAndResolve() {
        let ids = LocalModelCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for spec in LocalModelCatalog.all {
            XCTAssertTrue(spec.id.hasPrefix(LocalModelCatalog.idPrefix))
            XCTAssertEqual(LocalModelCatalog.spec(for: spec.id)?.repo, spec.repo)
            XCTAssertEqual(spec.llmModel.provider, "Apple")
            XCTAssertEqual(spec.llmModel.modalityOverride, .textOnly)
        }
        XCTAssertNil(LocalModelCatalog.spec(for: "mlx-community/Qwen3-1.7B-4bit"), "Bare repo ids are not model ids")
        XCTAssertNil(LocalModelCatalog.spec(for: AppleAI.localID))
    }

    func testLocalModelsUseCompactPrompt() {
        XCTAssertTrue(AppleAI.usesCompactPrompt(AppleAI.localID))
        XCTAssertTrue(AppleAI.usesCompactPrompt(LocalModelCatalog.all[0].id))
        XCTAssertFalse(AppleAI.usesCompactPrompt(AppleAI.cloudID))
    }

    func testMissingLocalModelIsUnavailableWithGuidance() {
        let spec = LocalModelCatalog.all[0]
        guard !LocalModelFiles.isInstalled(spec) else { return }
        XCTAssertNotNil(AppleAI.unavailableReason(for: spec.id))
        XCTAssertFalse(AppleAI.models.contains { $0.id == spec.id })
        XCTAssertNotNil(AppleAI.unavailableReason(for: LocalModelCatalog.idPrefix + "unknown/model"))
    }

    func testDownloadsOnlyWeightsAndTokenizerFiles() {
        XCTAssertTrue(LocalModelDownloader.shouldDownload("model.safetensors"))
        XCTAssertTrue(LocalModelDownloader.shouldDownload("tokenizer.json"))
        XCTAssertTrue(LocalModelDownloader.shouldDownload("chat_template.jinja"))
        XCTAssertFalse(LocalModelDownloader.shouldDownload("README.md"))
        XCTAssertFalse(LocalModelDownloader.shouldDownload(".gitattributes"))
    }

    func testModelsThinkOnlyWhenTheUserTurnsThinkingOn() {
        let qwen = LocalModelCatalog.all.first { $0.repo == "mlx-community/Qwen3-4B-4bit" }!
        let llama = LocalModelCatalog.all.first { $0.repo == "mlx-community/Llama-3.2-3B-Instruct-4bit" }!
        XCTAssertFalse(LocalModelRuntime.thinks(qwen, thinkingLevel: .off), "Hidden thinking tripled the wait on a phone")
        XCTAssertTrue(LocalModelRuntime.thinks(qwen, thinkingLevel: .low))
        XCTAssertFalse(LocalModelRuntime.thinks(llama, thinkingLevel: .high))
    }

    func testCommandToolsBecomeShellCommandLines() {
        XCTAssertEqual(LocalModelRuntime.commandLine("apple-calendar", arguments: ["command": "list --today", "tool_title": "Today"]),
                       "apple-calendar list --today")
        XCTAssertEqual(LocalModelRuntime.commandLine("apple-weather", arguments: ["command": "apple-weather report"]),
                       "apple-weather report", "A command that repeats its own name is not doubled")
        XCTAssertEqual(LocalModelRuntime.commandLine("apple-reminders", arguments: ["command": "create", "title": "Bob's milk", "urgent": true]),
                       "apple-reminders create --title 'Bob'\\''s milk' --urgent", "Loose fields become quoted flags")
        XCTAssertEqual(LocalModelRuntime.commandLine("apple-location", arguments: [:]), "apple-location")
    }

    func testAMadeUpDelayIsNotObeyed() {
        let call = LocalModelRuntime.runnable(name: "shell_execute", arguments: ["command": "apple-weather report", "delay": 300, "timeout": 600, "tool_title": "Weather"])
        XCTAssertEqual(call.arguments["command"] as? String, "apple-weather report --block")
        XCTAssertNil(call.arguments["delay"])
        XCTAssertNil(call.arguments["timeout"])
        XCTAssertEqual(call.arguments["tool_title"] as? String, "Weather")
    }

    func testCommandToolsAreOfferedOnlyBesideTheShell() {
        let shell = AgentToolDefinition(name: "shell_execute", description: "", parameters: [:], required: [])
        let offered = LocalModelRuntime.offeredTools([shell])
        XCTAssertEqual(offered.first?.name, "shell_execute")
        XCTAssertTrue(offered.contains { $0.name == "apple-weather" && $0.required == ["command"] })
        XCTAssertEqual(Set(offered.map(\.name)).count, offered.count)
        XCTAssertTrue(LocalModelRuntime.offeredTools([]).isEmpty, "A model without the shell cannot run a command")
        let few = LocalModelRuntime.offeredTools([shell], only: LocalModelRuntime.appleCommandTools).map(\.name)
        XCTAssertEqual(few, ["shell_execute"] + LocalModelRuntime.appleCommandTools.filter { name in LocalModelRuntime.commandTools.contains { $0.name == name } })
        XCTAssertEqual(few.count, 6)
    }

    func testAnOnDeviceReplyLimitRaisesTheCompactLine() {
        XCTAssertEqual(ContextPolicy(contextWindow: 8_192).compactThreshold, 5_461)
        XCTAssertEqual(ContextPolicy(contextWindow: 8_192, outputCap: 1_024).compactThreshold, 6_371)
        XCTAssertEqual(ContextPolicy(contextWindow: 16_384, outputCap: 4_096).compactThreshold, ContextPolicy(contextWindow: 16_384).compactThreshold)
    }

    func testLongToolOutputIsDigestedButKeepsItsCard() {
        let block = "```weather\n{\"temp_c\":21}\n```"
        let hours = (0..<48).map { ["hour": $0, "temp_c": 16.100000000000001, "note": String(repeating: "x", count: 40)] as [String: Any] }
        let data = try! JSONSerialization.data(withJSONObject: ["data": ["hourly": hours, "weather_block": block]], options: .prettyPrinted)
        let output = String(decoding: data, as: UTF8.self)
        let digest = LocalModelRuntime.digest(output)
        XCTAssertTrue(digest.dropped, "The caller must keep the full output when rows are left out")
        XCTAssertLessThan(digest.text.count, output.count / 4)
        XCTAssertTrue(digest.text.contains("(44 more not shown)"))
        XCTAssertTrue(digest.text.contains("\"temp_c\":16.1}"), "Long decimals are rounded")
        XCTAssertEqual(LocalModelRuntime.cards(in: digest.text), [block], "Senko still draws the card from the digest")
        XCTAssertFalse(LocalModelRuntime.withoutCards(digest.text).contains("```weather"), "The model does not read the card")
        XCTAssertTrue(LocalModelRuntime.withoutCards(digest.text).contains("shown to the user as a card"))

        XCTAssertTrue(LocalModelRuntime.digest(output, keeping: 2).text.contains("(46 more not shown)"), "A smaller window keeps fewer rows")
        XCTAssertEqual(LocalModelRuntime.digest("plain text").text, "plain text")
        let short = try! JSONSerialization.data(withJSONObject: ["items": [1, 2, 3], "note": String(repeating: "y", count: 2_000)])
        XCTAssertFalse(LocalModelRuntime.digest(String(decoding: short, as: UTF8.self)).dropped, "Nothing left out, nothing to save")
    }

    private func page(titled title: String, script: String? = "let a = 1") -> String {
        "<!DOCTYPE html>\n<html>\n<head>\n<title>\(title)</title>\n</head>\n<body>\(script.map { "<script>\($0)</script>" } ?? "")</body>\n</html>"
    }

    private func write(_ id: String, _ path: String, content: String = "", failed: Bool = false) -> [AgentMessage] {
        [AgentMessage(role: .assistant, parts: [.toolUse(id: id, name: "file_write", input: ["path": path, "content": content])]),
         AgentMessage(role: .user, parts: [.toolResult(id: id, name: "file_write", content: failed ? "Error" : "Wrote", isError: failed,
                                                        imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)])]
    }

    private func saves(_ app: String, after history: [AgentMessage] = []) -> [String] {
        LocalModelRuntime.pageCalls(reply: "```html\n\(app)\n```", messages: history, declared: ["file_write"]).compactMap { $0.arguments["path"] as? String }
    }

    func testAPastedAppBecomesAFileWrite() {
        let app = page(titled: "Tip Calculator")
        let reply = "Here it is:\n\n```html\n\(app)\n```\nEnjoy."
        XCTAssertEqual(LocalModelRuntime.page(in: reply), app)
        XCTAssertNil(LocalModelRuntime.page(in: "```html\n<html><body>cut off\n```"), "An unfinished page is not saved")
        XCTAssertNil(LocalModelRuntime.page(in: "```swift\nprint(1)\n```"))

        let calls = LocalModelRuntime.pageCalls(reply: reply, messages: [], declared: ["file_write"])
        XCTAssertEqual(calls.map(\.name), ["file_write"])
        XCTAssertEqual(calls.first?.arguments["path"] as? String, "/var/senko/workspace/tip-calculator/index.html")
        XCTAssertTrue((calls.first?.arguments["content"] as? String)?.contains("name=\"viewport\"") == true)
        XCTAssertTrue(LocalModelRuntime.pageCalls(reply: reply, messages: [], declared: ["shell_execute"]).isEmpty)
        XCTAssertTrue(saves(page(titled: "Example", script: nil)).isEmpty, "A plain HTML example stays text")
    }

    func testAPastedAppNeverTouchesAnExistingApp() {
        let home = "/var/senko/workspace/tip-calculator/index.html"
        let first = LocalModelRuntime.phoneSized(page(titled: "Tip Calculator"))
        let earlier = [AgentMessage(role: .user, parts: [.text("Build a tip calculator")])] + write("1", home, content: first)
        let later = earlier + [AgentMessage(role: .user, parts: [.text("Now another one")])]

        XCTAssertEqual(saves(page(titled: "Tip Calculator", script: "let a = 2"), after: later),
                       ["/var/senko/workspace/tip-calculator-2/index.html"], "A page with an app's title is saved beside it")
        XCTAssertEqual(saves(page(titled: "Tip Calculator"), after: later),
                       ["/var/senko/workspace/tip-calculator-2/index.html"], "An exact copy asked for later is a new app too")
        XCTAssertEqual(saves(page(titled: "To-Do List"), after: later), ["/var/senko/workspace/to-do-list/index.html"])
        XCTAssertTrue(saves(page(titled: "Tip Calculator"), after: earlier).isEmpty, "The same page again in one turn saves nothing")

        let failed = [AgentMessage(role: .user, parts: [.text("Build it")])] + write("2", home, content: first, failed: true)
        XCTAssertEqual(saves(page(titled: "Tip Calculator"), after: failed), ["/var/senko/workspace/tip-calculator-2/index.html"],
                       "A page whose save failed is saved, in a folder of its own")
        let notes = write("3", "/var/senko/workspace/tip-calculator/notes.txt", content: "x")
        XCTAssertEqual(saves(page(titled: "Tip Calculator"), after: notes), ["/var/senko/workspace/tip-calculator-2/index.html"])
    }

    func testANewAppIsMarkedSoTheFileToolCannotWriteOverOne() {
        let call = LocalModelRuntime.pageCalls(reply: "```html\n\(page(titled: "Tip Calculator"))\n```", messages: [], declared: ["file_write"]).first
        XCTAssertEqual(call?.arguments[LocalModelRuntime.newAppArgument] as? Bool, true)
        XCTAssertEqual(LocalModelRuntime.sibling(of: "/var/senko/workspace/tip-calculator/index.html", number: 2),
                       "/var/senko/workspace/tip-calculator-2/index.html")
        XCTAssertEqual(LocalModelRuntime.writtenPath(in: "Wrote to /var/senko/workspace/tip-calculator-2/index.html (1372 bytes)\nsenko_url: senko://workspace/tip-calculator-2/index.html"),
                       "/var/senko/workspace/tip-calculator-2/index.html")
        XCTAssertNil(LocalModelRuntime.writtenPath(in: "Error writing /x: no"))
    }

    func testAModelCannotMarkItsOwnWriteAsANewApp() {
        let edit = LocalModelRuntime.runnable(name: "file_write", arguments: ["path": "/var/senko/workspace/tips/index.html", "content": "<html><head></head></html>",
                                                                               LocalModelRuntime.newAppArgument: true])
        XCTAssertNil(edit.arguments[LocalModelRuntime.newAppArgument], "Its edit of an app must reach that app")
        let saved = AgentMessage(role: .assistant, parts: [.toolUse(id: "1", name: "file_write", input: ["path": "/x", "content": "y", LocalModelRuntime.newAppArgument: true])])
        XCTAssertNil(LocalChatMessage.flatten([saved])[0].calls[0].function.arguments[LocalModelRuntime.newAppArgument], "The mark is not shown to the model")
    }

    func testTheAppCardOpensTheFileThatWasWritten() {
        let asked = "/var/senko/workspace/tip-calculator/index.html", written = "/var/senko/workspace/tip-calculator-2/index.html"
        let turn = [
            AgentMessage(role: .user, parts: [.text("Build a tip calculator")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "1", name: "file_write", input: ["path": asked, "content": "<html></html>"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "1", name: "file_write", content: "Wrote to \(written) (13 bytes)", isError: false,
                                                           imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)]),
        ]
        XCTAssertEqual(LocalModelRuntime.missingArtifacts(in: turn, reply: "Done."), ["```artifact\n{\"path\":\"\(written)\",\"title\":\"Tip Calculator 2\"}\n```"])
    }

    func testViewportIsAddedOnce() {
        let sized = LocalModelRuntime.phoneSized("<html><head><title>A</title></head></html>")
        XCTAssertTrue(sized.contains("<head>\n<meta name=\"viewport\""))
        XCTAssertTrue(sized.contains("color-scheme"))
        XCTAssertEqual(LocalModelRuntime.phoneSized(sized), sized)
        XCTAssertEqual(LocalModelRuntime.phoneSized("<p>no head</p>"), "<p>no head</p>")
    }

    func testAWrittenPageGetsAnAppCard() {
        let path = "/var/senko/workspace/tip-calculator/index.html"
        let turn = [
            AgentMessage(role: .user, parts: [.text("Build a tip calculator")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "1", name: "file_write", input: ["path": path, "content": "<html></html>"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "1", name: "file_write", content: "Wrote", isError: false,
                                                           imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)]),
        ]
        let cards = LocalModelRuntime.missingArtifacts(in: turn, reply: "Done.")
        XCTAssertEqual(cards, ["```artifact\n{\"path\":\"\(path)\",\"title\":\"Tip Calculator\"}\n```"])
        XCTAssertEqual(LocalModelRuntime.missingArtifacts(in: turn, reply: "```artifact\n{}\n```"), [])
        XCTAssertEqual(LocalModelRuntime.missingArtifacts(in: Array(turn.prefix(2)), reply: "Done."), [], "No card for a write that did not finish")
    }

    private func shell(_ id: String, _ command: String) -> [AgentMessage] {
        [AgentMessage(role: .assistant, parts: [.toolUse(id: id, name: "shell_execute", input: ["command": command, "tool_title": "Run"])]),
         AgentMessage(role: .user, parts: [.toolResult(id: id, name: "shell_execute", content: "{}", isError: false,
                                                        imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)])]
    }

    func testACallRepeatedBackToBackIsNotRunAgain() {
        let weather = LocalToolCall(name: "shell_execute", arguments: ["command": "apple-weather report --block"])
        let turn = [AgentMessage(role: .user, parts: [.text("Weather?")])] + shell("1", "apple-weather report --block")
        XCTAssertTrue(LocalModelRuntime.repeatsEarlierCalls([weather], in: turn))
        XCTAssertFalse(LocalModelRuntime.repeatsEarlierCalls([LocalToolCall(name: "shell_execute", arguments: ["command": "apple-weather daily"])], in: turn))
        XCTAssertFalse(LocalModelRuntime.repeatsEarlierCalls([weather], in: Array(turn.prefix(2))),
                       "A call that has no result yet may be asked again")
        XCTAssertFalse(LocalModelRuntime.repeatsEarlierCalls([], in: turn))
        XCTAssertFalse(LocalModelRuntime.repeatsEarlierCalls([weather], in: turn + [AgentMessage(role: .user, parts: [.text("And now?")])]),
                       "The user asking again is a new request")
    }

    func testAChangeIsNotMadeTwiceInOneTurn() {
        let create = LocalToolCall(name: "shell_execute", arguments: ["command": "apple-reminders create --title Milk"])
        let turn = [AgentMessage(role: .user, parts: [.text("Add milk")])]
            + shell("1", "apple-reminders create --title Milk") + shell("2", "apple-reminders list --block")
        XCTAssertTrue(LocalModelRuntime.repeatsEarlierCalls([create], in: turn), "The reminder was already saved this turn")
        let earlier = turn + [AgentMessage(role: .user, parts: [.text("Add milk again")])]
        XCTAssertFalse(LocalModelRuntime.repeatsEarlierCalls([create], in: earlier), "The user asking again is a new request")

        XCTAssertTrue(LocalModelRuntime.isRead(LocalToolCall(name: "shell_execute", arguments: ["command": "apple-calendar list --today"])))
        XCTAssertTrue(LocalModelRuntime.isRead(LocalToolCall(name: "shell_execute", arguments: ["command": "apple-weather"])))
        XCTAssertFalse(LocalModelRuntime.isRead(LocalToolCall(name: "shell_execute", arguments: ["command": "apple-alarm set --time 07:30"])))
        XCTAssertFalse(LocalModelRuntime.isRead(LocalToolCall(name: "shell_execute", arguments: ["command": "ls; rm -rf x"])))
        XCTAssertFalse(LocalModelRuntime.isRead(LocalToolCall(name: "file_write", arguments: [:])))
    }

    func testGoingBackToAPageIsNotARepeat() {
        let pageA = LocalToolCall(name: "shell_execute", arguments: ["command": "senko-browser-use navigate --url https://a.example"])
        let turn = [AgentMessage(role: .user, parts: [.text("Compare the two pages")])]
            + shell("1", "senko-browser-use navigate --url https://a.example") + shell("2", "senko-browser-use navigate --url https://b.example")
        XCTAssertFalse(LocalModelRuntime.repeatsEarlierCalls([pageA], in: turn), "Another page was opened since")
        XCTAssertTrue(LocalModelRuntime.repeatsEarlierCalls([pageA], in: Array(turn.prefix(3))), "Still on that page")
    }

    func testACallWrittenAsJSONGetsTheSameRulesAsAnyCall() {
        let written = "{\"name\":\"shell_execute\",\"arguments\":{\"command\":\"apple-weather report\",\"delay\":300}}"
        let call = LocalModelRuntime.writtenCall(in: written, declared: ["shell_execute"])
        XCTAssertEqual(call?.arguments["command"] as? String, "apple-weather report --block")
        XCTAssertNil(call?.arguments["delay"], "A made-up delay is dropped here too")
    }

    func testMemoryStatusSaysWhenOnlyTheNewestNotesAreThere() {
        XCTAssertTrue(AgentPrompt.memoryStatus(enabled: true).contains("included above"))
        let newest = AgentPrompt.memoryStatus(enabled: true, notesIncluded: false)
        XCTAssertTrue(newest.contains("Only the newest saved notes"))
        XCTAssertFalse(newest.contains("memory_get"), "That window has no tool to search notes")
        XCTAssertEqual(AgentPrompt.memoryStatus(enabled: false, notesIncluded: false), AgentPrompt.memoryStatus(enabled: false))
    }

    func testTheNewestNotesAreTheTopOfTheLog() {
        // A new note is written above the older ones.
        let log = "- newest note\n- older note\n- oldest note"
        XCTAssertEqual(MemoryText.newest(log, characters: 20), "- newest note")
        XCTAssertEqual(MemoryText.newest(log, characters: 500), log)

        // As the app writes them: a time stamp line, then the note.
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let written = MemoryText.entry("Newest: the dentist moved to Friday", at: now) + MemoryText.entry("Older note", at: now)
        XCTAssertTrue(MemoryText.newest(written, characters: 70).contains("the dentist moved to Friday"))
        XCTAssertFalse(MemoryText.newest(written, characters: 70).contains("Older note"))
        let long = MemoryText.entry(String(repeating: "word ", count: 200), at: now)
        XCTAssertTrue(MemoryText.newest(long, characters: 100).contains("word word"), "A note longer than the room is cut, not dropped")
    }

    func testNotesForAModelWithoutASearchToolDoNotNameIt() {
        XCTAssertTrue(MemoryText.recentFragment(["x"]).contains("memory_get"))
        let plain = MemoryText.recentFragment(["x"], searchable: false)
        XCTAssertFalse(plain.contains("memory_get"))
        XCTAssertTrue(plain.contains("memory_write"))
    }

    func testAReadAfterAChangeRunsAgain() {
        let list = LocalToolCall(name: "shell_execute", arguments: ["command": "apple-reminders list --block"])
        let turn = [AgentMessage(role: .user, parts: [.text("Add milk and show my list")])]
            + shell("1", "apple-reminders list --block") + shell("2", "apple-reminders create --title Milk")
        XCTAssertFalse(LocalModelRuntime.repeatsEarlierCalls([list], in: turn), "The list changed since it was read")
    }

    func testACallWrittenAsJSONIsStillACall() {
        let declared = ["shell_execute", "memory_write", "apple-weather"]
        let fenced = "```json\n{\n  \"name\": \"apple-weather\",\n  \"arguments\": {\"command\": \"report\"}\n}\n```"
        let call = LocalModelRuntime.writtenCall(in: fenced, declared: declared)
        XCTAssertEqual(call?.name, "shell_execute")
        XCTAssertEqual(call?.arguments["command"] as? String, "apple-weather report --block")
        XCTAssertEqual(LocalModelRuntime.writtenCall(in: "{\"name\":\"memory_write\",\"arguments\":{\"content\":\"x\"}}", declared: declared)?.name, "memory_write")
        XCTAssertNil(LocalModelRuntime.writtenCall(in: "{\"name\":\"rm\",\"arguments\":{}}", declared: declared), "Only tools it was offered")
        XCTAssertNil(LocalModelRuntime.writtenCall(in: "{\"name\":\"apple-weather\"}", declared: declared), "A name without arguments is not a call")
        XCTAssertNil(LocalModelRuntime.writtenCall(in: "{\"name\":\"apple-weather\",\"arguments\":[1]}", declared: declared))
        let string = LocalModelRuntime.writtenCall(in: "{\"name\":\"apple-weather\",\"arguments\":\"report\"}", declared: declared)
        XCTAssertEqual(string?.arguments["command"] as? String, "apple-weather report --block", "Arguments given as one string")
        XCTAssertNil(LocalModelRuntime.writtenCall(in: "{\"name\":\"apple-weather\",\"arguments\":\"report\"}", declared: ["apple-weather"]),
                     "A command needs the shell to run")
        XCTAssertNil(LocalModelRuntime.writtenCall(in: "Here is JSON: {\"name\":\"memory_write\",\"arguments\":{}}", declared: declared))
    }

    func testCardsAreLeftOutOfTheSizeEstimate() {
        let card = "```weather\n" + String(repeating: "x", count: 3_500) + "\n```"
        let data = try! JSONSerialization.data(withJSONObject: ["temp_c": 21, "weather_block": card])
        let result = AgentMessage(role: .user, parts: [.toolResult(id: "1", name: "shell_execute", content: String(decoding: data, as: UTF8.self), isError: false,
                                                                    imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)])
        XCTAssertEqual(LocalModelRuntime.cardTokens(in: [result]), 1_000, accuracy: 20)
        XCTAssertEqual(LocalModelRuntime.cardTokens(in: [AgentMessage(role: .user, parts: [.text("no cards")])]), 0)
    }

    func testAShownCardIsNotSentBackToTheModel() {
        let weather = "```weather\n{\"temp_c\":21,\"hourly\":[1,2,3]}\n```"
        let table = "```table\n{\"title\":\"Planets\",\"rows\":[]}\n```"
        XCTAssertEqual(LocalModelRuntime.withoutShownCards("Cloudy today.\n\n\(weather)"), "Cloudy today.", "No note is left for the model to copy")
        XCTAssertEqual(LocalModelRuntime.withoutShownCards(table), table, "A card the model wrote is its answer")
        XCTAssertEqual(LocalModelRuntime.withoutShownCards("```swift\nlet a = 1\n```"), "```swift\nlet a = 1\n```", "Code is not a card")
        let config = "```json\n{\"port\":8080}\n```"
        XCTAssertEqual(LocalModelRuntime.withoutShownCards(config), config, "JSON the model showed the user stays in the chat")

        let reply = AgentMessage(role: .assistant, parts: [.text("Cloudy.\n\n```weather\n{\"x\":\"" + String(repeating: "y", count: 3_500) + "\"}\n```")])
        XCTAssertEqual(LocalModelRuntime.cardTokens(in: [reply]), 1_000, accuracy: 20)
        XCTAssertEqual(LocalChatMessage.flatten([reply])[0].content, "Cloudy.")
    }

    func testAPlaceTheUserNeverNamedIsNotUsedForWeather() {
        func command(_ written: String, asked: String...) -> String {
            LocalModelRuntime.withoutInventedPlace(written, messages: asked.map { AgentMessage(role: .user, parts: [.text($0)]) })
        }
        XCTAssertEqual(command("apple-weather report --lat 40.71 --lng -74.0 --label \"New York\"", asked: "Can you get the weather"),
                       "apple-weather report", "An invented place gives the weather here")
        XCTAssertEqual(command("apple-weather report --lat 48.85 --lng 2.35 --label Paris", asked: "What's the weather in Paris?"),
                       "apple-weather report --lat 48.85 --lng 2.35 --label Paris")
        XCTAssertEqual(command("apple-weather report --lat 48.85 --lng 2.35 --label \"Paris, France\"", asked: "Weather in paris?", "And tomorrow?"),
                       "apple-weather report --lat 48.85 --lng 2.35 --label \"Paris, France\"", "A place named earlier in the chat still counts")
        XCTAssertEqual(command("apple-weather report --lat 48.85 --lng 2.35", asked: "Weather in Paris?"),
                       "apple-weather report --lat 48.85 --lng 2.35", "Coordinates without a label cannot be checked and are left alone")
        XCTAssertEqual(command("apple-weather report --lat 48.85 --lng 2.35", asked: "Weather at 48.85, 2.35?"),
                       "apple-weather report --lat 48.85 --lng 2.35", "Coordinates the user typed are used")
        XCTAssertEqual(command("apple-weather report --lat 48.85 --lng 2.35 --label Home", asked: "Weather at 48.85, 2.35?"),
                       "apple-weather report --lat 48.85 --lng 2.35 --label Home", "Typed coordinates stay whatever the label")
        XCTAssertEqual(command("apple-calendar list --label x", asked: "Calendar?"), "apple-calendar list --label x")
        let call = LocalModelRuntime.runnable(name: "apple-weather", arguments: ["command": "report --lat 40.71 --lng -74.0 --label NYC"],
                                              in: [AgentMessage(role: .user, parts: [.text("Weather please")])])
        XCTAssertEqual(call.arguments["command"] as? String, "apple-weather report --block")
    }

    func testThePromptStatesTodayAndTomorrow() {
        let zone = TimeZone(identifier: "America/Mexico_City")!
        let now = ISO8601DateFormatter().date(from: "2026-11-24T15:30:00Z")!
        let line = LocalModelRuntime.clockLine(now: now, zone: zone)
        XCTAssertTrue(line.contains("09:00 on Tuesday 2026-11-24"), line)
        XCTAssertTrue(line.contains("Tomorrow is Wednesday 2026-11-25"), line)
    }

    func testToolResultsStayToolMessages() {
        let history = [
            AgentMessage(role: .user, parts: [.text("Weather?")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "1", name: "shell_execute", input: ["command": "apple-weather report"])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "1", name: "shell_execute", content: "{\"weather_block\":\"```weather\\n{}\\n```\"}", isError: false,
                                                           imageData: nil, imageMimeType: nil, pageURL: nil, imageLinuxPath: nil)]),
        ]
        let flat = LocalChatMessage.flatten(history)
        XCTAssertEqual(flat.map(\.role), [.user, .assistant, .tool])
        XCTAssertEqual(flat[2].toolName, "shell_execute")
        XCTAssertTrue(flat[2].content.contains("shown to the user as a card"))
    }

    func testACachedPromptIsReusedUpToTheFirstDifference() {
        XCTAssertEqual(LocalModelEngine.sharedPrefix([1, 2, 3, 4][...], [1, 2, 9, 4]), 2)
        XCTAssertEqual(LocalModelEngine.sharedPrefix([1, 2, 3][...], [1, 2, 3, 4, 5]), 3)
        XCTAssertEqual(LocalModelEngine.sharedPrefix([][...], [1, 2]), 0)
    }

    func testReasoningIsSplitFromTheAnswerAsItStreams() {
        var splitter = LocalThinkSplitter()
        var thinking = "", answer = ""
        for chunk in ["<thi", "nk>\nCheck the ", "tool.</th", "ink>\n\nIt is ", "sunny."] {
            let delta = splitter.feed(chunk)
            thinking += delta.thinking
            answer += delta.answer
        }
        XCTAssertEqual(thinking.trimmingCharacters(in: .whitespacesAndNewlines), "Check the tool.")
        XCTAssertEqual(answer, "It is sunny.")

        var plain = LocalThinkSplitter()
        XCTAssertEqual(plain.feed("Hello").answer, "Hello")
        XCTAssertEqual(plain.feed(" there").answer, " there")
    }

    func testCardCommandsGetTheBlockFlag() {
        XCTAssertEqual(LocalModelRuntime.addingCardFlag("apple-weather"), "apple-weather report --block")
        XCTAssertEqual(LocalModelRuntime.addingCardFlag(" apple-calendar list --days 1 "), "apple-calendar list --days 1 --block")
        XCTAssertEqual(LocalModelRuntime.addingCardFlag("apple-weather report --block"), "apple-weather report --block")
        XCTAssertEqual(LocalModelRuntime.addingCardFlag("apple-weather --help"), "apple-weather --help")
        XCTAssertEqual(LocalModelRuntime.addingCardFlag("apple-reminders add --title Milk"), "apple-reminders add --title Milk")
        XCTAssertEqual(LocalModelRuntime.addingCardFlag("apple-calendar list | head"), "apple-calendar list | head")
        XCTAssertEqual(LocalModelRuntime.addingCardFlag("ls /usr/local/bin"), "ls /usr/local/bin")
    }

    func testMissingCardsComeFromThisTurnsToolResults() {
        let block = "```weather\n{\"name\":\"Mexico City\"}\n```"
        let output = #"{"ok": true, "data": {"weather_block" : "```weather\n{\"name\":\"Mexico City\"}\n```"}}"#
        XCTAssertEqual(LocalModelRuntime.cards(in: output), [block])
        let earlier = AgentMessage(role: .user, parts: [.toolResult(id: "old", name: "shell_execute", content: output.replacingOccurrences(of: "weather", with: "calendar"), isError: false)])
        let turn = [earlier,
                    AgentMessage(role: .user, parts: [.text("Whats the weather")]),
                    AgentMessage(role: .assistant, parts: [.toolUse(id: "t1", name: "shell_execute", input: [:])]),
                    AgentMessage(role: .user, parts: [.toolResult(id: "t1", name: "shell_execute", content: output, isError: false),
                                                      .toolResult(id: "t2", name: "shell_execute", content: output, isError: false)])]
        XCTAssertEqual(LocalModelRuntime.missingCards(in: turn, reply: "It is 21°C."), [block], "Only this turn's cards, once each")
        XCTAssertEqual(LocalModelRuntime.missingCards(in: turn, reply: "```weather\n{}\n```"), [], "A card the reply already shows is not repeated")
    }

    /// Tool rounds in an editor chat end with the note-only user message the
    /// request adds; the turn still starts at the user's own message.
    func testMissingCardsSkipTheEditorNoteMessage() {
        let block = "```weather\n{\"name\":\"Mexico City\"}\n```"
        let output = #"{"ok": true, "data": {"weather_block" : "```weather\n{\"name\":\"Mexico City\"}\n```"}}"#
        let turn = EditorContextNote.apply(note: "Slide 2 of 9", to: [
            AgentMessage(role: .user, parts: [.text("Whats the weather")]),
            AgentMessage(role: .assistant, parts: [.toolUse(id: "t1", name: "shell_execute", input: [:])]),
            AgentMessage(role: .user, parts: [.toolResult(id: "t1", name: "shell_execute", content: output, isError: false)]),
        ])
        XCTAssertTrue(EditorContextNote.isNoteOnly(turn[3]))
        XCTAssertEqual(LocalModelRuntime.missingCards(in: turn, reply: "It is 21°C."), [block])
    }
}
