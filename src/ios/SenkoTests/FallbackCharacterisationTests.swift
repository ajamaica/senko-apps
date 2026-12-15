import XCTest
@testable import Senko

/// Opening a stream with retry and group fallback: the retry countdown on
/// network errors, falling back to the next model on provider errors (or on
/// every error with the "always" strategy), the trail of reasons when every
/// model fails, and moving on from a model that answers with nothing. Driven
/// through real sends with scripted providers (the countdown recorded, not
/// waited), compared against transcripts recorded before the view-model PR 5 rewrite.
@MainActor
final class FallbackCharacterisationTests: XCTestCase {
    private typealias S = AgentScript
    private var h: AgentLoopHarness!
    private var countdown: [String] = []
    private var savedSleep: ((UInt64) async throws -> Void)!

    override func setUp() async throws {
        h = AgentLoopHarness()
        savedSleep = AIChatViewModel.retrySleep
        AIChatViewModel.retrySleep = { [weak self] _ in
            await MainActor.run {
                guard let self, let vm = self.h?.vm else { return }
                self.countdown.append("\(vm.autoRetryAttempt):\(vm.autoRetryCountdown)")
            }
        }
    }

    override func tearDown() async throws {
        AIChatViewModel.retrySleep = savedSleep
        await h.stop()
        h = nil
    }

    private func start(models: Int, fallback: FallbackStrategy = .limited) async {
        await h.start(models: models, fallback: fallback)
        h.vm.kernelStatus = .booted
    }

    private func send(_ text: String) async {
        let vm = h.vm!
        vm.inputText = text
        vm.send()
        _ = await h.waitUntil(timeout: 20) { !vm.isProcessing }
        try? await Task.sleep(nanoseconds: 400_000_000)
    }

    private func transcript() async -> String {
        let rows = await h.rows()
        let vm = h.vm!
        var out = "UI\n" + AgentTranscript.ui(vm)
        out += "\nHISTORY\n" + AgentTranscript.history(vm, rows: rows)
        out += "\nROWS\n" + AgentTranscript.rows(rows, entries: h.entries)
        for (i, provider) in h.providers.enumerated() {
            out += "\nREQUESTS p\(i) (unplayed \(provider.unplayedSteps))\n" + AgentTranscript.requests(provider)
        }
        let binding = ProviderConfigStore.shared.binding(for: h.sid)
        var bound = "nil"
        if case .group(_, let entry)? = binding?.primarySource {
            bound = h.entries.firstIndex { $0.id == entry }.map { "entry\($0)" } ?? "unresolved"
        }
        out += "\nSTATE processing=\(vm.isProcessing) error=\(vm.errorMessage ?? "nil") autoRetry=\(vm.autoRetryAttempt)/\(vm.autoRetryCountdown)"
        out += " bound=\(bound) reasons=\(vm.fallbackReasons.map { "\($0.model)|\($0.reason)" }) countdown=\(countdown.joined(separator: ","))"
        for (i, entry) in h.entries.enumerated() {
            out = out.replacingOccurrences(of: entry.model.id, with: "<model\(i)>")
                .replacingOccurrences(of: entry.model.displayName, with: "<name\(i)>")
        }
        return out
    }

    private func check(_ name: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line) async {
        let actual = await transcript()
        XCTAssertEqual(actual, expected, "golden \(name)", file: file, line: line)
    }

    func testRateLimitFallsBackToTheNextModel() async {
        await start(models: 2)
        h.providers[0].script(.refuse(Senko.LLMError.rateLimited))
        h.providers[1].script(.reply(S.text("From the second model.") + [S.usage(10, 2), S.endTurn]))
        await send("hello")
        await check("rateLimit", Self.rateLimitGolden)
    }

    func testNetworkErrorsRetryWithACountdownThenSucceed() async {
        await start(models: 2)
        h.providers[0].script(.refuse(Senko.LLMError.transientError(message: "blip")),
                              .refuse(Senko.LLMError.networkError(underlying: URLError(.timedOut))),
                              .reply(S.text("Third try.") + [S.endTurn]))
        await send("hello")
        await check("retrySucceeds", Self.retrySucceedsGolden)
    }

    func testRetriesExhaustedFallBackToTheNextModel() async {
        await start(models: 2)
        for _ in 0..<6 { h.providers[0].script(.refuse(Senko.LLMError.transientError(message: "down"))) }
        h.providers[1].script(.reply(S.text("Backup answered.") + [S.endTurn]))
        await send("hello")
        await check("retryExhausted", Self.retryExhaustedGolden)
    }

    func testAlwaysStrategyFallsBackWithoutRetrying() async {
        await start(models: 2, fallback: .always)
        h.providers[0].script(.refuse(Senko.LLMError.transientError(message: "down")))
        h.providers[1].script(.reply(S.text("Straight to backup.") + [S.endTurn]))
        await send("hello")
        await check("always", Self.alwaysGolden)
    }

