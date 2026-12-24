import SwiftUI

@main
struct SenkoWatchApp: App {
    // Shared with the App Intents: WCSession allows only one delegate per process.
    @State private var connection = WatchConnection.shared
    @Environment(\.scenePhase) private var phase

    init() { SenkoType.registerFonts() }

    var body: some Scene {
        WindowGroup {
            WatchHomeView(connection: connection)
                .tint(SenkoColor.ember)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { _, phase in
                    if phase == .active { Task { await connection.refresh() } }
                }
        }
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
            SenkoWatchScreen {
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
        VStack(alignment: .leading, spacing: SenkoSpace.s6) {
            HStack(spacing: SenkoSpace.s6) {
                SenkoMark.image(size: .control).foregroundStyle(SenkoColor.ember)
                    .accessibilityHidden(true)
                Text("senko").senkoType(.headline)
                    .foregroundStyle(SenkoColor.ink)
                Spacer()
            }
            Text("What’s the task?")
                .senkoType(.title)
                .foregroundStyle(SenkoColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private var blocked: some View {
        SenkoWatchNote(text: connection.snapshot.notice ?? "Unlock Senko on your iPhone", icon: "lock")
        Button { Task { await connection.refresh() } } label: {
            Label("Try again", systemImage: "arrow.clockwise")
        }
        .buttonStyle(SenkoWatchButtonStyle(.secondary))
    }

    @ViewBuilder private var ask: some View {
        TextFieldLink(prompt: Text("What’s the task?")) {
            Label("Ask Senko", systemImage: "mic.fill")
        } onSubmit: { draft = .init(text: $0) }
        .buttonStyle(SenkoWatchButtonStyle(.primary))
        .disabled(isBusy)
        if let pending = connection.pendingCommand {
            Button { draft = .init(text: pending.prompt, sessionID: pending.sessionID) } label: {
                SenkoWatchTaskLabel(title: "Check delivery", icon: "arrow.clockwise")
            }
            .buttonStyle(SenkoWatchRowStyle())
        }
    }

    /// Nothing while the iPhone answers. Otherwise say why the screen may be old or empty.
    @ViewBuilder private var connectionNote: some View {
        switch (connection.link, connection.hasPhoneState) {
        case (.live, _): EmptyView()
        case (.connecting, true): EmptyView()
        case (.connecting, false): SenkoWatchNote(text: "Connecting to your iPhone…", icon: "iphone")
        case (.offline, true): SenkoWatchNote(text: "iPhone out of reach. Showing the last update.", icon: "iphone.slash")
        case (.offline, false): SenkoWatchNote(text: "Keep your iPhone nearby to connect.", icon: "iphone.slash")
        }
    }

    private var runs: some View {
        ForEach(connection.snapshot.runs.prefix(2)) { run in
            NavigationLink {
                WatchRunView(connection: connection, runID: run.id)
            } label: {
                VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                    Label(run.statusTitle, systemImage: run.statusIcon)
                        .senkoType(.caption, emphasis: true)
                        .foregroundStyle(SenkoColor.ember)
                    Text(run.prompt)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.ink)
                        .lineLimit(2).multilineTextAlignment(.leading).privacySensitive()
                }
            }
            .buttonStyle(SenkoWatchRowStyle())
        }
    }

    @ViewBuilder private var quickTasks: some View {
        if !connection.snapshot.quickTasks.isEmpty {
            Text("Quick tasks")
                .senkoType(.footnote, emphasis: true)
                .foregroundStyle(SenkoColor.secondary)
                .padding(.top, SenkoSpace.s6)
                .accessibilityAddTraits(.isHeader)
            ForEach(connection.snapshot.quickTasks) { item in
                Button { draft = .init(text: item.prompt) } label: {
                    SenkoWatchTaskLabel(title: item.title, icon: item.icon)
                }
                .buttonStyle(SenkoWatchRowStyle())
                .disabled(isBusy)
                .accessibilityHint("Review and edit before sending to your iPhone.")
            }
        }
    }

    @ViewBuilder private var recentChats: some View {
        if !connection.snapshot.conversations.isEmpty {
            NavigationLink {
                WatchChatsView(connection: connection) { text, chat in draft = .init(text: text, sessionID: chat) }
            } label: { SenkoWatchTaskLabel(title: "Recent chats", icon: "clock.arrow.circlepath") }
            .buttonStyle(SenkoWatchRowStyle())
        }
    }
}

private struct WatchChatsView: View {
    @Bindable var connection: WatchConnection
    let reply: (String, String) -> Void

    var body: some View {
        SenkoWatchScreen {
            ForEach(connection.snapshot.conversations) { chat in
                NavigationLink {
                    WatchChatView(connection: connection, chatID: chat.id, reply: reply)
                } label: {
                    Text(chat.title)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.ink)
                        .lineLimit(2).multilineTextAlignment(.leading).privacySensitive()
                }
                .buttonStyle(SenkoWatchRowStyle())
            }
        }
        .navigationTitle("Recent chats")
    }
}

private struct WatchChatView: View {
    @Bindable var connection: WatchConnection
    let chatID: String
    let reply: (String, String) -> Void
    private var chat: SenkoWatchProtocol.Conversation? { connection.snapshot.conversations.first { $0.id == chatID } }

