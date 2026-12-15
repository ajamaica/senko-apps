import SwiftUI
import UIKit
import UniformTypeIdentifiers

private let logger = AppLogger(category: "Backup")

/// Persisted Backup-tab preferences.
enum BackupPreferences {
    static let categoriesKey = "backup.selectedCategories"
    static let maxFileSizeKey = "backup.maxFileSizeMB"
    /// -1 = no file contents, 0 = unlimited, otherwise megabytes.
    static let sizeChoices = [-1, 1, 2, 5, 10, 50, 100, 500, 0]
    static let defaultMaxFileSizeMB = 100

    /// Comma-joined sorted raw values; unknown values drop out; empty = all on.
    static func decodeCategories(_ stored: String) -> Set<BackupCategory> {
        let parsed = stored.split(separator: ",").compactMap { BackupCategory(rawValue: String($0)) }
            .filter(BackupCategory.backupable.contains)
        return parsed.isEmpty ? Set(BackupCategory.backupable) : Set(parsed)
    }

    static func encodeCategories(_ categories: Set<BackupCategory>) -> String {
        categories.map(\.rawValue).sorted().joined(separator: ",")
    }

    /// The per-file cap in bytes for a stored choice (nil = unlimited).
    static func maxFileBytes(forMB megabytes: Int) -> Int64? {
        switch megabytes {
        case ..<0: return 0
        case 0: return nil
        default: return Int64(megabytes) * 1024 * 1024
        }
    }

    static func label(forMB megabytes: Int) -> String {
        switch megabytes {
        case ..<0: return AppLocalized("Don't back up file contents")
        case 0: return AppLocalized("No limit")
        default: return String(format: AppLocalized("%lld MB"), Int64(megabytes))
        }
    }
}

/// Where this visit's backup goes. Chosen per visit, never persisted.
enum BackupDestinationChoice: Equatable {
    case iCloud(URL)
    case folder(URL)

    var url: URL {
        switch self {
        case .iCloud(let url), .folder(let url): return url
        }
    }

    var name: String {
        switch self {
        case .iCloud: return AppLocalized("iCloud Drive")
        case .folder(let url): return url.lastPathComponent
        }
    }

    var kind: String {
        switch self {
        case .iCloud: return "icloud"
        case .folder: return "folder"
        }
    }
}

/// The last finished run, for the Backup Ready section.
struct BackupReadySummary {
    let recordId: UUID
    let size: Int64
    let excluded: Int
    let noFileContents: Bool
    var localCopy: URL?
    let destinations: [BackupHistory.Destination]
}

@MainActor
final class BackupTabModel: ObservableObject {
    @Published var selected: Set<BackupCategory> {
        didSet { UserDefaults.standard.set(BackupPreferences.encodeCategories(selected), forKey: BackupPreferences.categoriesKey) }
    }
    @Published var maxFileSizeMB: Int {
        didSet { UserDefaults.standard.set(maxFileSizeMB, forKey: BackupPreferences.maxFileSizeKey) }
    }
    @Published var destination: BackupDestinationChoice?
    @Published var resolvingICloud = false
    @Published var errorMessage: String?
    @Published var ready: BackupReadySummary?

    init() {
        let defaults = UserDefaults.standard
        selected = BackupPreferences.decodeCategories(defaults.string(forKey: BackupPreferences.categoriesKey) ?? "")
        maxFileSizeMB = defaults.object(forKey: BackupPreferences.maxFileSizeKey) as? Int ?? BackupPreferences.defaultMaxFileSizeMB
    }

    var carriesFiles: Bool { selected.contains(where: \.carriesFiles) }

    /// Why Start is disabled; the destination comes first.
    var missingRequirement: String? {
        if destination == nil { return AppLocalized("Choose where to save the backup.") }
        if selected.isEmpty { return AppLocalized("Choose at least one thing to back up.") }
        return nil
    }

