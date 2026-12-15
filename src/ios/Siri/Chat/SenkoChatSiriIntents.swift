import AppIntents
import Foundation
import GeoToolbox

enum SenkoChatSiriError: LocalizedError {
    case scheduling, empty, locked

    var errorDescription: String? {
        switch self {
        case .scheduling: AppLocalized("Senko can't send a message later. Set up an automation in Senko for that.")
        case .locked: AppLocalized("Senko is locked. Open Senko and unlock it, then try again.")
        case .empty: AppLocalized("There's nothing to send to Senko.")
        }
    }
}

/// Turns the schema's message fields into the one prompt Senko's composer takes.
enum SenkoChatSiriPrompt {
    static func text(subject: AttributedString?, content: AttributedString?, links: [URL],
                     locations: [GeoToolbox.PlaceDescriptor]) -> String {
        var lines: [String] = []
        func add(_ value: String?) {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return }
            lines.append(trimmed)
        }
        add(subject.map { String($0.characters) })
        add(content.map { String($0.characters) })
        for link in links { add(link.absoluteString) }
        for place in locations { add(place.commonName ?? place.description) }
        return lines.joined(separator: "\n\n")
    }

    static func files(_ attachments: [IntentFile], audio: IntentFile?) -> [IntentFile] {
        attachments + (audio.map { [$0] } ?? [])
    }
}

/// "Send a message to Senko": starts a chat with the message and leaves Senko working in the background.
/// Senko is the only recipient there is, so whoever Siri resolves, the message goes to Senko. Continuing a
/// particular chat stays with Follow Up Session; the schema's destination has no conversation case.
@AppIntent(schema: .messages.sendMessage)
struct SenkoSendMessageIntent {
    // Starts an agent run and can carry files: not from a locked device.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    var content: AttributedString?
    var destination: SenkoMessageDestination
    var subject: AttributedString?
    var attachments: [IntentFile]
    var audioMessage: IntentFile?
    var locations: [GeoToolbox.PlaceDescriptor]
    var links: [URL]
    var scheduledDate: Date?

    @MainActor
    func perform() async throws -> some ReturnsValue<[SenkoMessageEntity]> {
        guard scheduledDate == nil else { throw SenkoChatSiriError.scheduling }
        let prompt = SenkoChatSiriPrompt.text(subject: subject, content: content, links: links, locations: locations)
        let files = SenkoChatSiriPrompt.files(attachments, audio: audioMessage)
        guard !prompt.isEmpty || !files.isEmpty else { throw SenkoChatSiriError.empty }
        // Unlocking the device does not unlock Senko's own App Lock, and this starts an agent run: text alone is
        // refused too, where the file gate only stops files.
        guard !SessionLockStore.shared.refreshedAppLock() else { throw SenkoChatSiriError.locked }

        let keepAlive = BackgroundKeepAliveManager.shared
        keepAlive.setup()
        let vm = ViewModelCache.shared.createDraft()
        vm.sessionSource = "siri"
        let sessionID = await vm.ensureSessionReturningId()
        let activation = keepAlive.armEagerlyForShortcut(sessionId: sessionID, caller: "SenkoSendMessageIntent")
        let record = IntentExecutionSupport.begin("SenkoSendMessageIntent", session: sessionID, activation: activation)
        IntentExecutionSupport.attach(files, to: vm)
        vm.inputText = prompt
        vm.pendingTurnSourceNote = SendPromptIntent.shortcutSourceNote
        vm.send()
        vm.pendingTurnSourceNote = nil
        Task { @MainActor in
            await IntentExecutionSupport.wait(vm)
            ShortcutRunTracker.markCompleted(recordId: record, reason: "async.done")
        }
        return .result(value: await Self.sentMessage(in: sessionID))
    }

    /// The turn just sent, once the store has it. Empty when it has not landed within a moment.
    @MainActor
    private static func sentMessage(in sessionID: String) async -> [SenkoMessageEntity] {
        guard let session = await ChatStore.shared.getSession(sessionID) else { return [] }
        for attempt in 0..<10 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(200)) }
            let messages = await ChatStore.shared.loadMessages(sessionId: sessionID)
            if let last = messages.last(where: { $0.role == .user && SenkoMessageEntity.text(of: $0) != nil }),
               let text = SenkoMessageEntity.text(of: last) {
                return [SenkoMessageEntity(message: last, text: text, conversation: .make(session))]
            }
        }
        return []
    }
}

/// "Draft a message to Senko": opens the app with the text and files in the composer, unsent.
@AppIntent(schema: .messages.draftMessage)
struct SenkoDraftMessageIntent {
    static let supportedModes: IntentModes = .foreground

    var destination: SenkoMessageDestination?
    var subject: AttributedString?
    var content: AttributedString?
    var attachments: [IntentFile]
    var audioMessage: IntentFile?
    var locations: [GeoToolbox.PlaceDescriptor]
    var links: [URL]
    var scheduledDate: Date?

    @MainActor
    func perform() async throws -> some IntentResult {
        let prompt = SenkoChatSiriPrompt.text(subject: subject, content: content, links: links, locations: locations)
        let files = SenkoChatSiriPrompt.files(attachments, audio: audioMessage)
        try IntentLockGate.admit(fileCount: files.count)

        // Staged the way Share to Senko does, so text and files land in the composer together.
        var items: [PendingShare.Item] = []
        if !prompt.isEmpty, let item = SharedContainerStore.stageText(prompt) { items.append(item) }
        for file in files {
            let name = SendPromptIntent.resolvedFileName(for: file)
            if let item = SharedContainerStore.stageAttachment(file.data, fileName: "shared-\(UUID().uuidString.prefix(8))_\(name)") {
                items.append(item)
            }
        }
        if SharedContainerStore.commitPendingShare(items) {
            ShareCoordinator.shared.raisePendingShare()
        } else {
            QuickActionRouter.shared.openWidget()
        }
        return .result()
    }
}
