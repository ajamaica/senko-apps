import Foundation
import Combine

func diagnosticsTab(_ raw: String) -> String { raw == "config-audit" ? raw : "logs" }

func auditDisplayJSON(_ raw: String) -> String {
    if raw.isEmpty { return "—" }
    return (try? JSONDecoder().decode(String.self,from: Data(raw.utf8))) ?? raw
}

enum AuditAge: Equatable { case now,minutes(Int),hours(Int),yesterday,date }
func auditAge(_ date: Date,now: Date,calendar: Calendar) -> AuditAge {
    let elapsed = now.timeIntervalSince(date)
    if elapsed < 60 { return .now }
    if calendar.isDate(date,inSameDayAs: now) {
        return elapsed < 3600 ? .minutes(Int(elapsed / 60)) : .hours(Int(elapsed / 3600))
    }
    if let priorDay = calendar.date(byAdding: .day,value: -1,to: now),calendar.isDate(date,inSameDayAs: priorDay) { return .yesterday }
    return .date
}

struct AuditRevertOutcome: Equatable, Sendable { let ok: Bool;let reason: String? }
struct AuditRevertResult: Identifiable {
    let id = UUID()
    let entryID: String
    let outcome: AuditRevertOutcome
}

@MainActor final class AuditRevertState: ObservableObject {
    @Published private(set) var pending: Set<String> = []
    @Published private var results: [AuditRevertResult] = []
    var result: AuditRevertResult? { results.first }
    private let bridge: @Sendable (String) async -> AuditRevertOutcome
    init(bridge: @escaping @Sendable (String) async -> AuditRevertOutcome = { id in
        let output = await ConfigOffloadBridge.revertFromSettings(id: id)
        return .init(ok: output["ok"] as? Bool ?? false,reason: output["reason"] as? String)
    }) { self.bridge = bridge }
    @discardableResult func confirm(id: String) -> Task<Void,Never>? {
        guard pending.insert(id).inserted else { return nil }
        return Task {
            let outcome = await bridge(id)
            pending.remove(id)
            results.append(.init(entryID: id,outcome: outcome))
        }
    }
    func acknowledge() { if !results.isEmpty { results.removeFirst() } }
}

@MainActor final class LogManagementViewModel: ObservableObject {
    typealias LogFile = (name: String,url: URL,date: Date,size: Int64,type: String)
    @Published private(set) var logFiles: [LogFile] = []
    @Published private(set) var loading = false
    var totalSize: Int64 { logFiles.reduce(0) { $0 + $1.size } }
    var runningFiles: [LogFile] { logFiles.filter { $0.type != "crash" } }
    var crashFiles: [LogFile] { logFiles.filter { $0.type == "crash" } }
    private let list: @Sendable () -> [LogFile]
    private var revision: UInt64 = 0
    init(list: @escaping @Sendable () -> [LogFile] = { LoggingManager.shared.logFiles() }) { self.list = list }
    func format(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes,countStyle: .file) }
    func load() async {
        revision &+= 1
        let ticket = revision
        loading = true
        let listing = list
        let snapshot = await Task.detached(priority: .userInitiated) { listing() }.value
        guard ticket == revision else { return }
        loading = false
        guard !Task.isCancelled else { return }
        logFiles = snapshot
    }
    func delete(_ urls: [URL]) async {
        await Task.detached(priority: .userInitiated) {
            for url in urls { LoggingManager.shared.deleteLog(at: url) }
        }.value
        await load()
    }
    func deleteAll() async {
        await Task.detached(priority: .userInitiated) { LoggingManager.shared.deleteAllLogs() }.value
        await load()
    }
}
