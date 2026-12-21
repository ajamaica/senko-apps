#if !targetEnvironment(macCatalyst)
import SafariServices
#endif
import SwiftUI

@MainActor struct KimiDeviceLoginSheet: View {
    let instanceId: String
    var onFinish: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var phase = Phase.starting
    @State private var copied = false
    @State private var finished = false
    @State private var loginTask: Task<Void, Never>?
    private enum Phase { case starting, awaitingUser(userCode: String, url: String), success, failed(String) }

    var body: some View {
        NavigationStack {
            List {
                switch phase {
                case .starting: HStack(spacing: SenkoSpace.s8) { SenkoSpinner(); Text("Connecting…") }
                case .awaitingUser(let code, let url):
                    Text("Enter this code to connect your account.")
                    Button { UIPasteboard.general.string = code; copied = true } label: {
                        Label(code, systemImage: copied ? "checkmark" : "doc.on.doc").senkoType(.display).monospaced().frame(minHeight: 48)
                    }
                    Button {
                        if let url = URL(string: url), ["http", "https"].contains(url.scheme?.lowercased() ?? "") { presentSafari(url) }
                    } label: { Label("Open verification page", systemImage: "safari") }
                    HStack(spacing: SenkoSpace.s8) { SenkoSpinner(); Text("Waiting for authorization…") }
                case .success: Label("Authenticated", systemImage: "checkmark.circle").foregroundStyle(SenkoColor.success)
                case .failed(let message):
                    Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(SenkoColor.error).textSelection(.enabled)
                    Button(action: start) { Label("Retry", systemImage: "arrow.clockwise") }
                }
            }.senkoSettingsPage().senkoNavigationTitle(Text("Kimi Code"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finish(false) } } }
        }
        .interactiveDismissDisabled({ if case .starting = phase { return true }; return false }())
        .task { start() }
        .onDisappear { loginTask?.cancel() }
    }
    private func start() {
        loginTask?.cancel()
        phase = .starting; copied = false; finished = false
        loginTask = Task { @MainActor in
            do {
                try await KimiOAuthManager.shared.login(instanceId: instanceId) { presentation in
                    phase = .awaitingUser(userCode: presentation.userCode, url: presentation.verificationURL)
                }
                try Task.checkCancellation()
                phase = .success
                try await Task.sleep(for: .milliseconds(900))
                finish(true)
            } catch {
                if !Task.isCancelled && !(error is CancellationError) { phase = .failed(error.localizedDescription) }
            }
        }
    }
    private func finish(_ success: Bool) {
        guard !finished else { return }
        finished = true
        loginTask?.cancel(); loginTask = nil
        onFinish(success); dismiss()
    }
    private func presentSafari(_ url: URL) {
        #if targetEnvironment(macCatalyst)
        UIApplication.shared.open(url)
        #else
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow),
              var presenter = window.rootViewController else { return }
        while let next = presenter.presentedViewController { presenter = next }
        presenter.present(SFSafariViewController(url: url), animated: true)
        #endif
    }
}
