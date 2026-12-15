import Foundation
import Combine

/// Installed skills: folders under the App Group `SenkoFileProvider/skills/`
/// (the guest sees them at `/var/senko/skills/<id>/`), with their bookkeeping
/// in `skills.db`. A user's `SKILL.md` is never rewritten to hold Senko's own
/// metadata; the one exception is rename, which updates its `name:` line.
@MainActor
final class SkillStore: ObservableObject {
    static let shared = SkillStore()

    enum UsageFrequency { case never, low, regular, high }

    enum UpdateResult {
        case success
        case partialSuccess(String)
    }

    enum Failure: LocalizedError {
        case invalidGitHubURL
        case downloadFailed(Int)
        case invalidContent
        case noSkillDocument
        case unreadableArchive
        case skillNotFound
        case invalidPath
        case skillChanged

        var errorDescription: String? {
            switch self {
            case .invalidGitHubURL: return AppLocalized("That isn't a GitHub link to a skill.")
            case .downloadFailed(let status): return AppLocalized("The download failed (HTTP \(status)).")
            case .invalidContent: return AppLocalized("The skill file is empty or isn't text.")
            case .noSkillDocument: return AppLocalized("The archive has no SKILL.md.")
            case .unreadableArchive: return AppLocalized("The archive couldn't be read.")
            case .skillNotFound: return AppLocalized("Skill not found.")
            case .invalidPath: return AppLocalized("That file path isn't allowed.")
            case .skillChanged: return AppLocalized("The skill changed or was deleted during the update. Nothing was changed.")
            }
        }
    }

    @Published private(set) var skills: [Skill] = []
    /// Bumped on every per-session override change so session views refresh.
    @Published private(set) var sessionOverrideVersion = 0

    /// Skills the user manages (Senko-managed ones are hidden).
    var userSkills: [Skill] { skills.filter { !Self.isSenkoManaged($0.id) } }

    let downloads = SkillDownloadLifecycle()
    var downloader = SkillGitHubDownloader()

    private let db = StoresDatabase.shared
    private let files = FileManager.default
    private let log = AppLogger(category: "Skills")

    // MARK: - Constants and pure rules

    nonisolated static let defaultSkillName = SkillDocument.defaultName
    nonisolated static let documentName = "SKILL.md"
    nonisolated static let managedSkillIds: Set<String> = ["typesafe-ai"]
    nonisolated static let bundleMigrationKey = "skillStore.didMigrateBundleSync"
    nonisolated static let bundledCreatorId = "skill-creator"
    nonisolated static let bundledCreatorVersion = "2.1.0"
    nonisolated static let promptLimit = 20
    nonisolated static let descriptionLimit = 200
    nonisolated static let stabilityWindow: TimeInterval = 60

    private nonisolated static let excludedDirectoryNames: Set<String> = [
        ".venv", "venv", "__pycache__", ".mypy_cache", ".pytest_cache", ".ruff_cache", "node_modules", ".npm",
        "bower_components", ".git", ".svn", ".hg", ".tox", ".nox", "eggs", ".build", "build", "dist",
        "DerivedData", ".gradle", ".idea", ".vscode", "vendor", "Pods", "Carthage",
    ]

    /// Skills Senko installs and removes itself; hidden, never synced or backed up.
    nonisolated static func isSenkoManaged(_ id: String) -> Bool { managedSkillIds.contains(id) }

    /// Tool and build directories left out of the sync archive and change scans.
    nonisolated static func isExcludedDir(_ name: String) -> Bool {
        excludedDirectoryNames.contains(name) || name.hasSuffix(".egg-info")
    }

    nonisolated static func parse(skillMD text: String) -> SkillDocument { SkillDocument.parse(text) }
    nonisolated static func slugify(_ name: String) -> String { SkillDocument.slug(name) }
    nonisolated static func nameFromURL(_ link: String) -> String { SkillDocument.name(fromURL: link) }

