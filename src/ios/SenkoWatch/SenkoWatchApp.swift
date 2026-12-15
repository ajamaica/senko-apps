import CoreText
import SwiftUI

@main
struct SenkoWatchApp: App {
    // Shared with the App Intents: WCSession allows only one delegate per process.
    @State private var connection = WatchConnection.shared
    @Environment(\.scenePhase) private var phase

    init() { WatchStyle.registerFonts() }

    var body: some Scene {
        WindowGroup {
            WatchHomeView(connection: connection)
                .tint(WatchStyle.ember)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _, phase in
                    if phase == .active { Task { await connection.refresh() } }
                }
        }
    }
}

/// Senko's dark palette and Manrope, as on iPhone. The Watch is always dark.
enum WatchStyle {
    static let canvas = Color(red: 0x20 / 255, green: 0x1E / 255, blue: 0x1A / 255)
    static let surface = Color(red: 0x29 / 255, green: 0x26 / 255, blue: 0x20 / 255)
    static let raised = Color(red: 0x35 / 255, green: 0x30 / 255, blue: 0x29 / 255)
    static let ink = Color(red: 0xF2 / 255, green: 0xEA / 255, blue: 0xDF / 255)
    static let mutedInk = Color(red: 0xB9 / 255, green: 0xAE / 255, blue: 0x9D / 255)
    static let ember = Color(red: 0xFF / 255, green: 0xAB / 255, blue: 0x7D / 255)
    /// Text and icons on an ember fill.
    static let onEmber = Color(red: 0x33 / 255, green: 0x2F / 255, blue: 0x27 / 255)
    static let corner: CGFloat = 16

    enum Weight: String { case regular = "Manrope-Regular", medium = "Manrope-Medium", bold = "Manrope-Bold" }

    /// Manrope that still follows the wearer's text size.
    static func font(_ size: CGFloat, _ weight: Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(weight.rawValue, size: size, relativeTo: style)
    }

    static func registerFonts() {
        for name in ["manrope_regular", "manrope_medium", "manrope_bold"] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "ttf", subdirectory: "IdentityFonts") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

/// The one filled action on a screen.
private struct WatchPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(WatchStyle.font(16, .medium, relativeTo: .headline))
            .foregroundStyle(WatchStyle.onEmber)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.horizontal, 12)
            .background(WatchStyle.ember.opacity(configuration.isPressed ? 0.8 : 1), in: Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// A quiet action next to the primary one.
private struct WatchSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(WatchStyle.font(15, .medium, relativeTo: .callout))
            .foregroundStyle(WatchStyle.ink)
            .frame(maxWidth: .infinity, minHeight: 40)
            .padding(.horizontal, 12)
            .background(configuration.isPressed ? WatchStyle.raised : WatchStyle.surface, in: Capsule())
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
    }
}

/// A full-width row: surface at rest, raised while pressed.
private struct WatchRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(configuration.isPressed ? WatchStyle.raised : WatchStyle.surface,
                        in: RoundedRectangle(cornerRadius: WatchStyle.corner))
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: WatchStyle.corner))
    }
}

