import Foundation
import SwiftUI

/// What the group chat screens show over the app: one of these at a time.
/// A group chat as a destination of the app's navigation, beside the person's own chats.
struct PeopleChatDestination: Hashable, Identifiable {
    let id: String
}

enum PeopleChatRoute: Identifiable, Equatable {
    case new
    case join(code: String)
    case chat(id: String)

    var isChat: Bool { if case .chat = self { true } else { false } }

    var id: String {
        switch self {
        case .new: "new"
        case .join(let code): "join:\(code)"
        case .chat(let id): "chat:\(id)"
        }
    }
}

/// A message the person sent that the server has not confirmed yet.
struct PeopleChatOutgoing: Identifiable, Equatable {
    let id: UUID
    var text: String
    /// Pictures and files the message carries, copied aside on this phone until it is sent.
    var files: [PeopleChatSenkoFile] = []
    /// The server's id for each file already kept there, by where it is on this phone: a retry sends the rest only.
    var kept: [URL: String] = [:]
    /// The chat's last message when this was written; the stored copy has a later one.
    var afterSeq: Int
    var failed = false
}

/// The app's group chats: the list, each open chat's messages, and the live stream that keeps both current. Group
/// chats live on the server; nothing here is saved on the phone.
@MainActor final class PeopleChatStore: ObservableObject {
    static let shared = PeopleChatStore(service: PeopleChatLaunch.service, senko: PeopleChatLaunch.senko)

    static let pageSize = 50
    static let typingLife: Duration = .seconds(6)
    static let typingEvery: TimeInterval = 4
    private static let availableKey = "peopleChatAvailableV1"

    /// False until the server has answered the list once: the Home icon and the rows stay hidden while group chat is
    /// switched off on the server.
    @Published private(set) var available: Bool
    @Published private(set) var chats: [PeopleChat] = []
    @Published private(set) var messages: [String: [PeopleChatMessage]] = [:]
    @Published private(set) var outgoing: [String: [PeopleChatOutgoing]] = [:]
    /// Chat id → member id → what they are doing right now.
    @Published private(set) var activity: [String: [String: PeopleChatActivity]] = [:]
    /// Chats whose earliest message is loaded.
    @Published private(set) var reachedStart: Set<String> = []
    @Published var route: PeopleChatRoute?
    /// The screen to show once the one on screen has gone (a sheet has to finish closing before the next opens).
    private var nextRoute: PeopleChatRoute?
    /// Links made in this run of the app, with when they stop working. A link cannot be read back from the server.
    private var invites: [String: (invite: PeopleChatInvite, ends: Date)] = [:]

    /// Chats where Senko is working on this person's request right now.
    @Published private(set) var senkoWorking: Set<String> = []
    /// Chat id → what Senko has done so far for this person's request. Never sent anywhere: it can hold their data.
    @Published private(set) var senkoRun: [String: PeopleChatSenkoLive] = [:]
    /// Chat id → something only this person is told about their request (their allowance, Senko not being there).
    @Published var senkoNotice: [String: String] = [:]
    private var senkoRuns: [String: Task<Void, Never>] = [:]
    private let senko: PeopleChatSenkoRunning?

    private let service: PeopleChatService
    private let defaults: UserDefaults
    private var streamTask: Task<Void, Never>?
    /// Which run of the stream loop is the current one: an older run that ends late leaves the newer one alone.
    private var streamRun = UUID()
    private var activityExpiry: [String: Task<Void, Never>] = [:]
    private var lastTyping: [String: Date] = [:]
    /// The chat on screen: its new messages are read as they arrive.
    private(set) var visibleChat: String?

    /// Where files read from the server are kept on this phone.
    private let filesFolder: URL

    init(service: PeopleChatService, senko: PeopleChatSenkoRunning? = nil, defaults: UserDefaults = .standard,
         filesFolder: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("people-chat")) {
        self.filesFolder = filesFolder
        self.service = service
        self.senko = senko
        self.defaults = defaults
        available = defaults.bool(forKey: Self.availableKey)
    }

    var unreadChats: Int { chats.filter(\.hasUnread).count }

