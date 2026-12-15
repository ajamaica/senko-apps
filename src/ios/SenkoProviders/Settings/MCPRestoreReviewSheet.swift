import SwiftUI

/// What turning on a restored service approves: everything the guest daemon
/// reads from the entry, in full, as the backup has it: the command and every
/// argument and environment variable, or the address and every header, the
/// sign-in endpoints, the start-up timeout and the note the model reads. A
/// value with `$NAME` is shown as written: the daemon fills it in from the
/// user's variables. Turning it on approves exactly the entry shown
/// (`MCPStore.reviewPrint`): one that changed meanwhile is not approved.
@MainActor struct MCPRestoreReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = MCPStore.shared
    let server: MCPServerConfig
    private let shown: String

    init(server: MCPServerConfig) {
        self.server = server
        shown = MCPStore.reviewPrint(server)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(server.runsCommand ? "Restored from a backup. Turning it on lets Senko start this command."
                                            : "Restored from a backup. Turning it on lets Senko connect to this address.")
                        .foregroundStyle(SenkoColor.secondary)
                }
                Section("Name") { value(server.id) }
                // The kind the guest daemon uses: a command wins over an address.
                if server.runsCommand {
                    Section("Command") { value(server.command ?? "") }
                    if let args = server.args, !args.isEmpty {
                        Section("Arguments") { ForEach(Array(args.enumerated()), id: \.offset) { value($0.element) } }
                    }
                    pairs("Environment Variables", server.env, joiner: "=")
                } else {
                    Section("Server URL") { value(server.url ?? "") }
                    pairs("Headers", server.headers, joiner: ": ")
                }
                if let oauth = server.oauth {
                    Section("OAuth") {
                        labeled("Authorization URL", oauth.authorizationEndpoint)
                        labeled("Token URL", oauth.tokenEndpoint)
                        labeled("Client ID", oauth.clientId)
                        if let scopes = oauth.scopes { labeled("Scopes", scopes) }
                        if let redirect = oauth.redirectURI { labeled("Redirect URL", redirect) }
                    }
                }
                if let timeout = server.startupTimeoutSeconds { Section("Timeout") { value("\(timeout) s") } }
                if let note = server.note, !note.isEmpty { Section("Note") { value(note) } }
            }
            .navigationTitle("Review restored service")
            .navigationBarTitleDisplayMode(.inline)
            .senkoSettingsPage()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }.labelStyle(.titleAndIcon)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { turnOn() } label: { Label("Turn on", systemImage: "power") }.labelStyle(.titleAndIcon)
                        .accessibilityIdentifier("mcp.review.turnOn")
                }
            }
        }
    }

    /// The whole value, wrapped, selectable: never cut short. Invisible and
    /// direction characters are shown as their code, so nothing hides.
    private func value(_ text: String) -> some View {
        Text(verbatim: Self.visible(text))
            .environment(\.layoutDirection, .leftToRight).senkoType(.headline, plain: true).monospaced().textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Every name with its whole value.
    @ViewBuilder private func pairs(_ title: LocalizedStringKey, _ map: [String: String]?, joiner: String) -> some View {
        if let map, !map.isEmpty {
            Section(title) { ForEach(map.keys.sorted(), id: \.self) { value($0 + joiner + (map[$0] ?? "")) } }
        }
    }

    private func labeled(_ title: LocalizedStringKey, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            value(text)
        }
    }

    /// Anything that draws as nothing or as blank is shown as its code.
    static func visible(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            if TerminalPrefill.isBlankOrInvisible(scalar) { out += TerminalPrefill.code(scalar) } else { out.unicodeScalars.append(scalar) }
        }
        return out
    }

    private func turnOn() {
        switch store.approveRestored(server.id, shown: shown) {
        case .approved, .notFound: dismiss()
        case .changed:
            SenkoToast.show(AppLocalized("This service changed. Review it again."))
            dismiss()
        case .fileNotRead: SenkoToast.show(AppLocalized("Couldn't read this file"))
        case .notSaved: SenkoToast.show(AppLocalized("Could not save changes"))
        }
    }
}

/// A restored service in a list: its name and kind, the app's own note (never
/// the backup's), and a Review button (icon and label) that opens the sheet.
@MainActor struct MCPRestoredRow: View {
    let server: MCPServerConfig
    let review: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle().fill(SenkoColor.secondary).frame(width: 7, height: 7)
                Text(verbatim: MCPRestoreReviewSheet.visible(server.id)).senkoType(.headline)
                Spacer()
                Text(verbatim: server.runsCommand ? "STDIO" : server.isHTTP ? "HTTP" : "—").senkoType(.caption).foregroundStyle(SenkoColor.secondary)
            }
            Text("Restored from a backup. Review it before turning it on.")
                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true)
            Button(action: review) { Label("Review", systemImage: "checkmark.shield") }
                .buttonStyle(.senko(.secondary, size: .compact))
                .accessibilityIdentifier("mcp.review." + server.id)
        }
        .frame(minHeight: 48)
    }
}
