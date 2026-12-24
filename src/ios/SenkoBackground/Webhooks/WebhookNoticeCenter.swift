import Combine

/// Why tapping a webhook event did not open a chat.
enum WebhookNotice: Equatable {
    case offline, signedOut, expired, turnedOff, needsPrompt

    var message: String {
        switch self {
        case .offline: AppLocalized("Senko could not reach the server. The event is still in Automations.")
        case .signedOut: AppLocalized("Sign in to Senko to open this event.")
        case .expired: AppLocalized("This event is no longer stored.")
        case .turnedOff: AppLocalized("This automation is off.")
        case .needsPrompt: AppLocalized("This webhook has no prompt on this iPhone.")
        }
    }
}

/// Holds the notice until the root view has shown it, so one raised during a cold launch is not lost.
@MainActor
final class WebhookNoticeCenter: ObservableObject {
    static let shared = WebhookNoticeCenter()
    @Published var notice: WebhookNotice?
}