private struct WatchTaskLabel: View {
    let title: String
    let icon: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.body)
                .foregroundStyle(WatchStyle.ember)
                .frame(width: 22)
                .accessibilityHidden(true)
            Text(title)
                .font(WatchStyle.font(15, relativeTo: .callout))
                .foregroundStyle(WatchStyle.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// A short status line: something the wearer should know, not act on.
private struct WatchNote: View {
    let text: String
    let icon: String
    var tone = WatchStyle.mutedInk

    var body: some View {
        // A Label keeps its title on one line here; the note has to wrap.
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(WatchStyle.font(13, relativeTo: .footnote))
        .foregroundStyle(tone)
    }
}

private extension SenkoWatchProtocol.Run {
    var statusTitle: String {
        switch state {
        case .starting: "Starting on iPhone"
        case .running: "Working on iPhone"
        case .completed: "Reply ready"
        case .stopped: "Stopped"
        case .interrupted: "Interrupted"
        case .failed: "Couldn’t finish"
        }
    }

    var statusIcon: String {
        switch state {
        case .starting, .running: "waveform"
        case .completed: "checkmark.bubble"
        case .stopped: "stop.circle"
        case .interrupted, .failed: "exclamationmark.circle"
        }
    }
}

private struct Draft: Identifiable {
    let id = UUID()
    var text: String
    var sessionID: String?
}

struct WatchHomeView: View {
    @Bindable var connection: WatchConnection
    @State private var draft: Draft?
    @Environment(\.scenePhase) private var phase

    private var isBusy: Bool { connection.pendingCommand != nil }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    header
                    if connection.snapshot.blocked {
                        blocked
                    } else {
                        ask
                        connectionNote
                        runs
                        quickTasks
                        recentChats
                    }
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            }
            .containerBackground(WatchStyle.canvas, for: .navigation)
            .sheet(item: $draft) { draft in WatchComposeView(connection: connection, draft: draft) }
            .navigationDestination(isPresented: Binding(
                get: { connection.selectedRunID != nil },
                set: { if !$0 { connection.selectedRunID = nil } }
            )) {
                if let id = connection.selectedRunID { WatchRunView(connection: connection, runID: id) }
            }
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    await connection.refresh()
                    try? await Task.sleep(for: connection.refreshInterval)
                }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image("SenkoMark").resizable().scaledToFit().frame(width: 20, height: 20)
                    .accessibilityHidden(true)
                Text("senko").font(WatchStyle.font(18, .bold, relativeTo: .title3)).tracking(-0.6)
                    .foregroundStyle(WatchStyle.ink)
                Spacer()
            }
            Text("What’s the task?")
                .font(WatchStyle.font(21, .medium, relativeTo: .title2))
                .foregroundStyle(WatchStyle.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private var blocked: some View {
        WatchNote(text: connection.snapshot.notice ?? "Unlock Senko on your iPhone", icon: "lock")
        Button { Task { await connection.refresh() } } label: {
            Label("Try again", systemImage: "arrow.clockwise")
        }
        .buttonStyle(WatchSecondaryButtonStyle())
    }

    @ViewBuilder private var ask: some View {
        TextFieldLink(prompt: Text("What’s the task?")) {
            Label("Ask Senko", systemImage: "mic.fill")
        } onSubmit: { draft = .init(text: $0) }
        .buttonStyle(WatchPrimaryButtonStyle())
        .disabled(isBusy)
        if let pending = connection.pendingCommand {
            Button { draft = .init(text: pending.prompt, sessionID: pending.sessionID) } label: {
                WatchTaskLabel(title: "Check delivery", icon: "arrow.clockwise")
            }
            .buttonStyle(WatchRowButtonStyle())
        }
    }

    /// Nothing while the iPhone answers. Otherwise say why the screen may be old or empty.
    @ViewBuilder private var connectionNote: some View {
        switch (connection.link, connection.hasPhoneState) {
        case (.live, _): EmptyView()
        case (.connecting, true): EmptyView()
        case (.connecting, false): WatchNote(text: "Connecting to your iPhone…", icon: "iphone")
        case (.offline, true): WatchNote(text: "iPhone out of reach. Showing the last update.", icon: "iphone.slash")
        case (.offline, false): WatchNote(text: "Keep your iPhone nearby to connect.", icon: "iphone.slash")
        }
    }

    private var runs: some View {
        ForEach(connection.snapshot.runs.prefix(2)) { run in
            NavigationLink {
                WatchRunView(connection: connection, runID: run.id)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label(run.statusTitle, systemImage: run.statusIcon)
                        .font(WatchStyle.font(12, .medium, relativeTo: .caption2))
                        .foregroundStyle(WatchStyle.ember)
                    Text(run.prompt)
                        .font(WatchStyle.font(15, relativeTo: .callout))
                        .foregroundStyle(WatchStyle.ink)
                        .lineLimit(2).multilineTextAlignment(.leading).privacySensitive()
                }
            }
            .buttonStyle(WatchRowButtonStyle())
        }
    }

    @ViewBuilder private var quickTasks: some View {
        if !connection.snapshot.quickTasks.isEmpty {
            Text("Quick tasks")
                .font(WatchStyle.font(13, .medium, relativeTo: .caption))
                .foregroundStyle(WatchStyle.mutedInk)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(connection.snapshot.quickTasks) { item in
                Button { draft = .init(text: item.prompt) } label: {
                    WatchTaskLabel(title: item.title, icon: item.icon)
                }
                .buttonStyle(WatchRowButtonStyle())
                .disabled(isBusy)
                .accessibilityHint("Review and edit before sending to your iPhone.")
            }
        }
    }

    @ViewBuilder private var recentChats: some View {
        if !connection.snapshot.conversations.isEmpty {
            NavigationLink {
                WatchChatsView(connection: connection) { text, chat in draft = .init(text: text, sessionID: chat) }
            } label: { WatchTaskLabel(title: "Recent chats", icon: "clock.arrow.circlepath") }
            .buttonStyle(WatchRowButtonStyle())
        }
    }
}

