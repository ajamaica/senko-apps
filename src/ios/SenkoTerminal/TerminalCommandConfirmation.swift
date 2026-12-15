import SwiftUI

/// Shown before a link opens the terminal with a command (from another app, a
/// web page or a chat's content): the whole cleaned command, wrapped and
/// scrollable, and what opening does. "Open Terminal" types it on the prompt;
/// nothing runs until the user presses Return.
@MainActor struct TerminalCommandConfirmation: View {
    @Environment(\.dismiss) private var dismiss
    let command: String
    let open: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SenkoSpace.s16) {
                    Text("A link asks to type this command in the terminal. Nothing runs until you press Return.")
                        .senkoType(.headline, plain: true)
                        .foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if TerminalPrefill.hasNonASCII(command) {
                        Label("This command has characters outside plain ASCII. They are shown as codes.",
                              systemImage: "exclamationmark.triangle")
                            .senkoType(.headline, plain: true)
                            .foregroundStyle(SenkoColor.ember)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // Printable ASCII as it is, anything else as its code; always left to right.
                    Text(verbatim: TerminalPrefill.displayed(command))
                        .environment(\.layoutDirection, .leftToRight)
                        .senkoType(.headline, plain: true).monospaced()
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(SenkoSpace.s12)
                        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous))
                        .accessibilityIdentifier("terminal.confirm.command")
                }
                .padding(SenkoSpace.s16)
            }
            .background(SenkoColor.paper)
            .navigationTitle("Open the terminal?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Cancel", systemImage: "xmark") }.labelStyle(.titleAndIcon)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { open(); dismiss() } label: { Label("Open Terminal", systemImage: "terminal") }
                        .labelStyle(.titleAndIcon)
                        .accessibilityIdentifier("terminal.confirm.open")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
