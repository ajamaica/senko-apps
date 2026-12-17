import SwiftUI

struct FaceIDProtectionSettingsView: View {
    @ObservedObject private var store = SessionLockStore.shared
    @StateObject private var actions = LockSettingsActions()
    @State private var appEnabled = false
    @State private var chatsEnabled = false
    @AppStorage(SessionLockDefaultsKey.appLockIdleSeconds) private var appTimeout = -1
    @AppStorage(SessionLockDefaultsKey.idleSeconds) private var chatTimeout = 300
    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { appEnabled },set: { value in
                    appEnabled = value
                    Task { appEnabled = await actions.setAppLock(value) }
                })) { SenkoSettingsRowLabel(title: "Lock Senko",symbol: BiometricAuth.biometryIconName) }
                if appEnabled {
                    Picker(selection: $appTimeout) {
                        ForEach(SessionLockIdleOption.allOptions) { Text($0.labelKey).tag($0.seconds) }
                    } label: { SenkoSettingsRowLabel(title: "Lock after",symbol: "timer") }
                }
            } footer: { Text("Require device authentication to open Senko.") }
                .listRowBackground(SenkoColor.surface)
            Section {
                Toggle(isOn: Binding(get: { chatsEnabled },set: { value in
                    chatsEnabled = value
                    Task { chatsEnabled = await actions.setChatLock(value) }
                })) { SenkoSettingsRowLabel(title: "Lock individual chats",symbol: "lock") }
                if chatsEnabled {
                    Picker(selection: $chatTimeout) {
                        ForEach(SessionLockIdleOption.allOptions) { Text($0.labelKey).tag($0.seconds) }
                    } label: { SenkoSettingsRowLabel(title: "Lock after",symbol: "timer") }
                    HStack {
                        SenkoSettingsRowLabel(title: "Locked chats",symbol: "bubble");Spacer()
                        Text(store.lockedSessionIds.count.formatted()).monospacedDigit().foregroundStyle(SenkoColor.secondary)
                    }
                    Button(role: .destructive) { Task { await actions.removeChatLocks() } } label: {
                        SenkoSettingsRowLabel(title: "Remove all chat locks",symbol: "trash",color: SenkoColor.error)
                    }.disabled(store.lockedSessionIds.isEmpty)
                }
            }.listRowBackground(SenkoColor.surface)
        }.disabled(actions.authenticating)
            .senkoSettingsChrome().senkoNavigationTitle(Text("App lock"))
            .onAppear { appEnabled = store.appLockEnabled;chatsEnabled = store.globalEnabled }
            .onChange(of: store.appLockEnabled) { appEnabled = $0 }
            .onChange(of: store.globalEnabled) { chatsEnabled = $0 }
            .onChange(of: appTimeout) { store.appLockIdleSeconds = $0 }
            .onChange(of: chatTimeout) { store.idleTimeoutSeconds = $0 }
    }
}

struct AppLockOverlay: View {
    @ObservedObject var store: SessionLockStore
    var authenticatesOnShow = true
    @State private var authenticating = false
    @State private var needsPasscode = false
    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: BiometricAuth.biometryIconName).senkoIcon(SenkoIconSize.hero).accessibilityHidden(true)
            Text("Senko is locked").senkoType(.display).accessibilityAddTraits(.isHeader)
            Group {
                if needsPasscode { Text("Set a device passcode in Settings to unlock Senko.") }
                else { Text("Unlock with \(BiometricAuth.biometryDisplayName).") }
            }.foregroundStyle(SenkoColor.secondary).multilineTextAlignment(.center).accessibilityIdentifier("appLock.hint")
            Button(action: unlock) {
                Label("Unlock", systemImage: BiometricAuth.biometryIconName).frame(minWidth: 140)
            }.buttonStyle(.senko()).senkoLoading(authenticating).accessibilityIdentifier("appLock.unlock")
            Spacer()
        }.padding(32).frame(maxWidth: .infinity,maxHeight: .infinity)
            .background(SenkoColor.paper.ignoresSafeArea())
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("appLock.screen")
            .task { if authenticatesOnShow && !SessionLockStore.uiTestLock { unlock() } }
    }
    private func unlock() {
        #if DEBUG
        if SessionLockStore.uiTestLock { store.noteAppUnlock();return }
        #endif
        guard !AppLockAuthentication.inFlight else { return }
        AppLockAuthentication.inFlight = true;authenticating = true
        Task {
            defer { AppLockAuthentication.inFlight = false;authenticating = false }
            let available = await Task.detached(priority: .userInitiated) { BiometricAuth.canUnlock() }.value
            needsPasscode = !available
            guard available,await BiometricAuth.authenticate(reason: AppLocalized("Unlock Senko")) else { return }
            withSenkoAnimation(.standard) { store.noteAppUnlock() }
        }
    }
}
