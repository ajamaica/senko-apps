import SwiftUI

/// Backs the iCloud sync settings page.
@MainActor
final class CloudSyncSettingsModel: ObservableObject {
    @Published private(set) var enabled = SyncV2Bootstrap.isEnabled
    @Published private(set) var isRunning = false
    @Published private(set) var categories: [UploadPolicy.Category: Bool] = [:]
    @Published private(set) var fileSize = SyncFileSizeChoice(storedBytes: UploadPolicy.maxFileSizeBytes)
    @Published private(set) var deviceName = ""
    @Published private(set) var hasCustomName = false
    @Published private(set) var peers: [SyncDevice] = []

    var statusText: String {
        if !enabled { return AppLocalized("Off") }
        return isRunning ? AppLocalized("Running") : AppLocalized("Starting")
    }

    func refresh() async {
        enabled = SyncV2Bootstrap.isEnabled
        isRunning = SyncCore.shared.isRunning
        categories = Dictionary(uniqueKeysWithValues: UploadPolicy.Category.allCases.map { ($0, UploadPolicy.isEnabled($0)) })
        fileSize = SyncFileSizeChoice(storedBytes: UploadPolicy.maxFileSizeBytes)
        hasCustomName = UploadPolicy.customDeviceName != nil
        deviceName = UploadPolicy.customDeviceName ?? DeviceIdentity.deviceName
        let devices = await ChatStore.shared.listSyncDevices()
        peers = Self.otherDevices(devices, ownId: DeviceIdentity.deviceId)
    }

    /// Other devices, most recently seen first.
    nonisolated static func otherDevices(_ devices: [SyncDevice], ownId: String) -> [SyncDevice] {
        devices.filter { $0.id != ownId }.sorted { $0.lastSeen > $1.lastSeen }
    }

    func setEnabled(_ on: Bool) {
        SyncV2Bootstrap.setEnabled(on)
        enabled = on
        Task { await refresh() }
    }

    func setCategory(_ category: UploadPolicy.Category, _ on: Bool) {
        UploadPolicy.setEnabled(category, on)
        categories[category] = on
        announceDeviceChange()
    }

    func setFileSize(_ choice: SyncFileSizeChoice) {
        UploadPolicy.maxFileSizeBytes = choice.bytes
        fileSize = choice
    }

    /// Trims; an empty name goes back to the system name.
    func renameDevice(_ draft: String) {
        UploadPolicy.customDeviceName = draft
        hasCustomName = UploadPolicy.customDeviceName != nil
        deviceName = UploadPolicy.customDeviceName ?? DeviceIdentity.deviceName
        announceDeviceChange()
    }

    /// Other devices learn this device's name and categories from its record.
    private func announceDeviceChange() {
        Task {
            await ChatStore.shared.markDirty(recordType: "SyncDevice", recordId: DeviceIdentity.deviceId)
            SyncCore.shared.scheduleSend(delay: 1)
        }
    }
}

/// Settings › iCloud sync (icloud-sync spec §10.1).
struct CloudSyncSettingsV2View: View {
    @StateObject private var model = CloudSyncSettingsModel()
    @State private var renaming = false
    @State private var nameDraft = ""

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { model.enabled }, set: { model.setEnabled($0) })) {
                    SyncRowLabel(title: AppLocalized("Sync this device"), icon: "icloud")
                }
                .accessibilityIdentifier("cloudSync.enabled")
                NavigationLink {
                    SyncMigrationDetailView()
                } label: {
                    SyncRowLabel(title: AppLocalized("Sync status"), icon: "arrow.triangle.2.circlepath",
                                 value: model.statusText)
                }
                .accessibilityIdentifier("cloudSync.status")
            } footer: {
                Text("Your conversations and settings stay the same on every device signed in to your Apple Account. Changes apply right away.")
            }
            .listRowBackground(SenkoColor.surface)

            if model.enabled {
                deviceSection
                categoriesSection
                peersSection
            }
        }
        .senkoSettingsPage()
        .navigationTitle("iCloud sync")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Name this device", isPresented: $renaming) {
            TextField("Device name", text: $nameDraft)
                .textInputAutocapitalization(.words)
            Button { model.renameDevice(nameDraft) } label: { Label("Save", systemImage: "checkmark") }
            Button(role: .cancel) {} label: { Label("Cancel", systemImage: "xmark") }
        } message: {
            Text("Other devices show this name. Leave it empty to use the name of this device.")
        }
        .task {
            while !Task.isCancelled {
                if !SyncCore.shared.isAppInBackground { await model.refresh() }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    // MARK: Sections

    private var deviceSection: some View {
        Section("This device") {
            Button {
                nameDraft = model.hasCustomName ? model.deviceName : ""
                renaming = true
            } label: {
                SyncRowLabel(title: AppLocalized("Device name"), icon: "iphone", value: model.deviceName)
            }
            .accessibilityHint(Text("Changes the name other devices show"))
            .accessibilityIdentifier("cloudSync.deviceName")
        }
        .listRowBackground(SenkoColor.surface)
    }

    private var categoriesSection: some View {
        Section {
            ForEach(UploadPolicy.Category.allCases, id: \.self) { category in
                Toggle(isOn: Binding(get: { model.categories[category] ?? true },
                                     set: { model.setCategory(category, $0) })) {
                    SyncRowLabel(title: SyncText.categoryTitle(category), icon: category.systemImage)
                }
                .accessibilityIdentifier("cloudSync.category.\(category.rawValue)")
            }
            if model.categories[.sessionFiles] ?? true {
                Picker(selection: Binding(get: { model.fileSize }, set: { model.setFileSize($0) })) {
                    ForEach(SyncFileSizeChoice.allCases) { choice in
                        Text(choice.label).tag(choice)
                    }
                } label: {
                    SyncRowLabel(title: AppLocalized("Largest file to upload"), icon: "arrow.up.doc")
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("cloudSync.maxFileSize")
            }
        } header: {
            Text("Upload from this device")
        } footer: {
            Text("Turning something off stops this device from sending it. Copies already in iCloud stay there. Provider keys and environment values sync through your private iCloud database.")
        }
        .listRowBackground(SenkoColor.surface)
    }

    private var peersSection: some View {
        Section("Other devices") {
            if model.peers.isEmpty {
                SyncRowLabel(title: AppLocalized("No other devices yet"), icon: "laptopcomputer.and.iphone",
                             detail: AppLocalized("Turn on iCloud sync in Senko on another device to see it here."),
                             tint: SenkoColor.secondary)
            }
            ForEach(model.peers) { device in
                SyncRowLabel(title: device.deviceName, icon: "laptopcomputer.and.iphone",
                             detail: Self.peerDetail(device))
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    private static func peerDetail(_ device: SyncDevice) -> String {
        let seen = abs(device.lastSeen.timeIntervalSinceNow) < 60
            ? AppLocalized("Seen just now")
            : String(format: AppLocalized("Seen %@"), SyncText.relative(device.lastSeen))
        let kinds = device.uploadTypes.map(SyncText.categoryTitle(rawValue:))
        return ([seen] + kinds).joined(separator: " · ")
    }
}
