import Foundation
import AVFoundation
import Synchronization

final class DeckAudioEpoch: Sendable {
    private let count = Mutex<UInt64>(0)
    func advance() -> UInt64 { count.withLock { $0 &+= 1; return $0 } }
    func matches(_ token: UInt64) -> Bool { count.withLock { $0 == token } }
}

/// Native hardware consumes the shared DeckCraft mix. Three 100 ms buffers keep rendering off
/// the real-time audio callback; the mixer receives the number of queued frames for video sync.
@MainActor final class DeckAudioOutput {
    var session: @MainActor @Sendable (Bool) -> Void = { _ in }
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
    var onFailure: @MainActor @Sendable (String) -> Void = { _ in }
    var onInterruption: @MainActor @Sendable () -> Void = {}
    nonisolated(unsafe) private var observers: [NSObjectProtocol] = []
    private let epoch = DeckAudioEpoch()
    private var provider: (@Sendable (UInt64, @Sendable () -> Bool) async throws -> Data)?
    private var running = false
    private var generation: UInt64 = 0
    private var produced: UInt64 = 0
    private var setupError: String?
    init() {
        engine.attach(player);do {try engine.connectNode(player,to:engine.mainMixerNode,format:format)} catch {setupError=error.localizedDescription}
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main) { [weak self] notification in
            let interrupted=(notification.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext)?.source == .system
            if interrupted {Task { @MainActor [weak self] in self?.stop();self?.onInterruption() }}
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let removed = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt) == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            if removed { Task { @MainActor [weak self] in self?.stop();self?.onInterruption() } }
        })
    }
    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) } }
    func start(_ provider: @escaping @Sendable (UInt64, @Sendable () -> Bool) async throws -> Data) {
        guard !running else {return}
        if let setupError {onFailure(setupError);onInterruption();return}
        self.provider=provider;running=true;generation = epoch.advance();produced=0;session(true)
        let engine = self.engine
        let token = generation
        Task {
            do {
                try await Task.detached { try engine.start() }.value
                guard running, token == generation else { return }
                try player.playAudio(); for _ in 0..<3 { Task { await pump(token) } }
            } catch { onFailure(AppLocalized("Audio output is unavailable. Reopen playback to retry.")); stop();onInterruption() }
        }
    }
    func stop() {guard running else {return};generation = epoch.advance();running=false;provider=nil;player.stop();engine.stop();session(false)}
    private func pump(_ token: UInt64) async {
        guard running,token==generation,let provider else {return}
        let played=player.lastRenderTime.flatMap {player.playerTime(forNodeTime:$0)}.map {UInt64(max(0,$0.sampleTime))} ?? 0
        do {
            let queued = produced > played ? produced-played : 0
            produced += 4800
            let gate = epoch
            let bytes=try await provider(queued, { gate.matches(token) })
            guard running,token==generation,bytes.count == 4800*2*4,let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4800),let channels=buffer.floatChannelData else {return}
            buffer.frameLength=4800
            bytes.withUnsafeBytes { raw in
                for frame in 0..<4800 {for channel in 0..<2 {let offset=(frame*2+channel)*4;let bits=raw.loadUnaligned(fromByteOffset:offset,as:UInt32.self);channels[channel][frame]=Float(bitPattern:UInt32(littleEndian:bits))}}
            }
            player.scheduleBuffer(buffer,completionCallbackType:.dataPlayedBack) { [weak self] _ in
                Task { @MainActor [weak self] in await self?.pump(token) }
            }
        } catch {onFailure(error.localizedDescription);stop();onInterruption()}
    }
}
