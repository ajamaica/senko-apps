import Foundation

/// Something that can add app facts (sessions, shell, keep-alive, browser…)
/// to the run context. Registries plug in here so the collector itself
/// depends on none of them.
@MainActor
protocol RunContextSource: AnyObject {
    func contribute(to context: inout RunContext)
}

/// Owns the launch marker for the current run.
@MainActor
final class RunContextCollector {
    private let markerURL: URL
    private var sources: [RunContextSource] = []
    private var current = RunContext()

    /// Caps on the list-valued facts so one phase change stays a small write.
    static let maxShellCommands = 10
    static let maxWebViewTabs = 12

    init(markerURL: URL) {
        self.markerURL = markerURL
    }

    func register(_ source: RunContextSource) {
        guard !sources.contains(where: { $0 === source }) else { return }
        sources.append(source)
    }

    /// Starts this run's marker, replacing whatever the previous run left.
    func beginRun(build: String, containerId: String, now: Date = Date()) {
        var context = RunContext()
        context.build = build
        context.containerId = containerId
        context.pid = ProcessInfo.processInfo.processIdentifier
        context.launchedAt = RunContext.timestamp(now)
        context.lastPhase = "active"
        context.lastPhaseAt = RunContext.timestamp(now)
        context.memoryMB = ProcessMemory.footprintMB
        context.memoryFreeMB = ProcessMemory.headroomMB
        current = context
        current.save(to: markerURL)
    }

    /// Refreshes phase, memory and every registered fact, then rewrites the
    /// marker atomically.
    func recordPhase(_ phase: String, recentLog: [String], now: Date = Date()) {
        var context = current
        context.lastPhase = phase
        context.lastPhaseAt = RunContext.timestamp(now)
        context.memoryMB = ProcessMemory.footprintMB
        context.memoryFreeMB = ProcessMemory.headroomMB
        context.recentLog = recentLog
        for source in sources {
            source.contribute(to: &context)
        }
        if let commands = context.shellCommands, commands.count > Self.maxShellCommands {
            context.shellCommands = Array(commands.suffix(Self.maxShellCommands))
        }
        if let tabs = context.webViewTabs, tabs.count > Self.maxWebViewTabs {
            context.webViewTabs = Array(tabs.prefix(Self.maxWebViewTabs))
        }
        current = context
        current.save(to: markerURL)
    }
}
