import SwiftUI

/// Settings › Build machines (shown only while `CodeFeature.isEnabled`): the person's machines with their address and
/// last test, Add, and this device's public key with Copy. The device key is made on first open
/// (`BuildMachinesModel.load`), which also configures the engine. Machines' names, hosts, users and folders are the
/// person's text and shown as plain text (`CodeVisibleText`). Android twin: code/run/BuildMachinesScreen.kt.
struct BuildMachinesView: View {
    @StateObject private var model: BuildMachinesModel
    @ObservedObject private var store: BuildMachineStore
    @Environment(\.buildMachinesInSheet) private var inSheet

    init(store: BuildMachineStore? = nil) {
        let store = store ?? .shared
        _store = ObservedObject(wrappedValue: store)
        _model = StateObject(wrappedValue: BuildMachinesModel(store: store))
    }

    var body: some View {
        List {
            Section {
                if store.machines.isEmpty {
                    Text(AppLocalized("No build machines yet. Add your computer or a server to run your project’s builds and tests there."))
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true).padding(.vertical, 6)
                        .accessibilityIdentifier("code.machines.empty")
                }
                ForEach(store.machines) { machine in
                    NavigationLink {
                        BuildMachineEditor(model: model, machine: machine)
                    } label: {
                        BuildMachineRow(machine: machine, record: store.lastTests[machine.id], testing: model.testing.contains(machine.id))
                    }
                    .accessibilityIdentifier("code.machines.row.\(machine.name)")
                }
                NavigationLink {
                    BuildMachineEditor(model: model, machine: nil)
                } label: {
                    Label(AppLocalized("Add build machine"), systemImage: "plus")
                        .senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink).frame(minHeight: 40)
                }
                .accessibilityIdentifier("code.machines.add")
            } header: {
                Text(AppLocalized("Your machines")).senkoType(.footnote, emphasis: true)
            } footer: {
                Text(AppLocalized("Run your project’s builds and tests on your computer or a server over SSH. Senko signs in with this device’s key, never a password."))
            }.listRowBackground(SenkoColor.surface)

            Section {
                BuildMachineKeyView(model: model)
            } header: {
                Text(AppLocalized("This device’s key")).senkoType(.footnote, emphasis: true)
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome(editorRole: !inSheet)
        .tint(SenkoColor.ember)
        .navigationTitle(AppLocalized("Build machines"))
        .navigationBarTitleDisplayMode(.inline)
        // The title in the app's type (Manrope), not the system's bold.
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(AppLocalized("Build machines")).senkoType(.headline)
                    .foregroundStyle(SenkoColor.ink).accessibilityAddTraits(.isHeader)
            }
        }
        .accessibilityIdentifier("code.machines.list")
        .task { await model.load() }
    }
}

/// One machine in the list: its name, `user@host:port` and its last test.
private struct BuildMachineRow: View {
    let machine: BuildMachine
    let record: BuildMachineStore.TestRecord?
    let testing: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "server.rack").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ink).frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: CodeVisibleText.plain(machine.name)).senkoType(.body, emphasis: true)
                    .foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: CodeVisibleText.plain(machine.address)).codeVisibleLTR()
                    .senkoMono(.caption).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(status).senkoType(.caption, emphasis: true)
                    .foregroundStyle(record?.passed == false ? SenkoColor.ember : SenkoColor.secondary)
            }.padding(.vertical, 6)
        }
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        if testing { return AppLocalized("Testing…") }
        switch record?.passed {
        case true: return AppLocalized("Connected")
        case false: return AppLocalized("Couldn’t connect")
        default: return AppLocalized("Not tested yet")
        }
    }
}

