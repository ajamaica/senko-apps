import Foundation

/// The work the Restore tab delegates, injectable for tests.
struct RestoreOperations {
    /// Copies the picked file into tmp and returns the copy.
    var copyIn: @Sendable (URL) async throws -> URL
    var inspect: @Sendable (URL) async throws -> BackupManifest
    var restore: @Sendable (URL, BackupImportOptions, @escaping BackupProgressHandler) async throws -> BackupImportReport
    var remove: @Sendable (URL) -> Void

    static let live = RestoreOperations(
        copyIn: { source in
            let target = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString).senkobak")
            let mounted = await MainActor.run { MountedFolderCoordinator.isUnderMount(source) }
            try await Task.detached(priority: .userInitiated) {
                if mounted {
                    let scoped = source.startAccessingSecurityScopedResource()
                    defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                    try MountedFolderCoordinator.ensureDownloaded(source)
                    try MountedFolderCoordinator.copy(from: source, to: target)
                } else {
                    try BackupOpenRouter.copyIn(source, to: target)
                }
            }.value
            return target
        },
        inspect: { url in try await Task.detached(priority: .userInitiated) { try BackupImporter.inspect(url) }.value },
        restore: { url, options, progress in
            try await Task.detached(priority: .userInitiated) {
                try await BackupImporter(packageURL: url, options: options, progress: progress).run()
            }.value
        },
        remove: { url in try? FileManager.default.removeItem(at: url) })
}

/// The Restore tab's state: choosing → opening → ready ⇄ restoring → finished.
@MainActor
final class RestoreSession: ObservableObject {
    enum Phase: Equatable {
        case choosing
        case opening
        case ready
        case restoring
        case finished
    }

    @Published private(set) var phase: Phase = .choosing
    @Published private(set) var fileName: String?
    @Published private(set) var manifest: BackupManifest?
    @Published private(set) var report: BackupImportReport?
    @Published private(set) var progressText = ""
    @Published private(set) var openingStage = 0
    @Published var selected: Set<BackupCategory> = []
    @Published var passphrase = ""
    @Published var errorMessage: String?

    let operations: RestoreOperations
    private(set) var localCopy: URL?
    private var generation = 0
    private var openTask: Task<Void, Never>?
    private var stageTask: Task<Void, Never>?
    private var restoreTask: Task<Void, Never>?

    init(operations: RestoreOperations = .live) {
        self.operations = operations
    }

    // Leaving the screen releases the session; its copy goes with it. A running
    // restore keeps the session alive through its task, so it is never cut short.
    deinit {
        if let localCopy { try? FileManager.default.removeItem(at: localCopy) }
    }

    /// Categories in the package that this build can restore, in restore order.
    var availableCategories: [BackupCategory] { manifest?.knownCategories ?? [] }

    var canStart: Bool {
        phase == .ready && !selected.isEmpty && (manifest?.isEncrypted != true || !passphrase.isEmpty)
    }

    static let openingCaptions = [
        AppLocalized("Reading the backup…"),
        AppLocalized("Expanding…"),
        AppLocalized("Checking contents…"),
        AppLocalized("Almost there…"),
    ]

    // MARK: - Transitions

    /// Opens a picked package: copy, then inspect. A newer pick or Cancel wins
    /// over a stale result, whose copy is deleted.
    func open(_ url: URL) {
        guard phase != .restoring else { return }
        discardCopy()
        generation += 1
        let token = generation
        phase = .opening
        errorMessage = nil
        report = nil
        manifest = nil
        passphrase = ""
        fileName = url.lastPathComponent
        startStageTicker()
        openTask = Task { [operations] in
            do {
                let copy = try await operations.copyIn(url)
                guard token == self.generation else { operations.remove(copy); return }
                self.localCopy = copy
                let manifest = try await operations.inspect(copy)
                guard token == self.generation else { return }
                self.manifest = manifest
                self.selected = Set(manifest.knownCategories)
                self.phase = .ready
            } catch {
                guard token == self.generation else { return }
                self.discardCopy()
                self.errorMessage = error.localizedDescription
                self.phase = .choosing
            }
            self.stageTask?.cancel()
        }
    }

    func cancelOpening() {
        guard phase == .opening else { return }
        generation += 1
        openTask?.cancel()
        stageTask?.cancel()
        discardCopy()
        phase = .choosing
    }

    func chooseAnother() {
        guard phase != .restoring else { return }
        generation += 1
        discardCopy()
        manifest = nil
        report = nil
        fileName = nil
        errorMessage = nil
        passphrase = ""
        phase = .choosing
    }

    func startRestore() {
        guard canStart, let copy = localCopy else { return }
        phase = .restoring
        errorMessage = nil
        progressText = AppLocalized("Opening backup…")
        let options = BackupImportOptions(categories: BackupCategory.restoreOrder.filter(selected.contains),
                                          passphrase: manifest?.isEncrypted == true ? passphrase : nil)
        restoreTask = Task { [operations] in
            do {
                let report = try await operations.restore(copy, options) { line in
                    Task { @MainActor in self.progressText = line.text }
                }
                self.report = report
                self.phase = .finished
                self.passphrase = ""
            } catch {
                // Keep the selection and the copy for a retry.
                self.errorMessage = error.localizedDescription
                self.phase = .ready
            }
        }
    }

    /// Leaving the screen: forget everything unless a restore is running.
    func reset() {
        guard phase != .restoring else { return }
        generation += 1
        openTask?.cancel()
        stageTask?.cancel()
        discardCopy()
        manifest = nil
        report = nil
        fileName = nil
        errorMessage = nil
        passphrase = ""
        phase = .choosing
    }

