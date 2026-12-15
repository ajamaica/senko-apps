import SwiftUI
import UIKit
import UserNotifications

enum SuggestionOptIn {
    /// The Home card shows once the person has some history, until they answer it either way.
    static func showsCard(sessionCount: Int, enabled: Bool, dismissed: Bool) -> Bool {
        sessionCount >= 3 && !enabled && !dismissed
    }

    /// Turns suggestions on, whatever happens to notification access: the person has opted in, and the scheduler
    /// plans nothing until notifications are allowed. Asks for access when it hasn't been asked yet; opens the
    /// app's notification settings only when access was already denied before this tap, never right after the
    /// person declines the system prompt.
    static func turnOn(settings: SuggestionSettings = SuggestionSettings()) async {
        settings.enabled = true
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        case .denied:
            await openNotificationSettings()
        default:
            break
        }
    }

    @MainActor private static func openNotificationSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

struct SuggestionOptInCard: View {
    let sessionCount: Int
    @AppStorage("suggestionsCardDismissedV1") private var dismissed = false
    @AppStorage("suggestionsEnabled") private var enabled = false

    init(sessionCount: Int) {
        self.sessionCount = sessionCount
    }

    var body: some View {
        if SuggestionOptIn.showsCard(sessionCount: sessionCount, enabled: enabled, dismissed: dismissed) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Let Senko suggest things")
                            .senkoType(.title)
                            .foregroundStyle(SenkoColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("A short notification when there's something worth doing. At most one a day.")
                            .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image("SenkoMark").resizable().scaledToFit()
                        .frame(width: 44, height: 44).rotationEffect(.degrees(-12))
                        .opacity(0.8).accessibilityHidden(true)
                }
                HStack(spacing: SenkoSpace.s10) {
                    Button {
                        Task {
                            dismissed = true
                            await SuggestionOptIn.turnOn()
                            await SuggestionScheduler.replan()
                        }
                    } label: {
                        Label("Turn on", systemImage: "bell").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.primary))
                    Button { dismissed = true } label: {
                        Label("Not now", systemImage: "xmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.secondary))
                }
            }
            .padding(SenkoSpace.s18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { SenkoLinework(broad: true) }
            .background(SenkoColor.promo)
            .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.lg))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.lg).stroke(SenkoColor.ember.opacity(0.2), lineWidth: SenkoBorder.regular).allowsHitTesting(false))
            .accessibilityElement(children: .contain)
            .padding(.bottom, SenkoSpace.s12)
        }
    }
}