    func chooseICloud() {
        resolvingICloud = true
        errorMessage = nil
        Task {
            do {
                let folder = try await Task.detached(priority: .userInitiated) { try BackupDelivery.iCloudBackupsFolder() }.value
                destination = .iCloud(folder)
            } catch {
                errorMessage = error.localizedDescription
            }
            resolvingICloud = false
        }
    }

    // MARK: - Running

    func start() {
        guard missingRequirement == nil, let destination else { return }
        let categories = BackupCategory.backupable.filter(selected.contains)
        var options = BackupExportOptions()
        options.categories = categories
        options.maxFileBytes = BackupPreferences.maxFileBytes(forMB: maxFileSizeMB)
        // The Backup tab never encrypts, so it never carries credentials.
        options.includeCredentials = false
        launch(options: options, destination: destination)
    }

    /// Resumes an interrupted run with the settings it started with.
    func resume(_ record: BackupHistory.Record) {
        guard let destination else {
            errorMessage = AppLocalized("Choose where to save the backup.")
            return
        }
        guard let marker = BackupExportJournal.readMarker(), marker.backupId == record.backupId, !marker.encrypted else { return }
        var options = BackupExportOptions()
        options.categories = marker.categories.compactMap(BackupCategory.init(rawValue:))
        options.maxFileBytes = marker.maxFileBytes
        options.includeCredentials = marker.includeCredentials
        options.allowResume = true
        launch(options: options, destination: destination)
    }

    private func launch(options: BackupExportOptions, destination: BackupDestinationChoice) {
        let history = BackupHistory.shared
        let controller = BackupRunController.shared
        guard !controller.isRunning else { return }
        errorMessage = nil
        ready = nil
        let recordId = history.begin(categories: options.categories, encrypted: options.isEncrypted)
        let started = controller.start(recordId: recordId) { [weak self] recordId in
            await self?.perform(recordId: recordId, options: options, destination: destination)
        }
        if !started { history.remove(recordId) }
    }

    private func perform(recordId: UUID, options: BackupExportOptions, destination: BackupDestinationChoice) async {
        let history = BackupHistory.shared
        let controller = BackupRunController.shared
        let report: BackupProgressHandler = { line in
            Task { @MainActor in
                controller.statusText = line.text
                history.append(recordId, line)
            }
        }
        let exporter = BackupExporter(options: options, progress: report)
        exporter.onBackupId = { backupId in Task { @MainActor in history.setBackupId(recordId, backupId: backupId) } }
        do {
            let job = Task.detached(priority: .userInitiated) { try await exporter.run() }
            let result = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
            await deliver(result, recordId: recordId, destination: destination, noFileContents: options.maxFileBytes == 0)
        } catch is CancellationError {
            history.fail(recordId, message: AppLocalized("Stopped. Resume it from this entry to pick up where it left off."),
                         stopped: true)
        } catch {
            errorMessage = error.localizedDescription
            history.fail(recordId, message: error.localizedDescription)
        }
    }

    private func deliver(_ result: BackupExportResult, recordId: UUID, destination: BackupDestinationChoice,
                         noFileContents: Bool) async {
        let history = BackupHistory.shared
        let name = result.packageURL.lastPathComponent
        var outcomes: [BackupHistory.Destination] = []
        var local: URL?
        do {
            local = try BackupDelivery.moveToLocalBackups(result.packageURL)
        } catch {
            history.fail(recordId, message: error.localizedDescription)
            errorMessage = error.localizedDescription
            return
        }
        if let local {
            do {
                let copied = try await Task.detached(priority: .userInitiated) {
                    try BackupDelivery.copy(local, toFolder: destination.url)
                }.value
                outcomes.append(.init(name: destination.name, succeeded: true, kind: destination.kind, path: copied.deletingLastPathComponent().path))
                history.append(recordId, .permanent(String(format: AppLocalized("Copied to %@"), destination.name)))
            } catch {
                outcomes.append(.init(name: destination.name, succeeded: false, detail: error.localizedDescription,
                                      kind: destination.kind, path: destination.url.path))
                history.append(recordId, .permanent(String(format: AppLocalized("Copy to %1$@ failed: %2$@"),
                                                           destination.name, error.localizedDescription)), isProblem: true)
            }
        }
        if let copy = local, !outcomes.isEmpty, outcomes.allSatisfy(\.succeeded) {
            try? FileManager.default.removeItem(at: copy)
            local = nil
            history.append(recordId, .permanent(String(format: AppLocalized("Local copy removed — %@ freed"),
                                                       BackupFormatting.bytes(result.totalBytes))))
        } else {
            history.append(recordId, .permanent(AppLocalized("The local copy was kept in Files › Senko › Backups.")))
        }
        history.finish(recordId, result: result, packageName: name, destinations: outcomes)
        ready = BackupReadySummary(recordId: recordId, size: result.totalBytes, excluded: result.skippedFiles,
                                   noFileContents: noFileContents, localCopy: local, destinations: outcomes)
        logger.info("[Backup] delivered \(name) to \(outcomes.filter(\.succeeded).count)/\(outcomes.count)")
    }
}

