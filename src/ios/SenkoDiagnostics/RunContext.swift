import Foundation
import os

/// Snapshot of what the app was doing, rewritten on every scene-phase change
/// and read back by the next launch to explain how this run ended.
///
/// Every field is optional so an older or partial marker still decodes. The
/// JSON keys are private to Senko; a marker that fails to decode is treated as
/// "no marker".
struct RunContext: Codable, Equatable {
    struct ShellCommand: Codable, Equatable {
        var index: Int
        var startedAt: String
        var command: String
        var sessionId: String
        var exitCode: Int?
        var duration: Double?
        var aborted: Bool?
    }

    struct WebViewTab: Codable, Equatable {
        var sessionId: String
        var tabId: Int
        var url: String
        var title: String
        var isLoading: Bool
        var inUse: Bool
        var lastActivityAgo: Double
    }

    // Identity of the run.
    var build: String?
    var containerId: String?
    var pid: Int32?
    var launchedAt: String?

    // Lifecycle and memory.
    var lastPhase: String?
    var lastPhaseAt: String?
    var memoryMB: Int?
    var memoryFreeMB: Int?

    // Work in flight.
    var activeSessionCount: Int?
    var runningShellCommand: Bool?
    var shellCommands: [ShellCommand]?

    // Background keep-alive.
    var bgKeepAliveIntent: Bool?
    var bgTaskGrants: Int?
    var bgSilentAudioLeg: Bool?
    var bgTaskRemaining: Double?
    var bkaSilentAudioPlaying: Bool?
    var bkaAudioSessionActive: Bool?
    var bkaStopDebouncePending: Bool?
    var bkaLastEvent: String?
    var bkaLastLifecycle: String?
    var bkaAudioInterruption: String?

    // Provider.
    var lastAPIProvider: String?
    var lastAPIModel: String?

    // Browser tool.
    var webViewTotalTabs: Int?
    var webViewGlobalCap: Int?
    var webViewTabs: [WebViewTab]?

