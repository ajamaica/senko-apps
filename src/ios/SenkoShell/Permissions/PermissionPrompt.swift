import SwiftUI

struct OffloadPermissionDialogModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.onAppear { OffloadPermissionWindow.shared.install() }
    }
}
extension View {
    func offloadPermissionDialog() -> some View { modifier(OffloadPermissionDialogModifier()) }
}

/// What the permission window shows: a tool-access request or an action card (one at a time, one queue).
enum OffloadPermissionPresentation: Identifiable {
    case request(PermissionRequest)
    case confirmation(ActionConfirmation)

    var id: String {
        switch self {
        case .request(let r): return "request-" + r.id
        case .confirmation(let c): return "confirmation-" + c.id
        }
    }

    /// A card with text to read before answering opens at full height, so that text is on screen from the start and
    /// Allow does not wait for a scroll the person cannot see they need.
    var opensWhole: Bool {
        if case .confirmation(let confirmation) = self { return confirmation.code != nil }
        return false
    }
}

struct OffloadPermissionWindowRoot: View {
    @ObservedObject private var manager = OffloadPermissionManager.shared
    private var presented: OffloadPermissionPresentation? {
        if let request = manager.pendingRequest { return .request(request) }
        return manager.pendingConfirmation.map { .confirmation($0) }
    }
    var body: some View {
        Color.clear
            .sheet(item: Binding(get: { presented }, set: { _ in })) { item in
                Group {
                    switch item {
                    case .request(let request): OffloadPermissionSheetContent(request: request)
                    case .confirmation(let confirmation): ActionConfirmationContent(confirmation: confirmation)
                    }
                }
                .presentationDetents(item.opensWhole ? [.large] : [.medium, .large])
                .interactiveDismissDisabled()
            }
    }

    #if DEBUG
    /// Debug builds only: `-styleTourPrompt permission|confirmation|confirmation-long|confirmation-machine|consent` shows one prompt at launch so the style tour can
    /// capture it. Its words are a fixture, like the gallery's.
    static func showTourPrompt() async {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-styleTourPrompt"), i + 1 < args.count else { return }
        OffloadPermissionWindow.shared.install()
        try? await Task.sleep(for: .seconds(2))
        switch args[i + 1] {
        case "permission":
            _ = await OffloadPermissionManager.shared.checkPermission(
                for: "senko-docs", sessionId: "style-tour", fullCommand: "senko-docs append --file notes.docx --text Hello --heading Trip --style plain --after 3 --author Ana --title Weekend --tags travel")
        case "confirmation":
            _ = await OffloadPermissionManager.shared.confirm(ActionConfirmation(
                title: "Send this message?", app: "Mail", subject: "To: Ana", detail: "See you at six."))
        case "confirmation-long":
            // A long question with a long host, as a pay or sign-in request on a web page asks it.
            _ = await OffloadPermissionManager.shared.confirm(ActionConfirmation(
                title: "Allow Senko to pay or sign in on checkout.weekend-harbour-ferries.example.com?", app: "Browser",
                subject: "checkout.weekend-harbour-ferries.example.com", detail: "Pay 2 return tickets, 48.00 EUR"))
        case "confirmation-machine":
            _ = await OffloadPermissionManager.shared.confirm(ActionConfirmation(
                title: "Run this on your build machine?", app: "Build machines", subject: "Studio Mac",
                detail: "ana@studio.local:22 · ~/senko-builds", icon: "server.rack",
                code: "cd harbour && xcodebuild -scheme Harbour -destination 'platform=iOS Simulator,name=iPhone 17' test",
                allowLabel: "Run once", denyLabel: "Don’t run"))
        case "consent":
            // Launch with `-senko.aiDataSharingConsentVersion 0` so the consent has not been given yet.
            try? await AIDataSharingConsent.require()
        default: break
        }
    }
    #endif
}