    func chat(_ id: String) -> PeopleChat? { chats.first { $0.id == id } }

    // MARK: Screens

    /// Shows `next`, after the screen that is up (if any) has closed.
    func present(_ next: PeopleChatRoute) {
        // Only a sheet has to close first: a chat is a pushed screen, replaced in place.
        guard let shown = route, shown != next, !shown.isChat else { route = next; return }
        nextRoute = next
        route = nil
    }

    /// A group chat screen finished closing.
    func dismissed() {
        guard let next = nextRoute else { return }
        nextRoute = nil
        route = next
    }

    // MARK: Staying current

    /// Loads the list and listens for changes until `stop()`. Safe to call again.
    func start() {
        guard streamTask == nil else { return }
        let run = UUID()
        streamRun = run
        streamTask = Task { [weak self] in await self?.run(run) }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        streamRun = UUID()
    }

    /// The Senko session ended: nothing of the chats stays on screen.
    func signedOut() {
        stop()
        chats = []
        messages = [:]
        outgoing = [:]
        activity = [:]
        senkoRuns.values.forEach { $0.cancel() }
        senkoRun = [:]
        senkoNotice = [:]
        invites = [:]
        reachedStart = []
        route = nil
        nextRoute = nil
    }

    /// This run of the loop is over; `start()` may begin another.
    private func ended(_ run: UUID) {
        guard streamRun == run else { return }
        streamTask = nil
    }

    /// Where the stream starts for each chat: after the last message held, or after the list's last one for a chat
    /// that has not been opened. An opened chat with nothing in it starts from the beginning.
    var streamPositions: [String: Int] {
        var positions: [String: Int] = [:]
        for chat in chats { positions[chat.id] = messages[chat.id].map { $0.last?.seq ?? 0 } ?? chat.lastSeq }
        return positions
    }

    private func run(_ run: UUID) async {
        var wait: Duration = .seconds(2)
        while !Task.isCancelled, streamRun == run {
            do {
                try await refresh()
                // Someone in no group chat, with none on screen, keeps no connection open.
                guard !chats.isEmpty || route != nil else { ended(run); return }
                for try await event in service.stream(since: streamPositions) {
                    wait = .seconds(2)
                    await apply(event)
                }
            } catch let error as PeopleChatError where error.isSwitchedOff {
                if streamRun == run { setAvailable(false) }
                ended(run)
                return
            } catch {
                // Never reached the server (no Senko session, or offline at launch): the next time the app comes to
                // the front tries again, instead of asking every few seconds for a feature the person may not have.
                guard available, !Task.isCancelled else { ended(run); return }
                wait = min(wait * 2, .seconds(30))
            }
            try? await Task.sleep(for: wait)
        }
        ended(run)
    }

    func refresh() async throws {
        let list = try await service.chats()
        setAvailable(true)
        chats = Self.ordered(list)
        let ids = Set(list.map(\.id))
        // A chat that is gone while its screen is up (removed, or deleted, while the app was away) closes.
        if case .chat(let id) = route, !ids.contains(id) { route = nil }
        for id in messages.keys where !ids.contains(id) { forget(id) }
    }

    private func setAvailable(_ value: Bool) {
        if available != value { available = value }
        defaults.set(value, forKey: Self.availableKey)
    }

    static func ordered(_ chats: [PeopleChat]) -> [PeopleChat] {
        chats.sorted { ($0.activity, $0.id) > ($1.activity, $1.id) }
    }

    func apply(_ event: PeopleChatStreamEvent) async {
        guard let id = event.chat else { return }
        switch event.event {
        case "message":
            guard let message = event.message else { return }
            await received(message, in: id)
        case "chat":
            try? await refresh()
        case "activity":
            guard let member = event.member, let state = event.state.flatMap(PeopleChatActivity.init) else { return }
            setActivity(state, member: member, chat: id)
        case "presence":
            guard let member = event.member, let online = event.online,
                  let chat = chats.firstIndex(where: { $0.id == id }),
                  let index = chats[chat].members.firstIndex(where: { $0.id == member }) else { return }
            chats[chat].members[index].online = online
            // Someone who closed the app is not typing any more.
            if !online { setActivity(.idle, member: member, chat: id) }
        case "gone":
            forget(id)
            chats.removeAll { $0.id == id }
            if route == .chat(id: id) { route = nil }
        default: break
        }
    }