    /// The newest INFO/WARN/ERROR lines at the last phase change. Stored in the
    /// marker so the next launch reports lines from the run that ended, not
    /// from itself.
    var recentLog: [String]?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case build, containerId, pid, launchedAt, lastPhase, lastPhaseAt, memoryMB, memoryFreeMB
        case activeSessionCount, runningShellCommand, shellCommands
        case bgKeepAliveIntent, bgTaskGrants, bgSilentAudioLeg, bgTaskRemaining
        case bkaSilentAudioPlaying, bkaAudioSessionActive, bkaStopDebouncePending
        case bkaLastEvent, bkaLastLifecycle, bkaAudioInterruption
        case lastAPIProvider, lastAPIModel
        case webViewTotalTabs, webViewGlobalCap, webViewTabs
        case recentLog
        /// Older builds wrote the keep-alive intent under this name.
        case legacyKeepAlive = "bgTaskActive"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func opt<T: Decodable>(_ key: CodingKeys) -> T? { try? c.decodeIfPresent(T.self, forKey: key) }
        build = opt(.build)
        containerId = opt(.containerId)
        pid = opt(.pid)
        launchedAt = opt(.launchedAt)
        lastPhase = opt(.lastPhase)
        lastPhaseAt = opt(.lastPhaseAt)
        memoryMB = opt(.memoryMB)
        memoryFreeMB = opt(.memoryFreeMB)
        activeSessionCount = opt(.activeSessionCount)
        runningShellCommand = opt(.runningShellCommand)
        shellCommands = opt(.shellCommands)
        bgKeepAliveIntent = opt(.bgKeepAliveIntent) ?? opt(.legacyKeepAlive)
        bgTaskGrants = opt(.bgTaskGrants)
        bgSilentAudioLeg = opt(.bgSilentAudioLeg)
        bgTaskRemaining = opt(.bgTaskRemaining)
        bkaSilentAudioPlaying = opt(.bkaSilentAudioPlaying)
        bkaAudioSessionActive = opt(.bkaAudioSessionActive)
        bkaStopDebouncePending = opt(.bkaStopDebouncePending)
        bkaLastEvent = opt(.bkaLastEvent)
        bkaLastLifecycle = opt(.bkaLastLifecycle)
        bkaAudioInterruption = opt(.bkaAudioInterruption)
        lastAPIProvider = opt(.lastAPIProvider)
        lastAPIModel = opt(.lastAPIModel)
        webViewTotalTabs = opt(.webViewTotalTabs)
        webViewGlobalCap = opt(.webViewGlobalCap)
        webViewTabs = opt(.webViewTabs)
        recentLog = opt(.recentLog)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(build, forKey: .build)
        try c.encodeIfPresent(containerId, forKey: .containerId)
        try c.encodeIfPresent(pid, forKey: .pid)
        try c.encodeIfPresent(launchedAt, forKey: .launchedAt)
        try c.encodeIfPresent(lastPhase, forKey: .lastPhase)
        try c.encodeIfPresent(lastPhaseAt, forKey: .lastPhaseAt)
        try c.encodeIfPresent(memoryMB, forKey: .memoryMB)
        try c.encodeIfPresent(memoryFreeMB, forKey: .memoryFreeMB)
        try c.encodeIfPresent(activeSessionCount, forKey: .activeSessionCount)
        try c.encodeIfPresent(runningShellCommand, forKey: .runningShellCommand)
        try c.encodeIfPresent(shellCommands, forKey: .shellCommands)
        try c.encodeIfPresent(bgKeepAliveIntent, forKey: .bgKeepAliveIntent)
        try c.encodeIfPresent(bgTaskGrants, forKey: .bgTaskGrants)
        try c.encodeIfPresent(bgSilentAudioLeg, forKey: .bgSilentAudioLeg)
        try c.encodeIfPresent(bgTaskRemaining, forKey: .bgTaskRemaining)
        try c.encodeIfPresent(bkaSilentAudioPlaying, forKey: .bkaSilentAudioPlaying)
        try c.encodeIfPresent(bkaAudioSessionActive, forKey: .bkaAudioSessionActive)
        try c.encodeIfPresent(bkaStopDebouncePending, forKey: .bkaStopDebouncePending)
        try c.encodeIfPresent(bkaLastEvent, forKey: .bkaLastEvent)
        try c.encodeIfPresent(bkaLastLifecycle, forKey: .bkaLastLifecycle)
        try c.encodeIfPresent(bkaAudioInterruption, forKey: .bkaAudioInterruption)
        try c.encodeIfPresent(lastAPIProvider, forKey: .lastAPIProvider)
        try c.encodeIfPresent(lastAPIModel, forKey: .lastAPIModel)
        try c.encodeIfPresent(webViewTotalTabs, forKey: .webViewTotalTabs)
        try c.encodeIfPresent(webViewGlobalCap, forKey: .webViewGlobalCap)
        try c.encodeIfPresent(webViewTabs, forKey: .webViewTabs)
        try c.encodeIfPresent(recentLog, forKey: .recentLog)
    }

    // MARK: - Timestamps

    /// `yyyy-MM-dd'T'HH:mm:ssZ`, numeric zone offset.
    static func timestamp(_ date: Date) -> String { stampFormatter.string(from: date) }
    static func date(fromTimestamp text: String?) -> Date? { text.flatMap { stampFormatter.date(from: $0) } }

    var lastPhaseDate: Date? { Self.date(fromTimestamp: lastPhaseAt) }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return f
    }()

    // MARK: - Disk

    /// Reads a marker; a missing or unreadable file is `nil`.
    static func load(from url: URL) -> RunContext? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(RunContext.self, from: data)
    }

    func save(to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

/// This process's memory: physical footprint and remaining jetsam headroom.
enum ProcessMemory {
    static var footprintMB: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { words in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), words, &count)
            }
        }
        guard status == KERN_SUCCESS else { return 0 }
        return Int(info.phys_footprint / 1_048_576)
    }

    static var headroomMB: Int {
        Int(os_proc_available_memory() / 1_048_576)
    }
}
