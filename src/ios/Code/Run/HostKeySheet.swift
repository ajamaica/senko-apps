import SwiftUI

/// A connection's host-key question, as its own sheet (`SenkoSheetScaffold`: its ✕ goes to iPhone Duo's side rail
/// while that shows). Settings › Build machines asks it after a connection test; the Git tab after a fetch, pull or push
/// to an SSH remote (`Subject.server`), so the words name a server there, never a build machine.
/// - First connection (`.unknown`): the fingerprint (`CodeExactText`), how to check it, Trust and Cancel. Only Trust
///   pins it, and exactly the question shown here: the sheet hands it to `trust` by value, and the model pins it only
///   while it is still the current one.
/// - Changed key (`.changed`): why that matters, the saved and the new fingerprints, and only Forget saved key (asked
///   again in a confirmation) and Close. There is no way to connect anyway from here: trusting the new key needs another
///   try, which asks again.
/// Hosts and fingerprints come from the machine: plain text (`CodeVisibleText`), left to right.
/// Android twin: code/run/HostKeySheet.kt.
struct CodeHostKeySheet: View {
    enum Subject { case machine, server }

    let question: GitHostKeyQuestion
    let subject: Subject
    let trust: (GitHostKeyQuestion) async -> Void
    let forget: (GitHostKeyQuestion) async -> Void
    let dismiss: () -> Void
    @State private var confirmForget = false

    var body: some View {
        switch question {
        case .unknown(let key):
            SenkoSheetScaffold(title: subject == .machine ? "Check the machine’s key" : "Check the server’s key",
                               closeID: "code.machines.hostKey.close", close: dismiss) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(subject == .machine
                         ? AppLocalized("Senko hasn’t connected to \(Self.place(key.host, key.port)) before. Check that this fingerprint is the build machine’s before you trust it.")
                         : AppLocalized("Senko hasn’t connected to the server \(Self.place(key.host, key.port)) before. Check that this fingerprint is the server’s before you trust it."))
                        .senkoType(.body).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Self.fingerprint(AppLocalized("Fingerprint"), key.fingerprint, id: "code.machines.hostKey.fingerprint")
                    Text(subject == .machine
                         ? AppLocalized("To check it, run ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub on the build machine and compare.")
                         : AppLocalized("Compare it with the fingerprint the server’s owner publishes (GitHub lists its own in its documentation)."))
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("code.machines.hostKey")
            } footer: {
                HStack(spacing: 12) {
                    Button(action: dismiss) {
                        Label(AppLocalized("Cancel"), systemImage: "xmark").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.secondary))
                    .accessibilityIdentifier("code.machines.cancel")
                    // The question on screen, by value: a different one by the time this runs pins nothing.
                    Button { let shown = question; Task { await trust(shown) } } label: {
                        Label(AppLocalized("Trust"), systemImage: "checkmark.shield").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.senko(.primary))
                    .accessibilityIdentifier("code.machines.trust")
                }
            }
        case .changed(let host, let port, let expected, let actual):
            SenkoSheetScaffold(title: subject == .machine ? "Machine key changed" : "Server key changed",
                               closeID: "code.machines.hostKeyChanged.close", close: dismiss) {
                VStack(alignment: .leading, spacing: 16) {
                    Label {
                        Text(subject == .machine
                             ? AppLocalized("The build machine’s identity changed. This can mean it was reinstalled, or that someone is intercepting the connection. Senko didn’t connect.")
                             : AppLocalized("The server’s identity changed. This can mean its keys were replaced, or that someone is intercepting the connection. Senko didn’t connect."))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("code.machines.hostKeyChanged.explanation")
                    } icon: {
                        Image(systemName: "exclamationmark.shield").foregroundStyle(SenkoColor.ember)
                    }
                    .senkoType(.body).foregroundStyle(SenkoColor.ink)
                    Text(verbatim: Self.place(host, port)).codeVisibleLTR()
                        .senkoMono(.footnote).foregroundStyle(SenkoColor.secondary)
                    Self.fingerprint(AppLocalized("Saved key"), expected, id: "code.machines.hostKeyChanged.expected")
                    Self.fingerprint(AppLocalized("Key now"), actual, id: "code.machines.hostKeyChanged.actual")
                    Text(subject == .machine
                         ? AppLocalized("If you reinstalled the machine or changed its keys yourself, forget the saved key, then test the connection again and check the new fingerprint.")
                         : AppLocalized("If you know the server’s keys changed, forget the saved key, then try again and check the new fingerprint."))
                        .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("code.machines.hostKeyChanged")
            } footer: {
                Button { confirmForget = true } label: {
                    Label(AppLocalized("Forget saved key"), systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.senko(.secondary))
                .accessibilityIdentifier("code.machines.hostKeyChanged.forget")
                .confirmationDialog(Text(AppLocalized("Forget the saved key for \(Self.place(host, port))?")),
                                    isPresented: $confirmForget, titleVisibility: .visible) {
                    Button(role: .destructive) { let shown = question; Task { await forget(shown) } } label: {
                        Label(AppLocalized("Forget saved key"), systemImage: "trash")
                    }
                    .accessibilityIdentifier("code.machines.hostKeyChanged.forget.confirm")
                    Button(role: .cancel) {} label: { Label(AppLocalized("Cancel"), systemImage: "xmark") }
                } message: {
                    Text(AppLocalized("Nothing connects until you try again and trust the new key."))
                }
            }
        }
    }

    /// `host:port`, an IPv6 address in brackets, as the machine's text, kept left to right inside any sentence.
    static func place(_ host: String, _ port: Int) -> String {
        let shown = CodeVisibleText.plain(host)
        return isolated(shown.contains(":") ? "[\(shown)]:\(port)" : "\(shown):\(port)")
    }

    /// A left-to-right run (a host, a path, a command) inside a sentence that may read right to left: first-strong
    /// isolate … pop directional isolate, so its characters keep their order in Arabic.
    static func isolated(_ code: String) -> String { "\u{2068}" + code + "\u{2069}" }

    private static func fingerprint(_ title: String, _ value: String, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                .accessibilityHidden(true)
            // Every glyph drawn is the fingerprint's: no hyphen at a wrap (`CodeExactText`).
            CodeExactText(value, textStyle: .body, accessibilityID: id)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        }
    }
}

/// Settings › Build machines' host-key question: the shared sheet, for the machine the test was of.
struct BuildMachineHostKeySheet: View {
    let prompt: BuildMachineHostKeyPrompt
    @ObservedObject var model: BuildMachinesModel

    var body: some View {
        CodeHostKeySheet(question: prompt.question, subject: .machine,
                         trust: { _ in await model.trust(prompt) },
                         forget: { _ in await model.forgetFromPrompt(prompt) },
                         dismiss: model.dismissPrompt)
    }
}
