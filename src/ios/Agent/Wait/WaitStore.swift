import Foundation

protocol WaitPersistence {
    func read() -> Data?
    func write(_ data: Data)
}

struct FileWaitPersistence: WaitPersistence {
    let url: URL

    static var standard: FileWaitPersistence {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SenkoWaits", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return FileWaitPersistence(url: dir.appendingPathComponent("waits.json"))
    }

    func read() -> Data? { try? Data(contentsOf: url) }
    func write(_ data: Data) { try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
}

/// Persisted waits plus per-chat resume timestamps.
final class WaitStore {
    private struct LossyWait: Decodable {
        let wait: Wait?
        init(from decoder: Decoder) throws { wait = try? Wait(from: decoder) }
    }

    /// Decodes row by row so one bad wait or missing key never wipes the rest.
    private struct Doc: Codable {
        var waits: [Wait] = []
        var resumes: [String: [Int]] = [:]

        init() {}

        private enum CodingKeys: String, CodingKey { case waits, resumes }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            waits = (try c.decodeIfPresent([LossyWait].self, forKey: .waits) ?? []).compactMap(\.wait)
            resumes = try c.decodeIfPresent([String: [Int]].self, forKey: .resumes) ?? [:]
        }
    }

    private let persistence: WaitPersistence
    private let lock = NSLock()
    private var doc: Doc

    init(persistence: WaitPersistence) {
        self.persistence = persistence
        doc = persistence.read().flatMap { try? JSONDecoder().decode(Doc.self, from: $0) } ?? Doc()
    }

    private func save() { if let data = try? JSONEncoder().encode(doc) { persistence.write(data) } }

    var all: [Wait] { lock.withLock { doc.waits } }
    func forSession(_ id: String) -> [Wait] { all.filter { $0.sessionId == id } }
    func get(_ id: String) -> Wait? { all.first { $0.id == id } }

    func put(_ wait: Wait) {
        lock.withLock { doc.waits.removeAll { $0.id == wait.id }; doc.waits.append(wait); save() }
    }

    func remove(_ ids: [String]) {
        lock.withLock { doc.waits.removeAll { ids.contains($0.id) }; save() }
    }

    func removeSession(_ sessionId: String) -> [Wait] {
        lock.withLock {
            let gone = doc.waits.filter { $0.sessionId == sessionId }
            doc.waits.removeAll { $0.sessionId == sessionId }
            doc.resumes[sessionId] = nil
            save()
            return gone
        }
    }

    func resumes(_ sessionId: String, now: Int) -> [Int] {
        lock.withLock { (doc.resumes[sessionId] ?? []).filter { now - $0 < 86_400 } }
    }

    func recordResume(_ sessionId: String, now: Int) {
        lock.withLock {
            doc.resumes[sessionId] = (doc.resumes[sessionId] ?? []).filter { now - $0 < 86_400 } + [now]
            save()
        }
    }
}