    var body: some View {
        SenkoWatchScreen {
            if connection.snapshot.blocked {
                SenkoWatchNote(text: connection.snapshot.notice ?? "Unlock Senko on your iPhone", icon: "lock")
            } else if let chat {
                Text(chat.title)
                    .senkoType(.headline)
                    .foregroundStyle(SenkoColor.ink).privacySensitive()
                if !chat.preview.isEmpty {
                    Text(chat.preview)
                        .senkoType(.body)
                        .foregroundStyle(SenkoColor.secondary).privacySensitive()
                }
                TextFieldLink(prompt: Text("Ask a follow-up")) {
                    Label("Reply", systemImage: "arrowshape.turn.up.backward.fill")
                } onSubmit: { reply($0, chat.id) }
                .buttonStyle(SenkoWatchButtonStyle(.primary))
                .disabled(connection.pendingCommand != nil)
            } else {
                SenkoWatchNote(text: "Open Senko on your iPhone to view this chat.", icon: "iphone")
            }
        }
        .navigationTitle("Chat")
    }
}

private struct WatchComposeView: View {
    @Bindable var connection: WatchConnection
    @State var draft: Draft
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SenkoWatchScreen {
                Text(draft.text)
                    .senkoType(.body)
                    .foregroundStyle(SenkoColor.ink).privacySensitive()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let error = connection.error {
                    SenkoWatchNote(text: error, icon: "exclamationmark.circle", tone: .alert)
                }
                Button {
                    Task {
                        await connection.submit(draft.text, sessionID: draft.sessionID)
                        if connection.selectedRunID != nil { dismiss() }
                    }
                } label: {
                    if connection.isSending {
                        HStack(spacing: SenkoSpace.s8) {
                            SenkoSpinner(.small, color: SenkoColor.onEmber)
                            Text("Sending…")
                        }
                    } else {
                        Label(connection.pendingCommand == nil ? "Send task" : "Check delivery", systemImage: "arrow.up")
                    }
                }
                .buttonStyle(SenkoWatchButtonStyle(.primary))
                .disabled(connection.isSending || draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if connection.pendingCommand == nil {
                    TextFieldLink(prompt: Text(draft.text)) {
                        Label("Edit", systemImage: "pencil")
                    } onSubmit: { draft.text = $0 }
                    .buttonStyle(SenkoWatchButtonStyle(.secondary))
                    .disabled(connection.isSending)
                }
                Text("Runs on your iPhone")
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary)
            }
            .navigationTitle("Your task")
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
        SenkoWatchScreen {
            if connection.snapshot.blocked {
                SenkoWatchNote(text: connection.snapshot.notice ?? "Unlock Senko on your iPhone", icon: "lock")
            } else if let run {
                content(of: run)
            } else {
                SenkoWatchNote(text: "Open Senko on your iPhone to check this task.", icon: "iphone")
                Button { Task { await connection.refresh() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SenkoWatchButtonStyle(.secondary))
            }
        }
        .navigationTitle("Senko")
        .sheet(item: $replyDraft) { WatchComposeView(connection: connection, draft: $0) }
    }

    @ViewBuilder private func content(of run: SenkoWatchProtocol.Run) -> some View {
        Text(run.prompt)
            .senkoType(.footnote)
            .foregroundStyle(SenkoColor.secondary).privacySensitive()
        if run.isActive {
            HStack(spacing: SenkoSpace.s8) {
                SenkoSpinner(.small)
                Text(run.statusTitle)
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.ember)
                Spacer(minLength: SenkoSpace.s0)
            }
            .accessibilityElement(children: .combine)
        } else if run.state != .completed {
            Label(run.statusTitle, systemImage: run.statusIcon)
                .senkoType(.body, emphasis: true)
                .foregroundStyle(SenkoColor.ember)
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
                .senkoType(.body)
                .foregroundStyle(SenkoColor.ink).privacySensitive()
        } else if !run.isActive {
            Text("Open this chat on your iPhone to see the result.")
                .senkoType(.body)
                .foregroundStyle(SenkoColor.ink)
        }
        if connection.link == .offline {
            SenkoWatchNote(text: "iPhone out of reach. Showing the last update.", icon: "iphone.slash")
        }
        if let error = connection.error {
            SenkoWatchNote(text: error, icon: "exclamationmark.circle", tone: .alert)
        }
        if run.isActive {
            Button(role: .destructive) { Task { await connection.stop(run.id) } } label: {
                Label("Stop", systemImage: "stop.fill")
            }
            .buttonStyle(SenkoWatchButtonStyle(.secondary))
        } else if let sessionID = run.sessionID {
            TextFieldLink(prompt: Text("Ask a follow-up")) {
                Label("Reply", systemImage: "arrowshape.turn.up.backward.fill")
            } onSubmit: { replyDraft = .init(text: $0, sessionID: sessionID) }
            .buttonStyle(SenkoWatchButtonStyle(.primary))
            .disabled(connection.pendingCommand != nil)
        }
        Text("Full chat and any permission requests are on your iPhone.")
            .senkoType(.caption)
            .foregroundStyle(SenkoColor.secondary)
    }
}
