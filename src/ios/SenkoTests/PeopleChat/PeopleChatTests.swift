import XCTest
@testable import Senko

/// Group chat: the server's shapes, invitation links, History's order and the store's handling of live events.
@MainActor final class PeopleChatTests: XCTestCase {
    private func store(_ service: PeopleChatService = PeopleChatFixture(), senko: PeopleChatSenkoRunning? = nil,
                       files: URL? = nil) -> PeopleChatStore {
        let defaults = UserDefaults(suiteName: "people-chat-tests-\(UUID().uuidString)")!
        let folder = files ?? FileManager.default.temporaryDirectory.appendingPathComponent("people-chat-tests-\(UUID().uuidString)")
        return PeopleChatStore(service: service, senko: senko, defaults: defaults, filesFolder: folder)
    }

    // MARK: @senko

    func testOnlyAMentionWithARequestCallsSenko() {
        XCTAssertEqual(PeopleChatSenko.request(in: "@senko what's the weather on Saturday?"), "what's the weather on Saturday?")
        XCTAssertEqual(PeopleChatSenko.request(in: "Can you check, @Senko, when the ferry leaves"), "Can you check, , when the ferry leaves")
        for text in ["@senko", "  @SENKO  ", "ask senko", "mail me@senko.computer", "@senkoish idea", "@@senko hi"] {
            XCTAssertNil(PeopleChatSenko.request(in: text), text)
        }
    }