/// This device's public key: the `authorized_keys` line, its fingerprint and Copy. Only the public half exists here.
struct BuildMachineKeyView: View {
    @ObservedObject var model: BuildMachinesModel
    var user: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.key {
            case .loading:
                SenkoSpinner().frame(maxWidth: .infinity, alignment: .leading)
            case .unavailable:
                Label(AppLocalized("Secure storage isn’t available right now, so this device has no key to show. Unlock the device and open this page again."),
                      systemImage: "lock.trianglebadge.exclamationmark")
                    .senkoType(.body).foregroundStyle(SenkoColor.ember)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("code.machines.keyUnavailable")
            case .ready(let key):
                Text(help).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                // The key and its fingerprint exactly as they are: no hyphen at a wrap (`CodeExactText`).
                CodeExactText(key.openssh, textStyle: .footnote, accessibilityID: "code.machines.publicKey")
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(SenkoColor.paper, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
                CodeExactText(key.fingerprint, textStyle: .caption2, color: SenkoColor.secondary,
                              accessibilityID: "code.machines.deviceFingerprint")
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 12) {
                    Button { model.copyKey() } label: { Label(AppLocalized("Copy"), systemImage: "doc.on.doc") }
                        .buttonStyle(.senko(.secondary, size: .compact))
                        .accessibilityIdentifier("code.machines.copyKey")
                    if model.copiedKey {
                        Label(AppLocalized("Copied"), systemImage: "checkmark")
                            .senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.secondary)
                            .accessibilityIdentifier("code.machines.copied")
                    }
                }
            }
        }.padding(.vertical, 6)
    }

    private var help: String {
        if let user, !user.isEmpty {
            return AppLocalized("Add this line to ~/.ssh/authorized_keys for \(CodeHostKeySheet.isolated(CodeVisibleText.plain(user))) on the build machine. Only this public half ever leaves the device.")
        }
        return AppLocalized("Add this line to ~/.ssh/authorized_keys on each build machine, for the account Senko signs in as. Only this public half ever leaves the device.")
    }
}

// MARK: Wording

extension BuildMachineIssue {
    var message: String {
        switch self {
        case .emptyName: AppLocalized("Give the machine a name.")
        case .badName: AppLocalized("Use a shorter name without control characters.")
        case .badHost: AppLocalized("Enter a host name or an IP address, without a user name or port.")
        case .badPort: AppLocalized("Use a port from 1 to 65535.")
        case .emptyUser: AppLocalized("Enter the account name Senko signs in as.")
        case .badUser: AppLocalized("Use only letters, digits, dots, dashes and underscores, not starting with a dash.")
        case .workFolderUnsafe: AppLocalized("Use a folder inside your home folder (~/…) or a full path (/…), not your home folder or / itself.")
        }
    }
}

extension BuildMachineProblem {
    /// The failed test's sentence; `user` is the machine's account (the person's text, shown plain).
    func message(user: String) -> String {
        switch self {
        case .auth: AppLocalized("The build machine didn’t accept this device’s key. Add the public key above to ~/.ssh/authorized_keys for \(CodeHostKeySheet.isolated(CodeVisibleText.plain(user))) on the machine, then test again.")
        case .network: AppLocalized("Couldn’t reach the build machine. Check the address and port, and that the machine is on and accepts SSH connections.")
        case .invalid: AppLocalized("Senko connected, but the build machine couldn’t run its test command or has no home folder for this account.")
        case .cancelled: AppLocalized("The test stopped.")
        case .io: AppLocalized("Senko couldn’t read the machine keys it saved on this device.")
        case .notConfigured: AppLocalized("Code isn’t ready yet. Try again in a moment.")
        case .badRequest: AppLocalized("Check the machine’s details and try again.")
        case .limit: AppLocalized("Too many saved machine keys. Forget some you no longer use.")
        case .other: AppLocalized("The test stopped unexpectedly. Try again.")
        }
    }
}

extension EnvironmentValues {
    /// The Build machines pages are shown in a sheet stacked over a Code project (the Run tab), not pushed in
    /// Settings: no editor toolbar role there.
    @Entry var buildMachinesInSheet = false
}