    private func received(_ message: PeopleChatMessage, in id: String) async {
        guard let index = chats.firstIndex(where: { $0.id == id }) else {
            // A chat this phone has not heard of yet (joined on another screen): the list has it.
            try? await refresh()
            return
        }
        if message.seq > chats[index].lastSeq { chats[index].lastSeq = message.seq }
        if message.known != .event, message.seq >= (chats[index].lastMessage?.seq ?? 0) {
            chats[index].lastMessage = message
        }
        if let sender = message.sender { setActivity(.idle, member: sender, chat: id) }
        chats = Self.ordered(chats)
        if let held = messages[id] {
            let last = held.last?.seq ?? 0
            if message.seq == last + 1 || held.contains(where: { $0.id == message.id }) {
                insert([message], in: id)
            } else if message.seq > last + 1 {
                // A gap: the list of messages has the truth.
                await catchUp(id)
            }
        }
        if visibleChat == id { await markRead(id) }
    }

    private func forget(_ id: String) {
        messages[id] = nil
        outgoing[id] = nil
        activity[id] = nil
        invites[id] = nil
        reachedStart.remove(id)
    }

    private func insert(_ new: [PeopleChatMessage], in id: String) {
        var held = messages[id] ?? []
        let known = Set(held.map(\.id))
        let fresh = new.filter { !known.contains($0.id) }
        held.append(contentsOf: fresh)
        held.sort { $0.seq < $1.seq }
        messages[id] = held
        // A sent message is stored now: its waiting copy goes. One stored message takes one waiting copy, the
        // earliest, so the same words sent twice stay two messages.
        if let mine = chat(id)?.me?.id, var waiting = outgoing[id], !waiting.isEmpty {
            for message in fresh where message.sender == mine {
                if let index = waiting.firstIndex(where: { !$0.failed && $0.text == message.text && message.seq > $0.afterSeq }) {
                    waiting.remove(at: index)
                }
            }
            outgoing[id] = waiting
        }
    }

    // MARK: One chat

    /// The chat came on screen: its latest messages load and count as read.
    func show(_ id: String) async {
        visibleChat = id
        // Until the first page arrives (the chat stays on its spinner while offline).
        while messages[id] == nil, visibleChat == id, !Task.isCancelled {
            if let page = try? await service.messages(chat: id, after: nil, before: nil, limit: Self.pageSize) {
                if page.messages.count < Self.pageSize { reachedStart.insert(id) }
                insert(page.messages, in: id)
            } else {
                try? await Task.sleep(for: .seconds(2))
            }
        }
        guard messages[id] != nil else { return }
        // Whatever arrived while the page loaded, or while the chat was off screen.
        await catchUp(id)
        await markRead(id)
    }

    func hide(_ id: String) {
        if visibleChat == id { visibleChat = nil }
    }

    private func catchUp(_ id: String) async {
        while let held = messages[id],
              let page = try? await service.messages(chat: id, after: held.last?.seq ?? 0, before: nil, limit: 100),
              !page.messages.isEmpty {
            insert(page.messages, in: id)
            if page.messages.count < 100 { break }
        }
    }

    func loadEarlier(_ id: String) async {
        guard !reachedStart.contains(id), let first = messages[id]?.first?.seq, first > 1 else {
            reachedStart.insert(id)
            return
        }
        guard let page = try? await service.messages(chat: id, after: nil, before: first, limit: Self.pageSize) else { return }
        if page.messages.count < Self.pageSize { reachedStart.insert(id) }
        insert(page.messages, in: id)
    }

    private func markRead(_ id: String) async {
        guard let index = chats.firstIndex(where: { $0.id == id }), chats[index].hasUnread else { return }
        let seq = chats[index].lastSeq
        chats[index].readSeq = seq
        try? await service.read(chat: id, seq: seq)
    }

