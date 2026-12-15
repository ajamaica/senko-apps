import AVFoundation
import Combine
import Foundation

@MainActor final class VoiceOutputPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = VoiceOutputPlayer()
    static let manualOwnerId = "__manual__"
    static let maxBatchChars = 220
    static let minBatchChars = 8
    static let synthRetriesSameText = 2
    static let synthRetryBackoff = 0.4
    static let synthSplitChunkChars = 60

    @Published var isPlaying = false
    @Published var isSynthesizing = false
    @Published var activeModelLabel: String?
    @Published var synthFailureTick = 0
    @Published var isPaused = false

    struct Candidate {
        let key: String
        let modelId: String?
        let label: String
        let provider: any VoiceOutputCapable
    }
    private final class Work {
        let text: String
        let owner: String
        var audio: PlaybackAudio?
        var failed = false
        var task: Task<Void, Never>?
        init(text: String, owner: String) { self.text = text; self.owner = owner }
    }
    private var waiting: [Work] = []
    private var current: Work?
    private var clipIndex = 0
    private var player: AVAudioPlayer?
    private var sticky: String?
    private var window = PlaybackWindow()
    private var ownsSession = false
    private var hasCloudWork = false
    private override init() { super.init() }

    var hasPendingAudio: Bool { current != nil || player != nil || waiting.contains { $0.audio != nil } }
    var recommendedMinChars: Int {
        var buffered = max(0, (player?.duration ?? 0) - (player?.currentTime ?? 0))
        if let durations = current?.audio?.durations {
            buffered += durations.dropFirst(clipIndex + 1).reduce(0, +)
        }
        buffered += waiting.reduce(0) { $0 + ($1.audio?.duration ?? 0) }
        return window.minimum(buffered: buffered)
    }

    func enqueue(_ text: String, sessionId: String) {
        guard VoiceOutputPreferences.isEnabled else { return }
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty else { return }
        hasCloudWork = true
        waiting.append(Work(text: content, owner: sessionId))
        advance()
    }
    func enqueueSegmented(_ rawText: String, sessionId: String) {
        let text = VoiceTextSanitizer.sanitize(rawText)
        guard !text.isEmpty else { return }
        for segment in AIChatViewModel.splitIntoSpeechSegments(text) { enqueue(segment, sessionId: sessionId) }
    }
    func resetActiveModel() { sticky = nil; activeModelLabel = nil }
    func setRate(_ rate: Float) { if rate.isFinite && rate > 0 { player?.rate = rate } }
    func pause() { player?.pause(); isPaused = true; refresh() }
    func resume() {
        guard isPaused else { return }
        isPaused = false
        if let player, !player.play() { discardPlayer(); current = nil }
        advance()
    }
    func stopAll() {
        for item in waiting { item.task?.cancel() }
        waiting.removeAll()
        discardPlayer(); current = nil; isPaused = false
        refresh()
    }
    func stopSession(_ sessionId: String) {
        for item in waiting where item.owner == sessionId { item.task?.cancel() }
        waiting.removeAll { $0.owner == sessionId }
        if current?.owner == sessionId { discardPlayer(); current = nil }
        advance()
    }
    private func discardPlayer() { player?.delegate = nil; player?.stop(); player = nil }

    /// All queue mutations run on main. A cancelled task must still be a member
    /// of this queue before it may publish a result or change the sticky model.
    private func advance() {
        prefetch()
        waiting.removeAll { $0.failed }
        if !isPaused && player == nil {
            while player == nil {
                if current == nil {
                    while waiting.first?.failed == true { waiting.removeFirst() }
                    guard let front = waiting.first, front.audio != nil else { break }
                    current = waiting.removeFirst(); clipIndex = 0
                }
                guard let item = current, let audio = item.audio else { break }
                guard clipIndex < audio.clips.count else { current = nil; continue }
                do {
                    if !ownsSession { ownsSession = true; AudioSessionCoordinator.shared.begin(.replyTTS) }
                    let next = try AVAudioPlayer(data: audio.clips[clipIndex])
                    next.delegate = self; next.enableRate = true; next.rate = VoiceOutputPreferences.speedMultiplier
                    _ = next.prepareToPlay()
                    guard next.play() else { throw VoiceProviderError.noAudioData }
                    player = next
                } catch {
                    // An invalid encoded clip cannot block later owners' speech.
                    clipIndex += 1
                }
            }
        }
        prefetch()
        waiting.removeAll { $0.failed }
        refresh()
    }
    private func refresh() {
        // Callers use this as an active-reply flag, including paused playback.
        // Keep it true between clips too, so idle detection retains Resume.
        isPlaying = current != nil || player != nil
        isSynthesizing = !isPlaying && waiting.contains { $0.task != nil }
        // Enqueued cloud work inherits the caller's intent before synthesis.
        // Idle controls also run for System speech, whose intent we must retain.
        if current == nil && waiting.isEmpty && hasCloudWork {
            hasCloudWork = false; ownsSession = false
            AudioSessionCoordinator.shared.end(.replyTTS)
        }
    }
    private func prefetch() {
        var available = 2 - waiting.filter { $0.task != nil }.count
        for item in waiting where item.task == nil && item.audio == nil && !item.failed {
            guard available > 0 else { break }
            var candidates = VoiceProviderResolver.resolvedOutputCandidates(sessionId: item.owner).compactMap { entry -> Candidate? in
                guard let provider = VoiceProviderResolver.outputProvider(for: entry) else { return nil }
                return Candidate(key: entry.id, modelId: entry.model.id, label: entry.model.displayName, provider: provider)
            }
            if let sticky {
                if let index = candidates.firstIndex(where: { $0.key == sticky }) { candidates.insert(candidates.remove(at: index), at: 0) }
                else { resetActiveModel() }
            }
            guard !candidates.isEmpty else { item.failed = true; continue }
            available -= 1
            let choices = candidates
            item.task = Task { [weak self, weak item] in
                guard let self, let item else { return }
                let began = ProcessInfo.processInfo.systemUptime
                do {
                    let (audio, candidate) = try await self.synthesize(item.text, candidates: choices)
                    try Task.checkCancellation()
                    guard self.waiting.contains(where: { $0 === item }) else { return }
                    item.task = nil; item.audio = audio
                    self.sticky = candidate.key; self.activeModelLabel = candidate.label
                    self.window.observe(characters: item.text.count, audio: audio.duration,
                        elapsed: ProcessInfo.processInfo.systemUptime - began)
                } catch {
                    guard !Task.isCancelled, self.waiting.contains(where: { $0 === item }) else { return }
                    item.task = nil; item.failed = true
                    if !(error is CancellationError) {
                        self.synthFailureTick &+= 1
                        SenkoToast.show(AppLocalized("Some reply audio could not be generated."), systemImage: "speaker.slash")
                    }
                }
                self.advance()
            }
        }
    }
    private func synthesize(_ text: String, candidates: [Candidate]) async throws -> (PlaybackAudio, Candidate) {
        var last: Error = VoiceProviderError.noAudioData
        for candidate in candidates {
            try Task.checkCancellation()
            do {
                try await AIDataSharingConsent.require(forVoice: candidate.provider)
                let clips: [Data]
                do { clips = [try await request(text, from: candidate, split: false)] }
                catch {
                    if error is CancellationError || Task.isCancelled { throw CancellationError() }
                    let pieces = Self.split(text)
                    guard pieces.count > 1 else { throw error }
                    var results: [Data] = []
                    for piece in pieces { results.append(try await request(piece, from: candidate, split: true)) }
                    clips = results
                }
                try Task.checkCancellation()
                return (PlaybackAudio(clips), candidate)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                last = error
            }
        }
        throw last
    }
    private func request(_ text: String, from candidate: Candidate, split: Bool) async throws -> Data {
        for attempt in 0...Self.synthRetriesSameText {
            try Task.checkCancellation()
            do {
                let data = try await candidate.provider.synthesize(VoiceOutputRequest(input: text, model: candidate.modelId))
                try Task.checkCancellation()
                guard !data.isEmpty else { throw VoiceProviderError.noAudioData }
                return data
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                guard attempt < Self.synthRetriesSameText else { throw error }
                let delay = Self.synthRetryBackoff * (split ? 1 : Double(attempt + 1))
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
        throw VoiceProviderError.noAudioData
    }
    private static func split(_ text: String) -> [String] {
        let punctuation: Set<Character> = Set("。！？.!?；;，,、\n")
        var result: [String] = [], buffer = "", count = 0
        for character in text {
            buffer.append(character); count += 1
            if count >= synthSplitChunkChars && punctuation.contains(character) {
                result.append(buffer); buffer = ""; count = 0
            }
        }
        if !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { result.append(buffer) }
        return result
    }
    nonisolated func audioPlayerDidFinishPlaying(_ finished: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.completed(finished) }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in self?.completed(player) }
    }
    private func completed(_ finished: AVAudioPlayer) {
        guard player === finished else { return }
        discardPlayer(); clipIndex += 1
        if clipIndex >= (current?.audio?.clips.count ?? 0) { current = nil }
        advance()
    }
}
