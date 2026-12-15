import Combine
import Foundation

@MainActor
final class ChatSkillSelection: ObservableObject {
    @Published private(set) var sessionID: String?
    @Published private(set) var resolving = false
    @Published private(set) var revision = 0
    private var pending: [String: Bool] = [:]
    private var resolution: Task<Void, Never>?
    private let createSession: (() async -> String)?
    private let read: (String, String) -> Bool
    private let write: (String, String, Bool) -> Void

    init(sessionID: String?, createSession: (() async -> String)?,
         read: @escaping (String, String) -> Bool,
         write: @escaping (String, String, Bool) -> Void) {
        self.sessionID = sessionID
        self.createSession = createSession
        self.read = read
        self.write = write
    }

    func isEnabled(id: String, defaultValue: Bool) -> Bool {
        if let sessionID { return read(id, sessionID) }
        return pending[id] ?? defaultValue
    }

    func apply(ids: [String], enabled: Bool) {
        guard !ids.isEmpty else { return }
        if let sessionID {
            for id in Set(ids) { write(id, sessionID, enabled) }
            revision += 1
            return
        }
        guard let createSession else { return }
        ids.forEach { pending[$0] = enabled }
        revision += 1
        guard resolution == nil else { return }
        resolving = true
        resolution = Task { @MainActor [weak self] in
            let id = await createSession()
            guard let self, !Task.isCancelled else { return }
            defer { self.resolving = false; self.resolution = nil; self.revision += 1 }
            guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                self.pending.removeAll()
                return
            }
            self.sessionID = id
            let changes = self.pending
            self.pending.removeAll()
            for (skill, value) in changes { self.write(skill, id, value) }
        }
    }

    func cancel() {
        resolution?.cancel()
        resolution = nil
        pending.removeAll()
        resolving = false
        revision += 1
    }
}