    func testEveryModelFailingShowsTheTrail() async {
        await start(models: 3)
        h.providers[0].script(.refuse(Senko.LLMError.rateLimited))
        h.providers[1].script(.refuse(Senko.LLMError.invalidAPIKey()))
        h.providers[2].script(.refuse(Senko.LLMError.providerError(message: String(repeating: "bad request ", count: 10))))
        await send("hello")
        await check("allFail", Self.allFailGolden)
    }

    func testSingleModelRetriesExhaustedThenFails() async {
        await start(models: 1)
        for _ in 0..<6 { h.providers[0].script(.refuse(Senko.LLMError.transientError(message: "still down"))) }
        await send("hello")
        await check("singleExhausted", Self.singleExhaustedGolden)
    }

    func testSingleModelProviderErrorFails() async {
        await start(models: 1)
        h.providers[0].script(.refuse(Senko.LLMError.providerError(message: "nope")))
        await send("hello")
        await check("singleProviderError", Self.singleProviderErrorGolden)
    }

    func testAlwaysStrategyOnTheLastModelFails() async {
        await start(models: 2, fallback: .always)
        h.providers[0].script(.refuse(Senko.LLMError.transientError(message: "a")))
        h.providers[1].script(.refuse(Senko.LLMError.decodingError(underlying: URLError(.cannotParseResponse))))
        await send("hello")
        await check("alwaysExhausted", Self.alwaysExhaustedGolden)
    }

    func testEmptyResponseMovesToTheNextModel() async {
        await start(models: 2)
        h.providers[0].script(.reply([S.endTurn]), .reply(S.text("First model, second chance.") + [S.endTurn]))
        h.providers[1].script(.reply(S.text("Second model.") + [S.endTurn]))
        await send("hello")
        await check("empty", Self.emptyGolden)
    }

    func testEveryModelEmpty() async {
        await start(models: 2)
        h.providers[0].script(.reply([S.endTurn]), .reply([S.endTurn]), .reply([S.endTurn]))
        h.providers[1].script(.reply([S.endTurn]), .reply([S.endTurn]))
        await send("hello")
        await check("allEmpty", Self.allEmptyGolden)
    }

    // MARK: Goldens (recorded on the code before the view-model PR 5 rewrite)

