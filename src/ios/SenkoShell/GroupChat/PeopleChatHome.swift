import SwiftUI

/// The group chat screens: New and Join as sheets over the app; a chat opens in the app's own navigation, as the
/// person's chats do (pushed with Back on a phone, in the detail column on a wide window).
struct PeopleChatPresentation: ViewModifier {
    @ObservedObject var store: PeopleChatStore = .shared
    @ObservedObject var navigation: RootNavigationState
    /// Whether this window is the one links and Home act on, asked each time (the key window changes).
    let target: () -> Bool
    private var isTarget: Bool { target() }

    private var sheet: Binding<PeopleChatRoute?> {
        Binding(get: { if case .chat = store.route { nil } else { isTarget ? store.route : nil } },
                set: { if $0 == nil, store.route != nil, !isChat { store.route = nil } })
    }

    private var isChat: Bool { store.route?.isChat == true }

    /// The store asked for a chat, or stopped showing one: this window's navigation follows. One group chat shows
    /// at a time, in the window that was acted on.
    private func follow(_ route: PeopleChatRoute?) {
        if case .chat(let id) = route {
            if isTarget { if navigation.peopleChatID != id { navigation.showPeopleChat(id) } }
            else if navigation.peopleChatID != id { navigation.closePeopleChat() }
        } else {
            navigation.closePeopleChat()
        }
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: sheet, onDismiss: store.dismissed) { route in
                switch route {
                case .new: PeopleChatNewSheet(store: store)
                case .join(let code): PeopleChatJoinSheet(code: code, store: store)
                case .chat: EmptyView()
                }
            }
            .onChange(of: store.route) { _, route in follow(route) }
            // Back, Home or another chat took the group chat off screen.
            .onChange(of: navigation.peopleChatID) { was, now in
                if let was, was != now, store.route == .chat(id: was) { store.route = nil }
            }
            .onAppear {
                follow(store.route)
                guard isTarget else { return }
                #if DEBUG
                switch PeopleChatLaunch.takeScreen("new", "join", "chat", "people", "invite", "profile", "senko", "attach") {
                case "new": store.route = .new
                case "join": store.route = .join(code: PeopleChatFixture.inviteCode)
                case "chat", "people", "invite", "profile", "senko", "attach": store.route = .chat(id: PeopleChatFixture.tripID)
                default: break
                }
                #endif
            }
    }
}

/// Home's group chat icon in the Ask box: two cats, in the colour of the microphone beside it.
struct PeopleChatHomeEntry: View {
    @ObservedObject var store: PeopleChatStore = .shared

    var body: some View {
        if store.available {
            SenkoIconButton(label: Text("New group chat")) { store.present(.new) } glyph: {
                // Two cats are wider than they are tall: drawn in the large icon box (it reaches past the button's
                // 18 pt glyph box, inside its 48 pt target) so they stand as tall as the microphone beside them.
                Image("HomeGroupChat").renderingMode(.template).resizable().scaledToFit()
                    .frame(width: SenkoIconSize.large, height: SenkoIconSize.large)
                    .fixedSize()
            }
            .accessibilityIdentifier("Home group chat")
        }
    }
}

/// A group chat's row in History, among the person's own chats: the group icon before the title, who said what last,
/// and how many messages are unread.
struct PeopleChatHistoryRow: View {
    let chat: PeopleChat
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: SenkoSpace.s14) {
                VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                    HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s8) {
                        Image("HomeGroupChat").renderingMode(.template).resizable().scaledToFit()
                            .frame(width: SenkoIconSize.inline, height: SenkoIconSize.inline)
                            .foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                        Group {
                            if let title = chat.shownTitle { Text(verbatim: title).readsInOwnDirection(title) }
                            else { Text("Group chat") }
                        }
                        .senkoType(.body, emphasis: true).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    let preview = Self.preview(chat)
                    Text(verbatim: preview).senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .readsInOwnDirection(preview)
                }
                if chat.hasUnread { SenkoBadge(count: chat.unreadCount) }
            }
            .frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea + SenkoSpace.s10, alignment: .leading)
            .padding(.vertical, SenkoSpace.s12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("History group chat \(chat.id)")
        .accessibilityHint(Text("Group chat"))
    }

    /// "Juniper Paws: See you there", or how many people while nothing has been said.
    static func preview(_ chat: PeopleChat) -> String {
        guard let last = chat.lastMessage else { return AppLocalized("\(chat.members.count) people") }
        // A message that is only pictures or files reads as the first one's name.
        let line = last.text.split(whereSeparator: \.isNewline).first.map(String.init) ?? last.files?.first?.name ?? ""
        if last.known == .senko { return "Senko: \(line)" }
        guard let sender = chat.member(last.sender) else { return line }
        return sender.isYou ? AppLocalized("You: \(line)") : "\(sender.name): \(line)"
    }

    /// Whether the chat matches History's search (its title, people and last message).
    static func matches(_ chat: PeopleChat, search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return true }
        let texts = [chat.title ?? "", chat.lastMessage?.text ?? ""] + chat.members.map(\.name)
        return texts.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

/// The dot on History's handle while a group chat has unread messages.
struct PeopleChatUnreadDot: View {
    var body: some View {
        Circle().fill(SenkoColor.ember)
            .frame(width: SenkoSpace.s8, height: SenkoSpace.s8)
            .offset(x: SenkoSpace.s4, y: -SenkoSpace.s2)
            .accessibilityLabel("Unread group chat messages")
    }
}

/// One row of History: the person's own chat, or a group chat.
enum SenkoHistoryEntry: Identifiable {
    case session(ChatSession)
    case groupChat(PeopleChat)

    var id: String {
        switch self {
        case .session(let session): session.id
        case .groupChat(let chat): Self.groupChatID(chat.id)
        }
    }

    /// A group chat's id among History's rows (the person's own chats use theirs).
    static func groupChatID(_ id: String) -> String { "people-chat-\(id)" }

    /// Pinned chats first, as given; then the rest and the group chats together, newest first. `sessions` keep their
    /// own order among themselves (History's, or the search's).
    static func merged(sessions: [ChatSession], groupChats: [PeopleChat]) -> [SenkoHistoryEntry] {
        var entries = sessions.filter(\.isPinned).map(SenkoHistoryEntry.session)
        var waiting = groupChats.sorted { $0.activity > $1.activity }[...]
        for session in sessions where !session.isPinned {
            while let chat = waiting.first, chat.activity > session.updatedAt {
                entries.append(.groupChat(chat))
                waiting = waiting.dropFirst()
            }
            entries.append(.session(session))
        }
        return entries + waiting.map(SenkoHistoryEntry.groupChat)
    }
}

/// When Home starts and stops listening for group chats: the app in front, with a Senko session.
struct PeopleChatWatch: Equatable {
    var phase: ScenePhase
    var signedIn: Bool
}
