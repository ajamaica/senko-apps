import AppIntents
import Foundation

// Siri on the Watch. Every intent relays to the iPhone through the shared
// WatchConnection, the same path the Watch UI uses. Nothing runs on the Watch
// itself, so each one needs the paired iPhone to be reachable.
//
// Phrase localization mirrors SenkoShortcutsProvider on iOS: the English
// phrases below are the keys in SenkoWatch/<locale>.lproj/AppShortcuts.strings.
// Add new phrases here AND to every one of those tables.

struct AskSenkoWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Senko"
    static let description = IntentDescription("Sends a task to Senko and reads back the reply if it’s ready within a few seconds.")
    static let openAppWhenRun = false

    @Parameter(title: "Task", requestValueDialog: "What’s the task?")
    var prompt: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let connection = WatchConnection.shared
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw $prompt.needsValueError("What’s the task?") }
        guard await connection.waitUntilActivated() else { return .result(dialog: WatchIntentDialog.notConnected) }

        guard !connection.isSending else {
            return .result(dialog: "Your Watch is still sending another task. Try again in a moment.")
        }
        await connection.submit(text, sessionID: nil)
        if let error = connection.error { return .result(dialog: "\(error)") }
        guard let runID = connection.selectedRunID else {
            return .result(dialog: "Sent to Senko on your iPhone.")
        }

        // Short replies can be spoken right away. Longer agent runs keep going on
        // the iPhone and show up in the Watch app.
        let deadline = ContinuousClock.now + .seconds(8)
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(1))
            await connection.refresh()
            if let run = connection.snapshot.runs.first(where: { $0.id == runID }), !run.isActive {
                return .result(dialog: WatchIntentDialog.summary(of: run))
            }
        }
        return .result(dialog: "Senko is working on it on your iPhone. Open Senko on your Watch to see the reply.")
    }
}

struct CheckSenkoWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Check on Senko"
    static let description = IntentDescription("Tells you the status of your latest task from the Watch, and reads the reply when it’s done.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let connection = WatchConnection.shared
        guard await connection.waitUntilActivated() else { return .result(dialog: WatchIntentDialog.notConnected) }
        await connection.refresh()
        guard connection.hasConnected else { return .result(dialog: WatchIntentDialog.notConnected) }
        guard !connection.snapshot.blocked else { return .result(dialog: WatchIntentDialog.blocked) }
        guard let run = connection.snapshot.runs.first else {
            return .result(dialog: "You have no recent Senko tasks from your Watch.")
        }
        return .result(dialog: WatchIntentDialog.summary(of: run))
    }
}

struct StopSenkoWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Stop Senko Task"
    static let description = IntentDescription("Stops the task you started from your Watch that Senko is still working on.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let connection = WatchConnection.shared
        guard await connection.waitUntilActivated() else { return .result(dialog: WatchIntentDialog.notConnected) }
        await connection.refresh()
        guard connection.hasConnected else { return .result(dialog: WatchIntentDialog.notConnected) }
        guard !connection.snapshot.blocked else { return .result(dialog: WatchIntentDialog.blocked) }
        guard let run = connection.snapshot.runs.first(where: \.isActive) else {
            return .result(dialog: "Senko isn’t working on anything from your Watch.")
        }
        await connection.stop(run.id)
        if let error = connection.error { return .result(dialog: "\(error)") }
        return .result(dialog: "Stopped.")
    }
}

struct SenkoWatchShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskSenkoWatchIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Ask \(.applicationName) a question",
                "Talk to \(.applicationName)",
            ],
            shortTitle: "Ask Senko",
            systemImageName: "text.bubble"
        )
        AppShortcut(
            intent: CheckSenkoWatchIntent(),
            phrases: [
                "What is \(.applicationName) doing",
                "Check on \(.applicationName)",
            ],
            shortTitle: "Check on Senko",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: StopSenkoWatchIntent(),
            phrases: [
                "Stop the current \(.applicationName) task",
                "Stop a task in \(.applicationName)",
            ],
            shortTitle: "Stop Task",
            systemImageName: "stop.circle"
        )
    }
}

private enum WatchIntentDialog {
    static let notConnected: IntentDialog = "Open Senko on your iPhone to connect, then try again."
    static let blocked: IntentDialog = "Unlock Senko on your iPhone first."
    static let maximumSpokenReply = 600

    static func summary(of run: SenkoWatchProtocol.Run) -> IntentDialog {
        switch run.state {
        case .starting, .running:
            return "Senko is still working on “\(prompt(run))” on your iPhone."
        case .completed:
            let reply = run.reply.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !reply.isEmpty else { return "Senko finished. Open the chat on your iPhone to see the result." }
            guard reply.count > maximumSpokenReply else { return "\(reply)" }
            return "\(String(reply.prefix(maximumSpokenReply)))… The full reply is on your iPhone."
        case .stopped:
            return "Your task “\(prompt(run))” was stopped."
        case .interrupted, .failed:
            return "Senko couldn’t finish “\(prompt(run))”. Check the chat on your iPhone."
        }
    }

    private static func prompt(_ run: SenkoWatchProtocol.Run) -> String {
        run.prompt.count > 80 ? String(run.prompt.prefix(80)) + "…" : run.prompt
    }
}
