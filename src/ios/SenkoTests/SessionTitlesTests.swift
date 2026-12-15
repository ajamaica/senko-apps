import XCTest
@testable import Senko

final class SessionTitlesTests: XCTestCase {
    func testExcerptShapes() {
        XCTAssertEqual(TitleExcerpt.text(firstUser: "hi", firstReply: "hello", lastUser: nil, lastReply: "ignored", framed: false),
                       "User: hi\n\nAssistant: hello")
        XCTAssertEqual(TitleExcerpt.text(firstUser: "hi", firstReply: "hello", lastUser: "bye", lastReply: nil, framed: true),
                       "[Start of conversation]\nUser: hi\n\nAssistant: hello\n\n[... middle of conversation omitted ...]\n\nUser: bye\n[End of conversation]")
        XCTAssertEqual(TitleExcerpt.text(firstUser: "hi", firstReply: "hello", lastUser: nil, lastReply: nil, framed: true),
                       "[Start of conversation]\nUser: hi\n\nAssistant: hello")
        let long = String(repeating: "x", count: 300)
        XCTAssertEqual(TitleExcerpt.text(firstUser: long, firstReply: "r", lastUser: long, lastReply: long, framed: false).count,
                       "User: \n\nAssistant: r\n\n[... middle of conversation omitted ...]\n\nUser: \n\nAssistant: ".count + 600)
    }

    func testToolCallsStandIn() {
        let calls: [(name: String, args: [String: Any])] = (1...4).map { ("t\($0)", ["n": $0]) }
        XCTAssertEqual(TitleExcerpt.toolCalls(calls), #"[Tool calls: t1({"n":1}), t2({"n":2}), t3({"n":3})]"#)
    }

    func testAnswerParsing() {
        XCTAssertEqual(TitleAnswer.parse("```json\n{\"title\": \"A\", \"category\": \"code\"}\n```"), TitleAnswer(title: "A", category: "code"))
        XCTAssertEqual(TitleAnswer.parse("{\"title\": \"B\", \"category\": x}"), TitleAnswer(title: "B"))
        XCTAssertEqual(TitleAnswer.parse("Short Title"), TitleAnswer(title: "Short Title"))
        XCTAssertNil(TitleAnswer.parse(String(repeating: "word ", count: 20)))
        XCTAssertNil(TitleAnswer.parse(""))
        // Reversed braces used to trap on an invalid range.
        XCTAssertEqual(TitleAnswer.parse("} odd {"), TitleAnswer(title: "odd"))
        XCTAssertEqual(TitleAnswer.parse("}x{\"title\": \"C\"}"), TitleAnswer(title: "C"))
        XCTAssertEqual(TitleAnswer(title: " \"T\" ").cleanTitle, "T")
    }

    func testAnswerKeepsOnlyOfferedFolders() {
        let reply = { (folder: String) in "{\"title\": \"T\", \"folder\": \(folder)}" }
        XCTAssertEqual(TitleAnswer.parse(reply("\" work \""), offered: ["Work"])?.folder, "work")
        XCTAssertNil(TitleAnswer.parse(reply("\"Home\""), offered: ["Work"])?.folder)
        XCTAssertNil(TitleAnswer.parse(reply("null"), offered: ["Work"])?.folder)
        XCTAssertNil(TitleAnswer.parse(reply("\"Work\""))?.folder)
    }

    func testGroupOffer() {
        func folder(_ name: String, _ desc: String? = nil) -> ChatFolder {
            ChatFolder(id: UUID().uuidString, name: name, desc: desc)
        }
        let offer = GroupOffer(folders: [folder("Wo\"rk", "Job; things"), folder("Dup]"), folder("dup["), folder("{}"), folder("Home")])
        XCTAssertEqual(offer.names, ["Wo rk", "Home"])
        XCTAssertEqual(offer.lines, ["\"Wo rk\" — Job things", "\"Home\""])
        XCTAssertEqual(offer.realName("wo rk"), "Wo\"rk")
        XCTAssertEqual(offer.realName("Elsewhere"), "Elsewhere")
        XCTAssertEqual(GroupOffer(folders: (0..<40).map { folder("F\($0)") }).names.count, GroupOffer.maxFolders)
    }

    func testFolderAnswer() {
        XCTAssertNil(FolderAnswer("} nope {"))
        XCTAssertNil(FolderAnswer("no json"))
        let merge = FolderAnswer("x {\"decision\": \"MERGE\", \"folder\": \"Work\"} y")
        XCTAssertEqual(merge?.mergeInto, "Work")
        XCTAssertEqual(merge?.newName, "Work")
        let create = FolderAnswer("{\"decision\": \"create\", \"name\": \" Trips \", \"description\": \"  \"}")
        XCTAssertNil(create?.mergeInto)
        XCTAssertEqual(create?.newName, "Trips")
        XCTAssertNil(create?.newDescription)
        XCTAssertEqual(FolderAnswer("{\"description\": \"\(String(repeating: "d", count: 150))\"}")?.newDescription?.count, 100)
    }

    func testFolderSuggestLines() {
        XCTAssertEqual(FolderSuggestPrompt.folderLine(name: "W", description: "", members: []), "- \"W\": ")
        XCTAssertEqual(FolderSuggestPrompt.folderLine(name: "W", description: "d", members: ["a", "b"]), "- \"W\" (d): a / b")
        XCTAssertEqual(FolderSuggestPrompt.sessionLine(title: nil, category: nil), "- Untitled [other]")
    }

    func testLanguage() {
        let defaults = UserDefaults(suiteName: "SessionTitlesTests")!
        defaults.set(" fr ", forKey: "appLanguage")
        XCTAssertEqual(TitlePrompt.preferredLanguage(defaults: defaults), "fr")
        defaults.removePersistentDomain(forName: "SessionTitlesTests")
        XCTAssertTrue(TitlePrompt.language("fr").hasPrefix("The user's app interface language is \"fr\" (français)."))
    }
}