    func testAnAnswersPicturesAndFilesAreSentWithItAndThenRemovedFromThisPhone() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let map = folder.appendingPathComponent("map.png"), plan = folder.appendingPathComponent("plan.pdf")
        try Data([1, 2, 3]).write(to: map)
        try Data([4, 5]).write(to: plan)
        let senko = PeopleChatFixtureSenko()
        senko.thinks = .milliseconds(50)
        senko.outcome = .answer("Here you go.", files: [PeopleChatSenkoFile(name: "map.png", mime: "image/png", url: map),
                                                        PeopleChatSenkoFile(name: "plan.pdf", mime: "application/pdf", url: plan)])
        let store = store(senko: senko, files: folder.appendingPathComponent("kept"))
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        store.send("@senko share the plan", in: id)
        try await waitUntil { store.messages[id]?.last?.kind == "senko" }
        let answer = try XCTUnwrap(store.messages[id]?.last)
        XCTAssertEqual(answer.files?.map(\.name), ["map.png", "plan.pdf"])
        XCTAssertEqual(answer.files?.map(\.isPicture), [true, false])
        XCTAssertEqual(answer.text, "Here you go.")
        XCTAssertFalse(FileManager.default.fileExists(atPath: map.path) || FileManager.default.fileExists(atPath: plan.path))
        // Read back once, kept under this chat's own folder.
        let file = try XCTUnwrap(answer.files?.first)
        let read = await store.localFile(chat: id, file: file)
        let kept = try XCTUnwrap(read)
        XCTAssertEqual(try Data(contentsOf: kept), Data([1, 2, 3]))
        XCTAssertTrue(kept.path.hasPrefix(folder.appendingPathComponent("kept").appendingPathComponent(id).path))
        var odd = file
        odd.id = "../x"
        let refused = await store.localFile(chat: id, file: odd)
        XCTAssertNil(refused)
        var named = file
        named.name = "../../evil/na\\me.png"
        let cleaned = await store.localFile(chat: id, file: named)
        let safe = try XCTUnwrap(cleaned)
        XCTAssertEqual(safe.deletingLastPathComponent().lastPathComponent, file.id)
    }

    func testWhatAnAnswerPointsAtOnThisPhoneIsFoundAndTakenOutOfItsWords() {
        let answer = "Map: ![the lake](senko://attachments/lake%20map.png) and [plan.pdf](senko://workspace/plan.pdf), see [site](https://example.com) ![x](https://a/b.png) ![the lake](senko://attachments/lake%20map.png)"
        let found = PeopleChatSenko.references(in: answer)
        XCTAssertEqual(found.map(\.url), ["senko://attachments/lake%20map.png", "senko://workspace/plan.pdf"])
        XCTAssertEqual(found.map(\.picture), [true, false])
        XCTAssertEqual(PeopleChatSenko.withoutReferences(answer, shared: Set(found.map(\.url))),
                       "Map:  and plan.pdf, see [site](https://example.com) ![x](https://a/b.png) ")
        // Not shared: the words stay, the pointer into this phone goes.
        XCTAssertEqual(PeopleChatSenko.withoutReferences("![a](senko://x/y.png) [b](senko://x/z)", shared: []), "a b")
    }

    func testAMessageListsTheFilesItCarries() throws {
        let json = #"{"id":"m","seq":2,"kind":"senko","sender":"a","text":"x","files":[{"id":"f1","name":"a.png","mime":"image/png","size":3}]}"#
        let message = try PeopleChatBackend.decode(PeopleChatMessage.self, Data(json.utf8))
        XCTAssertEqual(message.files, [PeopleChatFile(id: "f1", name: "a.png", mime: "image/png", size: 3)])
        let old = try PeopleChatBackend.decode(PeopleChatMessage.self, Data(#"{"id":"m","seq":2,"kind":"text","sender":"a","text":"x"}"#.utf8))
        XCTAssertNil(old.files)
    }

    func testSenkoAndPeopleCalledWithAnAtSignAreFound() {
        let names = ["Juniper Paws", "Juniper", "Pepper Socks"]
        func found(_ text: String) -> [String] { PeopleChatSenko.mentions(in: text, names: names).map { String(text[$0]) } }
        XCTAssertEqual(found("@senko and @juniper paws, see @Pepper Socks!"), ["@senko", "@juniper paws", "@Pepper Socks"])
        XCTAssertEqual(found("@Juniper said hi"), ["@Juniper"])
        XCTAssertEqual(found("mail me@senko.computer, @Junipers, @@senko, @nobody"), [])
        XCTAssertEqual(found("@"), [])
    }

    func testSenkoReadsTheRecentMessagesWithNamesAndNoEvents() async throws {
        let store = store()
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        let held = try XCTUnwrap(store.messages[id])
        let context = PeopleChatSenko.context(held, chat: store.chat(id), upTo: (held.last?.seq ?? 0) + 1)
        XCTAssertTrue(context.contains("Juniper Paws: "))
        XCTAssertTrue(context.contains("Senko (asked by "))
        XCTAssertEqual(context.split(separator: "\n").count, held.filter { $0.known == .text || $0.known == .senko }.count + 2)
        XCTAssertTrue(context.contains("All its messages before the request, oldest first:"))
        XCTAssertTrue(context.contains("(the user of this phone, who called you)"))
        XCTAssertTrue(context.hasPrefix("This group chat is named \""))
        XCTAssertTrue(PeopleChatSenko.context(held, chat: store.chat(id), upTo: 1).hasSuffix("Nothing was written in it before the request."))
        // A chat longer than the room for it keeps its newest messages.
        let long = (1...20).map { PeopleChatMessage(id: "m\($0)", seq: $0, kind: "text", sender: held.first?.sender, text: "\($0) " + String(repeating: "x", count: 7990), createdAt: nil) }
        let cut = PeopleChatSenko.context(long, chat: store.chat(id), upTo: 21)
        XCTAssertTrue(cut.contains("older ones are left out"))
        XCTAssertTrue(cut.contains(": 20 x"))
        XCTAssertFalse(cut.contains(": 1 x"))
        XCTAssertLessThan(cut.count, PeopleChatSenko.contextLength + 500)
    }

    func testALongAnswerIsCutToTheServersLimit() {
        XCTAssertEqual(PeopleChatSenko.posted("  hi \n").count, 2)
        XCTAssertEqual(PeopleChatSenko.posted(String(repeating: "a", count: 9000)).count, PeopleChatSenko.answerLength)
    }

    func testAnAnswerKeepsOnlyCardsThatDrawWhatIsWrittenInThem() {
        let cards: Set<String> = ["table", "home", "artifact", "weather"]
        let answer = "Here:\n```table\n{\"columns\":[\"a\"]}\n```\n```home\n{\"x\":1}\n```\nand ![a cat](https://example.com/c.png) plus\n```swift\nlet a = 1\n```\n~~~artifact\n{}\n~~~\nend"
        let shared = PeopleChatSenko.shareable(answer, cards: cards)
        XCTAssertTrue(shared.contains("```table\n{\"columns\":[\"a\"]}\n```"))
        XCTAssertTrue(shared.contains("```swift\nlet a = 1\n```"))
        XCTAssertFalse(shared.contains("home"))
        XCTAssertFalse(shared.contains("artifact"))
        XCTAssertFalse(shared.contains("example.com"))
        XCTAssertTrue(shared.contains("and a cat plus"))
        XCTAssertTrue(shared.hasSuffix("end"))
        XCTAssertTrue(PeopleChatSenko.cardLanguages.isSubset(of: PeopleChatSenko.knownCards))
    }

    func testWhatSenkoDoesIsShownOnlyWhileItRunsAndNeverPosted() async throws {
        let senko = PeopleChatFixtureSenko()
        senko.thinks = .milliseconds(200)
        let store = store(senko: senko)
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        store.send("@senko when should we leave?", in: id)
        try await waitUntil { store.senkoRun[id]?.reply.blocks.count == 2 }
        try await waitUntil { !store.senkoWorking.contains(id) }
        XCTAssertNil(store.senkoRun[id])
        XCTAssertFalse(store.messages[id]?.contains { $0.text.contains("calendar") } ?? true)
    }

    func testCallingSenkoPostsTheQuestionThenItsAnswer() async throws {
        let senko = PeopleChatFixtureSenko()
        senko.thinks = .milliseconds(50)
        let store = store(senko: senko)
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        store.send("@senko when should we leave?", in: id)
        try await waitUntil { store.senkoWorking.contains(id) }
        XCTAssertEqual(senko.requests.first?.request, "when should we leave?")
        XCTAssertFalse(senko.requests.first?.context.contains("when should we leave?") ?? true, "the request is not its own context")
        try await waitUntil { !store.senkoWorking.contains(id) }
        let last = try XCTUnwrap(store.messages[id]?.suffix(2))
        XCTAssertEqual(last.map(\.kind), ["text", "senko"])
        XCTAssertEqual(last.last?.sender, store.chat(id)?.me?.id)
        XCTAssertNil(store.senkoNotice[id])
    }

    func testAMessageWithoutTheMentionRunsNothing() async throws {
        let senko = PeopleChatFixtureSenko()
        let store = store(senko: senko)
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        store.send("senko would know", in: id)
        try await waitUntil { store.messages[id]?.last?.text == "senko would know" }
        XCTAssertTrue(senko.requests.isEmpty)
        XCTAssertFalse(store.senkoWorking.contains(id))
    }

    func testAUsedUpAllowanceIsToldPrivatelyAndNothingIsPosted() async throws {
        let senko = PeopleChatFixtureSenko()
        senko.thinks = .milliseconds(20)
        senko.outcome = .allowance
        let store = store(senko: senko)
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        store.send("@senko plan the day", in: id)
        try await waitUntil { store.senkoNotice[id] != nil }
        XCTAssertEqual(store.messages[id]?.last?.kind, "text")
        XCTAssertFalse(store.senkoWorking.contains(id))
    }

    func testAStoppedOrFailedRunSaysSenkoCouldNotFinish() async throws {
        let senko = PeopleChatFixtureSenko()
        senko.thinks = .seconds(30)
        let store = store(senko: senko)
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        store.send("@senko plan the day", in: id)
        try await waitUntil { store.senkoWorking.contains(id) }
        store.send("@senko and the evening", in: id)
        try await waitUntil { store.senkoNotice[id] != nil }
        XCTAssertEqual(senko.requests.count, 1, "one request at a time in a chat")
        store.stopSenko(in: id)
        try await waitUntil { !store.senkoWorking.contains(id) }
        let last = try XCTUnwrap(store.messages[id]?.last)
        XCTAssertEqual(last.known, .senko)
        XCTAssertFalse(last.text.contains("Saturday"))
        XCTAssertNil(store.senkoRun[id])
    }

    // MARK: Shapes

    func testChatDecodesFromTheServersJSON() throws {
        let json = """
        {"id":"c1","title":null,"created_by":"m1","created_at":"2026-12-23T10:15:30.123456+00:00",
         "members":[{"id":"m1","name":"Maple Whiskers","cat":"sage-ginger","you":true},
                    {"id":"m2","name":"Juniper Paws","cat":"lilac-grey","you":false}],
         "former":[{"id":"m3","name":"Pepper Socks","cat":"sand-black"}],
         "last_seq":4,"read_seq":1,
         "last_message":{"id":"x","seq":4,"kind":"text","sender":"m2","text":"hi","blocks":null,
                         "created_at":"2026-12-23T10:20:00+00:00"}}
        """
        let chat = try PeopleChatBackend.decode(PeopleChat.self, Data(json.utf8))
        XCTAssertEqual(chat.me?.name, "Maple Whiskers")
        XCTAssertTrue(chat.isMine)
        XCTAssertEqual(chat.unreadCount, 3)
        XCTAssertEqual(chat.shownTitle, "Juniper Paws")
        XCTAssertEqual(chat.member("m3")?.name, "Pepper Socks", "someone who left keeps a name")
        XCTAssertNotNil(chat.lastMessage?.date)
        XCTAssertNotNil(PeopleChatDates.parse("2026-12-23T10:15:30.123456+00:00"))
    }

    func testStreamLinesAreReadAndCommentsSkipped() {
        let line = #"data: {"event":"activity","chat":"c1","member":"m2","state":"typing"}"#
        XCTAssertEqual(PeopleChatBackend.streamEvent(line)?.state, "typing")
        XCTAssertNil(PeopleChatBackend.streamEvent(": keep-alive"))
        XCTAssertNil(PeopleChatBackend.streamEvent("data: not json"))
    }

    func testRefusalCarriesTheServersCode() {
        let body = Data(#"{"error":{"code":"chat_full","type":"senko_error","message":"x"}}"#.utf8)
        XCTAssertEqual(PeopleChatBackend.refusal(body, status: 409).code, "chat_full")
        XCTAssertTrue(PeopleChatBackend.refusal(Data(#"{"error":{"code":"not_found"}}"#.utf8), status: 404).isSwitchedOff)
        XCTAssertFalse(PeopleChatBackend.refusal(Data(#"{"error":{"code":"chat_not_found"}}"#.utf8), status: 404).isSwitchedOff)
    }

    func testCatPartsFallBackToKnownValues() {
        XCTAssertEqual(PeopleCat.parts("peach-black").tint, "peach")
        XCTAssertEqual(PeopleCat.parts("peach-black").fur, "black")
        XCTAssertEqual(PeopleCat.parts("neon-plaid").tint, "sage")
        XCTAssertEqual(PeopleCat.parts("").fur, "white")
    }

    // MARK: Invitation links

    func testInviteCodeIsFoundInEveryFormOfTheLink() {
        let code = "g_AbC-123_xyz"
        XCTAssertEqual(PeopleChatInviteCode.find(in: code), code)
        XCTAssertEqual(PeopleChatInviteCode.find(in: " https://senko.computer/g/\(code)\n"), code)
        XCTAssertEqual(PeopleChatInviteCode.find(in: "senko://group/\(code)"), code)
    }

    func testInviteIsFoundInsideASharedMessage() {
        let text = "Join my group chat in Senko. The link works for 24 hours.\nhttps://senko.computer/g/g_AbC-123_xyz"
        XCTAssertEqual(PeopleChatInviteCode.find(in: text), "g_AbC-123_xyz")
    }

    func testOtherLinksAreNotInvitations() {
        for text in ["", "hello", "g_", "https://senko.computer/g/", "https://senko.computer/x/g_abc", "senko://session/g_abc",
                     "senko://group/g_abc/extra", "file:///g/g_abc", "g_" + String(repeating: "a", count: 80)] {
            XCTAssertNil(PeopleChatInviteCode.find(in: text), text)
        }
    }

    // MARK: History

    func testHistoryMixesGroupChatsByDateAfterPinnedChats() {
        func chat(_ id: String, minutesAgo: Double) -> PeopleChat {
            let at = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-minutesAgo * 60))
            return PeopleChat(id: id, title: id, createdBy: nil, createdAt: at, members: [], former: nil,
                              lastSeq: 0, readSeq: 0, lastMessage: nil)
        }
        let merged = SenkoHistoryEntry.merged(sessions: [], groupChats: [chat("old", minutesAgo: 90), chat("new", minutesAgo: 5)])
        XCTAssertEqual(merged.map(\.id), ["people-chat-new", "people-chat-old"])
    }

    func testHistorySearchLooksAtTitlePeopleAndLastMessage() async throws {
        let chats = try await PeopleChatFixture().chats()
        let trip = try XCTUnwrap(chats.first { $0.id == PeopleChatFixture.tripID })
        XCTAssertTrue(PeopleChatHistoryRow.matches(trip, search: ""))
        XCTAssertTrue(PeopleChatHistoryRow.matches(trip, search: "weekend"))
        XCTAssertTrue(PeopleChatHistoryRow.matches(trip, search: "juniper"))
        XCTAssertFalse(PeopleChatHistoryRow.matches(trip, search: "dessert"))
        XCTAssertEqual(PeopleChatHistoryRow.preview(trip), "Pepper Socks: Count me in 🙌")
    }

    // MARK: Store

    func testListLoadsAndMarksTheFeatureAvailable() async throws {
        let store = store()
        XCTAssertFalse(store.available)
        try await store.refresh()
        XCTAssertTrue(store.available)
        XCTAssertEqual(store.chats.first?.id, PeopleChatFixture.tripID, "the chat with the newest message is first")
        XCTAssertEqual(store.unreadChats, 1)
    }

    func testSwitchedOffServerHidesTheFeature() async {
        let store = store(SwitchedOffService())
        do { try await store.refresh(); XCTFail("expected a refusal") } catch {
            XCTAssertTrue((error as? PeopleChatError)?.isSwitchedOff ?? false)
        }
        XCTAssertFalse(store.available)
    }

    func testShowingAChatLoadsItsMessagesAndReadsThem() async throws {
        let store = store()
        try await store.refresh()
        await store.show(PeopleChatFixture.tripID)
        XCTAssertEqual(store.messages[PeopleChatFixture.tripID]?.count, 8)
        XCTAssertEqual(store.unreadChats, 0)
    }

    func testALiveMessageIsAppendedOnceAndCountsAsUnreadElsewhere() async throws {
        let store = store()
        try await store.refresh()
        await store.show(PeopleChatFixture.tripID)
        store.hide(PeopleChatFixture.tripID)
        let message = PeopleChatMessage(id: "live-9", seq: 9, kind: "text", sender: "m-2", text: "On my way", createdAt: nil)
        let event = PeopleChatStreamEvent(event: "message", chat: PeopleChatFixture.tripID, message: message, member: nil, state: nil)
        await store.apply(event)
        await store.apply(event)
        XCTAssertEqual(store.messages[PeopleChatFixture.tripID]?.filter { $0.id == "live-9" }.count, 1)
        XCTAssertEqual(store.chat(PeopleChatFixture.tripID)?.lastMessage?.text, "On my way")
        XCTAssertEqual(store.chat(PeopleChatFixture.tripID)?.unreadCount, 1)
    }

    func testSendingStoresTheMessageAndClearsTheWaitingCopy() async throws {
        let store = store()
        try await store.refresh()
        await store.show(PeopleChatFixture.tripID)
        store.send("  See you at 8:30  ", in: PeopleChatFixture.tripID)
        XCTAssertEqual(store.outgoing[PeopleChatFixture.tripID]?.first?.text, "See you at 8:30")
        try await waitUntil { store.outgoing[PeopleChatFixture.tripID]?.isEmpty ?? true }
        XCTAssertEqual(store.messages[PeopleChatFixture.tripID]?.last?.text, "See you at 8:30")
        store.send("   ", in: PeopleChatFixture.tripID)
        XCTAssertTrue(store.outgoing[PeopleChatFixture.tripID]?.isEmpty ?? true, "an empty message is not sent")
    }

    func testTheSameWordsSentTwiceStayTwoMessages() async throws {
        let store = store()
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        store.send("ok", in: id)
        store.send("ok", in: id)
        XCTAssertEqual(store.outgoing[id]?.count, 2)
        // The stream brings the first stored copy before either send has answered: one waiting copy goes, not both.
        let stored = PeopleChatMessage(id: "stream-9", seq: 9, kind: "text", sender: "m-me", text: "ok", createdAt: nil)
        await store.apply(PeopleChatStreamEvent(event: "message", chat: id, message: stored, member: nil, state: nil))
        XCTAssertEqual(store.outgoing[id]?.count, 1)
    }

    func testAnOpenedEmptyChatReadsFromItsStart() async throws {
        let store = store()
        let chat = try await store.create(title: "Empty")
        store.stop()
        XCTAssertEqual(store.streamPositions[chat.id], 0, "a chat that was never opened starts after the list's last message")
        await store.show(chat.id)
        XCTAssertEqual(store.messages[chat.id], [])
        XCTAssertEqual(store.streamPositions[chat.id], 0, "an opened chat with nothing in it starts from the beginning")
        // A message that is not the first one means earlier ones were missed: the chat reads them from the server.
        let late = PeopleChatMessage(id: "late", seq: 3, kind: "text", sender: "x", text: "third", createdAt: nil)
        await store.apply(PeopleChatStreamEvent(event: "message", chat: chat.id, message: late, member: nil, state: nil))
        XCTAssertFalse(store.messages[chat.id]?.contains { $0.id == "late" } ?? true, "a message past a gap is not shown alone")
    }

    func testSenkoAnswersNeverCarryPictures() {
        let answer = PeopleChatMessageRow.answer("**Bold** ![x](https://example.com/a.png)\n- one")
        let text = String(answer.characters)
        XCTAssertTrue(text.contains("Bold"))
        XCTAssertTrue(text.contains("•  one"))
        XCTAssertTrue(answer.runs.allSatisfy { $0.imageURL == nil }, "a picture address is never loaded")
    }

    func testAPersonsPicturesAndFilesAreSentWithTheirMessageAndThenRemovedFromThisPhone() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appendingPathComponent("photo.jpg"), notes = folder.appendingPathComponent("notes.txt")
        try Data([1, 2, 3]).write(to: photo)
        try Data([4]).write(to: notes)
        let store = store()
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.show(id)
        // No words: the files alone are a message.
        store.send("  ", files: [PeopleChatSenkoFile(name: "photo.jpg", mime: "image/jpeg", url: photo),
                                 PeopleChatSenkoFile(name: "notes.txt", mime: "text/plain", url: notes)], in: id)
        XCTAssertEqual(store.outgoing[id]?.first?.files.map(\.name), ["photo.jpg", "notes.txt"])
        try await waitUntil { store.outgoing[id]?.isEmpty ?? true }
        let sent = try XCTUnwrap(store.messages[id]?.last)
        XCTAssertEqual(sent.kind, "text")
        XCTAssertEqual(sent.text, "")
        XCTAssertEqual(sent.files?.map(\.name), ["photo.jpg", "notes.txt"])
        XCTAssertEqual(sent.files?.map(\.isPicture), [true, false])
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path) || FileManager.default.fileExists(atPath: notes.path))
        let chat = try XCTUnwrap(store.chat(id))
        XCTAssertEqual(PeopleChatHistoryRow.preview(chat), "You: photo.jpg")
    }

    func testDiscardingAFailedMessageRemovesItsFilesFromThisPhone() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        try Data([1]).write(to: file)
        let store = store(SwitchedOffService())
        store.send("look", files: [PeopleChatSenkoFile(name: "a.txt", mime: "text/plain", url: file)], in: "c1")
        try await waitUntil { store.outgoing["c1"]?.first?.failed == true }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "kept for another try")
        let item = try XCTUnwrap(store.outgoing["c1"]?.first)
        store.discard(item, in: "c1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testAFailedSendStaysAndCanBeDiscarded() async throws {
        let store = store(SwitchedOffService())
        store.send("hello", in: "c1")
        try await waitUntil { store.outgoing["c1"]?.first?.failed == true }
        let item = try XCTUnwrap(store.outgoing["c1"]?.first)
        store.discard(item, in: "c1")
        XCTAssertTrue(store.outgoing["c1"]?.isEmpty ?? true)
    }

    func testBeingRemovedClosesTheChat() async throws {
        let store = store()
        try await store.refresh()
        store.route = .chat(id: PeopleChatFixture.tripID)
        await store.apply(PeopleChatStreamEvent(event: "gone", chat: PeopleChatFixture.tripID, message: nil, member: nil, state: nil))
        XCTAssertNil(store.route)
        XCTAssertNil(store.chat(PeopleChatFixture.tripID))
    }

    func testTypingShowsForOthersOnly() async throws {
        let store = store()
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        await store.apply(PeopleChatStreamEvent(event: "activity", chat: id, message: nil, member: "m-2", state: "typing"))
        await store.apply(PeopleChatStreamEvent(event: "activity", chat: id, message: nil, member: "m-me", state: "typing"))
        XCTAssertEqual(store.activity[id], ["m-2": .typing])
        XCTAssertEqual(PeopleChatScreen.activityText(store.activity[id] ?? [:], chat: store.chat(id)), "Juniper Paws is typing…")
        await store.apply(PeopleChatStreamEvent(event: "activity", chat: id, message: nil, member: "m-2", state: "idle"))
        XCTAssertNil(PeopleChatScreen.activityText(store.activity[id] ?? [:], chat: store.chat(id)))
    }

    func testPeopleGoOnlineAndOfflineLive() async throws {
        let store = store()
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        XCTAssertEqual(store.chat(id)?.othersOnline, 2)
        await store.apply(PeopleChatStreamEvent(event: "activity", chat: id, message: nil, member: "m-2", state: "typing"))
        await store.apply(PeopleChatStreamEvent(event: "presence", chat: id, message: nil, member: "m-2", state: nil, online: false))
        XCTAssertEqual(store.chat(id)?.othersOnline, 1)
        XCTAssertEqual(store.chat(id)?.member("m-2")?.isOnline, false)
        XCTAssertNil(store.activity[id]?["m-2"], "someone who closed the app is not typing")
        await store.apply(PeopleChatStreamEvent(event: "presence", chat: id, message: nil, member: "m-4", state: nil, online: true))
        XCTAssertEqual(store.chat(id)?.othersOnline, 2)
        // The person's own flag never counts.
        await store.apply(PeopleChatStreamEvent(event: "presence", chat: id, message: nil, member: "m-me", state: nil, online: true))
        XCTAssertEqual(store.chat(id)?.othersOnline, 2)
        let member = try JSONDecoder().decode(PeopleChatMember.self, from: Data(#"{"id":"x","name":"N","cat":"sage-white","you":false,"online":true}"#.utf8))
        XCTAssertTrue(member.isOnline)
    }

    func testJoiningAddsTheChatAndASheetWaitsForTheOneBeforeIt() async throws {
        let store = store()
        try await store.refresh()
        store.route = .join(code: PeopleChatFixture.inviteCode)
        let chat = try await store.join(code: PeopleChatFixture.inviteCode, name: "Hazel Pounce", cat: "lilac-cream")
        store.stop()
        XCTAssertEqual(store.chat(chat.id)?.me?.name, "Hazel Pounce")
        store.present(.chat(id: chat.id))
        XCTAssertNil(store.route, "the join sheet closes first")
        store.dismissed()
        XCTAssertEqual(store.route, .chat(id: chat.id))
    }

    func testAChatOnScreenIsReplacedAtOnceByAnotherChat() {
        let store = store()
        store.route = .chat(id: PeopleChatFixture.tripID)
        store.present(.chat(id: "fixture-supper"))
        XCTAssertEqual(store.route, .chat(id: "fixture-supper"), "a pushed chat has no sheet to wait for")
    }

    func testAGroupChatOpensInTheNavigationAndAChatTakesItsPlace() {
        let navigation = RootNavigationState()
        navigation.currentStackSessionId = "s1"
        navigation.showPeopleChat("g1")
        XCTAssertEqual(navigation.peopleChatID, "g1")
        XCTAssertNil(navigation.currentStackSessionId)
        navigation.switchToSession("s2")
        XCTAssertNil(navigation.peopleChatID)

        navigation.isWideLayout = true
        navigation.selectedSessionId = "s2"
        navigation.showPeopleChat("g1")
        XCTAssertEqual(navigation.peopleChatID, "g1")
        XCTAssertNil(navigation.selectedSessionId, "the detail column shows the group chat, not the chat before it")
        navigation.openSession("s3")
        XCTAssertNil(navigation.peopleChatID)
        navigation.showPeopleChat("g1")
        navigation.closePeopleChat()
        XCTAssertNil(navigation.peopleChatID)
    }

    func testAMadeLinkIsKeptForTheSheetAndDroppedWhenSomeoneIsRemoved() async throws {
        let store = store()
        try await store.refresh()
        let id = PeopleChatFixture.tripID
        XCTAssertNil(store.invite(for: id))
        try await store.makeInvite(id)
        XCTAssertEqual(store.invite(for: id)?.code, PeopleChatFixture.inviteCode)
        XCTAssertGreaterThan(store.inviteSecondsLeft(id), 86000)
        let pepper = try XCTUnwrap(store.chat(id)?.member("m-4"))
        try await store.remove(pepper, from: id)
        XCTAssertNil(store.invite(for: id), "removing someone turns the link off")
        XCTAssertEqual(store.chat(id)?.members.count, 3)
    }

    func testALargePictureIsMadeSmallerBeforeItIsSent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("people-chat-slim-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // A picture with detail in every pixel, as a camera's is: flat colour would already be small.
        let width = 3000, height = 2000
        var noise = [UInt8](repeating: 0, count: width * height * 4)
        var seed: UInt32 = 7
        for index in noise.indices { seed = seed &* 1_664_525 &+ 1_013_904_223; noise[index] = UInt8(truncatingIfNeeded: seed >> 16) }
        let context = try XCTUnwrap(CGContext(data: &noise, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let large = UIImage(cgImage: try XCTUnwrap(context.makeImage()))
        let photo = folder.appendingPathComponent("photo.jpg"), notes = folder.appendingPathComponent("notes.txt")
        let original = try XCTUnwrap(large.jpegData(compressionQuality: 0.95))
        try original.write(to: photo)
        try Data([4]).write(to: notes)

        let slim = PeopleChatSenko.slimmed(PeopleChatSenkoFile(name: "photo.jpg", mime: "image/jpeg", url: photo))
        XCTAssertEqual(slim.name, "photo.jpg")
        XCTAssertEqual(slim.mime, "image/jpeg")
        XCTAssertFalse(FileManager.default.fileExists(atPath: photo.path))
        let sent = try Data(contentsOf: slim.url)
        XCTAssertLessThan(sent.count, original.count)
        let size = try XCTUnwrap(UIImage(data: sent)?.cgImage)
        XCTAssertEqual(max(size.width, size.height), 2048)
        // Already small enough: a second pass leaves it alone.
        XCTAssertEqual(PeopleChatSenko.slimmed(slim), slim)
        // Anything that is not a still picture goes as it is.
        let file = PeopleChatSenkoFile(name: "notes.txt", mime: "text/plain", url: notes)
        XCTAssertEqual(PeopleChatSenko.slimmed(file), file)
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }
}

/// A server with group chat switched off: every route answers 404 `not_found`.
private struct SwitchedOffService: PeopleChatService {
    private var off: PeopleChatError { PeopleChatError(code: "not_found", status: 404) }
    func chats() async throws -> [PeopleChat] { throw off }
    func create(title: String?) async throws -> PeopleChat { throw off }
    func rename(chat: String, title: String) async throws -> PeopleChat { throw off }
    func setProfile(chat: String, name: String?, cat: String?) async throws -> PeopleChat { throw off }
    func suggestion(chat: String) async throws -> PeopleChatSuggestion { throw off }
    func remove(chat: String, member: String) async throws { throw off }
    func newInvite(chat: String) async throws -> PeopleChatInvite { throw off }
    func inviteLife(chat: String) async throws -> Int { throw off }
    func preview(code: String) async throws -> PeopleChatInvitePreview { throw off }
    func join(code: String, name: String?, cat: String?) async throws -> PeopleChat { throw off }
    func send(chat: String, clientID: UUID, kind: PeopleChatMessage.Kind, text: String, files: [String]) async throws -> PeopleChatMessage { throw off }
    func upload(chat: String, name: String, mime: String, file: URL) async throws -> PeopleChatFile { throw off }
    func download(chat: String, file: String) async throws -> Data { throw off }
    func messages(chat: String, after: Int?, before: Int?, limit: Int) async throws -> PeopleChatPage { throw off }
    func read(chat: String, seq: Int) async throws { throw off }
    func activity(chat: String, state: PeopleChatActivity) async throws { throw off }
    func stream(since: [String: Int]) -> AsyncThrowingStream<PeopleChatStreamEvent, Error> {
        AsyncThrowingStream { $0.finish(throwing: off) }
    }
}