    private func discardCopy() {
        if let localCopy { operations.remove(localCopy) }
        localCopy = nil
    }

    private func startStageTicker() {
        stageTask?.cancel()
        openingStage = 0
        stageTask = Task {
            for stage in 1..<Self.openingCaptions.count {
                try? await Task.sleep(nanoseconds: 1_400_000_000)
                guard !Task.isCancelled, self.phase == .opening else { return }
                self.openingStage = stage
            }
        }
    }
}

/// What the finished screen says, derived from a report (pure, so it can be tested).
struct RestorePresentation: Equatable {
    struct Fact: Equatable {
        let label: String
        let value: Int
    }

    enum CredentialsNote: Equatable {
        case restored
        case keptExisting
        case missing
    }

    /// Something the restore held back or left out, in plain words, with the
    /// names (never values) of what was left out.
    struct LeftOut: Equatable {
        let summary: String
        let names: [String]
    }

    let facts: [Fact]
    let notices: [String]
    let problems: [String]
    let credentials: CredentialsNote?
    let leftOut: [LeftOut]

    init(report: BackupImportReport, manifest: BackupManifest?) {
        var facts = [Fact(label: AppLocalized("Restored"), value: report.totalImported)]
        if report.totalUpdated > 0 { facts.append(Fact(label: AppLocalized("Updated"), value: report.totalUpdated)) }
        facts.append(Fact(label: AppLocalized("Already up to date"), value: report.totalSkipped))
        if report.totalUnreadable > 0 { facts.append(Fact(label: AppLocalized("Unreadable"), value: report.totalUnreadable)) }
        let keys = report.categories.values.reduce(0) { $0 + $1.credentialsRestored }
        if keys > 0 { facts.append(Fact(label: AppLocalized("API keys restored"), value: keys)) }
        self.facts = facts

        var notices: [String] = []
        var problems: [String] = []
        for category in BackupCategory.restoreOrder {
            guard let entry = report.categories[category] else { continue }
            if let failed = entry.failed {
                problems.append(String(format: AppLocalized("%1$@ could not be restored: %2$@"), category.displayName, failed))
            }
            if entry.sizeSkippedInPackage > 0 {
                notices.append(String(format: AppLocalized("%1$@: %2$lld files were too large and were not in the backup."),
                                      category.displayName, Int64(entry.sizeSkippedInPackage)))
            }
            if entry.notDownloadedInPackage > 0 {
                notices.append(String(format: AppLocalized("%1$@: %2$lld files were not downloaded when the backup was made."),
                                      category.displayName, Int64(entry.notDownloadedInPackage)))
            }
            if entry.missingBlobs > 0 {
                problems.append(String(format: AppLocalized("%1$@: %2$lld files are missing from the backup. The backup is incomplete."),
                                       category.displayName, Int64(entry.missingBlobs)))
            }
        }
        if !report.rolledBack.isEmpty {
            notices.append(String(format: AppLocalized("Rolled back to how they were: %@"),
                                  report.rolledBack.map(\.displayName).joined(separator: ", ")))
        }
        self.notices = notices
        self.problems = problems
        leftOut = Self.leftOut(report)

        if report.categories[.providers] != nil {
            let restored = report.categories[.providers]?.credentialsRestored ?? 0
            let kept = report.categories[.providers]?.credentialsKept ?? 0
            if restored > 0 {
                credentials = .restored
            } else if kept > 0 {
                credentials = .keptExisting
            } else {
                credentials = manifest?.stat(.providers)?.includesCredentials == true ? .keptExisting : .missing
            }
        } else {
            credentials = nil
        }
    }

    /// Connected services waiting for review, those refused, and variables not
    /// restored; nothing from a category the restore rolled back.
    private static func leftOut(_ report: BackupImportReport) -> [LeftOut] {
        func entry(_ category: BackupCategory) -> BackupCategoryReport? {
            report.rolledBack.contains(category) ? nil : report.categories[category]
        }
        var out: [LeftOut] = []
        if let services = entry(.mcpServers) {
            let waiting = services.waitingForReview
            if waiting > 0 {
                out.append(LeftOut(summary: AppLocalized("\(waiting) connected services wait for your review in Settings"), names: []))
            }
            let refused = services.notRestoredNames.count
            if refused > 0 {
                out.append(LeftOut(summary: AppLocalized("\(refused) connected services were not restored"),
                                   names: listed(services.notRestoredNames)))
            }
        }
        if let variables = entry(.environmentVariables), !variables.notRestoredNames.isEmpty {
            let count = variables.notRestoredNames.count
            out.append(LeftOut(summary: AppLocalized("\(count) environment variables were not restored"),
                               names: listed(variables.notRestoredNames)))
        }
        return out
    }

    /// The most names a list shows; a crafted backup can name thousands.
    static let listedNames = 50

    /// The first `listedNames` names as shown, then "and N more" for the rest.
    static func listed(_ names: [String]) -> [String] {
        let shown = names.prefix(listedNames).map(shownName)
        guard names.count > listedNames else { return shown }
        let more = names.count - listedNames
        return shown + [AppLocalized("and \(more) more")]
    }

    /// A name from a backup as the summary shows it: anything that draws as
    /// blank or nothing (spaces other than U+0020, controls, format characters
    /// such as direction marks) as its code, and at most 120 characters, so a
    /// name cannot hide, pad or reorder the list.
    static func shownName(_ name: String) -> String {
        var out = ""
        var count = 0
        for scalar in name.unicodeScalars {
            if count == 120 { return out + "…" }
            if TerminalPrefill.isBlankOrInvisible(scalar) { out += TerminalPrefill.code(scalar) } else { out.unicodeScalars.append(scalar) }
            count += 1
        }
        return out
    }
}