    /// Dotted version comparison by numeric component, so `2.10.0` > `2.9.0`.
    /// Non-numeric components compare as text.
    nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let a = lhs.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "+" }).map(String.init)
        let b = rhs.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "+" }).map(String.init)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : "0"
            let y = index < b.count ? b[index] : "0"
            if let i = Int(x), let j = Int(y) {
                if i != j { return i < j ? .orderedAscending : .orderedDescending }
            } else if x != y {
                return x < y ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }

    /// The skill id a guest path names, for `/var/senko/skills/<id>/…SKILL.md`
    /// when that skill exists on disk.
    nonisolated func skillIdFromPath(_ path: String) -> String? {
        let prefix = SenkoPaths.Guest.skills + "/"
        guard path.hasPrefix(prefix), path.hasSuffix(Self.documentName) else { return nil }
        guard let id = path.dropFirst(prefix.count).split(separator: "/").first.map(String.init),
              !id.isEmpty, id != ".", id != ".." else { return nil }
        let document = SenkoPaths.skills.appendingPathComponent(id, isDirectory: true)
            .appendingPathComponent(Self.documentName)
        return FileManager.default.fileExists(atPath: document.path) ? id : nil
    }

    // MARK: - Lifecycle

    private init() {
        try? files.createDirectory(at: SenkoPaths.skills, withIntermediateDirectories: true)
        reload()
        installBundledCreatorIfNeeded()
        migrateBundleSyncIfNeeded()
    }

    func skillDirectoryURL(for id: String) -> URL {
        SenkoPaths.skills.appendingPathComponent(id, isDirectory: true)
    }

    private func documentURL(_ id: String) -> URL {
        skillDirectoryURL(for: id).appendingPathComponent(Self.documentName)
    }

    /// The body goes into the system prompt and the guest can write the skills
    /// folder: a SKILL.md link reads as no document.
    private func readDocument(_ id: String) -> String? {
        // A skill folder that is a link is not a skill: O_NOFOLLOW guards only the last name.
        guard !GuestFolderFile.isLink(skillDirectoryURL(for: id)) else { return nil }
        return GuestFolderFile.text(at: documentURL(id))
    }

    /// Re-reads every row and folder. Rows whose `SKILL.md` is missing stay in
    /// the database but are not shown (their files may not have arrived yet);
    /// folders without a row are registered as session-created skills.
    func reload() {
        var loaded: [Skill] = []
        var known = Set<String>()
        for var row in fetchRows() {
            known.insert(row.id)
            guard let text = readDocument(row.id) else { continue }
            let document = SkillDocument.parse(text)
            var repaired = false
            if row.name == Self.defaultSkillName && document.name != Self.defaultSkillName {
                row.name = document.name
                repaired = true
            }
            if ["", "|", ">"].contains(row.description) && !document.description.isEmpty {
                row.description = document.description
                repaired = true
            }
            if repaired {
                db.execute("UPDATE skills SET name = ?, description = ? WHERE id = ?",
                           [.text(row.name), .text(row.description), .text(row.id)])
            }
            loaded.append(row.skill(body: document.body))
        }
        let folders = (try? files.contentsOfDirectory(atPath: SenkoPaths.skills.path)) ?? []
        for id in folders where !known.contains(id) && !id.hasPrefix(".") && !GuestFolderFile.isLink(skillDirectoryURL(for: id)) {
            if let skill = registerOrphan(id) { loaded.append(skill) }
        }
        publish(loaded)
    }

    private func publish(_ list: [Skill]) {
        skills = list.sorted {
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
        downloads.reconcile(skills)
    }

    /// Re-reads one skill into the published list.
    private func refresh(_ id: String) {
        var list = skills.filter { $0.id != id }
        if let row = fetchRow(id), let text = readDocument(id) {
            list.append(row.skill(body: SkillDocument.parse(text).body))
        }
        publish(list)
    }

    private func registerOrphan(_ id: String) -> Skill? {
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: skillDirectoryURL(for: id).path, isDirectory: &isDirectory), isDirectory.boolValue,
              let text = readDocument(id), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let document = SkillDocument.parse(text)
        let now = Date().timeIntervalSince1970
        let row = Row(id: id, name: document.name, description: document.description, version: document.version,
                      source: SkillImportSource.session.dbValue, isEnabled: true, installedAt: now, updatedAt: now, useCount: 0)
        upsert(row)
        markDirty(id)
        return row.skill(body: document.body)
    }

    /// Registers a folder the scanner found with no row. True when it did.
    @discardableResult
    func reconcileOrphanSkill(id: String) -> Bool {
        guard fetchRow(id) == nil, let skill = registerOrphan(id) else { return false }
        publish(skills.filter { $0.id != id } + [skill])
        return true
    }

    // MARK: - Import

    /// Installs a `SKILL.md` from text. The id is the slug of its name (for a
    /// nameless URL import, of a name taken from the link). Re-importing keeps
    /// the enabled state, install date and usage.
    @discardableResult
    func importSkill(content: String, source: SkillImportSource = .file) throws -> Skill {
        let document = named(SkillDocument.parse(content), source: source)
        let id = identifier(for: document.name)
        let existing = fetchRow(id)
        let changedFile = try writeDocument(content, id: id)
        let changedMetadata = existing.map {
            $0.name != document.name || $0.description != document.description
                || $0.version != document.version || $0.source != source.dbValue
        } ?? true
        let now = Date().timeIntervalSince1970
        upsert(Row(id: id, name: document.name, description: document.description, version: document.version,
                   source: source.dbValue, isEnabled: existing?.isEnabled ?? true,
                   installedAt: existing?.installedAt ?? now,
                   updatedAt: changedFile || changedMetadata ? now : existing?.updatedAt ?? now,
                   useCount: existing?.useCount ?? 0))
        if changedFile || existing == nil { markDirty(id) }
        refresh(id)
        return skills.first { $0.id == id }
            ?? Skill(id: id, name: document.name, description: document.description, version: document.version,
                     importSource: source, body: document.body)
    }

    /// Installs a ZIP: its root `SKILL.md`, or one exactly one folder deep, and
    /// the files beside it. Existing files are overwritten; others are kept.
    @discardableResult
    func importFromArchive(at url: URL) throws -> Skill {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= SkillArchive.archiveLimit else { throw Failure.unreadableArchive }
        let entries: [SkillArchive.Entry]
        do { entries = try SkillArchive.decode(try Data(contentsOf: url)) } catch { throw Failure.unreadableArchive }

        let prefix: String
        if entries.contains(where: { $0.name == Self.documentName }) {
            prefix = ""
        } else if let nested = entries.first(where: {
            let parts = $0.name.split(separator: "/", omittingEmptySubsequences: false)
            return parts.count == 2 && !parts[0].isEmpty && parts[1] == Self.documentName
        }) {
            prefix = String(nested.name.dropLast(Self.documentName.count))
        } else {
            throw Failure.noSkillDocument
        }
        guard let entry = entries.first(where: { $0.name == prefix + Self.documentName }),
              let text = String(data: entry.data, encoding: .utf8) else { throw Failure.invalidContent }

        let skill = try importSkill(content: text, source: .file)
        let root = skillDirectoryURL(for: skill.id)
        var written = 0
        for item in entries where !item.isDirectory && item.name.hasPrefix(prefix) {
            let relative = String(item.name.dropFirst(prefix.count))
            guard !relative.isEmpty, relative != Self.documentName, !relative.hasPrefix(".") else { continue }
            let target = try contained(relative, in: root)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Replaces a link at the name instead of writing through it.
            try GuestFolderFile.write(item.data, to: target)
            written += 1
        }
        if written > 0 {
            touch(skill.id)
            markDirty(skill.id)
        }
        return skills.first { $0.id == skill.id } ?? skill
    }

    /// Fetches a GitHub `SKILL.md`, installs it, then fetches the files beside
    /// it in the background (that task outlives the sheet that started it).
    @discardableResult
    func importFromGitHub(urlString: String) async throws -> Skill {
        guard let source = SkillGitHubSource(urlString) else { throw Failure.invalidGitHubURL }
        let text = try await fetchDocument(source)
        let skill = try importSkill(content: text, source: .url(urlString))
        let request = downloads.begin(skill)
        Task(priority: .utility) { [weak self] in
            _ = await self?.downloadSiblings(source, request: request)
        }
        return skill
    }

    /// Refreshes a URL-imported skill from its link, files included.
    func updateFromURL(_ id: String) async throws -> UpdateResult {
        guard let skill = skills.first(where: { $0.id == id }), let link = skill.sourceURL,
              let source = SkillGitHubSource(link) else { throw Failure.invalidGitHubURL }
        // Own the skill across the network wait: a delete or any other change
        // in the meantime revokes the request, and nothing is written back.
        let request = downloads.begin(skill)
        defer { downloads.finish(request) }
        let text = try await fetchDocument(source)
        guard downloads.isCurrent(request) else { throw Failure.skillChanged }
        downloads.finish(request)
        let updated = try importSkill(content: text, source: .url(link))
        let outcome = await downloadSiblings(source, request: downloads.begin(updated))
        if outcome.isComplete { return .success }
        return .partialSuccess(outcome.reason
            ?? AppLocalized("\(outcome.filesFailed) files couldn't be downloaded."))
    }

    private func fetchDocument(_ source: SkillGitHubSource) async throws -> String {
        let data: Data
        do {
            data = try await downloader.document(source)
        } catch SkillGitHubDownloader.Failure.http(let status, _) {
            throw Failure.downloadFailed(status)
        } catch SkillGitHubDownloader.Failure.nonHTTP {
            throw Failure.invalidContent
        }
        guard let text = String(data: data, encoding: .utf8),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.invalidContent }
        return text
    }

    private func downloadSiblings(_ source: SkillGitHubSource,
                                  request: SkillDownloadLifecycle.Request) async -> SkillGitHubDownloader.Outcome {
        let id = request.skill.id
        let lifecycle = downloads
        let outcome = await downloader.siblings(source, destination: skillDirectoryURL(for: id),
                                                isCurrent: { lifecycle.isCurrent(request) })
        if lifecycle.isCurrent(request) {
            lifecycle.finish(request)
            touch(id)
            markDirty(id)
        }
        if !outcome.isComplete {
            log.warning("[Skills] sibling download for \(id): written=\(outcome.filesWritten) failed=\(outcome.filesFailed) \(outcome.reason ?? "")")
        }
        return outcome
    }

    // MARK: - Edits

    /// Replaces `SKILL.md` and the metadata read from it.
    func updateSkillContent(_ id: String, newContent: String) throws {
        guard fetchRow(id) != nil else { return }
        guard !GuestFolderFile.isLink(skillDirectoryURL(for: id)) else { throw Failure.invalidPath }
        try GuestFolderFile.write(Data(newContent.utf8), to: documentURL(id))
        let document = SkillDocument.parse(newContent)
        db.execute("UPDATE skills SET name = ?, description = ?, version = ?, updated_at = ? WHERE id = ?",
                   [.text(document.name), .text(document.description), .text(document.version),
                    .real(Date().timeIntervalSince1970), .text(id)])
        markDirty(id)
        refresh(id)
    }

    /// Writes any file of a skill by its path inside the skill folder.
    func writeSkillFile(_ id: String, relativePath: String, content: String) throws {
        let relative = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if relative == Self.documentName {
            try updateSkillContent(id, newContent: content)
            return
        }
        guard fetchRow(id) != nil else { throw Failure.skillNotFound }
        let target = try contained(relative, in: skillDirectoryURL(for: id))
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try GuestFolderFile.write(Data(content.utf8), to: target)
        touch(id)
        markDirty(id)
    }

    func readSkillContent(_ id: String) -> String? { readDocument(id) }

    func readSkillFile(_ id: String, relativePath: String) -> String? {
        guard let target = try? contained(relativePath, in: skillDirectoryURL(for: id)) else { return nil }
        return GuestFolderFile.text(at: target)
    }

    /// `SKILL.md` first, then every other regular, visible file, sorted.
    func listSkillFiles(_ id: String) -> [String] {
        [Self.documentName] + Self.visibleFiles(in: skillDirectoryURL(for: id), skipExcluded: false)
            .filter { $0 != Self.documentName }.sorted()
    }

    /// Renames the skill. Its id and folder stay; the `name:` lines of its
    /// `SKILL.md` are rewritten when the document says something else.
    func renameSkill(_ id: String, newName: String) {
        guard fetchRow(id) != nil else { return }
        db.execute("UPDATE skills SET name = ?, updated_at = ? WHERE id = ?",
                   [.text(newName), .real(Date().timeIntervalSince1970), .text(id)])
        if let text = readDocument(id), SkillDocument.parse(text).name != newName,
           let pattern = try? NSRegularExpression(pattern: "^name:.*$", options: .anchorsMatchLines) {
            let renamed = pattern.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text),
                withTemplate: NSRegularExpression.escapedTemplate(for: "name: \(newName)"))
            if !GuestFolderFile.isLink(skillDirectoryURL(for: id)) {
                try? GuestFolderFile.write(Data(renamed.utf8), to: documentURL(id))
            }
        }
        markDirty(id)
        refresh(id)
    }

    /// Re-reads one skill's `SKILL.md`. A document that no longer parses keeps
    /// the stored name, description and version, but its body still refreshes.
    func rescanFromDisk(_ id: String) {
        guard var row = fetchRow(id), let text = readDocument(id) else { return }
        let document = SkillDocument.parse(text)
        var changed = skills.first { $0.id == id }?.body != document.body
        if !document.isUnusable,
           row.name != document.name || row.description != document.description || row.version != document.version {
            row.name = document.name
            row.description = document.description
            row.version = document.version
            changed = true
        }
        if changed {
            db.execute("UPDATE skills SET name = ?, description = ?, version = ?, updated_at = ? WHERE id = ?",
                       [.text(row.name), .text(row.description), .text(row.version),
                        .real(Date().timeIntervalSince1970), .text(id)])
            markDirty(id)
        }
        refresh(id)
    }

    /// The global switch. It syncs, so it marks the skill dirty.
    func setEnabled(_ id: String, enabled: Bool) {
        db.execute("UPDATE skills SET is_enabled = ? WHERE id = ?", [.integer(enabled ? 1 : 0), .text(id)])
        markDirty(id)
        refresh(id)
    }

    func deleteSkill(_ id: String) {
        removeLocally(id)
        markDirty(id, operation: "delete")
    }

    /// A delete that came from sync: the same removal, nothing queued back.
    func applyRemoteDeletion(id: String) {
        guard fetchRow(id) != nil || skills.contains(where: { $0.id == id })
                || files.fileExists(atPath: skillDirectoryURL(for: id).path) else { return }
        removeLocally(id)
    }

    func forceMarkDirty(_ id: String) {
        guard fetchRow(id) != nil else { return }
        markDirty(id)
    }

    private func removeLocally(_ id: String) {
        db.execute("DELETE FROM skills WHERE id = ?", [.text(id)])
        db.execute("DELETE FROM session_skill_overrides WHERE skill_id = ?", [.text(id)])
        try? files.removeItem(at: skillDirectoryURL(for: id))
        publish(skills.filter { $0.id != id })
    }

    // MARK: - Usage

    /// Counts one read of a skill's `SKILL.md` by the agent. Counts are
    /// rescaled to 0–100 once any passes 1000.
    func recordSkillUse(_ id: String) {
        guard fetchRow(id) != nil else { return }
        db.execute("UPDATE skills SET use_count = use_count + 1 WHERE id = ?", [.text(id)])
        let highest = db.query("SELECT MAX(use_count) FROM skills").first?.real(0) ?? 0
        if highest > 1000 {
            db.execute("UPDATE skills SET use_count = use_count * 100.0 / ?", [.real(highest)])
        }
        let counts = Dictionary(db.query("SELECT id, use_count FROM skills").map { ($0.text(0) ?? "", $0.real(1)) },
                                uniquingKeysWith: { first, _ in first })
        skills = skills.map { var s = $0; s.useCount = counts[s.id] ?? s.useCount; return s }
    }

    func usageFrequency(for id: String) -> UsageFrequency {
        let highest = skills.map(\.useCount).max() ?? 0
        guard highest > 0, let count = skills.first(where: { $0.id == id })?.useCount, count > 0 else { return .never }
        let relative = count / highest * 100
        if relative < 20 { return .low }
        if relative < 60 { return .regular }
        return .high
    }

    // MARK: - Sessions

    /// Senko-managed skills follow the session's provider; others use the
    /// session override, else their global switch.
    func isEnabledForSession(_ id: String, sessionId: String) -> Bool {
        if Self.isSenkoManaged(id) {
            return skills.contains { $0.id == id } && ProviderConfigStore.shared.usesSenko(sessionId: sessionId)
        }
        if let stored = db.query("SELECT is_enabled FROM session_skill_overrides WHERE session_id = ? AND skill_id = ?",
                                 [.text(sessionId), .text(id)]).first {
            return stored.integer(0) != 0
        }
        return skills.first { $0.id == id }?.isEnabled ?? false
    }

    /// Stores only differences: a value equal to the global switch clears the override.
    func setSessionOverride(skillId: String, sessionId: String, enabled: Bool) {
        let global = skills.first { $0.id == skillId }?.isEnabled ?? fetchRow(skillId)?.isEnabled ?? true
        if enabled == global {
            db.execute("DELETE FROM session_skill_overrides WHERE session_id = ? AND skill_id = ?",
                       [.text(sessionId), .text(skillId)])
        } else {
            db.execute("INSERT OR REPLACE INTO session_skill_overrides (session_id, skill_id, is_enabled) VALUES (?, ?, ?)",
                       [.text(sessionId), .text(skillId), .integer(enabled ? 1 : 0)])
        }
        sessionOverrideVersion += 1
    }

    // MARK: - Prompt

    /// The skills block for a session's system prompt, or nil when none is enabled.
    func skillPromptFragment(for sessionId: String) -> String? {
        let enabled = skills.filter { isEnabledForSession($0.id, sessionId: sessionId) }
        guard !enabled.isEmpty else { return nil }
        let shown = Self.promptSelection(enabled, now: Date())
        var text = "## Skills\n"
        text += "Each skill is a folder at /var/senko/skills/<name>/SKILL.md holding instructions for a kind of task. "
        text += "Before you use a skill, read its SKILL.md with file_read and follow it.\n\n"
        text += "<available_skills>\n"
        for skill in shown {
            var description = skill.description
            if description.count > Self.descriptionLimit {
                description = String(description.prefix(Self.descriptionLimit)) + "…"
            }
            text += "<skill>\n"
            text += "<name>\(Self.xmlEscaped(skill.name))</name>\n"
            text += "<description>\(Self.xmlEscaped(description))</description>\n"
            text += "<path>\(SenkoPaths.Guest.skills)/\(Self.xmlEscaped(skill.id))/\(Self.documentName)</path>\n"
            text += "</skill>\n"
        }
        text += "</available_skills>"
        let shownIds = Set(shown.map(\.id))
        let omitted = enabled.filter { !shownIds.contains($0.id) }.sorted { $0.updatedAt > $1.updatedAt }
        if !omitted.isEmpty {
            let names = omitted.prefix(max(0, 100 - shown.count)).map(\.name)
            text += "\n\n\(omitted.count) more enabled skills are not listed"
            if !names.isEmpty { text += ": " + names.joined(separator: ", ") }
            text += ". List or grep \(SenkoPaths.Guest.skills) to find them."
        }
        return text
    }

    /// At most 20 skills: all of them newest first when they fit; otherwise
    /// every bundled skill, up to ten edited this week, then the most used.
    nonisolated static func promptSelection(_ skills: [Skill], now: Date) -> [Skill] {
        let newestFirst = skills.sorted { $0.updatedAt > $1.updatedAt }
        guard skills.count > promptLimit else { return newestFirst }
        var chosen = newestFirst.filter { $0.importSource == .bundled }
        var ids = Set(chosen.map(\.id))
        let recent = newestFirst.filter { !ids.contains($0.id) && now.timeIntervalSince($0.updatedAt) <= 7 * 86_400 }.prefix(10)
        chosen += recent
        ids.formUnion(recent.map(\.id))
        for skill in newestFirst.filter({ !ids.contains($0.id) }).sorted(by: { $0.useCount > $1.useCount })
        where chosen.count < promptLimit {
            chosen.append(skill)
        }
        return chosen
    }

    nonisolated static func xmlEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    // MARK: - Sync

    /// Applies a skill from a backup (no archive). True when it was written.
    @discardableResult
    func importSkillFromSync(skillId: String, content: String, source: SkillImportSource, isEnabled: Bool,
                             installedAt: Date, updatedAt: Date) -> Bool {
        applyInbound(skillId: skillId, content: content, zipData: nil, source: source, isEnabled: isEnabled,
                     installedAt: installedAt, updatedAt: updatedAt)
    }

    /// Applies an inbound `SkillV2` record. When an archive comes with it, the
    /// archive is the truth for the skill's other files.
    @discardableResult
    func importSkillFromSyncWithAsset(skillId: String, content: String, zipData: Data?, source: SkillImportSource,
                                      isEnabled: Bool, installedAt: Date, updatedAt: Date) -> Bool {
        applyInbound(skillId: skillId, content: content, zipData: zipData, source: source, isEnabled: isEnabled,
                     installedAt: installedAt, updatedAt: updatedAt)
    }

    private func applyInbound(skillId: String, content: String, zipData: Data?, source: SkillImportSource,
                              isEnabled: Bool, installedAt: Date, updatedAt: Date) -> Bool {
        let local = fetchRow(skillId)
        let remoteClock = updatedAt.timeIntervalSince1970
        if local != nil && !isStable(skillId) { return false }
        if let local, abs(local.updatedAt - remoteClock) <= 1, readDocument(skillId) == content { return false }
        var bundle: [SkillArchive.Entry]?
        if let zipData {
            // A sync archive always holds at least SKILL.md. One with no files
            // is as untrustworthy as an undecodable one: pruning to it would
            // wipe the skill's files, so keep local.
            guard let entries = try? SkillArchive.decode(zipData), entries.contains(where: { !$0.isDirectory }) else {
                return false
            }
            bundle = entries
        }
        if let local, local.updatedAt > remoteClock + 5 { return false }

        let document = named(SkillDocument.parse(content), source: source)
        let duplicate = identifier(for: document.name)
        if duplicate != skillId, fetchRow(duplicate) != nil { removeLocally(duplicate) }
        do { _ = try writeDocument(content, id: skillId) } catch {
            log.warning("[Skills] inbound \(skillId): could not write SKILL.md: \(error.localizedDescription)")
            return false
        }
        // The packaged document's version wins; without one, keep what we had.
        upsert(Row(id: skillId, name: document.name, description: document.description,
                   version: document.declaresVersion ? document.version : local?.version ?? document.version,
                   source: source.dbValue, isEnabled: local?.isEnabled ?? isEnabled,
                   installedAt: local?.installedAt ?? installedAt.timeIntervalSince1970,
                   updatedAt: remoteClock, useCount: local?.useCount ?? 0))
        if let bundle { replaceBundledFiles(of: skillId, with: bundle) }
        refresh(skillId)
        return true
    }

    /// Makes the skill's other files match the archive: files it lacks are
    /// removed (tool directories are left alone), then every entry is written.
    private func replaceBundledFiles(of id: String, with entries: [SkillArchive.Entry]) {
        let root = skillDirectoryURL(for: id)
        let incoming = Set(entries.filter { !$0.isDirectory }.map(\.name))
        for relative in Self.visibleFiles(in: root, skipExcluded: true)
        where relative != Self.documentName && !incoming.contains(relative) {
            try? files.removeItem(at: root.appendingPathComponent(relative))
        }
        for entry in entries where !entry.isDirectory && entry.name != Self.documentName && !entry.name.hasPrefix(".") {
            guard let target = try? contained(entry.name, in: root) else { continue }
            try? files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? GuestFolderFile.write(entry.data, to: target)
        }
    }

    /// The skill folder as a stored ZIP for upload, `SKILL.md` first.
    func buildSkillZipData(_ id: String) -> Data? {
        let root = skillDirectoryURL(for: id)
        // A linked skill folder would export whatever it points at.
        guard !GuestFolderFile.isLink(root) else { return nil }
        let paths = Self.visibleFiles(in: root, skipExcluded: true).sorted {
            if $0 == Self.documentName { return $1 != Self.documentName }
            if $1 == Self.documentName { return false }
            return $0 < $1
        }
        guard !paths.isEmpty else { return nil }
        var contents: [(relativePath: String, data: Data)] = []
        for path in paths {
            guard let data = GuestFolderFile.data(at: root.appendingPathComponent(path)) else { continue }
            contents.append((path, data))
        }
        guard !contents.isEmpty else { return nil }
        return try? SkillArchive.encode(files: contents)
    }

    /// After shell activity: reload, then queue what appeared, vanished, or
    /// has files newer than its stored clock.
    func rescanAndMarkChangedSkillsDirty() {
        let before = Dictionary(skills.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: { first, _ in first })
        reload()
        let after = Set(skills.map(\.id))
        for id in after where before[id] == nil { markDirty(id) }
        for id in before.keys where !after.contains(id) { markDirty(id, operation: "delete") }
        var bumped: [String] = []
        for skill in skills where before[skill.id] != nil {
            guard let latest = latestModification(skill.id),
                  latest.timeIntervalSince1970 > skill.updatedAt.timeIntervalSince1970 + 1 else { continue }
            db.execute("UPDATE skills SET updated_at = ? WHERE id = ?", [.real(latest.timeIntervalSince1970), .text(skill.id)])
            markDirty(skill.id)
            bumped.append(skill.id)
        }
        bumped.forEach(refresh)
    }

    /// No file was modified in the last minute (the user isn't mid-edit).
    private func isStable(_ id: String) -> Bool {
        guard let latest = latestModification(id) else { return true }
        return Date().timeIntervalSince(latest) >= Self.stabilityWindow
    }

    private func latestModification(_ id: String) -> Date? {
        let root = skillDirectoryURL(for: id)
        return Self.visibleFiles(in: root, skipExcluded: true).compactMap {
            (try? files.attributesOfItem(atPath: root.appendingPathComponent($0).path))?[.modificationDate] as? Date
        }.max()
    }

    // MARK: - Senko-managed and bundled skills

    /// Installs (or refreshes) a managed skill from the app bundle. Local only.
    func installSenkoManagedSkill(path: String) {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent(path),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            log.warning("[Skills] managed skill missing from bundle: \(path)")
            return
        }
        installQuietly(text, source: .bundled)
    }

    func removeSenkoManagedSkill(_ id: String) {
        guard Self.isSenkoManaged(id) else { return }
        removeLocally(id)
    }

    /// Writes and registers a skill without queueing sync.
    private func installQuietly(_ text: String, source: SkillImportSource) {
        let document = SkillDocument.parse(text)
        let id = identifier(for: document.name)
        let existing = fetchRow(id)
        guard let changed = try? writeDocument(text, id: id) else { return }
        guard changed || existing == nil || existing?.version != document.version || existing?.source != source.dbValue else { return }
        let now = Date().timeIntervalSince1970
        upsert(Row(id: id, name: document.name, description: document.description, version: document.version,
                   source: source.dbValue, isEnabled: existing?.isEnabled ?? true,
                   installedAt: existing?.installedAt ?? now, updatedAt: now, useCount: existing?.useCount ?? 0))
        refresh(id)
    }

    private func installBundledCreatorIfNeeded() {
        if let row = fetchRow(Self.bundledCreatorId), readDocument(Self.bundledCreatorId) != nil,
           Self.compareVersions(row.version, Self.bundledCreatorVersion) != .orderedAscending {
            return
        }
        installQuietly(Self.creatorDocument, source: .bundled)
    }

    /// One time: queue every skill that has files besides `SKILL.md`, so its
    /// archive is uploaded.
    private func migrateBundleSyncIfNeeded() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.bundleMigrationKey) else { return }
        for skill in skills
        where Self.visibleFiles(in: skillDirectoryURL(for: skill.id), skipExcluded: true).contains(where: { $0 != Self.documentName }) {
            markDirty(skill.id)
        }
        defaults.set(true, forKey: Self.bundleMigrationKey)
    }

    // MARK: - Helpers

    private func named(_ document: SkillDocument, source: SkillImportSource) -> SkillDocument {
        guard document.name == Self.defaultSkillName, case .url(let link) = source else { return document }
        let derived = SkillDocument.name(fromURL: link)
        var copy = document
        if !derived.isEmpty { copy.name = derived }
        return copy
    }

    private func identifier(for name: String) -> String {
        let slug = SkillDocument.slug(name)
        return slug.isEmpty ? SkillDocument.slug(Self.defaultSkillName) : slug
    }

    /// Writes `SKILL.md` when its bytes differ. True when it wrote.
    private func writeDocument(_ text: String, id: String) throws -> Bool {
        let url = documentURL(id)
        let data = Data(text.utf8)
        guard !GuestFolderFile.isLink(skillDirectoryURL(for: id)) else { throw Failure.invalidPath }
        guard GuestFolderFile.data(at: url) != data else { return false }
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try GuestFolderFile.write(data, to: url)
        return true
    }

    private func touch(_ id: String) {
        db.execute("UPDATE skills SET updated_at = ? WHERE id = ?", [.real(Date().timeIntervalSince1970), .text(id)])
        refresh(id)
    }

    /// A path inside `root`, with its existing parents resolved through symlinks.
    private func contained(_ relative: String, in root: URL) throws -> URL {
        let parts = relative.split(separator: "/").map(String.init)
        guard !parts.isEmpty, !relative.hasPrefix("/"),
              parts.allSatisfy({ $0 != "." && $0 != ".." && !$0.contains("\0") }) else { throw Failure.invalidPath }
        let target = parts.reduce(root) { $0.appendingPathComponent($1) }
        // The skill folder itself must not be a link: the check below resolves through it.
        // A link at the final name is replaced by GuestFolderFile.write, never followed.
        guard !GuestFolderFile.isLink(root) else { throw Failure.invalidPath }
        let base = resolvedExisting(root).pathComponents
        guard resolvedExisting(target.deletingLastPathComponent()).pathComponents.starts(with: base) else {
            throw Failure.invalidPath
        }
        return target
    }

    /// `url` with its deepest existing ancestor resolved through symlinks.
    private func resolvedExisting(_ url: URL) -> URL {
        var existing = url.standardizedFileURL
        var tail: [String] = []
        while !files.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            tail.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return tail.reduce(existing.resolvingSymlinksInPath().standardizedFileURL) { $0.appendingPathComponent($1) }
    }

    /// Relative paths of the regular, visible files under `root`.
    nonisolated static func visibleFiles(in root: URL, skipExcluded: Bool) -> [String] {
        let fm = FileManager.default
        guard let walker = fm.enumerator(atPath: root.path) else { return [] }
        var out: [String] = []
        while let next = walker.nextObject() as? String {
            let name = (next as NSString).lastPathComponent
            let type = walker.fileAttributes?[.type] as? FileAttributeType
            if name.hasPrefix(".") || (skipExcluded && type == .typeDirectory && isExcludedDir(name)) {
                if type == .typeDirectory { walker.skipDescendants() }
                continue
            }
            if type == .typeRegular { out.append(next) }
        }
        return out
    }

    private func markDirty(_ id: String, operation: String = "upsert") {
        guard !Self.isSenkoManaged(id) else { return }
        Task { await ChatStore.shared.markDirty(recordType: "Skill", recordId: id, operation: operation) }
    }

    // MARK: - Rows

    private struct Row {
        var id: String
        var name: String
        var description: String
        var version: String
        var source: String
        var isEnabled: Bool
        var installedAt: Double
        var updatedAt: Double
        var useCount: Double

        func skill(body: String) -> Skill {
            Skill(id: id, name: name, description: description, version: version,
                  importSource: SkillImportSource.fromDB(source), isEnabled: isEnabled,
                  installedAt: Date(timeIntervalSince1970: installedAt),
                  updatedAt: Date(timeIntervalSince1970: updatedAt), body: body, useCount: useCount)
        }
    }

    private static let rowColumns =
        "id, name, description, version, import_source, is_enabled, installed_at, updated_at, use_count"

    private func row(_ r: StoresDatabase.Row) -> Row {
        Row(id: r.text(0) ?? "", name: r.text(1) ?? "", description: r.text(2) ?? "",
            version: r.text(3) ?? SkillDocument.defaultVersion, source: r.text(4) ?? "file",
            isEnabled: r.integer(5) != 0, installedAt: r.real(6), updatedAt: r.real(7), useCount: r.real(8))
    }

    private func fetchRows() -> [Row] {
        db.query("SELECT \(Self.rowColumns) FROM skills").map(row)
    }

    private func fetchRow(_ id: String) -> Row? {
        db.query("SELECT \(Self.rowColumns) FROM skills WHERE id = ?", [.text(id)]).first.map(row)
    }

    /// Insert, or on an id conflict update all but `installed_at` and `use_count`.
    private func upsert(_ row: Row) {
        db.execute("""
            INSERT INTO skills (id, name, description, version, import_source, is_enabled, installed_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name, description = excluded.description,
                version = excluded.version, import_source = excluded.import_source,
                is_enabled = excluded.is_enabled, updated_at = excluded.updated_at
            """,
            [.text(row.id), .text(row.name), .text(row.description), .text(row.version), .text(row.source),
             .integer(row.isEnabled ? 1 : 0), .real(row.installedAt), .real(row.updatedAt)])
    }
}
