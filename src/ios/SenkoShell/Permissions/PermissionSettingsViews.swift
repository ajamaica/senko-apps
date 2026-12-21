import SwiftUI

private func permissionChoiceLabel(_ level: OffloadPermissionLevel) -> LocalizedStringKey {
    switch level {
    case .bypass: return "Allow"
    case .askOnce: return "Ask first"
    case .notAllowed: return "Don’t allow"
    }
}

private func permissionSymbol(_ command: OffloadCommandInfo) -> String { PermissionSymbols.symbol(for: command.name) }

enum PermissionSymbols {
    static func symbol(for name: String) -> String {
        switch name {
        case "apple-healthkit": return "heart"
        case "apple-calendar": return "calendar"
        case "apple-reminders": return "checklist"
        case "apple-contacts": return "person.crop.circle"
        case "apple-photos": return "photo.on.rectangle"
        case "apple-location": return "location"
        case "apple-homekit": return "house"
        case "apple-clipboard": return "doc.on.clipboard"
        case "senko-docs": return "doc.text"
        case "senko-sheets": return "tablecells"
        case "senko-slides": return "rectangle.on.rectangle"
        case "senko-videos": return "film"
        case "senko-images": return "photo"
        case "senko-code": return "chevron.left.forwardslash.chevron.right"
        case "senko-machines": return "server.rack"
        case BrowserActionGuard.scriptPermission: return "curlybraces"
        case "apple-sensors": return "sensor"
        default: return "shield"
        }
    }
}

@MainActor
struct OffloadPermissionSettingsView: View {
    @StateObject private var model: PermissionSettingsModel
    @State private var clearing = false
    init(adapter: PermissionSettingsAdapter? = nil) {
        _model = StateObject(wrappedValue: PermissionSettingsModel(adapter: adapter ?? .live()))
    }
    private static let iosOnlyTools: Set<String> = [
        "apple-healthkit", "apple-homekit", "apple-sensors", "apple-nfc", "apple-alarm", "apple-media",
    ]
    private var visibleCommands: [OffloadCommandInfo] {
        #if targetEnvironment(macCatalyst)
        model.commands.filter { !Self.iosOnlyTools.contains($0.name) }
        #else
        model.commands
        #endif
    }
    private var cleared: Bool { model.clearResults.allSatisfy { $0.succeeded == true } }
    var body: some View {
        List {
            Section("Tool access") {
                ForEach(visibleCommands, id: \.name) { command in
                    NavigationLink {
                        PermissionRuleView(command: command, model: model)
                    } label: {
                        SenkoSettingsRowLabel(title: LocalizedStringKey(command.displayLabel), symbol: permissionSymbol(command),
                                              status: permissionChoiceLabel(model.level(for: command)))
                    }.accessibilityIdentifier("permission.rule." + command.name)
                }
            }.listRowBackground(SenkoColor.surface)
            Section {
                Toggle(isOn: Binding(get: { model.configEnabled }, set: { model.configEnabled = $0 })) {
                    SenkoSettingsRowLabel(title: "Let tools change app settings", symbol: "gearshape")
                }
                Button { model.openSettings() } label: {
                    SenkoSettingsRowLabel(title: "Device access", symbol: "arrow.up.forward.app")
                }
            }.listRowBackground(SenkoColor.surface)
            Section {
                Text("Turning learning off keeps saved corrections. Clear them separately below.")
                    .senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                Toggle(isOn: Binding(get: { model.learningEnabled }, set: { model.learningEnabled = $0 })) {
                    SenkoSettingsRowLabel(title: "Learn from voice corrections", symbol: "waveform")
                }
                Button(role: .destructive) { model.requestClear() } label: {
                    SenkoSettingsRowLabel(title: "Clear saved corrections", symbol: "trash", color: SenkoColor.error)
                }.disabled(clearing)
            } header: { Text("Voice corrections") }
                .listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome().senkoNavigationTitle(Text("Permissions"))
            .confirmationDialog("Remove saved voice corrections?", isPresented: $model.showClearConfirmation, titleVisibility: .visible) {
                Button("Clear saved corrections", role: .destructive) {
                    clearing = true
                    Task { await model.clearSavedCorrections(); clearing = false }
                }
                Button("Cancel", role: .cancel) { model.cancelClear() }
            }
            .alert(LocalizedStringKey(cleared ? "Corrections removed" : "Some corrections could not be removed"), isPresented: $model.showClearedAlert) {
                Button("Done", role: .cancel) {}
            }
    }
}

private struct PermissionRuleView: View {
    let command: OffloadCommandInfo
    @ObservedObject var model: PermissionSettingsModel
    var body: some View {
        List {
            Section {
                ForEach(OffloadPermissionLevel.allCases, id: \.rawValue) { level in
                    Button { model.select(level, for: command) } label: {
                        HStack(spacing: 16) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(permissionChoiceLabel(level)).senkoType(.body, emphasis: true).foregroundStyle(SenkoColor.ink)
                                Text(explanation(level)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                            }
                            Spacer(minLength: 8)
                            if model.level(for: command) == level {
                                Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                            }
                        }.frame(minHeight: 48).padding(.vertical, 8).contentShape(Rectangle())
                    }.accessibilityIdentifier("permission.choice.\(level.rawValue)")
                        .accessibilityAddTraits(model.level(for: command) == level ? .isSelected : [])
                }
            } footer: { Text(command.description) }
                .listRowBackground(SenkoColor.surface)
        }.senkoSettingsChrome().senkoNavigationTitle(Text(LocalizedStringKey(command.displayLabel)))
    }
    private func explanation(_ level: OffloadPermissionLevel) -> LocalizedStringKey {
        switch level {
        case .bypass: return "Run this tool without a chat approval prompt."
        case .askOnce: return "Ask before first use in each chat."
        case .notAllowed: return "Block this tool until you change this rule."
        }
    }
}
