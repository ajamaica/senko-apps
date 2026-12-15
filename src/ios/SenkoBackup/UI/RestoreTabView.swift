import SwiftUI
import UniformTypeIdentifiers

struct RestoreTabView: View {
    @ObservedObject var session: RestoreSession
    @State private var picking = false
    @State private var confirming = false

    private static let packageTypes: [UTType] = [
        UTType(exportedAs: "com.usesenko.app.senkobak"),
        UTType(exportedAs: "com.usesenko.app.minisbak"),
        .data,
    ]

    var body: some View {
        List {
            switch session.phase {
            case .choosing: chooseSection
            case .opening: openingSection
            case .ready, .restoring: readySections
            case .finished: finishedSections
            }
        }
        .senkoSettingsPage()
        .fileImporter(isPresented: $picking, allowedContentTypes: Self.packageTypes) { result in
            switch result {
            case .success(let url): session.open(url)
            case .failure(let error): session.errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Restore this backup?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Restore") { session.startRestore() }
                .accessibilityIdentifier("restore.confirm")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Items are merged into what is on this device. Nothing is deleted, and newer changes made here are kept.")
        }
    }

    // MARK: Choosing

    private var chooseSection: some View {
        Section {
            // Labels stay exactly "iCloud Drive" and "File": UI tests find the rows by them.
            Button { picking = true } label: {
                BackupRowLabel(title: AppLocalized("iCloud Drive"), icon: "icloud")
            }
            Button { picking = true } label: {
                BackupRowLabel(title: AppLocalized("File"), icon: "doc")
            }
            if let error = session.errorMessage {
                Text(error).senkoType(.footnote).foregroundStyle(SenkoColor.error).accessibilityIdentifier("restore.error")
            }
        } header: {
            Text("Restore from")
        } footer: {
            Text("Pick a backup from iCloud Drive, Files, a server or a cloud app. You'll see what it contains before anything is restored.")
        }
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: Opening

    private var openingSection: some View {
        Section {
            HStack(spacing: 12) {
                SenkoSpinner()
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.fileName ?? "").foregroundStyle(SenkoColor.ink).lineLimit(2)
                    Text(RestoreSession.openingCaptions[min(session.openingStage, RestoreSession.openingCaptions.count - 1)])
                        .senkoType(.body).foregroundStyle(SenkoColor.secondary)
                }
            }
            .frame(minHeight: 48)
            Button(role: .cancel) { session.cancelOpening() } label: {
                Label("Cancel", systemImage: "xmark.circle")
            }
            .accessibilityIdentifier("restore.cancel")
        }
        .listRowBackground(SenkoColor.surface)
    }

    // MARK: Ready

    @ViewBuilder
    private var readySections: some View {
        if let manifest = session.manifest {
            let busy = session.phase == .restoring
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(session.fileName ?? "").senkoType(.headline).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(headline(manifest)).senkoType(.body).foregroundStyle(SenkoColor.secondary)
                }
                .padding(.vertical, 4)
                BackupFactRow(label: AppLocalized("Created"), value: BackupFormatting.date(manifest.createdAt))
                if let snapshot = manifest.snapshotAt, abs(snapshot.timeIntervalSince(manifest.createdAt)) >= 60 {
                    BackupFactRow(label: AppLocalized("Data as of"), value: BackupFormatting.date(snapshot))
                }
                BackupFactRow(label: AppLocalized("From"), value: "\(manifest.deviceName) · \(manifest.app.platform) \(manifest.app.version)")
                if manifest.isEncrypted {
                    BackupFactRow(label: AppLocalized("Encrypted"), value: AppLocalized("Yes"))
                }
                if let note = fileContentsNote(manifest) {
                    BackupFactRow(label: AppLocalized("File contents"), value: note)
                }
                Button { session.chooseAnother() } label: {
                    Label("Choose a Different Backup", systemImage: "arrow.uturn.backward")
                }
                .disabled(busy)
                .accessibilityIdentifier("restore.chooseAnother")
            } header: {
                Text("Selected Backup")
            }
            .listRowBackground(SenkoColor.surface)

