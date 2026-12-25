import Foundation
import SwiftUI
import UIKit

/// Which server the store talks to: the real one, or (debug builds, on request) a canned one for screenshots and tests
/// of the screens.
enum PeopleChatLaunch {
    static let fixtureArgument = "--uitest-people-chat"
    /// `--uitest-people-chat-screen=chat|new|join|people`: the screen to open at launch.
    static let screenArgument = "--uitest-people-chat-screen="

    static var usesFixture: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains(fixtureArgument)
        #else
        false
        #endif
    }

    static var service: PeopleChatService {
        #if DEBUG
        if usesFixture { return PeopleChatFixture() }
        #endif
        return PeopleChatBackend()
    }

    /// What runs a `@senko` request: the app's engine, or a canned answer beside the canned server.
    @MainActor static var senko: PeopleChatSenkoRunning {
        #if DEBUG
        if usesFixture { return PeopleChatFixtureSenko() }
        #endif
        return PeopleChatSenkoEngine()
    }

    /// The requested screen, once: the first asker opens it.
    @MainActor static func takeScreen(_ names: String...) -> String? {
        guard !screenTaken.isSuperset(of: names), let screen = requestedScreen, names.contains(screen) else { return nil }
        screenTaken.formUnion(names)
        return screen
    }
    @MainActor private static var screenTaken: Set<String> = []

    static var requestedScreen: String? {
        #if DEBUG
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(screenArgument) }
            .map { String($0.dropFirst(screenArgument.count)) }
        #else
        nil
        #endif
    }
}

#if DEBUG
/// Senko with sample data: it thinks for a moment, then answers the same thing.
@MainActor final class PeopleChatFixtureSenko: PeopleChatSenkoRunning {
    var outcome = PeopleChatSenkoOutcome.answer("""
        Saturday looks best: **dry until 4 pm**, then light rain. Leave by 9 to beat the queue at the ferry.

        ```table
        {"title":"Saturday","columns":["Time","Sky","Rain"],"rows":[["9:00","Sunny","0%"],["13:00","Cloudy","10%"],["16:00","Light rain","60%"]]}
        ```
        """)
    var thinks: Duration = .seconds(3)
    private(set) var requests: [(request: String, context: String)] = []

    func answer(request: String, context: String, progress: @escaping @MainActor (PeopleChatSenkoLive) -> Void) async -> PeopleChatSenkoOutcome {
        requests.append((request, context))
        progress(PeopleChatSenkoLive(reply: ChatMessage(role: .assistant, content: "", blocks: [
            AssistantBlock(kind: .shellTool(command: "calendar list --day saturday"), content: "", toolStatus: .success, toolUseId: "1"),
            AssistantBlock(kind: .shellTool(command: "weather Annecy --day saturday"), content: "", toolStatus: .running, toolUseId: "2"),
        ]), model: AIChatViewModel()))
        do { try await Task.sleep(for: thinks) } catch { return .failed }
        return outcome
    }
}

