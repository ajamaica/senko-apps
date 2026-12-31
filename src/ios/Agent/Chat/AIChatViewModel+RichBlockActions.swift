import Foundation

extension AIChatViewModel: RichBlockActionHandling {
    var richBlockSessionId: String? { sessionId }

    func performRichBlockAction(_ request: RichBlockActionRequest) async -> RichBlockActionResult {
        await richBlockPerformer.perform(request)
    }

    func isHistoryMessage(_ id: UUID) -> Bool {
        historicalMessageIds.contains(id)
    }

    private var richBlockPerformer: RichBlockActionPerformer {
        RichBlockActionPerformer(
            // Card prompts are refused while a reply is running, and while the user is editing a message.
            isProcessing: { [unowned self] in isProcessing || editingMessageIndex != nil },
            ownsMessage: { [unowned self] id in messages.contains { $0.id == id } },
            isLiveMessage: { [unowned self] id in !historicalMessageIds.contains(id) },
            sendPrompt: { [unowned self] text in
                // Keep whatever the user was typing: send the card's text, then restore the draft.
                let draft = inputText
                let draftAttachments = attachments
                attachments = []
                inputText = text
                send(byPerson: true)
                inputText = draft
                attachments = draftAttachments
            },
            openURL: { [unowned self] url in richBlockOpenURL.map { $0(url); return true } ?? false },
            openInBrowser: { [unowned self] url in (richBlockOpenInAsk ?? richBlockOpenInBrowser)?(url) ?? false },
            checkPermission: { [unowned self] command, line in
                await OffloadPermissionManager.shared.checkPermission(for: command, sessionId: sessionId, fullCommand: line)
            },
            execute: { [unowned self] line in
                do {
                    let r = try await executeCommand(line, timeout: 30) { _ in }
                    return (r.output, r.exitCode)
                } catch {
                    return ("Error: \(error.localizedDescription)", -1)
                }
            },
            recordNote: { [unowned self] note in pendingCardActionNotes.append(note) }
        )
    }
}
