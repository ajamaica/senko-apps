import XCTest
@testable import Senko

/// Ask Senko in the Browser, the shared contract: the tool, prompt section, note lines, refusals and results word for
/// word src/shared/browser/agent-prompts.json. Android twin: browser/ask/BrowserAskTest.kt.
final class BrowserAskTests: XCTestCase {
    private func prompts() throws -> DeckValue { try SlidesSharedCases.json("shared/browser/agent-prompts.json") }
    private func keys(_ value: DeckValue) -> Set<String> {
        if case .object(let object) = value { return Set(object.keys.filter { !$0.hasPrefix("_") }) }
        return []
    }

    func testPromptSectionStopsBeforePayment() {
        XCTAssertTrue(BrowserAsk.promptSection.contains("stop before a payment method is chosen"))
        XCTAssertTrue(BrowserAsk.promptSection.contains("leave the browser alone until the user answers"))
        // Paying is not something the tool offers to confirm: the person pays.
        XCTAssertTrue(BrowserAsk.promptSection.contains("- Submitting a form, signing in, running scripts,"))
        XCTAssertFalse(BrowserAsk.promptSection.contains("paying"))
    }

    func testStringsMatchSharedJSON() throws {
        let f = try prompts()
        XCTAssertEqual(keys(f), ["askTool", "promptSection", "contextNote", "refusals", "results", "limits"])

        let spec = f["askTool"], tool = BrowserAsk.tool
        XCTAssertEqual(spec["name"].text, BrowserAsk.toolName)
        XCTAssertEqual(spec["name"].text, tool.name)
        XCTAssertEqual(spec["description"].text, tool.description)
        let parameters = spec["parameters"].array
        XCTAssertEqual(parameters.map { $0["name"].text }, tool.propertyOrdering, "the parameters, in order")
        XCTAssertEqual(Set(parameters.map { $0["name"].text }), Set(tool.parameters.keys))
        for parameter in parameters {
            let name = parameter["name"].text
            let mine = try XCTUnwrap(tool.parameters[name])
            XCTAssertEqual(parameter["type"].text, mine.type.rawValue, name)
            XCTAssertEqual(parameter["description"].text, mine.description, name)
            XCTAssertEqual(parameter["enum"] == .null ? nil : parameter["enum"].array.map(\.text), mine.enumValues, name)
        }
        XCTAssertEqual(parameters.first?["enum"].array.map(\.text), BrowserAsk.actions, "the action enum")
        XCTAssertEqual(spec["required"].array.map(\.text), tool.required)
        XCTAssertEqual(f["promptSection"].text, BrowserAsk.promptSection)

        let note: [String: String] = [
            "front": BrowserAsk.Note.front, "tabs": BrowserAsk.Note.tabs, "loading": BrowserAsk.Note.loading,
            "form": BrowserAsk.Note.form, "selection": BrowserAsk.Note.selection, "closed": BrowserAsk.Note.closed,
            "moreTabs": BrowserAsk.Note.moreTabs,
        ]
        XCTAssertEqual(keys(f["contextNote"]), Set(note.keys))
        for (key, mine) in note { XCTAssertEqual(f["contextNote"][key].text, mine, key) }

        let refusals: [String: String] = [
            "unknownAction": BrowserAsk.Refusal.unknownAction, "noSuchTab": BrowserAsk.Refusal.noSuchTab,
            "tooManyTabs": BrowserAsk.Refusal.tooManyTabs, "noEarlierPage": BrowserAsk.Refusal.noEarlierPage,
            "noLaterPage": BrowserAsk.Refusal.noLaterPage,
            "badUrl": BrowserAsk.Refusal.badUrl, "badFields": BrowserAsk.Refusal.badFields,
            "passwordField": BrowserAsk.Refusal.passwordField, "paymentField": BrowserAsk.Refusal.paymentField,
            "notFound": BrowserAsk.Refusal.notFound, "fieldNotFound": BrowserAsk.Refusal.fieldNotFound,
            "missingParam": BrowserAsk.Refusal.missingParam, "zoomRange": BrowserAsk.Refusal.zoomRange,
            "closed": BrowserAsk.Refusal.closed,
        ]
        XCTAssertEqual(keys(f["refusals"]), Set(refusals.keys))
        for (key, mine) in refusals { XCTAssertEqual(f["refusals"][key].text, mine, key) }

        XCTAssertEqual(keys(f["results"]), Set(BrowserAsk.Outcome.all.keys))
        for (key, mine) in BrowserAsk.Outcome.all { XCTAssertEqual(f["results"][key].text, mine, key) }

        let limits: [String: Int] = [
            "tabsCap": BrowserAsk.Limits.tabsCap, "selectionCap": BrowserAsk.Limits.selectionCap,
            "listCap": BrowserAsk.Limits.listCap, "zoomMin": BrowserAsk.Limits.zoomMin, "zoomMax": BrowserAsk.Limits.zoomMax,
            "scriptDeadlineSeconds": BrowserAsk.Limits.scriptDeadlineSeconds,
        ]
        XCTAssertEqual(keys(f["limits"]), Set(limits.keys))
        for (key, mine) in limits { XCTAssertEqual(f["limits"][key].number, Double(mine), key) }
    }

    func testActionsMatchTheDescriptions() {
        let listed = BrowserAsk.actions.dropLast().joined(separator: ", ") + " or " + (BrowserAsk.actions.last ?? "")
        XCTAssertTrue(BrowserAsk.tool.description.hasSuffix("action is \(listed)."))
        XCTAssertEqual(BrowserAsk.Refusal.unknownAction, "Unknown action. Use \(listed).")
    }

    /// contextNote `_selectionRule`: UTF-16 units, never half a character.
    func testSelectionPrefixCountsUTF16Units() {
        XCTAssertEqual(BrowserAsk.prefixUTF16("abc", 2), "ab")
        let split = String(repeating: "a", count: 499) + "😀b"
        XCTAssertEqual(BrowserAsk.prefixUTF16(split, 500), String(repeating: "a", count: 499), "the emoji's lead surrogate goes")
        XCTAssertEqual(BrowserAsk.prefixUTF16(split, 501), String(repeating: "a", count: 499) + "😀")
        XCTAssertEqual(BrowserAsk.prefixUTF16("é漢", 500), "é漢")
    }

    @MainActor
    func testToolIsNotABuiltIn() {
        XCTAssertFalse(AIChatViewModel.builtInToolNames.contains(BrowserAsk.toolName))
    }
}
