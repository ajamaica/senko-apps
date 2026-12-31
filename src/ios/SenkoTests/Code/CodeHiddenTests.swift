import CryptoKit
import XCTest
@testable import Senko

/// With `CodeFeature` off the public build is exactly today's: no `senko-code` tool, permission row, prompt line or card
/// renderer. With it on, each of the four appears once, and they come and go together (Phase 3 Task 9).
@MainActor
final class CodeHiddenTests: XCTestCase {
    /// Today's tool names, in registration order.
    private let toolsToday = [
        "apple-clipboard", "apple-healthkit", "apple-photos", "apple-bluetooth", "apple-homekit", "apple-vision", "apple-open",
        "apple-alarm", "apple-maps", "apple-media", "apple-nlp", "apple-notification", "apple-speech", "senko-model-use",
        "senko-debug", "senko-config", "senko-sessions-cli", "apple-speak", "ffmpeg", "senko-browser-use", "apple-player",
        "apple-location", "apple-weather", "apple-device", "senko-docs", "senko-images", "senko-sheets", "senko-wait",
        "senko-videos", "senko-slides", "apple-calendar", "apple-reminders", "apple-contacts", "apple-nfc", "apple-sensors",
        "senko-publish", "senko-cards",
    ]

    /// Today's permission rows (name only; the characterization test pins the rest).
    private let rowsToday = [
        "apple-healthkit", "apple-calendar", "apple-reminders", "apple-contacts", "apple-photos", "apple-location",
        "apple-homekit", "apple-clipboard", "senko-docs", "senko-sheets", "senko-slides", "senko-videos", "senko-images",
        "senko-browser-script", "apple-sensors", "apple-speak", "apple-speech", "apple-player", "apple-media", "apple-device", "apple-notification",
        "apple-alarm", "apple-open", "apple-maps", "apple-weather", "apple-nlp", "apple-vision",
    ]

    /// Today's card languages, in order.
    private let renderersToday = [
        "map", "choices", "chart", "weather", "agenda", "checklist", "health", "track", "home", "document", "spreadsheet",
        "image-project", "slide-project", "countdown", "contact", "table", "recipe", "clock", "artifact", "receipt", "checkout",
        "score", "stock", "trip", "sense",
    ]

    /// SHA-256 of today's "Native Apple framework tools" section of the full prompt (9,254 characters).
    private let appleSectionToday = "75a804b88156d75bf2e396eba39ef89183246a1a81461a6baa865d440587cf9f"

    /// Today's apps line of the compact (downloaded model) prompt.
    private let appsLineToday = "Senko apps are commands for shell_execute: senko-docs (Word documents), senko-sheets (spreadsheets), senko-slides (presentations), senko-images (image editing), senko-videos (video editing), senko-wait (pause this chat and resume it later). Run one with --help before first use."

    private let codeLine = "senko-code: Senko Code projects in /var/senko/shared/Code. Run senko-code --help. list, open, ask. To change code in a project, use ask PROJECT --task TEXT, which hands the task to Senko inside the project, where the user reviews each change. Don't edit project files from this chat. Paste the returned card. "

