import AVFoundation
import Foundation
import UIKit

private let logger = AppLogger(category: "Backup")

/// Keeps the app scheduled while an export runs in the background: a
/// mix-with-others playback session looping silence. It never interrupts the
/// user's own audio, and only the run that started it may stop it.
@MainActor
final class BackupKeepAlive {
    static let shared = BackupKeepAlive()

    private var player: AVAudioPlayer?
    private(set) var owner: UUID?

    func start(owner token: UUID) {
        guard owner == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.volume = 0
            player.play()
            self.player = player
            owner = token
        } catch {
            logger.warning("[Backup] keep-alive audio unavailable: \(error.localizedDescription)")
        }
    }

    func stop(owner token: UUID) {
        guard owner == token else { return }
        player?.stop()
        player = nil
        owner = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// One second of 8 kHz mono 16-bit silence as a WAV file.
    private static let silence: Data = {
        let samples = 8000
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + samples * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(UInt32(8000)); append(UInt32(16000)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(samples * 2))
        data.append(Data(count: samples * 2))
        return data
    }()
}

/// The one export the UI can run at a time, observable from any screen and
/// stoppable from any screen.
@MainActor
final class BackupRunController: ObservableObject {
    static let shared = BackupRunController()

    /// The history record of the run in progress; nil when idle.
    @Published private(set) var runningRecordId: UUID?
    @Published var statusText = ""
    @Published var keepScreenAwake = false {
        didSet { if runningRecordId != nil { UIApplication.shared.isIdleTimerDisabled = keepScreenAwake } }
    }

    private var task: Task<Void, Never>?
    private var token: UUID?

    var isRunning: Bool { runningRecordId != nil }

    /// Starts `work` for `recordId`. Returns false (and runs nothing) when a run
    /// is already active.
    @discardableResult
    func start(recordId: UUID, work: @escaping @MainActor (UUID) async -> Void) -> Bool {
        guard runningRecordId == nil else { return false }
        let token = UUID()
        self.token = token
        runningRecordId = recordId
        statusText = ""
        BackupKeepAlive.shared.start(owner: token)
        task = Task { @MainActor [weak self] in
            await work(recordId)
            self?.finished(token: token)
        }
        return true
    }

    func stop() { task?.cancel() }

    /// Only the run identified by `token` may tear down the shared state.
    private func finished(token: UUID) {
        guard self.token == token else { return }
        BackupKeepAlive.shared.stop(owner: token)
        UIApplication.shared.isIdleTimerDisabled = false
        keepScreenAwake = false
        runningRecordId = nil
        task = nil
        self.token = nil
    }
}
