import AppIntents
import Foundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct OpenSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Session"
    static var description = IntentDescription("Opens a Senko chat session in the app.")
    static var openAppWhenRun = true
    @Parameter(title: "Session") var session: SessionEntity

    init() {}
    init(session: SessionEntity) { self.session = session }
    @MainActor func perform() async throws -> some IntentResult {
        NotificationNavigationStore.shared.setPending(session.id)
        NotificationCenter.default.post(name: .openSessionFromIntent, object: nil, userInfo: ["sessionId": session.id])
        return .result()
    }
}

extension Notification.Name {
    static let openSessionFromIntent = Notification.Name("openSessionFromIntent")
}
