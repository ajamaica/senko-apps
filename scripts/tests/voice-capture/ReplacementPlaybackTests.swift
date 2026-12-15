import AVFoundation
import XCTest
@preconcurrency @testable import Senko

@MainActor final class CapturePlaybackIntegrationTests: XCTestCase {
    func testLiveAdapterDoesNotResumeAnAlreadyPausedReply() async {
        let player = VoiceOutputPlayer.shared
        player.stopAll()
        defer { player.stopAll(); player.isSynthesizing = false }
        let notifications = NotificationCenter()
        let coordinator = AudioSessionCoordinator(access: .live, playback: .live, notifications: notifications)
        XCTAssertTrue(coordinator.beginAndWait(.replyTTS))
        defer { coordinator.end(.replyTTS) }
        player.isPlaying = true // public active-reply flag stays true when paused
        player.isPaused = true
        player.isSynthesizing = true // even prefetch must not override user pause
        let pauses = player.pauses, resumes = player.resumes
        func interruption(_ type: AVAudioSession.InterruptionType) async {
            notifications.post(name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: NSNumber(value: type.rawValue)])
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertFalse(CapturePlaybackAccess.live.shouldPause())
        await interruption(.began)
        await interruption(.ended)
        XCTAssertTrue(player.isPaused)
        XCTAssertEqual(player.pauses, pauses)
        XCTAssertEqual(player.resumes, resumes)
        // Active, unpaused speech still gets the coordinator's pause/resume pair.
        player.isPaused = false
        XCTAssertTrue(CapturePlaybackAccess.live.shouldPause())
        await interruption(.began)
        await interruption(.ended)
        XCTAssertEqual(player.pauses, pauses + 1)
        XCTAssertEqual(player.resumes, resumes + 1)
        XCTAssertFalse(player.isPaused)
    }
}
