import SwiftUI
import UIKit

/// "23 hours", "40 minutes": how long a link still works.
enum PeopleChatLinkLife {
    static func text(seconds: Int) -> String {
        let seconds = max(seconds, 60)
        let amount: Duration = .seconds(seconds >= 3600 ? seconds / 3600 * 3600 : seconds / 60 * 60)
        let units: Set<Duration.UnitsFormatStyle.Unit> = seconds >= 3600 ? [.hours] : [.minutes]
        return amount.formatted(.units(allowed: units, width: .wide))
    }
}

/// The person's cat in one chat: the picture, the name, and a way to get another.
struct PeopleChatCatEditor: View {
    @Binding var name: String
    @Binding var cat: String
    var error: String?
    let another: () async -> Void
    @FocusState private var focused: Bool
    @State private var shuffling = false

    var body: some View {
        VStack(spacing: SenkoSpace.s16) {
            PeopleCatPicture(cat: cat, size: .hero)
                .frame(maxWidth: .infinity)
            SenkoField("Your name in this chat", focused: focused,
                       help: "Only for this chat. Other people never see your account.") {
                TextField("", text: $name).focused($focused).senkoType(.body)
                    .textInputAutocapitalization(.words).autocorrectionDisabled()
                    .accessibilityIdentifier("People chat name field")
            }
            if let error {
                Text(verbatim: error).senkoType(.caption).foregroundStyle(SenkoColor.error)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                shuffling = true
                Task { await another(); shuffling = false }
            } label: { Label("Another cat", systemImage: "shuffle") }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .senkoLoading(shuffling)
        }
    }
}

// MARK: - New

/// Starts a group chat, or takes an invitation link someone sent as text.
struct PeopleChatNewSheet: View {
    @ObservedObject var store: PeopleChatStore
    @State private var title = ""
    @State private var link = ""
    @State private var joining = false
    @State private var working = false
    @State private var error: String?
    @FocusState private var focus: Field?
    private enum Field { case title, link }

    var body: some View {
        SenkoSheetScaffold(title: "New group chat", closeID: "People chat new close", close: { store.route = nil }) {
            Text("Chat with up to 8 people. Everyone gets a cat name and picture just for this chat, and anyone can ask Senko.")
                .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if joining {
                SenkoField("Invitation link", focused: focus == .link,
                           error: link.isEmpty || PeopleChatInviteCode.find(in: link) != nil ? nil : "This is not a Senko invitation link.") {
                    TextField("", text: $link).focused($focus, equals: .link).senkoType(.body)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .accessibilityIdentifier("People chat link field")
                }
            } else {
                SenkoField("Name", focused: focus == .title, help: "Optional. Anyone in the chat can change it.") {
                    TextField("", text: $title).focused($focus, equals: .title).senkoType(.body)
                        .accessibilityIdentifier("People chat title field")
                }
            }
            if let error {
                Text(verbatim: error).senkoType(.caption).foregroundStyle(SenkoColor.error)
            }
        } footer: {
            VStack(spacing: SenkoSpace.s8) {
                if joining {
                    Button {
                        if let code = PeopleChatInviteCode.find(in: link) { store.present(.join(code: code)) }
                    } label: { Label("Continue", systemImage: "arrow.forward") }
                        .buttonStyle(.senko(.primary))
                        .disabled(PeopleChatInviteCode.find(in: link) == nil)
                    Button { joining = false; error = nil } label: { Label("Start a new chat instead", systemImage: "plus") }
                        .buttonStyle(.senko(.secondary))
                } else {
                    Button(action: create) { Label("Start group chat", systemImage: "person.2") }
                        .buttonStyle(.senko(.primary)).senkoLoading(working)
                        .accessibilityIdentifier("People chat create")
                    Button {
                        joining = true; error = nil; focus = .link
                    } label: { Label("Join with a link", systemImage: "link") }
                        .buttonStyle(.senko(.secondary))
                }
            }
        }
    }

    private func create() {
        working = true
        error = nil
        Task {
            do {
                let chat = try await store.create(title: title)
                store.present(.chat(id: chat.id))
            } catch { self.error = error.peopleChatMessage }
            working = false
        }
    }
}

// MARK: - Join

/// What an invitation link opens: which chat, who invited, the cat the person would be, and Join.
struct PeopleChatJoinSheet: View {
    let code: String
    @ObservedObject var store: PeopleChatStore
    @State private var preview: PeopleChatInvitePreview?
    @State private var name = ""
    @State private var cat = "sage-white"
    @State private var failure: String?
    @State private var error: String?
    @State private var working = false