/// An action card (spec 2026-11-25 §4.4): what Senko wants to do, where, and Allow / Don't allow. The tool-access
/// card's layout and colours; leading alignment and labels follow the layout direction, so RTL mirrors it.
struct ActionConfirmationContent: View {
    let confirmation: ActionConfirmation
    /// The end of `code` has been on screen (true from the start when there is none).
    @State private var readToEnd = false
    private var canAllow: Bool { confirmation.code == nil || readToEnd }
    var body: some View {
        SenkoSheetScaffold(verbatimTitle: confirmation.title, titleID: "confirmation.title", close: nil) {
            Label(confirmation.app, systemImage: confirmation.icon)
                .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ember)
            VStack(alignment: .leading, spacing: SenkoSpace.s6) {
                Text(confirmation.subject).senkoType(.headline)
                if confirmation.detail != confirmation.subject, !confirmation.detail.isEmpty {
                    Text(confirmation.detail).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary).lineLimit(4)
                }
            }
            .accessibilityElement(children: .combine)
            if let code = confirmation.code {
                Text(verbatim: code).senkoType(.headline, plain: true).monospaced().foregroundStyle(SenkoColor.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, .leftToRight)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("confirmation.code")
                // The last thing in the sheet's scroll: on screen only once the text above was scrolled past.
                Color.clear.frame(height: SenkoSpace.s2)
                    .onGeometryChange(for: Bool.self) { proxy in
                        // The sheet's visible part, in this marker's own space, reaches the marker's end.
                        guard let seen = proxy.bounds(of: .scrollView) else { return false }
                        return seen.maxY >= proxy.size.height && seen.minY <= proxy.size.height
                    } action: { visible in if visible { readToEnd = true } }
                    .accessibilityHidden(true)
            }
        } footer: {
            VStack(spacing: SenkoSpace.s10) {
                Button { OffloadPermissionManager.shared.respondToConfirmation(id: confirmation.id, allowed: true) } label: {
                    Label(confirmation.allowLabel ?? AppLocalized("confirmation.allow"), systemImage: "checkmark").frame(maxWidth: .infinity)
                }.buttonStyle(.senko(.primary)).disabled(!canAllow).accessibilityIdentifier("confirmation.allow")
                if !canAllow {
                    Text(AppLocalized("Scroll to the end to answer.")).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                }
                Button { OffloadPermissionManager.shared.respondToConfirmation(id: confirmation.id, allowed: false) } label: {
                    Label(confirmation.denyLabel ?? AppLocalized("confirmation.dont_allow"), systemImage: "xmark").frame(maxWidth: .infinity)
                }.buttonStyle(.senko(.secondary)).accessibilityIdentifier("confirmation.deny")
            }
        }
    }
}

/// A tool-access request on the Style sheet frame. It must be answered: no ✕, and the window disables swipe-to-dismiss.
struct OffloadPermissionSheetContent: View {
    let request: PermissionRequest
    private var label: String { Bundle.main.localizedString(forKey: request.displayLabel, value: request.displayLabel, table: nil) }
    var body: some View {
        SenkoSheetScaffold(title: "Tool access", close: nil) {
            Text(String(format: AppLocalized("Choose whether this chat can use %@."), label)).senkoType(.headline)
            Text(request.description).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary)
            if !request.parsedArguments.isEmpty {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                    ForEach(Array(request.parsedArguments.enumerated()), id: \.offset) { _, argument in
                        GridRow {
                            Text(argument.key).senkoType(.headline, plain: true).foregroundStyle(SenkoColor.secondary).gridColumnAlignment(.trailing)
                            Text(argument.value).senkoType(.headline, plain: true).monospaced().lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.accessibilityElement(children: .contain)
            }
        } footer: {
            VStack(spacing: SenkoSpace.s10) {
                Button { OffloadPermissionManager.shared.respond(to: request.id, allowed: true) } label: {
                    Label("Allow in Session", systemImage: "checkmark").frame(maxWidth: .infinity)
                }.buttonStyle(.senko(.primary)).accessibilityIdentifier("permission.allow")
                Button { OffloadPermissionManager.shared.respond(to: request.id, allowed: false) } label: {
                    Label("Deny in Session", systemImage: "xmark").frame(maxWidth: .infinity)
                }.buttonStyle(.senko(.secondary)).accessibilityIdentifier("permission.deny")
            }
        }
    }
}
