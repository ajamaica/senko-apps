import SwiftUI
import UIKit

/// Backs the sync status sheet.
@MainActor
final class SyncStatusModel: ObservableObject {
    @Published private(set) var state = SyncSheetState()
    @Published private(set) var zones: [LegacyZoneTools.ZoneInfo] = []
    @Published private(set) var zonesLoaded = false
    @Published private(set) var zonesLoading = false
    @Published private(set) var zonesError: String?
    @Published private(set) var deletingZone: String?
    @Published var zoneFlow = ZoneDeleteFlow()

    nonisolated static let pauseChoices = [1, 3, 6, 12, 24]

    func refresh() async {
        let core = SyncCore.shared
        let engine = MigrationEngine.shared
        let now = Date()
        var next = SyncSheetState()
        next.enabled = SyncV2Bootstrap.isEnabled
        next.engine = .resolve(enabled: next.enabled, now: now, pausedUntil: core.pausedUntil,
                               bootDelayUntil: core.bootDelayUntil, isRunning: core.isRunning,
                               throttledUntil: core.nextEarliestSendAt)
        next.transportNames = core.transports.map(\.name)
        next.network = core.networkClass
        next.throttleLabel = core.throttleLabel
        next.ratePerSecond = core.recentRatePerSecond
        let pending = await ChatStore.shared.countDirtyV2ByPriority()
        next.pendingNew = pending.newCount
        next.pendingBacklog = pending.migrationCount
        next.sentThisSession = core.totalSent
        next.receivedThisSession = core.totalReceived
        next.lastSendAt = core.lastSendAt
        next.lastFetchAt = core.lastFetchAt
        next.summary = await engine.progressSummary()
        next.migrationRequested = SyncV2Bootstrap.isMigrationRequested
        next.failure = engine.lastErrorIfFailed()
        next.canceledByUser = engine.isCanceledByUser()
        next.canceledRemaining = UserDefaults.standard.integer(forKey: MigrationEngine.Key.canceledRemaining)
        next.eligibleHistory = await engine.unmigratedHistoryCount()
        state = next
    }

    func loadZones() async {
        guard !zonesLoading else { return }
        zonesLoading = true
        defer { zonesLoading = false }
        do {
            zones = LegacyZoneTools.sortedForDisplay(try await LegacyZoneTools.listAllZones())
            zonesError = nil
        } catch {
            zonesError = error.localizedDescription
        }
        zonesLoaded = true
    }

    func pause(hours: Int) {
        SyncCore.shared.pause(for: TimeInterval(hours) * 3600)
        Task { await refresh() }
    }

    func resume() {
        SyncCore.shared.resume()
        Task { await refresh() }
    }

    func startMigration() {
        MigrationEngine.shared.requestMigration()
        Task {
            await refresh()
            await MigrationEngine.shared.runIfNeeded()
            await refresh()
        }
    }

    func cancelMigration() async {
        await MigrationEngine.shared.cancelMigration()
        await refresh()
    }

    func resetMigration() async {
        await MigrationEngine.shared.resetMigrationProgress()
        await refresh()
    }

    func delete(_ zone: LegacyZoneTools.ZoneInfo) async {
        deletingZone = zone.name
        defer { deletingZone = nil }
        do {
            try await LegacyZoneTools.deleteOwnZone(zoneName: zone.name)
            zonesError = nil
        } catch {
            zonesError = error.localizedDescription
        }
        await loadZones()
    }
}

/// The sync status sheet: engine state, activity, the history upload and
/// the iCloud zones (icloud-sync spec §10.2).
struct SyncMigrationDetailView: View {
    @StateObject private var model = SyncStatusModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("cloudSync.v2.tipsDismissed") private var bannerDismissed = false
    @State private var confirmingMigration = false
    @State private var confirmingCancel = false
    @State private var confirmingReset = false

    private var state: SyncSheetState { model.state }