/// A small made-up server held in memory: two chats, a few people, and answers to everything the screens ask.
actor PeopleChatFixture: PeopleChatService {
    static let tripID = "fixture-trip"
    static let inviteCode = "g_fixtureInviteCode0000000000000"

    private var chats: [PeopleChat]
    private var messages: [String: [PeopleChatMessage]]
    private var listeners: [UUID: AsyncThrowingStream<PeopleChatStreamEvent, Error>.Continuation] = [:]

    init() {
        let now = Date()
        func at(_ minutes: Double) -> String { ISO8601DateFormatter().string(from: now.addingTimeInterval(-minutes * 60)) }
        let me = PeopleChatMember(id: "m-me", name: "Maple Whiskers", cat: "sage-ginger", you: true)
        let juniper = PeopleChatMember(id: "m-2", name: "Juniper Paws", cat: "lilac-grey", you: false, online: true)
        let biscuit = PeopleChatMember(id: "m-3", name: "Biscuit Mittens", cat: "peach-cream", you: false, online: true)
        let pepper = PeopleChatMember(id: "m-4", name: "Pepper Socks", cat: "sand-black", you: false)
        func message(_ seq: Int, _ kind: String, _ sender: String?, _ text: String, _ minutes: Double,
                     files: [PeopleChatFile]? = nil) -> PeopleChatMessage {
            PeopleChatMessage(id: "trip-\(seq)", seq: seq, kind: kind, sender: sender, text: text, createdAt: at(minutes), files: files)
        }
        let trip = [
            message(1, "event", nil, "Juniper Paws joined", 190),
            message(2, "event", nil, "Biscuit Mittens joined", 188),
            message(3, "text", "m-2", "Are we still on for Saturday? I can drive if we leave before 9.", 64),
            message(4, "text", "m-me", "Yes! Leaving at 8:30 works. I'll bring coffee for everyone.", 61,
                    files: [PeopleChatFile(id: "f-flask", name: "flask.png", mime: "image/png", size: 96_256)]),
            message(5, "text", "m-3", "Perfect. Does anyone know how long the lake trail is?", 58),
            message(6, "senko", "m-3", "**Lake trail** is a 7.4 km loop with about 210 m of climbing. Most people finish in 2 to 2.5 hours.\n\n- Start at the north car park: it fills by 10:00\n- The east side has the shade\n- Water tap at the halfway hut", 57,
                    files: [PeopleChatFile(id: "f-map", name: "lake-trail.png", mime: "image/png", size: 184_320),
                            PeopleChatFile(id: "f-route", name: "lake-trail.gpx", mime: "application/gpx+xml", size: 24_576)]),
            message(7, "text", "m-2", "Great, so we're back for lunch. I'll book the table for 1:30.", 12,
                    files: [PeopleChatFile(id: "f-table", name: "terrace.png", mime: "image/png", size: 142_336),
                            PeopleChatFile(id: "f-menu", name: "lunch-menu.pdf", mime: "application/pdf", size: 61_440)]),
            message(8, "text", "m-4", "Count me in 🙌", 3),
        ]
        let supper = PeopleChatMessage(id: "supper-1", seq: 1, kind: "text", sender: "s-2",
                                       text: "Who's bringing dessert on Friday?", createdAt: at(1500))
        chats = [
            PeopleChat(id: Self.tripID, title: "Weekend trip", createdBy: "m-me", createdAt: at(200),
                       members: [me, juniper, biscuit, pepper], former: [], lastSeq: 8, readSeq: 6, lastMessage: trip[7]),
            PeopleChat(id: "fixture-supper", title: "Supper club", createdBy: "s-2", createdAt: at(3000),
                       members: [PeopleChatMember(id: "s-me", name: "Clover Tail", cat: "sand-white", you: true),
                                 PeopleChatMember(id: "s-2", name: "Mochi Bean", cat: "peach-black", you: false)],
                       former: [], lastSeq: 1, readSeq: 1, lastMessage: supper),
        ]
        messages = [Self.tripID: trip, "fixture-supper": [supper]]
    }

    private func index(_ id: String) throws -> Int {
        guard let index = chats.firstIndex(where: { $0.id == id }) else { throw PeopleChatError(code: "chat_not_found", status: 404) }
        return index
    }

    private func emit(_ event: PeopleChatStreamEvent) { for listener in listeners.values { listener.yield(event) } }

    /// Uploads by id: what was sent, for the tests to read.
    private(set) var uploads: [String: (file: PeopleChatFile, bytes: Data)] = [:]

    private func append(_ kind: String, sender: String?, text: String, to id: String,
                        files: [PeopleChatFile]? = nil) throws -> PeopleChatMessage {
        let at = try index(id)
        let seq = chats[at].lastSeq + 1
        let message = PeopleChatMessage(id: UUID().uuidString, seq: seq, kind: kind, sender: sender, text: text,
                                        createdAt: ISO8601DateFormatter().string(from: Date()), files: files)
        messages[id, default: []].append(message)
        chats[at].lastSeq = seq
        if kind != "event" { chats[at].lastMessage = message }
        emit(PeopleChatStreamEvent(event: "message", chat: id, message: message, member: nil, state: nil))
        return message
    }

    func chats() async throws -> [PeopleChat] { chats }

    func create(title: String?) async throws -> PeopleChat {
        let chat = PeopleChat(id: UUID().uuidString, title: title, createdBy: "new-me",
                              createdAt: ISO8601DateFormatter().string(from: Date()),
                              members: [PeopleChatMember(id: "new-me", name: "Hazel Pounce", cat: "lilac-cream", you: true)],
                              former: [], lastSeq: 0, readSeq: 0, lastMessage: nil)
        chats.append(chat)
        messages[chat.id] = []
        return chat
    }

    func rename(chat: String, title: String) async throws -> PeopleChat {
        let at = try index(chat)
        chats[at].title = title
        _ = try append("event", sender: nil, text: "Group renamed to \(title)", to: chat)
        return chats[at]
    }

    func setProfile(chat: String, name: String?, cat: String?) async throws -> PeopleChat {
        let at = try index(chat)
        guard let mine = chats[at].members.firstIndex(where: \.isYou) else { return chats[at] }
        if let name {
            if chats[at].members.contains(where: { !$0.isYou && $0.name.lowercased() == name.lowercased() }) {
                throw PeopleChatError(code: "name_taken", status: 409)
            }
            chats[at].members[mine].name = name
        }
        if let cat { chats[at].members[mine].cat = cat }
        return chats[at]
    }

    func suggestion(chat: String) async throws -> PeopleChatSuggestion {
        let names = ["Sorrel Purr", "Nutmeg Tumble", "Willow Pounce", "Fig Whisker"]
        return PeopleChatSuggestion(name: names.randomElement()!,
                                    cat: "\(PeopleCat.tints.randomElement()!)-\(PeopleCat.furs.randomElement()!)")
    }

    func remove(chat: String, member: String) async throws {
        let at = try index(chat)
        guard let gone = chats[at].members.first(where: { $0.id == member }) else { return }
        if gone.isYou { chats.remove(at: at); return }
        chats[at].members.removeAll { $0.id == member }
        chats[at].former = (chats[at].former ?? []) + [gone]
        _ = try append("event", sender: nil, text: "\(gone.name) was removed", to: chat)
    }

    func newInvite(chat: String) async throws -> PeopleChatInvite {
        PeopleChatInvite(code: Self.inviteCode, url: "https://senko.computer/g/\(Self.inviteCode)", expiresIn: 86400)
    }

    func inviteLife(chat: String) async throws -> Int { 0 }

    func preview(code: String) async throws -> PeopleChatInvitePreview {
        guard code == Self.inviteCode else { throw PeopleChatError(code: "invite_invalid", status: 404) }
        return PeopleChatInvitePreview(title: "Book club", people: 3, invitedBy: "Olive Paws", expiresIn: 77400,
                                       suggestion: PeopleChatSuggestion(name: "Hazel Pounce", cat: "lilac-cream"), joined: false)
    }

    func join(code: String, name: String?, cat: String?) async throws -> PeopleChat {
        guard code == Self.inviteCode else { throw PeopleChatError(code: "invite_invalid", status: 404) }
        if let joined = chats.first(where: { $0.id == "fixture-book" }) { return joined }
        let me = PeopleChatMember(id: "b-me", name: name ?? "Hazel Pounce", cat: cat ?? "lilac-cream", you: true)
        let chat = PeopleChat(id: "fixture-book", title: "Book club", createdBy: "b-2",
                              createdAt: ISO8601DateFormatter().string(from: Date()),
                              members: [PeopleChatMember(id: "b-2", name: "Olive Paws", cat: "sage-white", you: false), me],
                              former: [], lastSeq: 0, readSeq: 0, lastMessage: nil)
        chats.append(chat)
        messages[chat.id] = []
        _ = try append("event", sender: nil, text: "\(me.name) joined", to: chat.id)
        return chats[try index(chat.id)]
    }

    func send(chat: String, clientID: UUID, kind: PeopleChatMessage.Kind, text: String, files: [String]) async throws -> PeopleChatMessage {
        let at = try index(chat)
        let carried = try files.map { id -> PeopleChatFile in
            guard let kept = uploads[id] else { throw PeopleChatError(code: "invalid_files", status: 400) }
            return kept.file
        }
        return try append(kind.rawValue, sender: chats[at].me?.id, text: text, to: chat, files: carried.isEmpty ? nil : carried)
    }

    func upload(chat: String, name: String, mime: String, file: URL) async throws -> PeopleChatFile {
        _ = try index(chat)
        let bytes = try Data(contentsOf: file)
        let kept = PeopleChatFile(id: UUID().uuidString.lowercased(), name: name, mime: mime, size: bytes.count)
        uploads[kept.id] = (kept, bytes)
        return kept
    }

    func download(chat: String, file: String) async throws -> Data {
        _ = try index(chat)
        if let kept = uploads[file] { return kept.bytes }
        return await PeopleChatFixturePicture.png()
    }

    func messages(chat: String, after: Int?, before: Int?, limit: Int) async throws -> PeopleChatPage {
        let at = try index(chat)
        var all = messages[chat] ?? []
        if let after { all = Array(all.filter { $0.seq > after }.prefix(limit)) } else {
            if let before { all = all.filter { $0.seq < before } }
            all = Array(all.suffix(limit))
        }
        return PeopleChatPage(messages: all, lastSeq: chats[at].lastSeq)
    }

    func read(chat: String, seq: Int) async throws {
        let at = try index(chat)
        chats[at].readSeq = min(max(chats[at].readSeq, seq), chats[at].lastSeq)
    }

    func activity(chat: String, state: PeopleChatActivity) async throws {}

    private func listen(_ id: UUID, _ continuation: AsyncThrowingStream<PeopleChatStreamEvent, Error>.Continuation) {
        listeners[id] = continuation
        // Someone is always about to say something in the trip chat.
        continuation.yield(PeopleChatStreamEvent(event: "activity", chat: Self.tripID, message: nil, member: "m-2", state: "typing"))
    }

    private func drop(_ id: UUID) { listeners[id] = nil }

    nonisolated func stream(since: [String: Int]) -> AsyncThrowingStream<PeopleChatStreamEvent, Error> {
        AsyncThrowingStream { continuation in
            let id = UUID()
            Task { await self.listen(id, continuation) }
            continuation.onTermination = { _ in Task { await self.drop(id) } }
        }
    }
}
#endif

/// A drawn stand-in for the sample chat's picture: a lake, a shore and a trail. Only the screens ask for it.
@MainActor enum PeopleChatFixturePicture {
    static func png() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 960, height: 540)).pngData { context in
            UIColor(SenkoColor.raised).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 960, height: 540))
            UIColor(SenkoColor.line).setFill()
            UIBezierPath(ovalIn: CGRect(x: 140, y: 120, width: 680, height: 320)).fill()
            UIColor(SenkoColor.secondary).setFill()
            UIBezierPath(ovalIn: CGRect(x: 220, y: 170, width: 520, height: 220)).fill()
            let trail = UIBezierPath(ovalIn: CGRect(x: 180, y: 145, width: 600, height: 270))
            trail.lineWidth = 8
            trail.setLineDash([22, 16], count: 2, phase: 0)
            UIColor(SenkoColor.ember).setStroke()
            trail.stroke()
        }
    }
}
