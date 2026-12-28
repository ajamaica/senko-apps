import SwiftUI

struct SettingsSheet<Appearance: View, ChatPreferences: View, EraseConversations: View>: View {
    let appearance: () -> Appearance
    let chatPreferences: () -> ChatPreferences
    let eraseConversations: () -> EraseConversations
    @Binding var showTerminal: Bool
    @ObservedObject var browserPool: BrowserTabPool
    @ObservedObject private var deepLink = DeepLinkCoordinator.shared
    @State private var navigation = SettingsNavigationState()
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    @ViewBuilder
    private var simpleSettings: some View {
        // The plan card is the section's header, not a row: the list clips its rows to the section's own corner, which
        // is wider than the card's and cut the card's border off at the corners.
        Section {
        } header: {
            SenkoSettingsPlanCard()
                .textCase(nil)
                .listRowInsets(EdgeInsets())
        }
        Section("Your Senko") {
            NavigationLink(value: SettingsDestination.aiConnection) { settingsLabel("AI connection", icon: "lock", detail: "Senko & custom providers") }
            NavigationLink { IntegrationsView() } label: { settingsLabel("Integrations", icon: "link", detail: "Connect your accounts") }
            if CodeFeature.isEnabled {
                // Senko Code's build machines (internal and debug builds only; with Code off Settings is unchanged).
                NavigationLink(value: SettingsDestination.buildMachines) {
                    settingsLabel(AppLocalized("Build machines"), icon: "server.rack", detail: AppLocalized("Run your project’s commands on your computer"))
                }
                .accessibilityIdentifier("settings.buildMachines")
            }
            NavigationLink { AutomationsView() } label: { settingsLabel("Automations", icon: "bolt", detail: "Run tasks from places and Shortcuts") }
            NavigationLink { PublishedAppsView() } label: { settingsLabel(AppLocalized("Published apps"), icon: "globe", detail: AppLocalized("Apps you put on the web")) }
            NavigationLink { appearance() } label: { settingsLabel("Appearance", icon: "paintbrush") }
            NavigationLink { chatPreferences() } label: { settingsLabel("Chat preferences", icon: "bubble") }
            NavigationLink { UsageStatsView() } label: { settingsLabel("Usage", icon: "chart.bar") }
        }.listRowBackground(SenkoColor.surface)
        Section("On your device") {
            NavigationLink { OffloadPermissionSettingsView() } label: { settingsLabel("Permissions", icon: "hand.raised") }
            NavigationLink { EnhancedBackgroundSettingsView() } label: { settingsLabel("Background activity", icon: "moon") }
            NavigationLink { BackupAndRestoreView() } label: { settingsLabel("Backup & restore", icon: "arrow.clockwise") }
            NavigationLink { eraseConversations() } label: { settingsLabel("Erase local conversations", icon: "trash") }
        }.listRowBackground(SenkoColor.surface)
        if BiometricAuth.isAvailable {
            Section("Security") {
                NavigationLink { FaceIDProtectionSettingsView() } label: {
                    settingsLabel("App lock", icon: BiometricAuth.biometryIconName, detail: "Unlock with \(BiometricAuth.biometryDisplayName)")
                }
            }.listRowBackground(SenkoColor.surface)
        }
        Section("More") {
            Button { navigation.advanced = true } label: {
                HStack {
                    settingsLabel("Advanced", icon: "slider.horizontal.3", detail: "Tools & developer options")
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.secondary)
                }
            }
            NavigationLink { AboutView() } label: { settingsLabel("About Senko", icon: "info.circle") }
            #if DEBUG
            NavigationLink { StyleGalleryView() } label: { settingsLabel("Style", icon: "paintpalette") }
                .accessibilityIdentifier("settings.style")
            #endif
        }.listRowBackground(SenkoColor.surface)
    }

    /// As the shared Settings row: at the accessibility text sizes the glyph sits above the title, so the title has the
    /// row's full width and never breaks inside a word ("Integrations").
    private func settingsLabel(_ title: String, icon: String, detail: String? = nil) -> some View {
        let layout = SenkoSettingsRowLabel.stacksGlyph(at: typeSize)
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: SenkoSpace.s6))
            : AnyLayout(HStackLayout(spacing: SenkoSpace.s14))
        return layout {
            SenkoRowGlyph(icon).foregroundStyle(SenkoColor.ink).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).foregroundStyle(SenkoColor.ink).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).senkoType(.caption).foregroundStyle(SenkoColor.secondary).fixedSize(horizontal: false, vertical: true) }
            }
        }.frame(minHeight: 48).padding(.vertical, 2)
    }

    var body: some View {
        NavigationStack(path: $navigation.path) {
            List {
                if !navigation.advanced {
                    simpleSettings
                } else {
                Section("Device tools") {
                    #if !targetEnvironment(macCatalyst)
                    NavigationLink { AlarmListView(presentedAsSheet: false) } label: { settingsLabel("Alarms", icon: "alarm") }
                    #endif
                    #if targetEnvironment(macCatalyst)
                    NavigationLink { RootfsManagementView() } label: { settingsLabel("Device environment", icon: "terminal", detail: "Manage the tools that run on your Mac") }
                    #else
                    NavigationLink { RootfsManagementView() } label: { settingsLabel("Device environment", icon: "terminal", detail: "Manage the tools that run on your phone") }
                    #endif
                    NavigationLink { BrowserManagementView(pool: browserPool, presentedAsSheet: false) } label: { settingsLabel("Browser settings", icon: "globe", detail: "Website data and browsing preferences") }
                }.listRowBackground(SenkoColor.surface)
                Section("Assistant behavior") {
                    NavigationLink { ModelGroupsView() } label: { settingsLabel("Model groups", icon: "square.stack", detail: "Choose models and fallback order") }
                    NavigationLink { LocalModelsSettingsView() } label: { settingsLabel("On-device models", icon: "cpu", detail: "Download models that run offline") }
                    NavigationLink { SkillsManagementView() } label: { settingsLabel("Skills", icon: "puzzlepiece.extension", detail: "Add instructions for specific tasks") }
                    NavigationLink { SoulSettingsView() } label: { settingsLabel("Assistant identity", icon: "person.crop.circle", detail: "Name, language and personality") }
                    NavigationLink { MemoryManagementView() } label: { settingsLabel("Memory", icon: "brain.head.profile", detail: "Review what Senko remembers") }
                    NavigationLink { MCPIntegrationsView() } label: { settingsLabel("Connected services", icon: "point.3.connected.trianglepath.dotted", detail: "Connect tools through MCP") }
                    NavigationLink { EnvironmentVariablesView() } label: { settingsLabel("Environment variables", icon: "terminal", detail: "Values available to device tools") }
                }.listRowBackground(SenkoColor.surface)
                Section("Files & storage") {
                    NavigationLink { StorageManagementView() } label: { settingsLabel("Storage", icon: "internaldrive", detail: "Review space used by chats and files") }
                    #if !targetEnvironment(macCatalyst)
                    NavigationLink { SharedFoldersSettingsView() } label: { settingsLabel("Shared folders", icon: "folder", detail: "Choose what appears in Files") }
                    #endif
                    NavigationLink { MountedFoldersSettingsView() } label: { settingsLabel("External folders", icon: "externaldrive", detail: "Give tools access to a folder") }
                    if #available(iOS 17.0, *) {
                        NavigationLink { CloudSyncSettingsV2View() } label: { settingsLabel("iCloud sync", icon: "icloud", detail: "Keep your devices in sync") }
                    }
                }.listRowBackground(SenkoColor.surface)
                Section("Diagnostics") {
                    NavigationLink { LogManagementView() } label: { settingsLabel("Logs", icon: "doc.text", detail: "Review activity and troubleshoot issues") }
                }.listRowBackground(SenkoColor.surface)


                }
            }
            // These are distinct root pages; do not carry Settings' bottom scroll offset
            // into Advanced and hide its first destinations.
            .id(navigation.advanced)
            .senkoSettingsChrome()
            .navigationBarBackButtonHidden(true)
            .toolbarRole(.navigationStack)
            .senkoNavigationTitle(navigation.advanced ? Text("Advanced settings") : Text("Settings"))
            .modifier(SettingsRootBarButtons(advanced: $navigation.advanced))
            .navigationDestination(for: SettingsDestination.self) { dest in
                switch dest {
                case .aiConnection:
                    SenkoAIConnectionView(onProviders: { navigation.path.append(SettingsDestination.providers) })
                case .providers:
                    ProviderInstancesView()
                case .providerDetail(let id):
                    ProviderInstanceDetailView(instanceId: id)
                case .modelGroups:
                    ModelGroupsView()
                case .modelGroupDetail(let id):
                    ModelGroupDetailView(groupId: id)
                case .usage:
                    UsageStatsView()
                case .skills:
                    SkillsManagementView()
                case .soul:
                    SoulSettingsView()
                case .memory:
                    MemoryManagementView()
                case .storage:
                    StorageManagementView()
                case .mountedFolders:
                    MountedFoldersSettingsView()
                case .sharedFolders:
                    SharedFoldersSettingsView()
                case .logs:
                    // The tab a link asked for is used once: a later visit starts on the plain logs tab.
                    LogManagementView(initialTab: deepLink.pendingLogsTab ?? "logs")
                        .onAppear { deepLink.pendingLogsTab = nil }
                case .appearance:
                    appearance()
                case .background:
                    EnhancedBackgroundSettingsView()
                case .about:
                    AboutView()
                case .environments:
                    EnvironmentVariablesView()
                case .permissions:
                    OffloadPermissionSettingsView()
                case .buildMachines:
                    BuildMachinesView()
                case .integrations:
                    IntegrationsView()
                case .automations:
                    AutomationsView()
                case .mcpIntegrations:
                    MCPIntegrationsView()
                case .mcpServerDetail(let serverId):
                    MCPIntegrationsView(initialEditServerId: serverId)
                }
            }
            .onAppear {
                applyPendingDeepLink()
                // A language change rebuilds the windows and closes this sheet; the marker it left brings the
                // user back to Appearance. It is used once.
                let marker = "pendingSettingsReopen"
                if let reopen = UserDefaults.standard.string(forKey: marker) {
                    UserDefaults.standard.removeObject(forKey: marker)
                    if reopen == "appearance" {
                        navigation.path.append(SettingsDestination.appearance)
                    }
                }
            }
            .onChange(of: deepLink.pendingSettingsTarget) { _ in
                applyPendingDeepLink()
            }
        }
        .environment(\.closeSettings, dismiss)
        .appFontScale()
    }

    private func applyPendingDeepLink() {
        navigation.consumePendingTarget(from: deepLink)
    }


}

/// Settings' Back / Done buttons. On iPhone Duo's outer display both move to the side rail (see `sideRailActions`):
/// Advanced's Back sits above Done there.
private struct SettingsRootBarButtons: ViewModifier {
    @Binding var advanced: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var sideRail = WindowMetrics.hasSideRail()

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !sideRail {
                        if advanced { backButton } else { doneButton }
                    }
                }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    if advanced && !sideRail { doneButton }
                }.sharedBackgroundVisibility(.hidden)
            }
            .sideRailActions(sideRail) {
                if advanced { backButton }
                doneButton
            }
            .tracksSideRail($sideRail)
    }

    private var backButton: some View {
        Button { advanced = false } label: { SenkoCircleLabel(symbol: "chevron.backward") }
            .buttonStyle(.senkoCircle).accessibilityLabel("Back")
    }

    private var doneButton: some View {
        Button { dismiss() } label: { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle).accessibilityLabel("Done")
            #if targetEnvironment(macCatalyst)
            .keyboardShortcut(.escape, modifiers: [])
            #endif
    }
}