struct BackupTabView: View {
    @StateObject private var model = BackupTabModel()
    @ObservedObject private var controller = BackupRunController.shared
    @ObservedObject private var history = BackupHistory.shared
    @State private var pickingFolder = false
    @State private var contentsExpanded = true
    @State private var historyExpanded = true
    @State private var sharing: URL?
    @State private var exporting: URL?

    var body: some View {
        List {
            destinationSection
            contentsSection
            actionSection
            if let ready = model.ready { readySection(ready) }
            historySection
        }
        .senkoSettingsPage()
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): model.destination = .folder(url)
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .sheet(item: Binding(get: { sharing.map(IdentifiedURL.init) }, set: { sharing = $0?.url })) { item in
            BackupShareSheet(url: item.url)
        }
        .sheet(item: Binding(get: { exporting.map(IdentifiedURL.init) }, set: { exporting = $0?.url })) { item in
            BackupExportPicker(url: item.url)
        }
    }

    // MARK: Save to

    private var destinationSection: some View {
        Section {
            Button(action: model.chooseICloud) {
                HStack {
                    BackupRowLabel(title: AppLocalized("iCloud Drive"), icon: "icloud")
                    Spacer()
                    if model.resolvingICloud {
                        SenkoSpinner()
                    } else if case .iCloud = model.destination {
                        Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember).accessibilityLabel("Selected")
                    }
                }
            }
            Button { pickingFolder = true } label: {
                HStack {
                    BackupRowLabel(title: AppLocalized("File"), icon: "folder")
                    Spacer()
                    if case .folder = model.destination {
                        Image(systemName: "checkmark").foregroundStyle(SenkoColor.ember).accessibilityLabel("Selected")
                    }
                }
            }
            if let destination = model.destination {
                Text(String(format: AppLocalized("Saving to %@"), destination.name))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
            }
        } header: {
            Text("Save to")
        } footer: {
            Text("File saves to any folder in Files, including servers and cloud apps. Provider credentials such as API keys are not included in the backup.")
        }
        .disabled(controller.isRunning)
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: Contents

    private var contentsSection: some View {
        Section {
            DisclosureGroup(isExpanded: $contentsExpanded) {
                ForEach(BackupCategory.backupable) { category in
                    Toggle(isOn: Binding(get: { model.selected.contains(category) },
                                         set: { on in if on { model.selected.insert(category) } else { model.selected.remove(category) } })) {
                        HStack(spacing: 12) {
                            BackupCategoryBadge(category: category)
                            Text(category.displayName).foregroundStyle(SenkoColor.ink)
                        }
                    }
                    .accessibilityIdentifier("backup.category.\(category.rawValue)")
                }
                if model.carriesFiles {
                    Picker(selection: $model.maxFileSizeMB) {
                        ForEach(BackupPreferences.sizeChoices, id: \.self) { choice in
                            Text(BackupPreferences.label(forMB: choice)).tag(choice)
                        }
                    } label: {
                        BackupRowLabel(title: AppLocalized("Max per-file size"), icon: "doc.badge.ellipsis")
                    }
                    .pickerStyle(.menu)
                }
            } label: {
                BackupRowLabel(title: AppLocalized("Backup contents"), icon: "square.stack.3d.up",
                               detail: String(format: AppLocalized("%lld of %lld selected"),
                                              Int64(model.selected.count), Int64(BackupCategory.backupable.count)))
            }
        } footer: {
            if model.carriesFiles {
                if model.maxFileSizeMB < 0 {
                    Text("File contents will not be backed up. Conversations, skills and settings are kept, but attachments and shared files are listed without their contents.")
                } else {
                    Text("Chats include every file in each conversation. Files larger than the limit are listed in the backup but their contents are left out.")
                }
            }
        }
        .disabled(controller.isRunning)
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: Start / Stop

    private var actionSection: some View {
        Section {
            if controller.isRunning {
                Button(role: .destructive) { controller.stop() } label: {
                    Label("Stop Backup", systemImage: "stop.circle").frame(maxWidth: .infinity, minHeight: 44)
                }
                .accessibilityIdentifier("backup.stop")
                if !controller.statusText.isEmpty {
                    HStack(spacing: 10) {
                        SenkoSpinner()
                        Text(controller.statusText).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                    }
                }
            } else {
                Button(action: model.start) {
                    Label("Start Backup", systemImage: "arrow.up.doc").frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(model.missingRequirement != nil)
                .accessibilityIdentifier("backup.start")
                if let hint = model.missingRequirement {
                    Text(hint).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                }
            }
            if let error = model.errorMessage {
                Text(error).senkoType(.footnote).foregroundStyle(SenkoColor.error).accessibilityIdentifier("backup.error")
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: Backup Ready

    private func readySection(_ ready: BackupReadySummary) -> some View {
        Section {
            BackupFactRow(label: AppLocalized("Size"), value: BackupFormatting.bytes(ready.size))
            if ready.excluded > 0 {
                BackupFactRow(label: ready.noFileContents ? AppLocalized("Files not included") : AppLocalized("Excluded (too large)"),
                              value: "\(ready.excluded)")
            }
            if let local = ready.localCopy, FileManager.default.fileExists(atPath: local.path) {
                Button { sharing = local } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                Button { exporting = local } label: { Label("Save to Files…", systemImage: "folder.badge.plus") }
            }
            ForEach(ready.destinations) { destination in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(destination.name).foregroundStyle(SenkoColor.ink)
                        if let detail = destination.detail {
                            Text(detail).senkoType(.footnote).foregroundStyle(SenkoColor.error)
                        }
                    }
                } icon: {
                    Image(systemName: destination.succeeded ? "checkmark.circle" : "xmark.octagon")
                        .foregroundStyle(destination.succeeded ? SenkoColor.ember : SenkoColor.error)
                }
            }
        } header: {
            Text("Backup Ready")
        } footer: {
            let delivered = ready.destinations.filter(\.succeeded).count
            if ready.localCopy == nil {
                Text("Copied and verified, so the copy on this device was removed.")
            } else if delivered == 0 {
                Text("Saved on this device only, in Files › Senko › Backups.")
            } else {
                Text(String(format: AppLocalized("Saved on this device and copied to %1$lld of %2$lld destinations."),
                            Int64(delivered), Int64(ready.destinations.count)))
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: History

    private var historySection: some View {
        Section {
            DisclosureGroup(isExpanded: $historyExpanded) {
                if history.records.isEmpty {
                    Text("No backups yet").foregroundStyle(SenkoColor.secondary)
                }
                ForEach(history.records) { record in
                    NavigationLink {
                        BackupHistoryDetailView(recordId: record.id)
                    } label: {
                        BackupHistoryRow(record: record, liveStatus: controller.runningRecordId == record.id ? controller.statusText : nil)
                    }
                    .swipeActions(edge: .trailing) {
                        if controller.runningRecordId != record.id {
                            Button(role: .destructive) { history.remove(record.id) } label: { Label("Remove", systemImage: "trash") }
                        }
                        if canResume(record) {
                            Button { model.resume(record) } label: { Label("Resume", systemImage: "play.circle") }
                                .tint(SenkoColor.ember)
                        }
                    }
                }
            } label: {
                BackupRowLabel(title: AppLocalized("Backup history"), icon: "clock.arrow.circlepath")
            }
        } footer: {
            Text("Backups from the last month are listed here.")
        }
        .listRowBackground(SenkoColor.surface)
    }

    private func canResume(_ record: BackupHistory.Record) -> Bool {
        !controller.isRunning && record.status == .failed && !record.backupId.isEmpty
            && record.backupId == BackupExportJournal.resumableBackupId()
    }
}

/// One history row: status badge, start date, and a one-line subtitle.
struct BackupHistoryRow: View {
    let record: BackupHistory.Record
    var liveStatus: String?

    var body: some View {
        HStack(spacing: 12) {
            BackupStatusBadge(status: record.status)
            VStack(alignment: .leading, spacing: 3) {
                Text(BackupFormatting.date(record.startedAt)).foregroundStyle(SenkoColor.ink)
                Text(subtitle).senkoType(.body).foregroundStyle(record.status == .failed ? SenkoColor.error : SenkoColor.secondary)
                    .lineLimit(2)
            }
        }
        .frame(minHeight: 44)
    }

    private var subtitle: String {
        switch record.status {
        case .running: return liveStatus?.isEmpty == false ? liveStatus! : AppLocalized("In progress…")
        case .failed: return record.errorMessage ?? AppLocalized("Failed")
        case .succeeded, .completedWithIssues:
            var parts = [BackupFormatting.bytes(record.totalBytes)]
            if !record.destinations.isEmpty {
                parts.append(String(format: AppLocalized("%1$lld/%2$lld destinations"),
                                    Int64(record.succeededDestinations), Int64(record.destinations.count)))
            }
            if record.skippedFiles > 0 { parts.append(String(format: AppLocalized("%lld excluded"), Int64(record.skippedFiles))) }
            return parts.joined(separator: " · ")
        }
    }
}

/// Status glyph. A running badge spins from the clock, so it never stalls or
/// speeds up when the view redraws; under Reduce Motion it holds still.
struct BackupStatusBadge: View {
    let status: BackupHistory.Status
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        SenkoRowGlyph {
            switch status {
            case .running:
                if reduceMotion {
                    Image(systemName: "arrow.triangle.2.circlepath").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember)
                } else {
                    // Half a turn a second on a 20-point glyph: 30 frames a second is plenty.
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                        Image(systemName: "arrow.triangle.2.circlepath").senkoIcon(SenkoIconSize.control)
                            .rotationEffect(.degrees(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2) * 180))
                            .foregroundStyle(SenkoColor.ember)
                    }
                }
            case .succeeded: Image(systemName: "checkmark.circle.fill").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.ember)
            case .completedWithIssues: Image(systemName: "exclamationmark.circle.fill").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.warning)
            case .failed: Image(systemName: "xmark.circle.fill").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.error)
            }
        }
        .accessibilityLabel(BackupStatusBadge.label(status))
    }

    static func label(_ status: BackupHistory.Status) -> String {
        switch status {
        case .running: return AppLocalized("In progress")
        case .succeeded: return AppLocalized("Succeeded")
        case .completedWithIssues: return AppLocalized("Completed with issues")
        case .failed: return AppLocalized("Failed")
        }
    }
}

struct IdentifiedURL: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// Share sheet that declares the package's own type, so "Save to Files" on
/// iPad copies the real bytes instead of a `.bin`.
struct BackupShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let provider = NSItemProvider()
        provider.suggestedName = url.lastPathComponent
        let type = UTType(exportedAs: "com.usesenko.app.senkobak").identifier
        provider.registerFileRepresentation(forTypeIdentifier: type, fileOptions: [], visibility: .all) { completion in
            completion(url, false, nil)
            return nil
        }
        return UIActivityViewController(activityItems: [provider], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// "Save to Files…": the system export picker, copying the package.
struct BackupExportPicker: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: [url], asCopy: true)
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
