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

/// Starts a group chat. Joining one is what an invitation link opens, not something to do from here.
struct PeopleChatNewSheet: View {
    @ObservedObject var store: PeopleChatStore
    @State private var title = ""
    @State private var working = false
    @State private var error: String?
    @FocusState private var focused: Bool

    var body: some View {
        SenkoSheetScaffold(title: "New group chat", closeID: "People chat new close", close: { store.route = nil },
                           fitsContent: true, footerFollowsKeyboard: false) {
            // The one field first, so it stays in view over the keyboard.
            SenkoField("Name", focused: focused, help: "Optional. Anyone in the chat can change it.") {
                TextField("", text: $title).focused($focused).senkoType(.body)
                    .submitLabel(.done)
                    .accessibilityIdentifier("People chat title field")
            }
            if let error {
                Text(verbatim: error).senkoType(.caption).foregroundStyle(SenkoColor.error)
            }
            PeopleChatHowItWorks()
        } footer: {
            // One button, held at the foot of the sheet: the keyboard covers it and does not lift it.
            Button(action: create) { Label("Start group chat", systemImage: "person.2") }
                .buttonStyle(.senko(.primary)).senkoLoading(working)
                .accessibilityIdentifier("People chat create")
        }
    }

    private func create() {
        guard !working else { return }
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

/// What a group chat is, for someone about to start one: the link, the cats, Senko, and who can read the messages.
private struct PeopleChatHowItWorks: View {
    var body: some View {
        VStack(alignment: .leading, spacing: SenkoSpace.s8) {
            VStack(alignment: .leading, spacing: SenkoSpace.s0) {
                SenkoSectionHeader(title: "How it works")
                VStack(spacing: SenkoSpace.s0) {
                    PeopleChatHowRow(title: "Invite with a link",
                                     detail: "Share a link that works for 24 hours. Up to 8 people fit in a chat.") {
                        Image(systemName: "link").senkoIcon(SenkoIconSize.control)
                    }
                    divider
                    PeopleChatHowRow(title: "Everyone is a cat",
                                     detail: "You each get a cat name and picture. Nobody sees your account.") {
                        PeopleCatPicture(cat: "sage-ginger", size: .message)
                    }
                    divider
                    PeopleChatHowRow(title: "Ask Senko together",
                                     detail: "Type @senko and its answer goes to everyone in the chat.") {
                        SenkoMark.image(size: .control)
                    }
                }
                .senkoCard(large: true)
            }
            HStack(alignment: .firstTextBaseline, spacing: SenkoSpace.s8) {
                Image(systemName: "lock").senkoIcon(SenkoIconSize.small).accessibilityHidden(true)
                Text("The server keeps the messages so everyone can read them. They are not end-to-end encrypted.")
                    .senkoType(.caption).fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(SenkoColor.secondary)
        }
    }

    /// The line between two rows, starting where their words do.
    private var divider: some View {
        Divider().overlay(SenkoColor.line)
            .padding(.leading, SenkoSpace.s16 + SenkoIconSize.display + SenkoSpace.s12)
    }
}

/// One thing a group chat does: a round picture, its name and a line about it.
private struct PeopleChatHowRow<Picture: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        HStack(alignment: .top, spacing: SenkoSpace.s12) {
            SenkoRowGlyph(width: .display, square: true) { picture() }
                .foregroundStyle(SenkoColor.ember)
                .background(Circle().fill(SenkoColor.ember.opacity(SenkoOpacity.toneFill)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SenkoSpace.s2) {
                Text(title).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                Text(detail).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s12)
        .accessibilityElement(children: .combine)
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
    @State private var copies = 0

    private var invite: PeopleChatInvite? { store.invite(for: chatID) }

    var body: some View {
        SenkoSheetScaffold(title: "Invite people", closeID: "People chat invite close", close: { dismiss() }) {
            if let invite, URL(string: invite.url) != nil {
                PeopleChatSheetIntro(symbol: "link") {
                    Text("Anyone with this link can join for the next \(PeopleChatLinkLife.text(seconds: store.inviteSecondsLeft(chatID))). Up to 8 people fit in a chat.")
                }
                Text(verbatim: invite.url).senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                    .lineLimit(1).truncationMode(.middle)
                    .padding(SenkoSpace.s14).frame(maxWidth: .infinity, alignment: .leading)
                    .senkoCard()
                    .accessibilityIdentifier("People chat invite link")
                // Replacing the link is the rare choice, so it sits apart from Share and Copy and says what it costs.
                VStack(spacing: SenkoSpace.s4) {
                    Button(action: make) { Label("Make a new link", systemImage: "link.badge.plus") }
                        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false)).senkoLoading(working)
                        .accessibilityIdentifier("People chat make link")
                    Text("A new link turns this one off.").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                .frame(maxWidth: .infinity)
            } else if let earlier {
                PeopleChatSheetIntro(symbol: "link") {
                    Text(earlier > 0
                         ? "A link made earlier still works for \(PeopleChatLinkLife.text(seconds: earlier)). Links can't be shown again, and a new link stops the earlier one."
                         : "Make a link and send it to the people you want here. It works for 24 hours.")
                }
            } else {
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea * 2)
            }
            if let error {
                Text(verbatim: error).senkoType(.caption).foregroundStyle(SenkoColor.error).frame(maxWidth: .infinity)
            }
        } footer: {
            VStack(spacing: SenkoSpace.s8) {
                if let invite, let url = URL(string: invite.url) {
                    ShareLink(item: url, message: Text("Join my group chat in Senko. The link works for 24 hours.")) {
                        Label("Share link", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.senko(.primary))
                    Button {
                        UIPasteboard.general.url = url
                        copies += 1
                    } label: { Label("Copy link", systemImage: "doc.on.doc") }
                        .buttonStyle(.senko(.secondary))
                        .senkoConfirms("Copied", count: copies)
                } else {
                    Button(action: make) { Label("Make a link", systemImage: "link.badge.plus") }
                        .buttonStyle(.senko(.primary)).senkoLoading(working)
                        .disabled(earlier == nil)
                        .accessibilityIdentifier("People chat make link")
                }
            }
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

// MARK: - Chat details

/// Everything about the chat in one sheet, opened from its title: who is in it, the invitation, its name, the person's
/// own cat, and Leave.
struct PeopleChatPeopleSheet: View {
    let chatID: String
    @ObservedObject var store: PeopleChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var error: String?
    @State private var saving = false
    @State private var confirmLeave = false
    @State private var editingProfile = false
    @State private var inviting = false
    @State private var renaming = false
    @State private var removing: PeopleChatMember?
    @FocusState private var titleFocused: Bool

    private var chat: PeopleChat? { store.chat(chatID) }
    private var newTitle: String { title.trimmingCharacters(in: .whitespaces) }
    // A chat's name can be changed, not removed.
    private var changed: Bool { chat != nil && !newTitle.isEmpty && newTitle != (chat?.title ?? "") }

    var body: some View {
        SenkoSheetScaffold(title: "Group chat", closeID: "People chat people close", close: { dismiss() }) {
            if let chat {
                // Who the chat is: its cats, its name, how many are here.
                PeopleChatSheetIntro(cats: Array(chat.members.prefix(4).map(\.cat))) {
                    VStack(spacing: SenkoSpace.s4) {
                        Group {
                            if let shown = chat.shownTitle { Text(verbatim: shown) } else { Text("Group chat") }
                        }
                        .senkoType(.title).foregroundStyle(SenkoColor.ink).accessibilityAddTraits(.isHeader)
                        HStack(spacing: SenkoSpace.s4) {
                            Text("\(chat.members.count) of 8 people")
                            if chat.othersOnline > 0 {
                                Text(verbatim: "·").accessibilityHidden(true)
                                Text("\(chat.othersOnline) online")
                            }
                        }
                        .senkoType(.footnote)
                    }
                }
                HStack(alignment: .top, spacing: SenkoSpace.s0) {
                    action("Invite", symbol: "square.and.arrow.up", id: "People chat invite") { inviting = true }
                    action("Rename", symbol: "pencil", id: "People chat rename") {
                        renaming = true
                        titleFocused = true
                    }
                    action("Your profile", symbol: "person.crop.circle", id: "People chat edit profile") { editingProfile = true }
                }
                if renaming {
                    SenkoField("Name", focused: titleFocused, help: "Anyone in the chat can change it.") {
                        TextField("", text: $title).focused($titleFocused).senkoType(.body)
                            .submitLabel(.done).onSubmit { if changed { save() } }
                            .accessibilityIdentifier("People chat rename field")
                    }
                }
                if let error { Text(verbatim: error).senkoType(.caption).foregroundStyle(SenkoColor.error) }
                Text("People").senkoType(.caption, emphasis: true)
                    .foregroundStyle(SenkoColor.secondary).accessibilityAddTraits(.isHeader)
                    .padding(.top, SenkoSpace.s8)
                VStack(spacing: SenkoSpace.s0) {
                    Button { inviting = true } label: {
                        HStack(spacing: SenkoSpace.s12) {
                            Image(systemName: "plus").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember)
                                .frame(width: PeopleCatPicture.Size.row.points, height: PeopleCatPicture.Size.row.points)
                                .background(Circle().fill(SenkoColor.ember.opacity(SenkoOpacity.toneFill)))
                                .accessibilityHidden(true)
                            Text("Invite people").senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                            Spacer(minLength: SenkoSpace.s0)
                        }
                        .frame(minHeight: SenkoControl.hitArea + SenkoSpace.s12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    ForEach(chat.members) { member in
                        Divider().overlay(SenkoColor.line)
                        row(member, in: chat)
                    }
                }
                .padding(.horizontal, SenkoSpace.s14)
                .senkoCard()
                // The rare, final choice: after everything else, not held at the foot of the sheet.
                Button { confirmLeave = true } label: { Label("Leave chat", systemImage: "rectangle.portrait.and.arrow.forward") }
                    .buttonStyle(.senko(.destructive, size: .compact, fullWidth: false))
                    .frame(maxWidth: .infinity).padding(.top, SenkoSpace.s16)
                    .accessibilityIdentifier("People chat leave")
            } else {
                SenkoSpinner().frame(maxWidth: .infinity, minHeight: SenkoControl.hitArea * 2)
            }
        } footer: {
            if changed {
                Button(action: save) { Label("Save", systemImage: "checkmark") }
                    .buttonStyle(.senko(.primary)).senkoLoading(saving)
                    .accessibilityIdentifier("People chat save")
            }
        }
        .sheet(isPresented: $inviting) { PeopleChatInviteSheet(chatID: chatID, store: store) }
        // Filled once the chat is known (it may still be loading when the sheet opens).
        .task(id: chat == nil) { title = chat?.title ?? "" }
        .sheet(isPresented: $editingProfile) { PeopleChatProfileSheet(chatID: chatID, store: store) }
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
        #if DEBUG
        .task { if PeopleChatLaunch.requestedScreen == "profile" { editingProfile = true } }
        #endif
    }

    /// One of the round actions under the chat's name: its icon over what it does.
    private func action(_ label: LocalizedStringKey, symbol: String, id: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: SenkoSpace.s8) {
                SenkoCircleLabel(symbol: symbol)
                Text(label).senkoType(.caption, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.senkoCircle)
        .accessibilityIdentifier(id)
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
            if member.isYou {
                SenkoIconButton("pencil", spoken: Text("Edit your profile")) { editingProfile = true }
            } else if chat.isMine {
                SenkoIconButton("person.badge.minus", spoken: Text("Remove \(member.name)"), tone: .error) { removing = member }
            }
        }
        .frame(minHeight: SenkoControl.hitArea + SenkoSpace.s12)
        .accessibilityElement(children: .contain)
    }

    private func save() {
        saving = true
        error = nil
        Task {
            do { try await store.rename(chatID, title: newTitle); title = newTitle; renaming = false } catch { self.error = error.peopleChatMessage }
            saving = false
        }
    }
}

// MARK: - Profile

/// The person's own cat in this chat: its picture and name.
struct PeopleChatProfileSheet: View {
    let chatID: String
    @ObservedObject var store: PeopleChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var cat = ""
    @State private var error: String?
    @State private var saving = false

    private var me: PeopleChatMember? { store.chat(chatID)?.me }
    private var changed: Bool { me != nil && (name != me?.name || cat != me?.cat) }

    var body: some View {
        SenkoSheetScaffold(title: "Your profile", closeID: "People chat profile close", close: { dismiss() }) {
            PeopleChatCatEditor(name: $name, cat: $cat, error: error) {
                guard let suggestion = try? await store.suggestion(chatID) else { return }
                name = suggestion.name
                cat = suggestion.cat
            }
        } footer: {
            Button(action: save) { Label("Save", systemImage: "checkmark") }
                .buttonStyle(.senko(.primary)).senkoLoading(saving)
                .disabled(!changed || name.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("People chat profile save")
        }
        .task(id: me == nil) {
            name = me?.name ?? ""
            cat = me?.cat ?? ""
        }
    }

    private func save() {
        saving = true
        error = nil
        Task {
            do {
                try await store.setProfile(chatID, name: name == me?.name ? nil : name, cat: cat == me?.cat ? nil : cat)
                dismiss()
            } catch { self.error = error.peopleChatMessage }
            saving = false
        }
    }
}

// MARK: - Shared

/// What opens a group chat sheet: a few cats or a symbol, centred over a short explanation.
struct PeopleChatSheetIntro<Words: View>: View {
    var cats: [String] = []
    var symbol: String?
    @ViewBuilder let words: () -> Words

    var body: some View {
        VStack(spacing: SenkoSpace.s16) {
            if let symbol {
                Image(systemName: symbol).senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.ember)
                    .frame(width: PeopleCatPicture.Size.group.points, height: PeopleCatPicture.Size.group.points)
                    .background(Circle().fill(SenkoColor.ember.opacity(SenkoOpacity.toneFill)))
                    .accessibilityHidden(true)
            } else {
                HStack(spacing: -SenkoSpace.s12) {
                    ForEach(Array(cats.enumerated()), id: \.offset) { index, cat in
                        PeopleCatPicture(cat: cat, size: .group)
                            // Each cat keeps a ring of paper, so the overlap reads as three and not one shape.
                            .padding(SenkoSpace.s2).background(Circle().fill(SenkoColor.paper))
                            .zIndex(Double(cats.count - index))
                    }
                }
            }
            words().senkoType(.body).foregroundStyle(SenkoColor.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, SenkoSpace.s8).padding(.bottom, SenkoSpace.s8)
    }
}
