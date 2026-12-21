import SwiftUI

/// Settings › Device environment: what the on-device runtime holds, its
/// package sources, and the maintenance operations (install, reset, restore).
struct RootfsManagementView: View {
    @StateObject private var environment = RootfsEnvironmentModel()
    @State private var confirmation: Confirmation?

    /// The two resets that replace installed tools ask first.
    private enum Confirmation: Identifiable {
        case backUpAndReset, eraseAndReset
        var id: Self { self }
    }

    var body: some View {
        Form {
            OverviewSection(environment: environment)
            if environment.isInstalled == true {
                MirrorsSectionView()
                    .listRowBackground(SenkoColor.surface)
            }
            MaintenanceSection(environment: environment, confirm: { confirmation = $0 })
            OperationFeedback(environment: environment)
        }
        .senkoSettingsPage()
        .senkoNavigationTitle(Text("Device environment"))
        .onAppear { environment.refresh() }
        .onDisappear { environment.cancelRefresh() }
        .alert("Back up and reset environment?", isPresented: presenting(.backUpAndReset)) {
            Button("Back up and reset", role: .destructive) {
                environment.reset(keepUserData: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your /root folder will be saved before the environment is reset. Other files and installed tools will be removed.")
        }
        .alert("Erase and reset environment?", isPresented: presenting(.eraseAndReset)) {
            Button("Reset", role: .destructive) {
                environment.reset(keepUserData: false)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Everything in the environment, including your /root folder and installed tools, is replaced with a fresh copy. Nothing is saved first.")
        }
    }

    private func presenting(_ kind: Confirmation) -> Binding<Bool> {
        Binding(get: { confirmation == kind },
                set: { if !$0, confirmation == kind { confirmation = nil } })
    }

    // MARK: - Overview

    private struct OverviewSection: View {
        @ObservedObject var environment: RootfsEnvironmentModel

        var body: some View {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "terminal")
                        .senkoIcon(SenkoIconSize.large)
                        .foregroundStyle(SenkoColor.ember)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(stateTitle)
                            .senkoType(.headline)
                            .foregroundStyle(SenkoColor.ink)
                        #if targetEnvironment(macCatalyst)
                        Text("The local tools Senko uses to work on your Mac.")
                            .senkoType(.body)
                            .foregroundStyle(SenkoColor.secondary)
                        #else
                        Text("The local tools Senko uses to work on your phone.")
                            .senkoType(.body)
                            .foregroundStyle(SenkoColor.secondary)
                        #endif
                    }
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                if environment.isInstalled == true {
                    LabeledContent("Storage") { storageValue }
                }
            }
            .listRowBackground(SenkoColor.surface)
        }

        private var stateTitle: LocalizedStringKey {
            switch environment.isInstalled {
            case true?: "Ready to run"
            case false?: "Not installed"
            case nil: "Checking…"
            }
        }

        @ViewBuilder private var storageValue: some View {
            switch environment.storage {
            case .measuring:
                SenkoSpinner(.small)
                    .accessibilityLabel(Text("Measuring storage"))
            case .bytes(let bytes):
                Text(bytes, format: .byteCount(style: .file))
                    .foregroundStyle(SenkoColor.secondary)
            case .unavailable:
                Text("Unavailable")
                    .foregroundStyle(SenkoColor.secondary)
            }
        }
    }

    // MARK: - Maintenance

    private struct MaintenanceSection: View {
        @ObservedObject var environment: RootfsEnvironmentModel
        let confirm: (Confirmation) -> Void

        var body: some View {
            Section {
                if environment.isInstalled == true {
                    Button { confirm(.backUpAndReset) } label: {
                        row("Back up and reset", symbol: "archivebox")
                    }
                } else {
                    Button(action: environment.install) {
                        row("Install environment", symbol: "arrow.down.circle")
                    }
                }
                // Offered even when not installed, so a broken environment can be replaced.
                Button(role: .destructive) { confirm(.eraseAndReset) } label: {
                    row("Erase and reset", symbol: "trash")
                }
                if environment.hasBackup {
                    Button(action: environment.restoreBackup) {
                        row("Restore saved files", symbol: "arrow.uturn.backward")
                    }
                }
            } header: {
                Text("Maintenance")
            } footer: {
                Text("Resetting removes installed tools and files. Back up and reset saves the /root folder so you can restore it later.")
            }
            .disabled(!environment.canOperate)
            .listRowBackground(SenkoColor.surface)
        }

        private func row(_ title: LocalizedStringKey, symbol: String) -> some View {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .senkoIcon(SenkoIconSize.control)
                    .foregroundStyle(SenkoColor.ember)
            }
            .frame(minHeight: 48)
        }
    }

    // MARK: - Feedback

    /// A spinner while an operation runs, then one line saying how it went.
    private struct OperationFeedback: View {
        @ObservedObject var environment: RootfsEnvironmentModel

        var body: some View {
            if let running = environment.running {
                Section {
                    HStack(spacing: 12) {
                        SenkoSpinner()
                        Text(Self.progress(running)).foregroundStyle(SenkoColor.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                .listRowBackground(SenkoColor.surface)
            } else if let outcome = environment.outcome {
                Section {
                    Label {
                        Text(Self.summary(outcome))
                    } icon: {
                        Image(systemName: outcome.isSuccess ? "checkmark.circle" : "exclamationmark.circle")
                    }
                    .senkoType(.headline, plain: true)
                    .foregroundStyle(outcome.isSuccess ? SenkoColor.secondary : SenkoColor.error)
                }
                .listRowBackground(SenkoColor.surface)
            }
        }

        private static func progress(_ operation: RootfsEnvironmentModel.Operation) -> LocalizedStringKey {
            switch operation {
            case .install: "Installing the environment…"
            case .reset(keepUserData: true): "Saving your /root folder and resetting…"
            case .reset(keepUserData: false): "Resetting the environment…"
            case .restore: "Bringing back your saved files…"
            }
        }

        private static func summary(_ outcome: RootfsEnvironmentModel.Outcome) -> LocalizedStringKey {
            switch outcome {
            case .succeeded(.install): "The environment is installed."
            case .succeeded(.reset(keepUserData: true)):
                "Reset finished. Your /root folder is back, and a saved copy is kept."
            case .succeeded(.reset(keepUserData: false)): "Reset finished with a fresh environment."
            case .succeeded(.restore): "Your saved files are back."
            case .failed(.install, let reason): "Couldn't install the environment: \(reason)"
            case .failed(.reset, let reason): "Couldn't reset the environment: \(reason)"
            case .failed(.restore, let reason): "Couldn't bring back your saved files: \(reason)"
            case .noBackup: "There are no saved files to bring back yet."
            }
        }
    }
}
