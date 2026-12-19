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
        settings.clearPause()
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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let sessionCount: Int
    @AppStorage("suggestionsCardDismissedV1") private var dismissed = false
    @AppStorage("suggestionsEnabled") private var enabled = false

    init(sessionCount: Int) {
        self.sessionCount = sessionCount
    }

    var body: some View {
        if SuggestionOptIn.showsCard(sessionCount: sessionCount, enabled: enabled, dismissed: dismissed) {
            let actions = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: SenkoSpace.s4))
                : AnyLayout(HStackLayout(spacing: SenkoSpace.s10))
            VStack(alignment: .leading, spacing: SenkoSpace.s10) {
                VStack(alignment: .leading, spacing: SenkoSpace.s4) {
                    Text("Let Senko suggest things")
                        .senkoType(.headline).foregroundStyle(SenkoColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("A short notification when there's something worth doing. At most one a day.")
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                actions {
                    Button {
                        Task {
                            dismissed = true
                            await SuggestionOptIn.turnOn()
                            await SuggestionScheduler.replan()
                        }
                    } label: {
                        Label("Turn on", systemImage: "bell").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.secondary, size: .compact, emberLabel: true, bodyLabel: true))
                    Button { dismissed = true } label: {
                        Label("Not now", systemImage: "xmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.secondary, size: .compact, bodyLabel: true))
                }
            }
            .padding(.horizontal, SenkoSpace.s16)
            .padding(.top, SenkoSpace.s16).padding(.bottom, SenkoSpace.s10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .senkoCard(large: true)
            .accessibilityElement(children: .contain)
            .padding(.bottom, SenkoSpace.s12)
        }
    }
}
