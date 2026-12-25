import SwiftUI

/// Shows the webhook notice as an alert, in one window only.
struct WebhookNoticePresentation: ViewModifier {
    let target: () -> Bool
    @ObservedObject private var center = WebhookNoticeCenter.shared

    func body(content: Content) -> some View {
        content.alert(center.notice?.message ?? "", isPresented: Binding(
            get: { center.notice != nil && target() },
            set: { if !$0 { center.notice = nil } }
        ), presenting: center.notice) { notice in
            if notice == .needsPrompt {
                Button(AppLocalized("Add a prompt here")) { DeepLinkCoordinator.shared.pendingSettingsTarget = .automations }
                Button(AppLocalized("Cancel"), role: .cancel) {}
            } else {
                Button(AppLocalized("OK")) {}
            }
        }
    }
}
