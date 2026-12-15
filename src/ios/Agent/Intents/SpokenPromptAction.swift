import AppIntents
import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct AskSenkoIntent: AppIntent {
    static var title: LocalizedStringResource = "Ask Senko"
    static var description = IntentDescription("Opens Senko, sends your prompt, and shows the conversation. Starts a new session, or continues an existing one when you pick a session.")
    static var openAppWhenRun = true
    @Parameter(title: "Prompt", requestValueDialog: "What would you like to ask Senko?", inputConnectionBehavior: .connectToPreviousIntentResult) var prompt: String
    @Parameter(title: "Session", description: "Existing session to continue. Leave empty to start a new session.") var session: SessionEntity?
    static var parameterSummary: some ParameterSummary {
        Summary("Ask Senko \(\.$prompt)") {
            \.$session
        }
    }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let service = BackgroundKeepAliveManager.shared
        service.setup()
        let reservation = session?.id ?? "intent-eager:" + UUID().uuidString
        let activation = service.armEagerlyForShortcut(sessionId: reservation, caller: "AskSenkoIntent")
        defer {
            if session == nil && activation.armed { SessionActivityTracker.shared.setInactive(reservation, source: "AskSenkoIntent.exit") }
        }
        let vm: AIChatViewModel
        let sid: String
        if let session {
            let (cached, _) = ViewModelCache.shared.getOrCreate(for: session.id)
            vm = cached
            await vm.loadSession()
            sid = vm.sessionId ?? session.id
        } else {
            vm = ViewModelCache.shared.createDraft()
            vm.sessionSource = "siri"
            sid = await vm.ensureSessionReturningId()
            _ = service.armEagerlyForShortcut(sessionId: sid, caller: "AskSenkoIntent.swap")
            if activation.armed { SessionActivityTracker.shared.setInactive(reservation, source: "AskSenkoIntent.sessionReady") }
        }
        await IntentExecutionSupport.wait(vm)
        vm.inputText = prompt
        vm.send()
        NotificationNavigationStore.shared.setPending(sid)
        NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": sid])
        return .result(dialog: IntentDialog(stringLiteral: AppLocalized("On it — opening Senko.")))
    }
}