    var body: some View {
        SenkoSheetScaffold(title: "Join group chat", closeID: "People chat join close", close: { store.route = nil }) {
            if let failure {
                VStack(alignment: .leading, spacing: SenkoSpace.s8) {
                    Image(systemName: "link").senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.secondary)
                        .accessibilityHidden(true)
                    Text(verbatim: failure).senkoType(.body).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if let preview {
                VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                    Group {
                        if let title = preview.title, !title.isEmpty { Text(verbatim: title).readsInOwnDirection(title) }
                        else { Text("Group chat") }
                    }
                    .senkoType(.title).foregroundStyle(SenkoColor.ink)
                    Text(verbatim: Self.summary(preview)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                PeopleChatCatEditor(name: $name, cat: $cat, error: error) { await load(keepName: false) }
                Text("The server keeps the messages so everyone can read them. They are not end-to-end encrypted.")
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea * 3)
            }
        } footer: {
            if failure != nil {
                Button { store.route = nil } label: { Label("Close", systemImage: "xmark") }
                    .buttonStyle(.senko(.secondary))
            } else {
                Button(action: join) { Label("Join chat", systemImage: "person.badge.plus") }
                    .buttonStyle(.senko(.primary)).senkoLoading(working)
                    .disabled(preview == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("People chat join")
            }
        }
        .task { await load(keepName: false) }
    }

    static func summary(_ preview: PeopleChatInvitePreview) -> String {
        let people = AppLocalized("\(preview.people) people")
        let life = AppLocalized("Link works for \(PeopleChatLinkLife.text(seconds: preview.expiresIn))")
        guard let inviter = preview.invitedBy else { return "\(people) · \(life)" }
        return "\(AppLocalized("Invited by \(inviter)")) · \(people) · \(life)"
    }

    private func load(keepName: Bool) async {
        do {
            let fresh = try await store.preview(code: code)
            if fresh.joined, let chat = try? await store.join(code: code, name: nil, cat: nil) {
                // Already in this chat: the link just opens it.
                store.present(.chat(id: chat.id))
                return
            }
            preview = fresh
            name = fresh.suggestion.name
            cat = fresh.suggestion.cat
            error = nil
        } catch {
            if preview == nil { failure = error.peopleChatMessage } else { self.error = error.peopleChatMessage }
        }
    }

    private func join() {
        working = true
        error = nil
        Task {
            do {
                let chat = try await store.join(code: code, name: name, cat: cat)
                store.present(.chat(id: chat.id))
            } catch let refusal as PeopleChatError where ["invite_invalid", "chat_full", "chat_limit"].contains(refusal.code) {
                failure = refusal.message
            } catch { self.error = error.peopleChatMessage }
            working = false
        }
    }
}

// MARK: - Invite

/// The chat's invitation link: share it, copy it, or make a new one.
struct PeopleChatInviteSheet: View {
    let chatID: String
    @ObservedObject var store: PeopleChatStore
    @Environment(\.dismiss) private var dismiss
    /// Seconds an earlier link (made before this sheet, so it cannot be shown again) still works; nil while asking.
    @State private var earlier: Int?
    @State private var working = false
    @State private var error: String?

    private var invite: PeopleChatInvite? { store.invite(for: chatID) }

    var body: some View {
        SenkoSheetScaffold(title: "Invite people", closeID: "People chat invite close", close: { dismiss() }) {
            if let invite, let url = URL(string: invite.url) {
                Text("Anyone with this link can join for the next \(PeopleChatLinkLife.text(seconds: store.inviteSecondsLeft(chatID))). Up to 8 people fit in a chat.")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: invite.url).senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(SenkoSpace.s14).frame(maxWidth: .infinity, alignment: .leading)
                    .senkoCard()
                    .accessibilityIdentifier("People chat invite link")
                ShareLink(item: url, message: Text("Join my group chat in Senko. The link works for 24 hours.")) {
                    Label("Share link", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.senko(.primary))
                Button {
                    UIPasteboard.general.url = url
                    SenkoPassingNote.show(AppLocalized("Link copied"), systemImage: "doc.on.doc")
                } label: { Label("Copy link", systemImage: "doc.on.doc") }
                    .buttonStyle(.senko(.secondary))
            } else if let earlier {
                Text(earlier > 0
                     ? "A link made earlier still works for \(PeopleChatLinkLife.text(seconds: earlier)). Links can't be shown again, and a new link stops the earlier one."
                     : "Make a link and send it to the people you want here. It works for 24 hours.")
                    .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea * 2)
            }
            if let error { Text(verbatim: error).senkoType(.caption).foregroundStyle(SenkoColor.error) }
        } footer: {
            Button(action: make) {
                Label(invite == nil ? "Make a link" : "Make a new link", systemImage: "link.badge.plus")
            }
            .buttonStyle(.senko(invite == nil ? .primary : .secondary)).senkoLoading(working)
            .disabled(invite == nil && earlier == nil)
            .accessibilityIdentifier("People chat make link")
        }
        .task {
            guard invite == nil else { return }
            let life = await store.inviteLife(chatID)
            // No link out there: nothing is lost by making one straight away. Unknown (no answer): the person decides.
            if life == 0 { make() } else { earlier = life ?? 0 }
        }
    }

    private func make() {
        working = true
        error = nil
        Task {
            do { try await store.makeInvite(chatID) } catch {
                self.error = error.peopleChatMessage
                if earlier == nil { earlier = 0 }
            }
            working = false
        }
    }
}

// MARK: - People

/// Who is in the chat, the chat's name, the person's own cat, and Leave.
struct PeopleChatPeopleSheet: View {
    let chatID: String
    @ObservedObject var store: PeopleChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var name = ""
    @State private var cat = ""
    @State private var error: String?
    @State private var profileError: String?
    @State private var saving = false
    @State private var confirmLeave = false
    @State private var removing: PeopleChatMember?
    @FocusState private var titleFocused: Bool

