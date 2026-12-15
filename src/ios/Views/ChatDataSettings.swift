import SwiftUI
import UIKit

// MARK: - Chat preferences

/// Settings › Chat preferences.
struct ChatPreferencesSettingsView: View {
    /// 0 Auto, 1 Last Session, 2 New Chat, 3 Home.
    @AppStorage("launchScreen") private var launchScreen: Int = 3
    @AppStorage("toolPreviewEnabled") private var toolPreviewEnabled: Bool = true
    /// 0: Return adds a line; 1: Return sends.
    @AppStorage("returnKeyBehavior") private var returnKeyBehavior: Int = 0
    /// Read by `KeepScreenAwakeController`.
    @AppStorage("keepScreenAwakeDuringTasks") private var keepScreenAwakeDuringTasks: Bool = false
    @AppStorage("chat.autoFocusAfterReply") private var autoFocusAfterReply: Bool = true
    /// Read when a thinking block appears (ThinkingBlockView).
    @AppStorage("chat.autoExpandThinking") private var autoExpandThinking: Bool = true

    var body: some View {
        List {
            Section {
                Picker("Open to", selection: $launchScreen) {
                    Text("Automatic").tag(0)
                    Text("Last chat").tag(1)
                    Text("New chat").tag(2)
                    Text("Home").tag(3)
                }
            } header: {
                Text("When Senko opens")
            } footer: {
                Text("Automatic starts a new chat after 15 minutes away.")
            }.listRowBackground(SenkoColor.surface)

            Section {
                Picker("Return key", selection: $returnKeyBehavior) {
                    Text("New line").tag(0)
                    Text("Send").tag(1)
                }
                .pickerStyle(.segmented)
                Toggle("Open the keyboard after a reply", isOn: $autoFocusAfterReply)
            } header: {
                Text("Typing")
            } footer: {
                Text("Shift+Return always adds a new line.")
            }.listRowBackground(SenkoColor.surface)

            Section {
                Toggle("Keep the screen awake", isOn: $keepScreenAwakeDuringTasks)
                Toggle("Show tool previews", isOn: $toolPreviewEnabled)
                // Only the automatic opening while streaming; tapping always works.
                Toggle("Show thinking as it happens", isOn: $autoExpandThinking)
            } header: {
                Text("While Senko works")
            } footer: {
                Text("Keeping the screen awake while a task runs uses more battery. Previews appear beside the task status. You can always open thinking yourself.")
            }.listRowBackground(SenkoColor.surface)

            Section {
                Toggle("Group new chats", isOn: autoGrouping)
            } header: {
                Text("History")
            } footer: {
                Text("Sort new chats into matching groups you already created.")
            }.listRowBackground(SenkoColor.surface)
        }
        .tint(SenkoColor.ember)
        .environment(\.defaultMinListRowHeight, 48)
        .senkoSettingsChrome()
        .navigationTitle("Chat preferences")
    }

    /// A plain defaults write: title generation reads the key directly.
    private var autoGrouping: Binding<Bool> {
        Binding(get: { UserDefaults.standard.bool(forKey: "autoGroupingEnabled") },
                set: { UserDefaults.standard.set($0, forKey: "autoGroupingEnabled") })
    }
}

// MARK: - Erase local conversations

/// When erasing must wait: iCloud sync on, a task or command running, or
/// another window open. Nil when it can go ahead.
enum EraseGate {
    static func blocked(syncOn: Bool, activeSessions: Int, runningSessions: Int, runningCommands: Bool, windows: Int) -> String? {
        if syncOn || activeSessions > 0 || runningSessions > 0 || runningCommands {
            return "Turn off iCloud sync and stop active tasks and terminal commands before trying again."
        }
        if windows > 1 { return "Close the other Senko windows before erasing conversations." }
        return nil
    }
}

/// Settings › Erase local conversations: removes this device's chats, their
/// files and artifact links, and nothing else.
struct SenkoEraseLocalConversationsView: View {
    @AppStorage("cloudSync.v2.enabled") private var syncV2Enabled = false
    @ObservedObject private var activity = SessionActivityTracker.shared
    @State private var confirming = false
    @State private var busy = false
    @State private var result: String?
    private var eraseBlocked: Bool { busy || syncV2Enabled || !activity.activeSessions.isEmpty }