    /// `files`: copies this store now owns. They are removed from this phone once sent, or when the message is discarded.
    func send(_ text: String, files: [PeopleChatSenkoFile] = [], in id: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !files.isEmpty else { return }
        let item = PeopleChatOutgoing(id: UUID(), text: trimmed, files: files, afterSeq: chat(id)?.lastSeq ?? 0)
        outgoing[id, default: []].append(item)
        lastTyping[id] = nil
        Task { await deliver(item, in: id) }
    }

    func retry(_ item: PeopleChatOutgoing, in id: String) {
        guard let index = outgoing[id]?.firstIndex(where: { $0.id == item.id }) else { return }
        outgoing[id]?[index].failed = false
        // The store's own copy: it knows which files the server already has.
        if let current = outgoing[id]?[index] { Task { await deliver(current, in: id) } }
    }

    func discard(_ item: PeopleChatOutgoing, in id: String) {
        outgoing[id]?.removeAll { $0.id == item.id }
        for file in item.files { try? FileManager.default.removeItem(at: file.url) }
    }

    private func deliver(_ item: PeopleChatOutgoing, in id: String) async {
        var item = item
        // Pictures go up smaller, made so off the main thread. A retry finds them already done.
        let files = item.files
        let slim = await Task.detached(priority: .userInitiated) { files.map(PeopleChatSenko.slimmed) }.value
        if slim != files {
            item.files = slim
            if let index = outgoing[id]?.firstIndex(where: { $0.id == item.id }) { outgoing[id]?[index].files = slim }
        }
        do {
            var kept = item.kept
            for file in item.files where kept[file.url] == nil {
                kept[file.url] = try await service.upload(chat: id, name: file.name, mime: file.mime, file: file.url).id
                if let index = outgoing[id]?.firstIndex(where: { $0.id == item.id }) { outgoing[id]?[index].kept = kept }
            }
            // The same client id on a retry: the server keeps one copy.
            let stored = try await service.send(chat: id, clientID: item.id, kind: .text, text: item.text,
                                                files: item.files.compactMap { kept[$0.url] })
            await received(stored, in: id)
            outgoing[id]?.removeAll { $0.id == item.id }
            for file in item.files { try? FileManager.default.removeItem(at: file.url) }
            if let request = PeopleChatSenko.request(in: item.text) { askSenko(request, asked: stored, in: id) }
        } catch {
            guard let index = outgoing[id]?.firstIndex(where: { $0.id == item.id }) else { return }
            outgoing[id]?[index].failed = true
            // The server no longer has a file it kept for this message (it drops unused ones): the next try sends all.
            if (error as? PeopleChatError)?.code == "invalid_files" { outgoing[id]?[index].kept = [:] }
        }
    }

    // MARK: @senko

    static let senkoBeat: Duration = .seconds(4)

    /// The chat as Senko is told about it, after loading the earlier messages this phone has not shown yet.
    private func wholeChat(_ id: String, upTo seq: Int) async -> String {
        var pages = 0
        while !reachedStart.contains(id), pages < PeopleChatSenko.contextPages,
              (messages[id] ?? []).reduce(0, { $0 + $1.text.count }) < PeopleChatSenko.contextLength {
            pages += 1
            let held = messages[id]?.count ?? 0
            await loadEarlier(id)
            if (messages[id]?.count ?? 0) == held { break }
        }
        return PeopleChatSenko.context(messages[id] ?? [], chat: chat(id), upTo: seq)
    }

    /// The person called Senko: it runs on this phone, and only its finished answer is posted.
    private func askSenko(_ request: String, asked: PeopleChatMessage, in id: String) {
        guard let senko else { return }
        guard senkoRuns[id] == nil else {
            senkoNotice[id] = AppLocalized("Senko is still working on your last request.")
            return
        }
        senkoNotice[id] = nil
        senkoWorking.insert(id)
        senkoRuns[id] = Task { [weak self, service] in
            // Senko reads the whole chat, not only the part this phone has shown so far.
            let context = await self?.wholeChat(id, upTo: asked.seq) ?? ""
            // The others' "Senko is working for …" line fades by itself: it is said again while the run lasts.
            let beat = Task {
                while !Task.isCancelled {
                    try? await service.activity(chat: id, state: .senko)
                    try? await Task.sleep(for: Self.senkoBeat)
                }
            }
            let outcome = await senko.answer(request: request, context: context) { reply in self?.senkoRun[id] = reply }
            beat.cancel()
            try? await service.activity(chat: id, state: .idle)
            await self?.finishSenko(outcome, in: id)
        }
    }

