import Foundation

enum MemoryWriteRevoker {
    /// What the search found, before anything is written.
    struct Plan: Sendable {
        struct Candidate: Sendable {
            let name: String
            let searched: String
            let changed: String?
        }

        let target: String
        let candidates: [Candidate]
    }

    /// Removes the entry a `memory_write` added. The daily logs' other writers
    /// (`memory_write`, the memory inspector, Settings and sync) each read and
    /// write in one main-actor step, so the search runs off the main thread and
    /// the write joins them on the main actor: there the file is read again, and
    /// a file that changed since the search is searched afresh. A newer entry
    /// therefore stays, and a removed one can't come back.
    static func revoke(writtenContent: String,
                       root: URL = AIChatViewModel.senkoMemoryPersistentDir) async -> String {
        let files = MemoryInspectorFiles(root: root)
        let plan = await Task.detached(priority: .userInitiated) {
            plan(writtenContent: writtenContent, files: files)
        }.value
        return await MainActor.run { commit(plan, files: files) }
    }

    static func plan(writtenContent: String, files: MemoryInspectorFiles) -> Plan {
        let target = writtenContent.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidates = [files.name(daysAgo: 0), files.name(daysAgo: 1)].map { name in
            let text = files.read(name)
            return Plan.Candidate(name: name, searched: text,
                                  changed: MemoryInspectorFiles.replacing(text, target: target, replacement: nil))
        }
        return Plan(target: target, candidates: candidates)
    }

    /// One synchronous main-actor step, like every other writer of these files.
    @MainActor
    static func commit(_ plan: Plan, files: MemoryInspectorFiles,
                       didChange: @MainActor (_ day: String) -> Void = announce(day:)) -> String {
        guard !plan.target.isEmpty else { return MemoryInspectorFiles.Failure.empty.localizedDescription }
        for candidate in plan.candidates {
            guard let current = try? files.readForUpdate(candidate.name) else { continue }
            let changed = current == candidate.searched
                ? candidate.changed
                : MemoryInspectorFiles.replacing(current, target: plan.target, replacement: nil)
            guard let changed else { continue }
            do {
                try files.save(candidate.name, text: changed)
            } catch {
                return AppLocalized("Error writing file: \(error.localizedDescription)")
            }
            didChange((candidate.name as NSString).deletingPathExtension)
            return AppLocalized("Removed from \(candidate.name)")
        }
        return MemoryInspectorFiles.Failure.missing.localizedDescription
    }

    /// What `memory_write` does after a write: sync learns which day changed
    /// (so the entry isn't fetched back), and open memory views reload.
    @MainActor
    static func announce(day: String) {
        Task { await ChatStore.shared.markDirty(recordType: "MemoryDailyV2", recordId: day) }
        NotificationCenter.default.post(name: .memoryFilesDidChange, object: nil)
    }

    static func writtenContent(fromToolInputArgs argsJson: String?) -> String? {
        guard let data = argsJson?.data(using: .utf8),
              let fields = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let content = fields["content"] as? String,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return content
    }
}
