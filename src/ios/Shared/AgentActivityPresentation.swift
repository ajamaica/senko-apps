import Foundation

/// Every text and state decision of the agent Live Activity for one render. Pure,
/// and compiled into the app and the widget so the tests can reach it. Strings come
/// from `SharedLanguage` because the widget runs in its own process.
struct AgentActivityPresentation: Equatable {
    enum Elapsed: Equatable {
        /// Finished: a fixed total.
        case total(String)
        /// Running: a live timer from the activity's start date.
        case live
        case hidden
    }

    enum Indicator: Equatable {
        case finished
        case stale
        case tasks(Int)
        case working
    }

    /// Upper bound for the run-time capsule (about 100 years).
    static let maximumRunTime: TimeInterval = 100 * 366 * 86_400

    let name: String
    let elapsed: Elapsed
    let indicator: Indicator
    /// Nil when the carousel is empty.
    let title: String?
    let symbol: String?
    let status: String
    /// True unless privacy mode already made the title and status generic. The
    /// Lock Screen redacts privacy-sensitive text while the device is locked.
    let marksTextPrivate: Bool
    let tasksLine: String?
    let showsAudio: Bool
    let audioIsPlaying: Bool

    init(startDate: Date, state: AgentActivityAttributes.ContentState, isStale: Bool) {
        let session = Self.currentSession(state)
        let running = state.sessions.filter { !$0.isCompleted }.count
        name = state.soulName.isEmpty ? SharedLanguage.localized("Senko") : state.soulName
        elapsed = Self.elapsed(startDate: startDate, state: state, isStale: isStale)
        // `activeSessionCount` is not the count of `sessions`: the manager writes
        // a resting value of its own there.
        indicator = state.allCompleted ? .finished
            : isStale ? .stale
            : state.activeSessionCount > 1 ? .tasks(state.activeSessionCount)
            : .working
        title = session?.title
        symbol = session.map { $0.toolIcon.isEmpty ? "ellipsis.circle" : $0.toolIcon }
        status = Self.statusLine(state, isStale: isStale)
        marksTextPrivate = !state.privacyMode
        tasksLine = running > 1 ? SharedLanguage.localized("\(running) tasks") : nil
        showsAudio = state.isAudioLoaded
        audioIsPlaying = state.isAudioPlaying
    }

    var indicatorLabel: String {
        switch indicator {
        case .finished: SharedLanguage.localized("Completed")
        case .stale: SharedLanguage.localized("Open Senko for an update")
        case .tasks(let count): SharedLanguage.localized("\(count) tasks")
        case .working: SharedLanguage.localized("Working on your task")
        }
    }

    var audioLabel: String {
        SharedLanguage.localized(audioIsPlaying ? "Pause reading" : "Resume reading")
    }

    /// The session on show; nil when the carousel is empty.
    static func currentSession(_ state: AgentActivityAttributes.ContentState) -> LiveSessionSnapshot? {
        let count = state.sessions.count
        guard count > 0 else { return nil }
        let remainder = state.carouselIndex % count
        return state.sessions[remainder < 0 ? remainder + count : remainder]
    }

    static func statusLine(_ state: AgentActivityAttributes.ContentState, isStale: Bool) -> String {
        guard let session = currentSession(state) else { return SharedLanguage.localized("Open Senko") }
        if isStale && !state.allCompleted { return SharedLanguage.localized("Open Senko for an update") }
        if session.isCompleted {
            return session.lastMessage.isEmpty ? SharedLanguage.localized("Completed") : session.lastMessage
        }
        if state.privacyMode { return SharedLanguage.localized("Working on your task") }
        // A status reads "<tool label> · <detail>", or just the label.
        let shown = session.toolStatus.range(of: " · ").map { session.toolStatus[$0.upperBound...] }
            ?? session.toolStatus[...]
        let text = shown.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? SharedLanguage.localized("Working on your task") : text
    }

    /// Hours and minutes from one hour, else minutes and seconds.
    static func totalRunTime(from start: Date, to end: Date) -> String {
        let measured = end.timeIntervalSince(start)
        let seconds = measured.isFinite ? min(max(0, measured), maximumRunTime) : 0
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = SharedLanguage.locale(for: SharedLanguage.currentBundle)
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        formatter.zeroFormattingBehavior = .dropAll
        return formatter.string(from: seconds) ?? "\(Int(seconds))s"
    }

    private static func elapsed(startDate: Date, state: AgentActivityAttributes.ContentState,
                                isStale: Bool) -> Elapsed {
        if state.allCompleted, let finished = state.finishedAt {
            return .total(totalRunTime(from: startDate, to: finished))
        }
        return isStale ? .hidden : .live
    }
}
