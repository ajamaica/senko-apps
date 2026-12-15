import Foundation

private let logger = AppLogger(category: "AIChatVM")

/// Applies `StreamEffect`s for a `StreamConsumer`. Effects that answer return
/// a `StreamAnswer`; the rest return nil.
protocol StreamEffectSink {
    func perform(_ effect: StreamEffect) async -> StreamAnswer?
}

/// What the `[StreamDiag]` lines name for one stream.
struct StreamDiagnostics {
    let session: String
    let provider: String
    /// The model of the provider that owns the stream.
    let model: String
    /// Foreground/background at the moment the stall watchdog fires.
    let appState: @Sendable () async -> String
}

/// Reads one provider stream to its end: races every event against the stall
/// watchdog, logs the arrival timeline, runs each event through a
/// `StreamEventReducer` and hands the effects to the sink.
///
/// Errors from the stream (and the watchdog's) propagate unchanged. On
/// cancellation the open text block is rendered in full first, so the stop
/// cleanup sees all of it.
struct StreamConsumer<Sink: StreamEffectSink> {
    /// [T-ios-stream-stall-no-retry] A stream that goes this long without an
    /// event fails with `LLMError.transientError`, which the agent loop's
    /// retry/fallback ladder handles: an immediate retry on the same model,
    /// then the next group member. (It used to throw a private error type
    /// that skipped that ladder and ended the turn.)
    static var stallTimeout: TimeInterval { 120 }

    let sink: Sink
    let diagnostics: StreamDiagnostics

    func consume(_ stream: AsyncThrowingStream<AgentStreamEvent, Error>) async throws -> TurnStreamResult {
        var reducer = StreamEventReducer()
        let source = StreamEventPump(stream)
        var timeline = ArrivalTimeline()
        logger.info("[StreamDiag] stream open session=\(diagnostics.session) provider=\(diagnostics.provider) model=\(diagnostics.model) at=\(AIChatViewModel.diagTimestamp(Date()))")
        do {
            while let event = try await nextEvent(from: source, timeline: timeline) {
                try Task.checkCancellation()
                timeline.record(event, session: diagnostics.session)
                await apply(reducer.reduce(event, now: Date()), to: &reducer)
            }
            // A stream may end quietly instead of throwing when its task is
            // cancelled; never hand back a half-read result.
            try Task.checkCancellation()
        } catch is CancellationError {
            await apply(reducer.flushOnCancel(), to: &reducer)
            throw CancellationError()
        }
        await apply(reducer.finishSpeech(), to: &reducer)
        return reducer.result
    }

    private func apply(_ effects: [StreamEffect], to reducer: inout StreamEventReducer) async {
        var queue = effects
        while !queue.isEmpty {
            let effect = queue.removeFirst()
            guard let answer = await sink.perform(effect) else { continue }
            queue.insert(contentsOf: reducer.answer(answer, now: Date()), at: 0)
        }
    }

    /// The next event, or the watchdog's error if none arrives in time.
    private func nextEvent(from source: StreamEventPump,
                           timeline: ArrivalTimeline) async throws -> AgentStreamEvent? {
        let waitStarted = Date()
        let diagnostics = diagnostics
        return try await withThrowingTaskGroup(of: AgentStreamEvent?.self) { group in
            group.addTask { try await source.next() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(Self.stallTimeout * 1_000_000_000))
                throw await Self.stallError(diagnostics: diagnostics, waitStarted: waitStarted, timeline: timeline)
            }
            let first = try await group.next()!
            group.cancelAll()
            return first
        }
    }

    /// [StreamDiag] (#181) Both stamps are wall-clock, so a measured wait far
    /// above the nominal timeout means the sleep was stretched (background
    /// throttling) rather than the stream being silent.
    private static func stallError(diagnostics: StreamDiagnostics, waitStarted: Date,
                                   timeline: ArrivalTimeline) async -> Error {
        let firedAt = Date()
        let appState = await diagnostics.appState()
        logger.error(
            "[StreamDiag][STALL] watchdog fired session=\(diagnostics.session) provider=\(diagnostics.provider) model=\(diagnostics.model) "
            + "nominal=\(Int(stallTimeout))s measured=\(String(format: "%.1f", firedAt.timeIntervalSince(waitStarted)))s "
            + "sinceLastEvent=\(String(format: "%.1f", firedAt.timeIntervalSince(timeline.lastEventAt)))s eventsThisStream=\(timeline.count) "
            + "appState=\(appState) iterStart=\(AIChatViewModel.diagTimestamp(waitStarted)) firedAt=\(AIChatViewModel.diagTimestamp(firedAt))"
        )
        // An on-device model has no server to retry against.
        if AppleAI.runsOnDevice(diagnostics.model) {
            return AppleProviderError(message: AppleAI.stalledReplyMessage)
        }
        return LLMError.transientError(message: "No response from the server for \(Int(stallTimeout)) seconds — the stream stalled mid-generation")
    }
}

/// [StreamDiag] (#181) Event arrival timeline: the first five events of a
/// stream, then any event after a gap of 5 s or more.
private struct ArrivalTimeline {
    private(set) var count = 0
    private(set) var lastEventAt = Date()

    mutating func record(_ event: AgentStreamEvent, session: String) {
        let now = Date()
        let gap = now.timeIntervalSince(lastEventAt)
        count += 1
        if count <= 5 || gap >= 5 {
            logger.info("[StreamDiag] event #\(count) \(AIChatViewModel.diagEventName(event)) gap=\(String(format: "%.2f", gap))s at=\(AIChatViewModel.diagTimestamp(now)) session=\(session)")
        }
        lastEventAt = now
    }
}

/// Shares one stream iterator between the watchdog races of successive events.
private final class StreamEventPump: @unchecked Sendable {
    private var iterator: AsyncThrowingStream<AgentStreamEvent, Error>.AsyncIterator

    init(_ stream: AsyncThrowingStream<AgentStreamEvent, Error>) {
        iterator = stream.makeAsyncIterator()
    }

    func next() async throws -> AgentStreamEvent? {
        try await iterator.next()
    }
}