    var body: some View {
        List {
            Section {
                Label {
                    Text("Start with a clear history").senkoType(.title)
                } icon: {
                    Image(systemName: "trash").foregroundStyle(SenkoColor.ember)
                }
                Text("Erase conversations, their messages, attachments and files stored by Senko on this device, plus their saved artifact links.")
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
            Section("What stays") {
                Text("Your settings, connections, skills, memories and device environment stay in place. Files saved outside conversations and backups are kept.")
                Text("This does not delete backend records, cancel a subscription, reset usage or erase your iCloud copies. Turning sync back on or restoring a backup can bring conversations back.")
            }.listRowBackground(SenkoColor.surface)
            Section {
                if syncV2Enabled {
                    NavigationLink { CloudSyncSettingsV2View() } label: {
                        SenkoSettingsRowLabel(title: "Turn off iCloud sync first", symbol: "icloud.slash")
                    }
                }
                if !activity.activeSessions.isEmpty {
                    Text("Stop active tasks before erasing conversations.")
                }
                Button(role: .destructive) { confirming = true } label: {
                    SenkoSettingsRowLabel(title: "Erase conversations on this device", symbol: "trash", color: SenkoColor.error)
                }.disabled(eraseBlocked)
                if busy { HStack(spacing: SenkoSpace.s8) { SenkoSpinner(); Text("Erasing…") } }
                if let result { Text(result).senkoType(.caption) }
            } footer: {
                Text("This cannot be undone. Export a backup first if you want to keep a copy.")
            }.listRowBackground(SenkoColor.surface)
        }
        .senkoSettingsChrome()
        .navigationTitle("Erase local conversations")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Erase local conversations and their files?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Erase local conversations", role: .destructive, action: erase)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only this device’s conversation data will be erased. Settings, connections, backups, subscriptions and backend records are kept.")
        }
        .interactiveDismissDisabled(busy)
    }

    private func erase() {
        if let reason = EraseGate.blocked(
            syncOn: syncV2Enabled, activeSessions: activity.activeSessions.count,
            runningSessions: ViewModelCache.shared.runningSessionIDs.count, runningCommands: ExecutionCoordinator.hasRunningCommands,
            windows: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.count) {
            result = reason
            return
        }
        busy = true
        result = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                try await eraseEverything()
                NotificationCenter.default.post(name: Notification.Name("senkoLocalConversationsErased"), object: nil)
                result = "Local conversations erased. Your settings and connections are unchanged."
            } catch {
                result = error.localizedDescription
                NotificationCenter.default.post(name: .sessionDidUpdate, object: nil)
            }
        }
    }

    /// Sync stops first so nothing is pushed or pulled mid-erase; open chats
    /// and browser pools are let go before their rows and folders disappear.
    private func eraseEverything() async throws {
        await SyncCore.shared.stop()
        for session in await ChatStore.shared.listSessions() {
            ViewModelCache.shared.remove(sessionId: session.id)
            BrowserUseOffloadBridge.releasePool(forSession: session.id)
        }
        let base = await ChatStore.shared.senkoBaseURL
        let erased = try await ChatStore.shared.eraseLocalConversations()
        let roots = erased.map { base.appendingPathComponent($0).standardizedFileURL.path + "/" }
        let artifacts = SenkoArtifactStore.shared
        for artifact in artifacts.items {
            guard let url = artifact.url, url.isFileURL,
                  roots.contains(where: { url.standardizedFileURL.path.hasPrefix($0) }) else { continue }
            try? FileManager.default.removeItem(at: SenkoArtifactStore.previewFile(url))
            artifacts.toggle(url, title: artifact.title)
        }
        Self.forgetLocalData(ofErased: erased)
    }

    /// What goes with each erased chat besides its rows and folder: its browser
    /// tabs, its pages' website data (the preview store), badges and Live Activity.
    static func forgetLocalData(ofErased ids: [String]) {
        for id in ids {
            BrowserTabPool.deletePersistedData(for: id)
            PreviewDataStore.remove(forChat: id)
            SessionBadgeStore.shared.clearAll(for: id)
            AgentLiveActivityManager.shared.handleSessionDeleted(id)
        }
    }
}
