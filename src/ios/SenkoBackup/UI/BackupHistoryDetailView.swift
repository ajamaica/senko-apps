import SwiftUI
import UIKit

struct BackupHistoryDetailView: View {
    let recordId: UUID
    @ObservedObject private var history = BackupHistory.shared
    @ObservedObject private var controller = BackupRunController.shared
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false

    private var record: BackupHistory.Record? { history.record(id: recordId) }
    private var isLive: Bool { controller.runningRecordId == recordId }

    var body: some View {
        List {
            if let record {
                if isLive { liveSection }
                summarySection(record)
                if !record.destinations.isEmpty { destinationsSection(record) }
                logSection(record)
            } else {
                Text("This record was removed.").foregroundStyle(SenkoColor.secondary)
            }
        }
        .senkoSettingsPage()
        .navigationTitle(record.map { BackupFormatting.date($0.startedAt) } ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !isLive, record != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button(role: .destructive) { confirmingDelete = true } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .confirmationDialog("Delete this backup record?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Record Only", role: .destructive) { deleteRecord(withFiles: false) }
            if deletableFiles > 0 {
                Button("Delete Record and Files", role: .destructive) { deleteRecord(withFiles: true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
    }

    // MARK: Sections

    private var liveSection: some View {
        Section {
            Button(role: .destructive) { controller.stop() } label: {
                Label("Stop Backup", systemImage: "stop.circle")
            }
            Toggle(isOn: $controller.keepScreenAwake) {
                Label("Keep Screen Awake", systemImage: "sun.max")
            }
        } footer: {
            Text("Stopping keeps what has been done so far; you can resume this backup later from its history entry.")
        }
        .listRowBackground(SenkoColor.surface)
        .onAppear { controller.keepScreenAwake = UIApplication.shared.isIdleTimerDisabled }
    }

    private func summarySection(_ record: BackupHistory.Record) -> some View {
        Section {
            HStack(spacing: 12) {
                BackupStatusBadge(status: record.status)
                Text(BackupStatusBadge.label(record.status)).foregroundStyle(SenkoColor.ink)
            }
            BackupFactRow(label: AppLocalized("Started"), value: BackupFormatting.date(record.startedAt))
            if let duration = record.duration {
                BackupFactRow(label: AppLocalized("Duration"), value: BackupFormatting.duration(duration))
            }
            if record.totalBytes > 0 {
                BackupFactRow(label: AppLocalized("Size"), value: BackupFormatting.bytes(record.totalBytes))
            }
            BackupFactRow(label: AppLocalized("Encrypted"), value: record.encrypted ? AppLocalized("Yes") : AppLocalized("No"))
            if let name = record.packageName {
                VStack(alignment: .leading, spacing: 4) {
                    Text("File name").foregroundStyle(SenkoColor.ink)
                    Text(name).senkoType(.footnote).monospaced().foregroundStyle(SenkoColor.secondary)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            if record.skippedFiles > 0 {
                NavigationLink {
                    BackupSkippedFilesView(entries: record.skippedEntries, total: record.skippedFiles)
                } label: {
                    BackupFactRow(label: AppLocalized("Files excluded"), value: "\(record.skippedFiles)")
                }
            }
            if let error = record.errorMessage {
                Text(error).senkoType(.footnote).foregroundStyle(record.status == .failed && !isStopMessage(record) ? SenkoColor.error : SenkoColor.secondary)
            }
        } header: {
            Text("Summary")
        } footer: {
            let names = record.categories.compactMap(BackupCategory.init(rawValue:)).map(\.displayName)
            if !names.isEmpty { Text(names.joined(separator: ", ")) }
        }
        .listRowBackground(SenkoColor.surface)
    }

    private func destinationsSection(_ record: BackupHistory.Record) -> some View {
        Section("Destinations") {
            ForEach(record.destinations) { destination in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(destination.name).foregroundStyle(SenkoColor.ink)
                        if let kind = destination.kind {
                            Text([kind.uppercased(), destination.path].compactMap { $0 }.joined(separator: " · "))
                                .senkoType(.caption).foregroundStyle(SenkoColor.secondary).lineLimit(2)
                        }
                        if let detail = destination.detail {
                            Text(detail).senkoType(.footnote).foregroundStyle(SenkoColor.error)
                        }
                    }
                } icon: {
                    Image(systemName: destination.succeeded ? "checkmark.circle" : "xmark.octagon")
                        .foregroundStyle(destination.succeeded ? SenkoColor.ember : SenkoColor.error)
                }
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    private func logSection(_ record: BackupHistory.Record) -> some View {
        Section("Log") {
            ForEach(record.log.reversed()) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.at.formatted(date: .omitted, time: .standard)).senkoType(.caption).foregroundStyle(SenkoColor.secondary)
                    Text(line.message).senkoType(.footnote).foregroundStyle(line.isProblem ? SenkoColor.error : SenkoColor.ink)
                }
            }
        }
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: Delete

    private var deletableFiles: Int {
        guard let name = record?.packageName else { return 0 }
        return BackupDestinations.deletableCopies(of: name).count
    }

    private var ownsInterruptedRun: Bool {
        guard let record, !record.backupId.isEmpty else { return false }
        return BackupExportJournal.resumableBackupId() == record.backupId
    }

    private var deleteMessage: String {
        var parts = [AppLocalized("Delete Record Only removes this entry from the history.")]
        if ownsInterruptedRun {
            parts.append(AppLocalized("It also discards the unfinished backup, so it can no longer be resumed."))
        }
        if deletableFiles > 0 {
            parts.append(String(format: AppLocalized("Delete Record and Files also deletes %lld copies of the backup file that Senko can reach (on this device and in your saved backup folders)."),
                                Int64(deletableFiles)))
        }
        return parts.joined(separator: " ")
    }

    private func deleteRecord(withFiles: Bool) {
        guard let record else { return }
        if withFiles, let name = record.packageName { BackupDestinations.deleteCopies(of: name) }
        if ownsInterruptedRun { BackupExportJournal.discard(backupId: record.backupId) }
        history.remove(record.id)
        dismiss()
    }

    private func isStopMessage(_ record: BackupHistory.Record) -> Bool {
        record.log.last.map { !$0.isProblem && $0.message == record.errorMessage } ?? false
    }
}

/// Files a backup left out, grouped by conversation or top-level folder, largest first.
struct BackupSkippedFilesView: View {
    let entries: [BackupHistory.SkippedEntry]
    let total: Int

    private var groups: [(title: String, entries: [BackupHistory.SkippedEntry], bytes: Int64)] {
        let grouped = Dictionary(grouping: entries) { entry -> String in
            if let title = entry.sessionTitle, !title.isEmpty { return title }
            let parts = entry.path.split(separator: "/")
            if parts.first == "chats" { return AppLocalized("Untitled conversation") }
            return parts.count > 1 ? String(parts[1]) : String(parts.first ?? "")
        }
        return grouped.map { (title: $0.key, entries: $0.value.sorted { $0.size > $1.size }, bytes: $0.value.reduce(0) { $0 + $1.size }) }
            .sorted { $0.bytes > $1.bytes }
    }

    var body: some View {
        List {
            if total > entries.count {
                Text(String(format: AppLocalized("Showing the %1$lld largest of %2$lld files."), Int64(entries.count), Int64(total)))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                    .listRowBackground(Color.clear)
            }
            ForEach(groups, id: \.title) { group in
                Section {
                    ForEach(group.entries, id: \.self) { entry in
                        BackupFactRow(label: entry.fileName, value: BackupFormatting.bytes(entry.size))
                    }
                } header: {
                    Text("\(group.title) · \(BackupFormatting.bytes(group.bytes))")
                }
                .listRowBackground(SenkoColor.surface)
            }
        }
        .senkoSettingsPage()
        .navigationTitle("Files Excluded")
        .navigationBarTitleDisplayMode(.inline)
    }
}