            Section {
                ForEach(session.availableCategories) { category in
                    Toggle(isOn: Binding(get: { session.selected.contains(category) },
                                         set: { on in if on { session.selected.insert(category) } else { session.selected.remove(category) } })) {
                        HStack(spacing: 12) {
                            BackupCategoryBadge(category: category)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.displayName).foregroundStyle(SenkoColor.ink)
                                Text(detail(for: category, manifest: manifest)).senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                            }
                        }
                    }
                    .disabled(busy)
                    .accessibilityIdentifier("restore.category.\(category.rawValue)")
                }
            } header: {
                Text("Restore")
            } footer: {
                Text("Restoring merges the backup into this device. Nothing here is deleted; where both have the same item, the newer one is kept.")
            }
            .listRowBackground(SenkoColor.surface)

            if manifest.isEncrypted {
                Section {
                    SecureField("Passphrase", text: $session.passphrase)
                        .textContentType(.password)
                        .disabled(busy)
                        .accessibilityIdentifier("restore.passphrase")
                } header: {
                    Text("Encryption")
                } footer: {
                    Text("This backup can't be opened without its passphrase.")
                }
                .listRowBackground(SenkoColor.surface)
            }

            Section {
                Button { confirming = true } label: {
                    HStack(spacing: 10) {
                        if busy {
                            SenkoSpinner()
                            Text(session.progressText).lineLimit(2)
                        } else {
                            Label("Start Restore", systemImage: "arrow.down.doc")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(!session.canStart)
                .accessibilityIdentifier("restore.start")
                if let error = session.errorMessage {
                    Text(error).senkoType(.footnote).foregroundStyle(SenkoColor.error).accessibilityIdentifier("restore.error")
                }
            }
            .listRowBackground(SenkoColor.surface)
        }
    }

    // MARK: Finished

    @ViewBuilder
    private var finishedSections: some View {
        if let report = session.report {
            let presentation = RestorePresentation(report: report, manifest: session.manifest)
            Section {
                ForEach(presentation.facts, id: \.label) { fact in
                    BackupFactRow(label: fact.label, value: "\(fact.value)")
                }
                ForEach(presentation.problems, id: \.self) { BackupNotice(text: $0, tone: .problem) }
                ForEach(presentation.notices, id: \.self) { BackupNotice(text: $0, tone: .warning) }
                Button { session.chooseAnother() } label: {
                    Label("Restore Another Backup", systemImage: "arrow.uturn.backward")
                }
            } header: {
                Label("Restore Complete", systemImage: "checkmark.circle")
            } footer: {
                switch presentation.credentials {
                case .restored:
                    Text("API keys from the backup were restored; keys already on this device were kept. Accounts signed in with OAuth may need to sign in again.")
                case .keptExisting:
                    Text("Keys already on this device were kept.")
                case .missing:
                    Text("This backup has no API keys. Enter them again in AI connection.")
                case nil:
                    EmptyView()
                }
            }
            .listRowBackground(SenkoColor.surface)
            ForEach(Array(presentation.leftOut.enumerated()), id: \.offset) { _, item in
                Section {
                    BackupNotice(text: item.summary, tone: item.names.isEmpty ? .info : .warning)
                    if !item.names.isEmpty { RestoreLeftOutNames(names: item.names) }
                }
                .listRowBackground(SenkoColor.surface)
            }
        }
    }

    // MARK: Text

    private func headline(_ manifest: BackupManifest) -> String {
        let categories = manifest.knownCategories
        let items = categories.reduce(0) { $0 + (manifest.stat($1)?.entries ?? 0) }
        return [BackupFormatting.bytes(manifest.totalCategoryBytes),
                String(format: AppLocalized("%lld categories"), Int64(categories.count)),
                String(format: AppLocalized("%lld items"), Int64(items))].joined(separator: " · ")
    }

    private func fileContentsNote(_ manifest: BackupManifest) -> String? {
        guard let cap = manifest.limits.maxFileBytes else { return nil }
        if cap == 0 { return String(format: AppLocalized("Not included (%lld files listed)"), Int64(manifest.limits.skippedFiles)) }
        guard manifest.limits.skippedFiles > 0 else { return nil }
        return String(format: AppLocalized("Excluded by size limit: %lld"), Int64(manifest.limits.skippedFiles))
    }

    private func detail(for category: BackupCategory, manifest: BackupManifest) -> String {
        guard let stat = manifest.stat(category) else { return "" }
        let size = BackupFormatting.bytes(stat.bytes)
        switch category {
        case .chats:
            return [String(format: AppLocalized("%lld messages"), Int64(stat.messages ?? stat.entries)),
                    String(format: AppLocalized("%lld files"), Int64(stat.files ?? 0)), size].joined(separator: " · ")
        case .skills:
            return [String(format: AppLocalized("%lld skills"), Int64(stat.entries)),
                    String(format: AppLocalized("%lld files"), Int64(stat.files ?? 0)), size].joined(separator: " · ")
        case .mcpServers:
            return [String(format: AppLocalized("%lld servers"), Int64(stat.entries)), size].joined(separator: " · ")
        case .providers:
            var parts = [String(format: AppLocalized("%lld providers"), Int64(stat.entries))]
            if let rules = stat.thinkingRules, rules > 0 { parts.append(String(format: AppLocalized("%lld thinking rules"), Int64(rules))) }
            parts.append(size)
            return parts.joined(separator: " · ")
        default:
            return [String(format: AppLocalized("%lld items"), Int64(stat.entries)), size].joined(separator: " · ")
        }
    }
}

/// The names a restore left out, in a box of its own that scrolls, so a long
/// list does not push the rest of the summary away. Names only, never values;
/// always left to right (they are identifiers, shown with their codes).
struct RestoreLeftOutNames: View {
    let names: [String]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 6) {
                ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                    Text(verbatim: name)
                        .senkoType(.body).monospaced()
                        .foregroundStyle(SenkoColor.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(maxHeight: 180)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityIdentifier("restore.leftOutNames")
    }
}