private struct WatchChatsView: View {
    @Bindable var connection: WatchConnection
    let reply: (String, String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(connection.snapshot.conversations) { chat in
                    NavigationLink {
                        WatchChatView(connection: connection, chatID: chat.id, reply: reply)
                    } label: {
                        Text(chat.title)
                            .font(WatchStyle.font(15, relativeTo: .callout))
                            .foregroundStyle(WatchStyle.ink)
                            .lineLimit(2).multilineTextAlignment(.leading).privacySensitive()
                    }
                    .buttonStyle(WatchRowButtonStyle())
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .navigationTitle("Recent chats")
        .containerBackground(WatchStyle.canvas, for: .navigation)
    }
}

private struct WatchChatView: View {
    @Bindable var connection: WatchConnection
    let chatID: String
    let reply: (String, String) -> Void
    private var chat: SenkoWatchProtocol.Conversation? { connection.snapshot.conversations.first { $0.id == chatID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if connection.snapshot.blocked {
                    WatchNote(text: connection.snapshot.notice ?? "Unlock Senko on your iPhone", icon: "lock")
                } else if let chat {
                    Text(chat.title)
                        .font(WatchStyle.font(17, .medium, relativeTo: .headline))
                        .foregroundStyle(WatchStyle.ink).privacySensitive()
                    if !chat.preview.isEmpty {
                        Text(chat.preview)
                            .font(WatchStyle.font(15, relativeTo: .callout))
                            .foregroundStyle(WatchStyle.mutedInk).privacySensitive()
                    }
                    TextFieldLink(prompt: Text("Ask a follow-up")) {
                        Label("Reply", systemImage: "arrowshape.turn.up.backward.fill")
                    } onSubmit: { reply($0, chat.id) }
                    .buttonStyle(WatchPrimaryButtonStyle())
                    .disabled(connection.pendingCommand != nil)
                } else {
                    WatchNote(text: "Open Senko on your iPhone to view this chat.", icon: "iphone")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .navigationTitle("Chat")
        .containerBackground(WatchStyle.canvas, for: .navigation)
    }
}

private struct WatchComposeView: View {
    @Bindable var connection: WatchConnection
    @State var draft: Draft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(draft.text)
                        .font(WatchStyle.font(16, relativeTo: .body))
                        .foregroundStyle(WatchStyle.ink).privacySensitive()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let error = connection.error {
                        WatchNote(text: error, icon: "exclamationmark.circle", tone: WatchStyle.ember)
                    }
                    Button {
                        Task {
                            await connection.submit(draft.text, sessionID: draft.sessionID)
                            if connection.selectedRunID != nil { dismiss() }
                        }
                    } label: {
                        if connection.isSending {
                            HStack(spacing: 8) {
                                ProgressView().tint(WatchStyle.onEmber).fixedSize()
                                Text("Sending…")
                            }
                        } else {
                            Label(connection.pendingCommand == nil ? "Send task" : "Check delivery", systemImage: "arrow.up")
                        }
                    }
                    .buttonStyle(WatchPrimaryButtonStyle())
                    .disabled(connection.isSending || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if connection.pendingCommand == nil {
                        TextFieldLink(prompt: Text(draft.text)) {
                            Label("Edit", systemImage: "pencil")
                        } onSubmit: { draft.text = $0 }
                        .buttonStyle(WatchSecondaryButtonStyle())
                        .disabled(connection.isSending)
                    }
                    Text("Runs on your iPhone")
                        .font(WatchStyle.font(12, relativeTo: .caption2))
                        .foregroundStyle(WatchStyle.mutedInk)
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 12)
            }
            .navigationTitle("Your task")
            .containerBackground(WatchStyle.canvas, for: .navigation)
            // An error from an earlier task says nothing about this one.
            .onAppear { if connection.pendingCommand == nil { connection.error = nil } }
        }
    }
}