    private func sha256(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func testFlagOffIsExactlyToday() {
        XCTAssertEqual(NativeToolCatalog.names(code: false), toolsToday)
        XCTAssertEqual(OffloadPermissionManager.commands(code: false).map(\.name), rowsToday)
        XCTAssertEqual(RichBlockRegistry.defaultRenderers(code: false).map { $0.language }, renderersToday)
        XCTAssertEqual(AgentPrompt.codeLine(enabled: false), "")
        XCTAssertEqual(AgentPrompt.appleSection(code: false), CodeHiddenTodayPrompts.appleSection, "the full prompt's tools section is today's")
        XCTAssertEqual(sha256(AgentPrompt.appleSection(code: false)), appleSectionToday)
        XCTAssertEqual(AppleAI.localModelToolInstructions(code: false), CodeHiddenTodayPrompts.localModelToolInstructions,
                       "the compact prompt's tool instructions are today's")
        XCTAssertEqual(AppleAI.senkoAppsLine(code: false), appsLineToday)
        XCTAssertTrue(AppleAI.localModelToolInstructions(code: false).contains("\n" + appsLineToday + "\n"))
        XCTAssertFalse(AppleAI.localModelToolInstructions(code: false).contains("senko-code"))
        XCTAssertFalse(AgentPrompt.appleSection(code: false).contains("senko-code"))
        XCTAssertFalse(NativeToolCatalog.names(code: false).contains("senko-code"))
        XCTAssertFalse(AgentPrompt.appleSection(code: false).contains("senko-machines"))
        XCTAssertFalse(AppleAI.localModelToolInstructions(code: false).contains("senko-machines"))
        XCTAssertFalse(OffloadPermissionManager.commands(code: false).contains { $0.name == "senko-code" })
        XCTAssertFalse(RichBlockRegistry.defaultRenderers(code: false).contains { $0.language == "code-project" })
    }

    func testFlagOnAddsOneOfEach() throws {
        var tools = toolsToday
        tools.insert(contentsOf: ["senko-code", "senko-machines"], at: tools.firstIndex(of: "senko-images")! + 1)
        XCTAssertEqual(NativeToolCatalog.names(code: true), tools)

        let rows = OffloadPermissionManager.commands(code: true)
        var names = rowsToday
        names.insert(contentsOf: ["senko-code", "senko-machines"], at: names.firstIndex(of: "senko-images")! + 1)
        XCTAssertEqual(rows.map(\.name), names, "the rows come right after Images")
        let machines = try XCTUnwrap(rows.first { $0.name == "senko-machines" })
        XCTAssertEqual(machines.displayLabel, "Build machines")
        XCTAssertEqual(machines.description, "Set up build machines and run commands on them. Senko asks before each one.")
        XCTAssertEqual(machines.defaultLevel, .bypass, "on by default: the tool asks on its own sheet every time")
        XCTAssertFalse(machines.checkedAtDispatch)
        let row = try XCTUnwrap(rows.first { $0.name == "senko-code" })
        // The app's name, kept as "Code" in every language (not the shared generic "Code" key).
        XCTAssertEqual(row.displayLabel, "Code (app name)")
        XCTAssertEqual(Bundle.main.localizedString(forKey: row.displayLabel, value: nil, table: nil), "Code")
        XCTAssertEqual(row.description, "Create and edit Code with this tool.")
        XCTAssertEqual(row.category, .privacy)
        XCTAssertTrue(row.showInSettings)
        XCTAssertEqual(row.defaultLevel, .askOnce)
        XCTAssertTrue(row.checkedAtDispatch)
        XCTAssertNil(OffloadPermissionManager.extractOffloadCommand(from: "senko-code ask x --task y"), "checked at dispatch")

        var languages = renderersToday
        languages.insert("code-project", at: languages.firstIndex(of: "slide-project")! + 1)
        XCTAssertEqual(RichBlockRegistry.defaultRenderers(code: true).map { $0.language }, languages)

        XCTAssertEqual(AgentPrompt.codeLine(enabled: true), codeLine)
        let full = AgentPrompt.appleSection(code: true)
        XCTAssertEqual(full.components(separatedBy: codeLine).count, 2, "the line once")
        let machinesLine = AgentPrompt.machinesLine(enabled: true)
        XCTAssertEqual(full.components(separatedBy: machinesLine).count, 2, "the machines line once")
        XCTAssertEqual(full.replacingOccurrences(of: codeLine + machinesLine, with: ""), AgentPrompt.appleSection(code: false))
        XCTAssertEqual(AppleAI.senkoAppsLine(code: true),
                       appsLineToday.replacingOccurrences(of: "senko-videos (video editing), ",
                                                          with: "senko-videos (video editing), senko-code (code projects), senko-machines (the user's build machines), "))
        XCTAssertEqual(AppleAI.localModelToolInstructions(code: true),
                       AppleAI.localModelToolInstructions(code: false).replacingOccurrences(of: appsLineToday, with: AppleAI.senkoAppsLine(code: true)))
        XCTAssertEqual(PermissionSymbols.symbol(for: "senko-code"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(PermissionSymbols.symbol(for: "senko-machines"), "server.rack")
    }

    /// The `senko-code` line is left out of a Code conversation's prompt (its shell refuses the tool); an ordinary chat
    /// has it while the flag is on.
    func testCodeConversationPromptHasNoSenkoCodeLine() async throws {
        let h = AgentLoopHarness()
        await h.start()
        let line = AgentPrompt.codeLine(enabled: true) + AgentPrompt.machinesLine(enabled: true)
        XCTAssertEqual(h.vm.promptOffersSenkoCode, CodeFeature.isEnabled)
        XCTAssertEqual(h.vm.baseSystemPrompt.contains(line), CodeFeature.isEnabled, "an ordinary chat")
        h.vm.documentRef = DocumentRef(kind: "code", id: UUID().uuidString, name: "Contained")
        XCTAssertFalse(h.vm.promptOffersSenkoCode)
        XCTAssertFalse(h.vm.baseSystemPrompt.contains("senko-code"), "a Code conversation never hears of the tool")
        XCTAssertFalse(h.vm.baseSystemPrompt.contains("senko-machines"), "nor of the main chat's machines tool")
        XCTAssertEqual(AgentPrompt.base(identity: "", modelCount: 1, code: false),
                       AgentPrompt.base(identity: "", modelCount: 1, code: true).replacingOccurrences(of: line, with: ""))
        XCTAssertEqual(AppleAI.localModelToolInstructions(code: h.vm.promptOffersSenkoCode), CodeHiddenTodayPrompts.localModelToolInstructions,
                       "a Code conversation's compact prompt is today's")
        // Stopped before the next test starts its own harness (the provider config swap is global).
        await h.stop()
    }

    /// Tool, row, prompt lines and renderer are there together or not at all, and the app's live lists follow the flag.
    func testRowAndToolStayTogether() {
        for code in [false, true] {
            let present = [
                NativeToolCatalog.names(code: code).contains("senko-code"),
                NativeToolCatalog.names(code: code).contains("senko-machines"),
                OffloadPermissionManager.commands(code: code).contains { $0.name == "senko-machines" },
                !AgentPrompt.machinesLine(enabled: code).isEmpty,
                AgentPrompt.appleSection(code: code).contains("senko-machines"),
                AppleAI.senkoAppsLine(code: code).contains("senko-machines"),
                OffloadPermissionManager.commands(code: code).contains { $0.name == "senko-code" },
                !AgentPrompt.codeLine(enabled: code).isEmpty,
                AgentPrompt.appleSection(code: code).contains("senko-code"),
                AppleAI.senkoAppsLine(code: code).contains("senko-code"),
                RichBlockRegistry.defaultRenderers(code: code).contains { $0.language == "code-project" },
            ]
            XCTAssertEqual(present, Array(repeating: code, count: present.count), "code: \(code)")
        }
        let live = CodeFeature.isEnabled
        XCTAssertEqual(OffloadPermissionManager.allCommands.map(\.name), OffloadPermissionManager.commands(code: live).map(\.name))
        XCTAssertEqual(AppleAI.localModelToolInstructions, AppleAI.localModelToolInstructions(code: live))
        XCTAssertEqual(NativeToolCatalog.names, NativeToolCatalog.names(code: live))
    }
}