    static let rateLimitGolden = """
        UI
        [0] user content="hello"
        [1] assistant usage=10/2/0/0/10
            info "⚠️ Display <model0> (Loop0): Rate limited\\nSwitched to Display <model1> (Loop1)"
            text "From the second model."
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [text("From the second model.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        row1 assistant [{"type":"text","value":"From the second model."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":10,"latestContextTokens":10,"outputTokens":2} model=entry1
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        REQUESTS p1 (unplayed 0)
        req0: user{text}
        STATE processing=false error=nil autoRetry=0/0 bound=entry1 reasons=[] countdown=
        """
    static let retrySucceedsGolden = """
        UI
        [0] user content="hello"
        [1] assistant usage=0/0/0/0/0
            text "Third try."
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [text("Third try.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        row1 assistant [{"type":"text","value":"Third try."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        req1: user{text}
        req2: user{text}
        REQUESTS p1 (unplayed 0)
        
        STATE processing=false error=nil autoRetry=0/0 bound=nil reasons=[] countdown=1:3,1:2,1:1
        """
    static let retryExhaustedGolden = """
        UI
        [0] user content="hello"
        [1] assistant usage=0/0/0/0/0
            text "<unscripted request>"
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [text("<unscripted request>")] db=row1
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        row1 assistant [{"type":"text","value":"<unscripted request>"}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        req1: user{text}
        req2: user{text}
        req3: user{text}
        req4: user{text}
        req5: user{text}
        req6: user{text}
        REQUESTS p1 (unplayed 1)
        
        STATE processing=false error=nil autoRetry=0/0 bound=nil reasons=[] countdown=1:3,1:2,1:1,2:5,2:4,2:3,2:2,2:1,3:10,3:9,3:8,3:7,3:6,3:5,3:4,3:3,3:2,3:1,4:15,4:14,4:13,4:12,4:11,4:10,4:9,4:8,4:7,4:6,4:5,4:4,4:3,4:2,4:1,5:30,5:29,5:28,5:27,5:26,5:25,5:24,5:23,5:22,5:21,5:20,5:19,5:18,5:17,5:16,5:15,5:14,5:13,5:12,5:11,5:10,5:9,5:8,5:7,5:6,5:5,5:4,5:3,5:2,5:1
        """
    static let alwaysGolden = """
        UI
        [0] user content="hello"
        [1] assistant usage=0/0/0/0/0
            info "⚠️ Display <model0> (Loop0): Error\\nSwitched to Display <model1> (Loop1)"
            text "Straight to backup."
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [text("Straight to backup.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        row1 assistant [{"type":"text","value":"Straight to backup."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry1
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        REQUESTS p1 (unplayed 0)
        req0: user{text}
        STATE processing=false error=nil autoRetry=0/0 bound=entry1 reasons=[] countdown=
        """
    static let allFailGolden = """
        UI
        [0] user content="hello"
        [1] assistant error="Provider error: ⚠️ Display <model0> (Loop0): Rate limited\\n⚠️ Display <model1> (Loop1): Invalid API key\\n⚠️ Display <model2> (Loop2): Provider error: bad request bad request bad request bad request bad request \\nProvider error: bad request bad request bad request bad request bad request bad request bad request bad request bad request bad request "
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [] db=?
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        REQUESTS p1 (unplayed 0)
        req0: user{text}
        REQUESTS p2 (unplayed 0)
        req0: user{text}
        STATE processing=false error=nil autoRetry=0/0 bound=nil reasons=["Display <model0>|Rate limited", "Display <model1>|Invalid API key", "Display <model2>|Provider error: bad request bad request bad request bad request bad request "] countdown=
        """
    static let singleExhaustedGolden = """
        UI
        [0] user content="hello"
        [1] assistant usage=0/0/0/0/0
            text "<unscripted request>"
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [text("<unscripted request>")] db=row1
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        row1 assistant [{"type":"text","value":"<unscripted request>"}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} model=entry0
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        req1: user{text}
        req2: user{text}
        req3: user{text}
        req4: user{text}
        req5: user{text}
        req6: user{text}
        STATE processing=false error=nil autoRetry=0/0 bound=nil reasons=[] countdown=1:3,1:2,1:1,2:5,2:4,2:3,2:2,2:1,3:10,3:9,3:8,3:7,3:6,3:5,3:4,3:3,3:2,3:1,4:15,4:14,4:13,4:12,4:11,4:10,4:9,4:8,4:7,4:6,4:5,4:4,4:3,4:2,4:1,5:30,5:29,5:28,5:27,5:26,5:25,5:24,5:23,5:22,5:21,5:20,5:19,5:18,5:17,5:16,5:15,5:14,5:13,5:12,5:11,5:10,5:9,5:8,5:7,5:6,5:5,5:4,5:3,5:2,5:1
        """
    static let singleProviderErrorGolden = """
        UI
        [0] user content="hello"
        [1] assistant error="Provider error: ⚠️ Display <model0> (Loop0): Provider error: nope\\nProvider error: nope"
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [] db=?
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        STATE processing=false error=nil autoRetry=0/0 bound=nil reasons=["Display <model0>|Provider error: nope"] countdown=
        """
    static let alwaysExhaustedGolden = """
        UI
        [0] user content="hello"
        [1] assistant error="Provider error: ⚠️ Display <model0> (Loop0): Error\\n⚠️ Display <model1> (Loop1): Error\\nDecoding error: The operation couldn’t be completed. (NSURLErrorDomain error -1017.)"
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [] db=?
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        REQUESTS p1 (unplayed 0)
        req0: user{text}
        STATE processing=false error=nil autoRetry=0/0 bound=nil reasons=["Display <model0>|Error", "Display <model1>|Error"] countdown=
        """
    static let emptyGolden = """
        UI
        [0] user content="hello"
        [1] assistant interrupts=1 usage=0/0/0/0/0
            text "First model, second chance."
        HISTORY
        [0] user [text("hello")] db=row0
        [1] assistant [text("First model, second chance.")] db=row1
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        row1 assistant [{"type":"text","value":"First model, second chance."}] usage={"cacheCreationTokens":0,"cacheReadTokens":0,"inputTokens":0,"latestContextTokens":0,"outputTokens":0} interrupts=1 model=entry0
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        req1: user{text}
        REQUESTS p1 (unplayed 1)
        
        STATE processing=false error=nil autoRetry=0/0 bound=nil reasons=[] countdown=
        """
    static let allEmptyGolden = """
        UI
        [0] user content="hello"
        [1] assistant error="Model returned an empty response. Please try again or switch models." interrupts=2 usage=0/0/0/0/0
            info "⚠️ Display <model0> (Loop0): Provider error: Server is overloaded\\n⚠️ Display <model0> (Loop0): Empty response\\n⚠️ Display <model1> (Loop1): Empty response\\nSwitched to Display <model1> (Loop1)"
        HISTORY
        [0] user [text("hello")] db=row0
        ROWS
        row0 user [{"type":"text","value":"hello"}]
        REQUESTS p0 (unplayed 0)
        req0: user{text}
        req1: user{text}
        req2: user{text}
        REQUESTS p1 (unplayed 1)
        req0: user{text}
        STATE processing=false error=nil autoRetry=0/0 bound=entry1 reasons=[] countdown=
        """
}