private struct WatchRunView: View {
    @Bindable var connection: WatchConnection
    let runID: String
    @State private var replyDraft: Draft?
    private var run: SenkoWatchProtocol.Run? { connection.snapshot.runs.first { $0.id == runID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if connection.snapshot.blocked {
                    WatchNote(text: connection.snapshot.notice ?? "Unlock Senko on your iPhone", icon: "lock")
                } else if let run {
                    content(of: run)
                } else {
                    WatchNote(text: "Open Senko on your iPhone to check this task.", icon: "iphone")
                    Button { Task { await connection.refresh() } } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(WatchSecondaryButtonStyle())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.bottom, 12)
        }
        .navigationTitle("Senko")
        .containerBackground(WatchStyle.canvas, for: .navigation)
        .sheet(item: $replyDraft) { WatchComposeView(connection: connection, draft: $0) }
    }

    @ViewBuilder private func content(of run: SenkoWatchProtocol.Run) -> some View {
        Text(run.prompt)
            .font(WatchStyle.font(14, relativeTo: .footnote))
            .foregroundStyle(WatchStyle.mutedInk).privacySensitive()
        if run.isActive {
            HStack(spacing: 8) {
                // Unsized, the spinner takes half the row and pushes the text into two lines.
                ProgressView().controlSize(.small).tint(WatchStyle.ember).fixedSize()
                Text(run.statusTitle)
                    .font(WatchStyle.font(13, .medium, relativeTo: .caption))
                    .foregroundStyle(WatchStyle.ember)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        } else if run.state != .completed {
            Label(run.statusTitle, systemImage: run.statusIcon)
                .font(WatchStyle.font(15, .medium, relativeTo: .headline))
                .foregroundStyle(WatchStyle.ember)
        }
        if let blocks = run.blocks, !blocks.isEmpty {
            // A choice is a follow-up in this chat, reviewed before it is sent like any other.
            if let sessionID = run.sessionID, !run.isActive, connection.pendingCommand == nil {
                WatchReplyView(blocks: blocks) { replyDraft = .init(text: $0, sessionID: sessionID) }
            } else {
                WatchReplyView(blocks: blocks)
            }
        } else if !run.reply.isEmpty {
            Text(run.reply)
                .font(WatchStyle.font(16, relativeTo: .body))
                .foregroundStyle(WatchStyle.ink).privacySensitive()
        } else if !run.isActive {
            Text("Open this chat on your iPhone to see the result.")
                .font(WatchStyle.font(15, relativeTo: .callout))
                .foregroundStyle(WatchStyle.ink)
        }
        if connection.link == .offline {
            WatchNote(text: "iPhone out of reach. Showing the last update.", icon: "iphone.slash")
        }
        if let error = connection.error {
            WatchNote(text: error, icon: "exclamationmark.circle", tone: WatchStyle.ember)
        }
        if run.isActive {
            Button(role: .destructive) { Task { await connection.stop(run.id) } } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(WatchSecondaryButtonStyle())
        } else if let sessionID = run.sessionID {
            TextFieldLink(prompt: Text("Ask a follow-up")) {
                Label("Reply", systemImage: "arrowshape.turn.up.backward.fill")
            } onSubmit: { replyDraft = .init(text: $0, sessionID: sessionID) }
            .buttonStyle(WatchPrimaryButtonStyle())
            .disabled(connection.pendingCommand != nil)
        }
        Text("Full chat and any permission requests are on your iPhone.")
            .font(WatchStyle.font(12, relativeTo: .caption2))
            .foregroundStyle(WatchStyle.mutedInk)
    }
}
