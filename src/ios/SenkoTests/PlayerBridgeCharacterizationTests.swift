import XCTest
import UIKit
import SwiftUI
import AVFoundation
@testable import Senko

/// Approved fixes to the original baseline are asserted here.
@MainActor final class PlayerBridgeCharacterizationTests: XCTestCase {
    private var media: PlayerMediaFixtures!
    private var window: UIWindow!
    private weak var previousKeyWindow: UIWindow?
    private var root: UIViewController { window.rootViewController! }

    override func setUp() async throws {
        GlobalAudioPlayer.shared.stop()
        do { media = try await PlayerMediaFixtures.make() }
        catch { XCTFail("Generated media setup failed: \(error)"); throw error }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = try XCTUnwrap(scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)
        previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        window = UIWindow(windowScene: scene)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
    }
    override func tearDown() async throws {
        for row in listed() { if let id = row["session_id"] as? String { _ = control(.stop, id) } }
        GlobalAudioPlayer.shared.stop()
        window?.rootViewController?.dismiss(animated: false)
        window?.isHidden = true; window = nil
        previousKeyWindow?.makeKeyAndVisible()
        await Task.yield()
        if let media { try FileManager.default.removeItem(at: media.folder) }
        media = nil
    }
    private enum Command { case pause, resume, seek(Double), status, stop }
    private func control(_ command: Command, _ id: String) -> (value: [String: Any]?, error: String?) {
        let result: PlayerBridgeResult
        switch command {
        case .pause: result = PlayerOffloadBridge.pauseSession(id)
        case .resume: result = PlayerOffloadBridge.resumeSession(id)
        case .seek(let seconds): result = PlayerOffloadBridge.seekSession(id, toSeconds: seconds)
        case .status: result = PlayerOffloadBridge.statusForSession(id)
        case .stop: result = PlayerOffloadBridge.stopSession(id)
        }
        switch result {
        case .success(let value): return (value.object, nil)
        case .failure(let error): return (nil, error.message)
        }
    }
    private func listed() -> [[String: Any]] { PlayerOffloadBridge.listSessions().object["sessions"] as? [[String: Any]] ?? [] }
    private func opening(_ url: URL, guest: String? = nil) async throws -> PlayerBridgeResult {
        let completed = expectation(description: "open completes")
        var result: PlayerBridgeResult?, calls = 0
        PlayerOffloadBridge.openPlayer(withUrl: url, guestPath: guest ?? "/var/senko/workspace/" + url.lastPathComponent) { value in
            XCTAssertTrue(Thread.isMainThread)
            calls += 1; result = value; completed.fulfill()
        }
        await fulfillment(of: [completed], timeout: 6)
        XCTAssertEqual(calls, 1)
        return try XCTUnwrap(result)
    }
    private func open(_ url: URL, guest: String? = nil) async throws -> [String: Any] {
        try await opening(url, guest: guest).get().object
    }
    private func id(_ result: [String: Any]) throws -> String { try XCTUnwrap(result["session_id"] as? String) }
    private func number(_ result: [String: Any], _ key: String) throws -> Double { try XCTUnwrap(result[key] as? NSNumber).doubleValue }
    private func waitLoaded(_ url: URL) async throws {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !GlobalAudioPlayer.shared.isActive(url: url), Date() < deadline { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(GlobalAudioPlayer.shared.isActive(url: url))
    }

    /// The controller `presenter` shows once its animated presentation finished: UIKit drops a dismiss sent mid-transition.
    private func settledPresentation(on presenter: UIViewController) async throws -> UIViewController {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if let shown = presenter.presentedViewController, !shown.isBeingPresented,
               shown.transitionCoordinator == nil, shown.viewIfLoaded?.window != nil { return shown }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return try XCTUnwrap(nil as UIViewController?, "presentation never settled")
    }

    func testAudioOpenKeysAndLoadedDuration() async throws {
        let value = try await open(media.audio)
        XCTAssertEqual(Set(value.keys), ["session_id", "file", "media_type", "duration", "codec", "width", "height", "status"])
        XCTAssertEqual(value["file"] as? String, "/var/senko/workspace/tone.m4a")
        XCTAssertEqual(value["media_type"] as? String, "audio")
        XCTAssertEqual(value["codec"] as? String, "unknown")
        XCTAssertEqual(try number(value, "width"), 0); XCTAssertEqual(try number(value, "height"), 0)
        XCTAssertEqual(value["status"] as? String, "playing")
        XCTAssertEqual(try number(value, "duration"), 2, accuracy: 0.05)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(value))
    }
    func testIDsHaveEightLowercaseHexCharactersAndAreFresh() async throws {
        let first = try id(await open(media.audio)), second = try id(await open(media.audio))
        XCTAssertNotEqual(first, second)
        for id in [first, second] { XCTAssertNotNil(id.range(of: "^[0-9a-f]{8}$", options: .regularExpression)) }
        XCTAssertEqual(listed().count, 1)
        XCTAssertEqual(control(.status, first).error, "Session '\(first)' not found")
    }
    func testVideoMetadataUsesFirstVideoTrackCodec() async throws {
        let value = try await open(media.clip)
        XCTAssertEqual(Set(value.keys), ["session_id", "file", "media_type", "duration", "codec", "width", "height", "status"])
        XCTAssertEqual(value["media_type"] as? String, "video")
        XCTAssertEqual(value["codec"] as? String, "avc1")
        XCTAssertEqual(try number(value, "width"), 320); XCTAssertEqual(try number(value, "height"), 240)
        XCTAssertEqual(try number(value, "duration"), 1, accuracy: 0.05)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(value))
    }
    func testSilentVideoMetadata() async throws {
        let value = try await open(media.silent)
        XCTAssertEqual(value["codec"] as? String, "avc1")
        XCTAssertEqual(try number(value, "width"), 160); XCTAssertEqual(try number(value, "height"), 90)
    }
    func testUppercaseExtensionAndGuestPathRemainCompatible() async throws {
        let url = media.folder.appendingPathComponent("Uppercase.MP4")
        try FileManager.default.copyItem(at: media.clip, to: url)
        let value = try await open(url, guest: "/var/senko/workspace/影片 one.MP4")
        XCTAssertEqual(value["media_type"] as? String, "video")
        XCTAssertEqual(value["file"] as? String, "/var/senko/workspace/影片 one.MP4")
    }
    func testTextFileFailsWithoutCreatingSession() async throws {
        let result = try await opening(media.text)
        guard case .failure(let error) = result else { return XCTFail("Text must fail") }
        XCTAssertEqual(error.message, "Unsupported media file: /var/senko/workspace/note.txt")
        XCTAssertTrue(listed().isEmpty)
        XCTAssertNil(root.presentedViewController)
    }
    func testUnknownAndEmptyIDsKeepErrorWording() {
        for id in ["zzzzzzzz", ""] {
            for command in [Command.pause, .resume, .seek(5), .status, .stop] {
                let result = control(command, id)
                XCTAssertNil(result.value); XCTAssertEqual(result.error, "Session '\(id)' not found")
            }
        }
    }
    func testVideoPauseResumeAndStatusShapes() async throws {
        let session = try id(await open(media.clip))
        let paused = try XCTUnwrap(control(.pause, session).value)
        XCTAssertEqual(Set(paused.keys), ["session_id", "status", "current_time"])
        XCTAssertEqual(paused["status"] as? String, "paused")
        let status = try XCTUnwrap(control(.status, session).value)
        XCTAssertEqual(Set(status.keys), ["session_id", "file", "media_type", "status", "current_time", "duration", "rate"])
        XCTAssertEqual(try number(status, "rate"), 0)
        let resumed = try XCTUnwrap(control(.resume, session).value)
        XCTAssertEqual(resumed["status"] as? String, "playing")
        XCTAssertEqual(try number(XCTUnwrap(control(.status, session).value), "rate"), 1)
    }
    func testSeekClampsAndRejectsNonfiniteValues() async throws {
        let session = try id(await open(media.clip))
        _ = control(.pause, session)
        // Open's asset metadata can precede AVPlayerItem's duration. The
        // upper-bound contract applies once the playback channel knows it.
        let deadline = Date(timeIntervalSinceNow: 5)
        var duration = 0.0
        repeat {
            duration = try number(XCTUnwrap(control(.status, session).value), "duration")
            if duration.isFinite && duration > 0 { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        } while Date() < deadline
        XCTAssertEqual(duration, 1, accuracy: 0.05, "Playback duration must be known before testing the upper clamp")
        guard duration.isFinite && duration > 0 else { return }
        for (position, expected) in [(0.5, 0.5), (-3.0, 0.0), (99.0, 1.0)] {
            let value = try XCTUnwrap(control(.seek(position), session).value)
            XCTAssertEqual(try number(value, "current_time"), expected, accuracy: 0.05)
            XCTAssertEqual(value["status"] as? String, "paused")
            XCTAssertTrue(JSONSerialization.isValidJSONObject(value))
        }
        for position in [Double.nan, .infinity, -.infinity] {
            XCTAssertEqual(control(.seek(position), session).error, "Invalid seek position")
        }
    }
    func testAudioRateMeansSpeedEvenWhenPaused() async throws {
        let session = try id(await open(media.audio))
        try await waitLoaded(media.audio)
        GlobalAudioPlayer.shared.setRate(1.5)
        _ = control(.pause, session)
        let value = try XCTUnwrap(control(.status, session).value)
        XCTAssertEqual(value["status"] as? String, "paused")
        XCTAssertEqual(try number(value, "duration"), 2, accuracy: 0.05)
        XCTAssertEqual(try number(value, "rate"), 1.5)
    }
    func testStopRemovesSessionAndSecondStopFails() async throws {
        let session = try id(await open(media.clip))
        let result = try XCTUnwrap(control(.stop, session).value)
        XCTAssertEqual(result as NSDictionary, ["session_id": session, "status": "stopped"] as NSDictionary)
        XCTAssertEqual(control(.stop, session).error, "Session '\(session)' not found")
        XCTAssertTrue(listed().isEmpty)
        let deadline = Date(timeIntervalSinceNow: 2)
        while root.presentedViewController != nil, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(root.presentedViewController, "A stopped request must not present later")
    }
    func testListItemsHaveNoRateAndRemainJSONSafe() async throws {
        _ = try await open(media.audio); _ = try await open(media.clip)
        let result = PlayerOffloadBridge.listSessions().object
        XCTAssertEqual(result["count"] as? Int, 2)
        for row in listed() {
            XCTAssertEqual(Set(row.keys), ["session_id", "file", "media_type", "status", "current_time", "duration"])
            XCTAssertTrue(JSONSerialization.isValidJSONObject(row))
        }
    }
    func testTwoVideoHoldsBalanceAfterExplicitStops() async throws {
        let initial = BackgroundKeepAliveManager.shared.silentAudioSuspendCount
        let first = try id(await open(media.clip)), second = try id(await open(media.silent))
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial + 2)
        _ = control(.stop, first)
        await Task.yield()
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial + 1)
        _ = control(.stop, second)
        await Task.yield()
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial)
    }
    func testUserDismissalEndsVideoSessionAndReleasesHold() async throws {
        let initial = BackgroundKeepAliveManager.shared.silentAudioSuspendCount
        let session = try id(await open(media.clip))
        try await Task.sleep(nanoseconds: 400_000_000)
        let controller = try XCTUnwrap(root.presentedViewController)
        XCTAssertEqual(controller.modalPresentationStyle, .overFullScreen)
        XCTAssertEqual(controller.modalTransitionStyle, .crossDissolve)
        let dismissed = expectation(description: "video dismissal completed")
        controller.dismiss(animated: false) { dismissed.fulfill() }
        await fulfillment(of: [dismissed], timeout: 2)
        XCTAssertEqual(control(.status, session).error, "Session '\(session)' not found")
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial)
    }
    func testAudioSheetPresentationLeavesSessionWhenDismissed() async throws {
        let session = try id(await open(media.audio))
        try await Task.sleep(nanoseconds: 400_000_000)
        let controller = try XCTUnwrap(root.presentedViewController)
        XCTAssertEqual(controller.modalPresentationStyle, .pageSheet)
        XCTAssertEqual(controller.sheetPresentationController?.detents.count, 1)
        XCTAssertEqual(controller.sheetPresentationController?.prefersGrabberVisible, false)
        controller.dismiss(animated: false)
        await Task.yield()
        XCTAssertNotNil(control(.status, session).value)
    }
    func testGlobalAudioPendingIdentityClearsOnStopAndLateDecodeCannotPublish() async throws {
        let player = GlobalAudioPlayer.shared
        let initial = BackgroundKeepAliveManager.shared.silentAudioSuspendCount
        player.play(url: media.audio)
        XCTAssertTrue(player.isLoading(url: media.audio))
        player.stop()
        XCTAssertFalse(player.isLoading(url: media.audio))
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(player.isActive(url: media.audio))
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial)
        player.play(url: media.audio)
        try await waitLoaded(media.audio)
        XCTAssertFalse(player.isLoading(url: media.audio))
    }
    func testBridgeAudioViewCannotRestartItsFileAfterChatPlaybackChanges() async throws {
        let alternate = media.folder.appendingPathComponent("chat.m4a")
        try FileManager.default.copyItem(at: media.audio, to: alternate)
        GlobalAudioPlayer.shared.play(url: alternate)
        try await waitLoaded(alternate)
        let controller = UIHostingController(rootView: SenkoAudioPreviewView(fileURL: media.audio, startsPlayback: false))
        root.present(controller, animated: false)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(GlobalAudioPlayer.shared.isActive(url: alternate))
        XCTAssertFalse(GlobalAudioPlayer.shared.isLoading(url: media.audio))
        controller.dismiss(animated: false)
    }
    func testVideoStackKeepsLowerSessionWhenTopCloses() async throws {
        let initial = BackgroundKeepAliveManager.shared.silentAudioSuspendCount
        let lower = try id(await open(media.clip))
        let lowerController = try await settledPresentation(on: root)
        let upper = try id(await open(media.silent))
        let upperController = try await settledPresentation(on: lowerController)
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial + 2)
        upperController.dismiss(animated: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(control(.status, upper).error, "Session '\(upper)' not found")
        XCTAssertNotNil(control(.status, lower).value)
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial + 1)
        lowerController.dismiss(animated: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial)
    }
    func testAssetReaderDetectsRealAudioAndVideoTracks() async {
        let audio = await PlayerAssetReader.classify(media.audio)
        let video = await PlayerAssetReader.classify(media.clip)
        let text = await PlayerAssetReader.classify(media.text)
        XCTAssertEqual(audio, .audio); XCTAssertEqual(video, .video); XCTAssertNil(text)
    }
    func testRapidAudioReplacementShowsTheNewSheet() async throws {
        let alternate = media.folder.appendingPathComponent("replacement.m4a")
        try FileManager.default.copyItem(at: media.audio, to: alternate)
        let first = try id(await open(media.audio))
        let previous = root.presentedViewController
        let second = try id(await open(alternate))
        let deadline = Date(timeIntervalSinceNow: 3)
        while Date() < deadline {
            if let current = root.presentedViewController, current !== previous,
               !current.isBeingPresented, !current.isBeingDismissed { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(control(.status, first).error, "Session '\(first)' not found")
        XCTAssertNotNil(control(.status, second).value)
        XCTAssertTrue(GlobalAudioPlayer.shared.isActive(url: alternate))
        let current = try XCTUnwrap(root.presentedViewController)
        XCTAssertFalse(current === previous)
        XCTAssertFalse(current.isBeingDismissed)
    }
    func testFiniteSeekBeyondCMTimeRangeDoesNotCrashAnUnknownDurationPlayer() async throws {
        let broken = media.folder.appendingPathComponent("broken.mp4")
        try FileManager.default.copyItem(at: media.text, to: broken)
        let session = try id(await open(broken))
        let reply = try XCTUnwrap(control(.seek(.greatestFiniteMagnitude), session).value)
        XCTAssertEqual(try number(reply, "current_time"), Double.greatestFiniteMagnitude)
        XCTAssertTrue(JSONSerialization.isValidJSONObject(reply))
        _ = control(.stop, session)
    }
    func testUndecodableAudioUsesTheRealFiveSecondDeadline() async throws {
        let bad = media.folder.appendingPathComponent("broken.m4a")
        try FileManager.default.copyItem(at: media.text, to: bad)
        let initial = BackgroundKeepAliveManager.shared.silentAudioSuspendCount
        let started = ProcessInfo.processInfo.systemUptime
        let result = try await opening(bad)
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        guard case .failure(let error) = result else { return XCTFail("Undecodable audio must fail") }
        XCTAssertEqual(error.message, "Could not play /var/senko/workspace/broken.m4a")
        XCTAssertGreaterThanOrEqual(elapsed, 4.8); XCTAssertLessThan(elapsed, 5.8)
        XCTAssertTrue(listed().isEmpty)
        XCTAssertFalse(GlobalAudioPlayer.shared.isLoading(url: bad))
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial)
    }
    func testStoppingLowerVideoPreservesTheUpperSessionAndItsHold() async throws {
        let initial = BackgroundKeepAliveManager.shared.silentAudioSuspendCount
        let lower = try id(await open(media.clip))
        try await Task.sleep(nanoseconds: 500_000_000)
        let upper = try id(await open(media.silent))
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNotNil(root.presentedViewController?.presentedViewController)
        _ = control(.stop, lower)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNotNil(control(.status, upper).value)
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial + 1)
        _ = control(.stop, upper)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(BackgroundKeepAliveManager.shared.silentAudioSuspendCount, initial)
        let deadline = Date(timeIntervalSinceNow: 2)
        while root.presentedViewController != nil, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNil(root.presentedViewController)
    }
}