    /// The person stopped their request: the run ends and the chat is told Senko did not finish.
    func stopSenko(in id: String) { senkoRuns[id]?.cancel() }

    private func finishSenko(_ outcome: PeopleChatSenkoOutcome, in id: String) async {
        defer {
            senkoRuns[id] = nil
            senkoWorking.remove(id)
            senkoRun[id] = nil
        }
        let text: String
        switch outcome {
        case .answer(let answer, _): text = PeopleChatSenko.posted(answer)
        case .failed: text = AppLocalized("Senko couldn't finish this one.")
        case .allowance:
            senkoNotice[id] = AppLocalized("You've used up your Senko allowance, so nothing was posted.")
            return
        case .unavailable:
            senkoNotice[id] = AppLocalized("Senko isn't available on this phone right now, so nothing was posted.")
            return
        }
        var carried: [PeopleChatSenkoFile] = []
        if case .answer(_, let files) = outcome { carried = files }
        defer { for file in carried { try? FileManager.default.removeItem(at: file.url) } }
        // A file that cannot be sent is left out: the words still arrive.
        var sent: [String] = []
        for file in carried {
            for _ in 0..<2 {
                if let kept = try? await service.upload(chat: id, name: file.name, mime: file.mime, file: file.url) {
                    sent.append(kept.id)
                    break
                }
            }
        }
        // The same client id on each try: the server keeps one copy.
        let client = UUID()
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            if let stored = try? await service.send(chat: id, clientID: client, kind: .senko, text: text, files: sent) {
                await received(stored, in: id)
                return
            }
        }
        senkoNotice[id] = AppLocalized("Senko's answer couldn't be posted. Check your connection and ask again.")
    }

    /// A file of a chat's message on this phone, read from the server the first time. Nil when it cannot be read now.
    /// The name on disk is the sender's, cleaned: it is only ever a name inside this chat's own folder.
    func localFile(chat: String, file: PeopleChatFile) async -> URL? {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        guard !chat.isEmpty, !file.id.isEmpty, chat.count <= 64, file.id.count <= 64,
              chat.unicodeScalars.allSatisfy(safe.contains), file.id.unicodeScalars.allSatisfy(safe.contains) else { return nil }
        var name = String(String.UnicodeScalarView(file.name.unicodeScalars.map { scalar in
            scalar == "/" || scalar == "\\" || scalar.value < 0x20 ? "_" : scalar
        })).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        name = name.isEmpty ? "file" : String(name.prefix(80))
        let folder = filesFolder.appendingPathComponent(chat).appendingPathComponent(file.id)
        let kept = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: kept.path) { return kept }
        guard let bytes = try? await service.download(chat: chat, file: file.id) else { return nil }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try bytes.write(to: kept, options: .atomic)
        } catch { return nil }
        return kept
    }

    /// The person is writing: the others see it, at most one signal every few seconds.
    func typed(in id: String, empty: Bool) {
        if empty {
            guard lastTyping[id] != nil else { return }
            lastTyping[id] = nil
            Task { try? await service.activity(chat: id, state: .idle) }
            return
        }
        if let last = lastTyping[id], Date().timeIntervalSince(last) < Self.typingEvery { return }
        lastTyping[id] = Date()
        Task { try? await service.activity(chat: id, state: .typing) }
    }

    private func setActivity(_ state: PeopleChatActivity, member: String, chat id: String) {
        let key = id + "/" + member
        activityExpiry[key]?.cancel()
        activityExpiry[key] = nil
        if state == .idle || chat(id)?.me?.id == member {
            if activity[id]?[member] != nil { activity[id]?[member] = nil }
            return
        }
        activity[id, default: [:]][member] = state
        // Nobody says "stopped" when they put the phone down: the line fades by itself.
        activityExpiry[key] = Task { [weak self] in
            try? await Task.sleep(for: Self.typingLife)
            guard !Task.isCancelled else { return }
            self?.activity[id]?[member] = nil
        }
    }

    // MARK: Chats, people and links

    private func keep(_ chat: PeopleChat) {
        chats.removeAll { $0.id == chat.id }
        chats = Self.ordered(chats + [chat])
    }

    @discardableResult func create(title: String) async throws -> PeopleChat {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let chat = try await service.create(title: trimmed.isEmpty ? nil : trimmed)
        keep(chat)
        // The stream in flight does not know this chat: a new one does.
        stop()
        start()
        return chat
    }

    func rename(_ id: String, title: String) async throws {
        keep(try await service.rename(chat: id, title: title.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    func setProfile(_ id: String, name: String?, cat: String?) async throws {
        keep(try await service.setProfile(chat: id, name: name?.trimmingCharacters(in: .whitespacesAndNewlines), cat: cat))
    }

    func suggestion(_ id: String) async throws -> PeopleChatSuggestion { try await service.suggestion(chat: id) }

    /// Leaves the chat (the last person out deletes it).
    func leave(_ id: String) async throws {
        guard let me = chat(id)?.me else { return }
        try await service.remove(chat: id, member: me.id)
        forget(id)
        chats.removeAll { $0.id == id }
        if route == .chat(id: id) { route = nil }
    }

    func remove(_ member: PeopleChatMember, from id: String) async throws {
        try await service.remove(chat: id, member: member.id)
        // Removing someone turns the link off.
        invites[id] = nil
        try? await refresh()
    }

    /// A new link; any earlier one stops working.
    func makeInvite(_ id: String) async throws {
        let invite = try await service.newInvite(chat: id)
        objectWillChange.send()
        invites[id] = (invite, Date().addingTimeInterval(TimeInterval(invite.expiresIn)))
    }

    /// The link made in this run of the app, while it still works.
    func invite(for id: String) -> PeopleChatInvite? {
        guard let held = invites[id], held.ends > Date() else { return nil }
        return held.invite
    }

    func inviteSecondsLeft(_ id: String) -> Int {
        invites[id].map { max(0, Int($0.ends.timeIntervalSinceNow)) } ?? 0
    }

    /// Seconds an earlier link still works; nil when the server did not say.
    func inviteLife(_ id: String) async -> Int? { try? await service.inviteLife(chat: id) }

    func preview(code: String) async throws -> PeopleChatInvitePreview { try await service.preview(code: code) }

    @discardableResult func join(code: String, name: String?, cat: String?) async throws -> PeopleChat {
        let chat = try await service.join(code: code, name: name, cat: cat)
        keep(chat)
        // The stream in flight does not know this chat: a new one does.
        stop()
        start()
        return chat
    }

    /// An invitation link was opened: the join sheet shows over whatever is on screen.
    func openInvite(_ code: String) {
        present(.join(code: code))
        start()
    }
}

extension PeopleChatError {
    /// What the person reads for a refusal.
    var message: String {
        switch code {
        case "invite_invalid": AppLocalized("This invitation no longer works. Ask for a new link.")
        case "chat_full": AppLocalized("This group chat is full. A group chat holds 8 people.")
        case "chat_limit": AppLocalized("You are in 50 group chats. Leave one to join another.")
        case "name_taken": AppLocalized("Someone in this chat already has that name.")
        case "invalid_name": AppLocalized("Use a name of 1 to 40 characters.")
        case "invalid_title": AppLocalized("Use a title of 1 to 60 characters on one line.")
        case "slow_down": AppLocalized("That was fast. Wait a moment and try again.")
        case "not_allowed": AppLocalized("Only the person who started the chat can do that.")
        case "chat_not_found", "member_not_found": AppLocalized("This group chat is no longer here.")
        default: AppLocalized("Couldn't reach Senko. Check your connection and try again.")
        }
    }
}

extension Error {
    var peopleChatMessage: String { (self as? PeopleChatError ?? .unavailable).message }
}