    private var chat: PeopleChat? { store.chat(chatID) }
    private var changed: Bool {
        guard let chat else { return false }
        let newTitle = title.trimmingCharacters(in: .whitespaces)
        // A chat's name can be changed, not removed.
        return (!newTitle.isEmpty && newTitle != (chat.title ?? "")) || name != chat.me?.name || cat != chat.me?.cat
    }

    var body: some View {
        SenkoSheetScaffold(title: "Group chat", closeID: "People chat people close", close: { dismiss() }) {
            SenkoField("Name", focused: titleFocused) {
                TextField("", text: $title).focused($titleFocused).senkoType(.body)
                    .accessibilityIdentifier("People chat rename field")
            }
            PeopleChatCatEditor(name: $name, cat: $cat, error: profileError) {
                guard let suggestion = try? await store.suggestion(chatID) else { return }
                name = suggestion.name
                cat = suggestion.cat
            }
            if let error { Text(verbatim: error).senkoType(.caption).foregroundStyle(SenkoColor.error) }
            if let chat {
                Text("\(chat.members.count) of 8 people").senkoType(.caption, emphasis: true)
                    .foregroundStyle(SenkoColor.secondary).accessibilityAddTraits(.isHeader)
                VStack(spacing: SenkoSpace.s0) {
                    ForEach(chat.members) { member in
                        row(member, in: chat)
                        if member.id != chat.members.last?.id { Divider().overlay(SenkoColor.line) }
                    }
                }
                .padding(.horizontal, SenkoSpace.s14)
                .senkoCard()
            }
        } footer: {
            VStack(spacing: SenkoSpace.s8) {
                if changed {
                    Button(action: save) { Label("Save", systemImage: "checkmark") }
                        .buttonStyle(.senko(.primary)).senkoLoading(saving)
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("People chat save")
                }
                Button { confirmLeave = true } label: { Label("Leave chat", systemImage: "rectangle.portrait.and.arrow.forward") }
                    .buttonStyle(.senko(.destructive))
                    .accessibilityIdentifier("People chat leave")
            }
        }
        // Filled once the chat is known (it may still be loading when the sheet opens).
        .task(id: chat == nil) { fill() }
        .confirmationDialog("Leave this group chat?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave chat", role: .destructive) {
                Task {
                    do { try await store.leave(chatID); dismiss() } catch { self.error = error.peopleChatMessage }
                }
            }
        } message: {
            Text("You stop getting its messages. If you are the last person here, the chat and its messages are deleted.")
        }
        .confirmationDialog(Text("Remove \(removing?.name ?? "")?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                guard let member = removing else { return }
                Task {
                    do { try await store.remove(member, from: chatID) } catch { self.error = error.peopleChatMessage }
                }
            }
        } message: {
            Text("The invitation link stops working too, so they can't come back with it.")
        }
    }

    private func row(_ member: PeopleChatMember, in chat: PeopleChat) -> some View {
        HStack(spacing: SenkoSpace.s12) {
            PeopleCatPicture(cat: member.cat, size: .row, online: member.isOnline && !member.isYou)
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(verbatim: member.name).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                if member.isYou || member.id == chat.createdBy {
                    Text(member.isYou ? (member.id == chat.createdBy ? "You · started the chat" : "You") : "Started the chat")
                        .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                if member.isOnline, !member.isYou {
                    Text("Online").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
            }
            Spacer(minLength: SenkoSpace.s0)
            if chat.isMine, !member.isYou {
                SenkoIconButton("person.badge.minus", spoken: Text("Remove \(member.name)"), tone: .error) { removing = member }
            }
        }
        .frame(minHeight: SenkoControl.hitArea + SenkoSpace.s12)
        .accessibilityElement(children: .contain)
    }

    private func fill() {
        guard let chat else { return }
        title = chat.title ?? ""
        name = chat.me?.name ?? ""
        cat = chat.me?.cat ?? ""
    }

    private func save() {
        guard let chat else { return }
        saving = true
        error = nil
        profileError = nil
        Task {
            let newTitle = title.trimmingCharacters(in: .whitespaces)
            if newTitle != (chat.title ?? ""), !newTitle.isEmpty {
                do { try await store.rename(chatID, title: newTitle) } catch { self.error = error.peopleChatMessage }
            }
            if name != chat.me?.name || cat != chat.me?.cat {
                do {
                    try await store.setProfile(chatID, name: name == chat.me?.name ? nil : name, cat: cat == chat.me?.cat ? nil : cat)
                } catch { profileError = error.peopleChatMessage }
            }
            saving = false
            if self.error == nil, profileError == nil { fill() }
        }
    }
}