    var body: some View {
        List {
            if state.summary != nil, !bannerDismissed { banner }
            statusSection
            if state.enabled { activitySection }
            if state.showsHistoryOffer { historySection }
            if state.showsRecovery { recoverySection }
            if let summary = state.summary { migrationSections(summary) }
            zonesSection
        }
        .senkoSettingsPage()
        .navigationTitle("Sync status")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { SyncCore.shared.userOnSyncSheet = true }
        .onDisappear {
            SyncCore.shared.userOnSyncSheet = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { updateIdleTimer() }
        .onChange(of: state.pendingTotal) { updateIdleTimer() }
        .task {
            await model.refresh()
            updateIdleTimer()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if Task.isCancelled { break }
                if !SyncCore.shared.isAppInBackground { await model.refresh() }
            }
        }
        // Separate task: a slow CloudKit zone listing must not hold up the
        // status refresh loop above.
        .task { await model.loadZones() }
        .confirmationDialog("Upload your history?", isPresented: $confirmingMigration, titleVisibility: .visible) {
            Button { model.startMigration() } label: { Label("Start upload", systemImage: "icloud.and.arrow.up") }
            Button(role: .cancel) {} label: { Label("Cancel", systemImage: "xmark") }
        } message: {
            Text(String(format: AppLocalized("About %1$@ records will upload. This can take %2$@. Keeping Senko open makes it faster."),
                        SyncText.count(state.eligibleHistory), Self.hours(SyncFormat.migrationHours(records: state.eligibleHistory))))
        }
        .confirmationDialog("Stop the history upload?", isPresented: $confirmingCancel, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await model.cancelMigration() } } label: {
                Label("Stop upload", systemImage: "stop.circle")
            }
            Button(role: .cancel) {} label: { Label("Keep uploading", systemImage: "arrow.uturn.backward") }
        } message: {
            Text("Records already in iCloud stay there. Records still waiting are dropped from the queue; your new changes keep syncing.")
        }
        .confirmationDialog("Reset upload progress?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await model.resetMigration() } } label: {
                Label("Reset progress", systemImage: "arrow.counterclockwise")
            }
            Button(role: .cancel) {} label: { Label("Cancel", systemImage: "xmark") }
        } message: {
            Text("Senko forgets what it has uploaded and uploads everything again if you start over. Nothing is deleted from iCloud.")
        }
        .modifier(ZoneDeleteDialogs(flow: $model.zoneFlow, title: nil) { zone in
            await model.delete(zone)
        })
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = scenePhase == .active && state.pendingTotal > 0
    }

    private static func hours(_ count: Int) -> String {
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.hour]
        return formatter.string(from: TimeInterval(count) * 3600) ?? "\(count)"
    }

    // MARK: Banner

    private var banner: some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                SenkoMark.scaledImage(base: .large, relativeTo: .body).foregroundStyle(SenkoColor.ember).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Moving your history to iCloud").senkoType(.headline).foregroundStyle(SenkoColor.ink)
                    Text("Senko is uploading conversations from this device so your other devices can show them too. You can keep using Senko while it works.")
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { bannerDismissed = true } label: {
                        Label("Hide", systemImage: "xmark.circle")
                    }
                    .senkoType(.body)
                    .padding(.top, 4)
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .contain)
        }
        .listRowBackground(SenkoColor.raised)
    }

    // MARK: Status

    private var statusSection: some View {
        Section("Status") {
            SyncFactRow(title: AppLocalized("iCloud sync"), icon: "icloud",
                        value: state.enabled ? AppLocalized("On") : AppLocalized("Off"))
            if state.enabled {
                SyncFactRow(title: AppLocalized("Sync engine"), icon: "gearshape.2", value: engineText,
                            valueColor: isThrottled ? SenkoColor.ember : SenkoColor.secondary)
                if state.engine.isPaused {
                    Button { model.resume() } label: { Label("Resume uploads", systemImage: "play.circle") }
                        .frame(minHeight: 48)
                        .accessibilityIdentifier("syncStatus.resume")
                } else {
                    Menu {
                        ForEach(SyncStatusModel.pauseChoices, id: \.self) { hours in
                            Button { model.pause(hours: hours) } label: { Label(Self.hours(hours), systemImage: "clock") }
                        }
                    } label: {
                        Label("Pause uploads", systemImage: "pause.circle")
                    }
                    .frame(minHeight: 48)
                    .accessibilityIdentifier("syncStatus.pause")
                }
                SyncFactRow(title: AppLocalized("Connection"), icon: "network",
                            value: state.transportNames.isEmpty ? "—" : state.transportNames.joined(separator: ", "))
                SyncFactRow(title: AppLocalized("Network"), icon: "wifi", value: SyncText.network(state.network))
                SyncFactRow(title: AppLocalized("Upload pace"), icon: "speedometer", value: state.throttleLabel)
                SyncFactRow(title: AppLocalized("Upload rate"), icon: "chart.line.uptrend.xyaxis",
                            value: String(format: AppLocalized("%@ records/s"), SyncFormat.rate(state.ratePerSecond)))
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    private var isThrottled: Bool {
        if case .throttled = state.engine { return true }
        return false
    }

    private var engineText: String {
        switch state.engine {
        case .off: return AppLocalized("Off")
        case .paused(let until): return String(format: AppLocalized("Paused, resumes in %@"), SyncText.remaining(until: until))
        case .startingIn(let at): return String(format: AppLocalized("Starting in %@"), SyncText.remaining(until: at))
        case .starting: return AppLocalized("Starting…")
        case .throttled(let until): return String(format: AppLocalized("Slowed by iCloud for %@"), SyncText.remaining(until: until))
        case .running: return AppLocalized("Running")
        }
    }

    // MARK: Activity

    private var activitySection: some View {
        Section("Activity") {
            if state.pendingTotal == 0 {
                SyncFactRow(title: AppLocalized("Waiting to upload"), icon: "tray", value: AppLocalized("Up to date"))
            } else {
                SyncFactRow(title: AppLocalized("Waiting to upload"), icon: "tray.full", value: SyncText.count(state.pendingTotal))
                SyncFactRow(title: AppLocalized("Your changes"), icon: "square.and.pencil", value: SyncText.count(state.pendingNew))
                SyncFactRow(title: AppLocalized("History"), icon: "clock.arrow.circlepath", value: SyncText.count(state.pendingBacklog))
            }
            SyncFactRow(title: AppLocalized("Sent since launch"), icon: "arrow.up.circle", value: SyncText.count(state.sentThisSession))
            SyncFactRow(title: AppLocalized("Received since launch"), icon: "arrow.down.circle",
                        value: SyncText.count(state.receivedThisSession))
            SyncFactRow(title: AppLocalized("Last upload"), icon: "icloud.and.arrow.up", value: SyncText.relative(state.lastSendAt))
            SyncFactRow(title: AppLocalized("Last check for changes"), icon: "icloud.and.arrow.down",
                        value: SyncText.relative(state.lastFetchAt))
        }
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: History offer and recovery

    private var historySection: some View {
        Section {
            SyncRowLabel(title: AppLocalized("Earlier history"), icon: "clock.arrow.circlepath",
                         detail: String(format: AppLocalized("%@ records on this device aren't in iCloud yet."),
                                        SyncText.count(state.eligibleHistory)))
            Button { confirmingMigration = true } label: { Label("Upload history", systemImage: "icloud.and.arrow.up") }
                .frame(minHeight: 48)
                .accessibilityIdentifier("syncStatus.migrate")
        } footer: {
            Text("New conversations sync on their own. Uploading history adds what you had before turning on iCloud sync.")
        }
        .listRowBackground(SenkoColor.surface)
    }

    private var recoverySection: some View {
        Section("History upload") {
            if let failure = state.failure {
                SyncNotice(text: String(format: AppLocalized("The upload stopped after repeated errors: %@"), failure), tone: .problem)
                Button { confirmingMigration = true } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    .frame(minHeight: 48)
            } else {
                SyncNotice(text: String(format: AppLocalized("You stopped the upload. %@ records were left out."),
                                        SyncText.count(state.canceledRemaining)))
                Button { confirmingMigration = true } label: { Label("Resume upload", systemImage: "play.circle") }
                    .frame(minHeight: 48)
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: Migration

    @ViewBuilder
    private func migrationSections(_ summary: MigrationProgressSummary) -> some View {
        Section("History upload") {
            SyncFactRow(title: AppLocalized("Step"), icon: "list.number", value: SyncText.phase(summary.phase))
            SyncFactRow(title: AppLocalized("State"), icon: "circle.dashed", value: SyncText.status(summary.status))
            VStack(alignment: .leading, spacing: 8) {
                let percent = SyncFormat.percent(done: summary.pushDone, total: summary.pushTotal)
                Text(String(format: AppLocalized("%1$@ of %2$@ records uploaded (%3$lld%%)"),
                            SyncText.count(summary.pushDone), SyncText.count(summary.pushTotal), Int64(percent)))
                    .foregroundStyle(SenkoColor.ink)
                SenkoProgressBar(value: Double(min(summary.pushDone, summary.pushTotal)) / Double(max(summary.pushTotal, 1)))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
            if summary.isSuspended {
                SyncNotice(text: AppLocalized("Paused until Senko opens again."), tone: .info)
            } else {
                SyncFactRow(title: AppLocalized("Time left"), icon: "hourglass", value: SyncText.eta(state.eta))
            }
            Button(role: .destructive) { confirmingCancel = true } label: { Label("Stop upload", systemImage: "stop.circle") }
                .frame(minHeight: 48)
                .foregroundStyle(SenkoColor.error)
            Button(role: .destructive) { confirmingReset = true } label: {
                Label("Reset progress", systemImage: "arrow.counterclockwise")
            }
            .frame(minHeight: 48)
            .foregroundStyle(SenkoColor.error)
        }
        .listRowBackground(SenkoColor.surface)

        if let error = summary.lastError {
            Section("Last error") {
                SyncNotice(text: error, tone: .problem)
            }
            .listRowBackground(SenkoColor.surface)
        }
    }

    // MARK: Zones

    private var zonesSection: some View {
        Section {
            if !model.zonesLoaded && model.zonesLoading {
                HStack(spacing: 10) {
                    SenkoSpinner()
                    Text("Loading…").foregroundStyle(SenkoColor.secondary)
                }
                .frame(minHeight: 48)
            }
            if let error = model.zonesError {
                SyncNotice(text: error, tone: .warning)
            }
            if model.zonesLoaded, model.zones.isEmpty, model.zonesError == nil {
                Text("No zones in iCloud yet.").foregroundStyle(SenkoColor.secondary).frame(minHeight: 48)
            }
            ForEach(model.zones) { zone in
                SyncZoneRow(zone: zone, isDeleting: model.deletingZone == zone.name) {
                    model.zoneFlow.request(zone)
                }
            }
            Button { Task { await model.loadZones() } } label: { Label("Refresh zones", systemImage: "arrow.clockwise") }
                .disabled(model.zonesLoading)
                .frame(minHeight: 48)
        } header: {
            Text("iCloud zones")
        } footer: {
            Text("Zones are where Senko keeps data in your iCloud. Deleting one removes its data for every device.")
        }
        .listRowBackground(SenkoColor.surface)
    }
}

/// One iCloud zone: kind badge, name, what it holds, and a delete button.
private struct SyncZoneRow: View {
    let zone: LegacyZoneTools.ZoneInfo
    let isDeleting: Bool
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(badge)
                .senkoType(.micro).monospaced()
                .foregroundStyle(badgeColor)
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(badgeColor.opacity(SenkoOpacity.toneFill), in: Capsule())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(zone.name).senkoType(.body).monospaced().foregroundStyle(SenkoColor.ink)
                        .textSelection(.enabled)
                    if zone.isOwn {
                        Text("This device").senkoType(.caption).foregroundStyle(SenkoColor.ember)
                    }
                }
                Text(Self.describe(zone)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if ZoneDeleteFlow.canDelete(zone) {
                    if isDeleting {
                        SenkoSpinner().padding(.top, 4)
                    } else {
                        Button(role: .destructive, action: onDelete) { Label("Delete zone", systemImage: "trash") }
                            .senkoType(.body)
                            .foregroundStyle(SenkoColor.error)
                            .buttonStyle(.borderless)
                            .padding(.top, 4)
                            .accessibilityLabel(String(format: AppLocalized("Delete zone %@"), zone.name))
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 48)
    }

    private var badge: String {
        switch zone.kind {
        case .v2: return "V2"
        case .v1: return "V1"
        case .system: return "SYS"
        case .other: return "?"
        }
    }

    private var badgeColor: Color {
        switch zone.kind {
        case .v2: return SenkoColor.success
        case .v1: return SenkoColor.warning
        case .system, .other: return SenkoColor.secondary
        }
    }

    static func describe(_ zone: LegacyZoneTools.ZoneInfo) -> String {
        switch zone.kind {
        case .v2:
            switch zone.name {
            case ICloudSharedZoneTransport.sharedZoneName:
                return AppLocalized("Conversations, files, skills and memory shared by your devices.")
            case ICloudSharedZoneTransport.devicesZoneName:
                return AppLocalized("The list of devices that sync.")
            default:
                return AppLocalized("Provider settings, keys and environment values.")
            }
        case .v1:
            return zone.isOwn ? AppLocalized("This device's copy from the first version of iCloud sync.")
                : AppLocalized("Another device's copy from the first version of iCloud sync.")
        case .system:
            return AppLocalized("Created by iCloud. It can't be deleted.")
        case .other:
            return zone.isPreRenameZone
                ? AppLocalized("Left from an earlier version of Senko. Older versions on your devices may still use it; delete it once every device is up to date.")
                : AppLocalized("Not used by this version of Senko.")
        }
    }
}

/// The two confirmations before a zone is deleted.
private struct ZoneDeleteDialogs: ViewModifier {
    @Binding var flow: ZoneDeleteFlow
    /// Overrides the first question (nil: "Delete <zone>?").
    let title: String?
    let perform: @MainActor (LegacyZoneTools.ZoneInfo) async -> Void

    func body(content: Content) -> some View {
        let zone = flow.pendingZone
        content
            .confirmationDialog(title ?? String(format: AppLocalized("Delete %@?"), zone?.name ?? ""),
                                isPresented: Binding(get: { if case .firstConfirm = flow.step { return true } else { return false } },
                                                     set: { if !$0, case .firstConfirm = flow.step { flow.cancel() } }),
                                titleVisibility: .visible) {
                Button(role: .destructive) { flow.confirmFirst() } label: { Label("Continue", systemImage: "arrow.forward") }
                Button(role: .cancel) { flow.cancel() } label: { Label("Cancel", systemImage: "xmark") }
            } message: {
                Text(zone.map(Self.firstMessage) ?? "")
            }
            .alert(String(format: AppLocalized("Delete %@ for good?"), zone?.name ?? ""),
                   isPresented: Binding(get: { if case .finalConfirm = flow.step { return true } else { return false } },
                                        set: { if !$0, case .finalConfirm = flow.step { flow.cancel() } })) {
                Button(role: .destructive) {
                    if let target = flow.confirmFinal() { Task { await perform(target) } }
                } label: { Label("Delete", systemImage: "trash") }
                Button(role: .cancel) { flow.cancel() } label: { Label("Cancel", systemImage: "xmark") }
            } message: {
                Text(zone.map(Self.finalMessage) ?? "")
            }
    }

    private static func firstMessage(_ zone: LegacyZoneTools.ZoneInfo) -> String {
        switch ZoneDeleteFlow.severity(of: zone) {
        case .activeSync:
            return AppLocalized("Senko syncs through this zone right now. Deleting it removes this data from iCloud for every device.")
        case .thisDevice:
            return AppLocalized("This removes the copy the first version of iCloud sync kept for this device. Check that your conversations appear on your other devices first.")
        case .standard:
            return AppLocalized("Everything in this zone is removed from iCloud.")
        }
    }

    private static func finalMessage(_ zone: LegacyZoneTools.ZoneInfo) -> String {
        switch ZoneDeleteFlow.severity(of: zone) {
        case .activeSync:
            return AppLocalized("Your devices stop seeing this data until each one uploads it again. This can't be undone.")
        case .thisDevice:
            return AppLocalized("Records that aren't in the new iCloud zones yet are lost. This can't be undone.")
        case .standard:
            return AppLocalized("This can't be undone.")
        }
    }
}
