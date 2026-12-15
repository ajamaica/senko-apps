import AppIntents

@available(iOS 17.0, *)
struct SenkoShortcutsProvider: AppShortcutsProvider {
    static var shortcutTileColor: ShortcutTileColor { .grayBrown }
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskSenkoIntent(), phrases: ["Ask \(.applicationName)", "Ask \(.applicationName) a question", "Talk to \(.applicationName)", "New \(.applicationName) chat"], shortTitle: "Ask Senko", systemImageName: "text.bubble")
        AppShortcut(intent: QuickTaskIntent(), phrases: ["Run a \(.applicationName) quick task", "Use \(.applicationName) quick task", "Run \(\.$task) in \(.applicationName)"], shortTitle: "Quick Task", systemImageName: "bolt.fill")
        AppShortcut(intent: SendPromptIntent(), phrases: ["Send a prompt to \(.applicationName)", "Ask \(.applicationName) something", "Start a \(.applicationName) task"], shortTitle: "Send Prompt", systemImageName: "message.fill")
        AppShortcut(intent: ListSessionsIntent(), phrases: ["List \(.applicationName) sessions", "Show \(.applicationName) chats"], shortTitle: "List Sessions", systemImageName: "list.bullet")
        AppShortcut(intent: FollowUpSessionIntent(), phrases: ["Follow up a \(.applicationName) session", "Continue a \(.applicationName) session"], shortTitle: "Follow Up", systemImageName: "arrowshape.turn.up.backward.fill")
        AppShortcut(intent: OpenSessionIntent(), phrases: ["Open a \(.applicationName) session", "Open \(\.$session) in \(.applicationName)", "Continue \(\.$session) in \(.applicationName)"], shortTitle: "Open Session", systemImageName: "arrow.up.forward.square")
        AppShortcut(intent: OpenArtifactIntent(), phrases: ["Open an artifact in \(.applicationName)", "Open \(\.$artifact) in \(.applicationName)"], shortTitle: "Open Artifact", systemImageName: "square.grid.2x2")
        AppShortcut(intent: StartVoiceConversationIntent(), phrases: ["Start a voice conversation with \(.applicationName)", "Speak to \(.applicationName)"], shortTitle: "Voice Conversation", systemImageName: "mic")
        AppShortcut(intent: StopTaskIntent(), phrases: ["Stop the current \(.applicationName) task", "Stop a task in \(.applicationName)"], shortTitle: "Stop Task", systemImageName: "stop.circle")
    }
}
