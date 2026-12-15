import XCTest
import UIKit
@testable import Senko

/// Run separately on iPad; this exercises UIKit's actual connected scenes.
@MainActor final class PlayerMultipleSceneTests: XCTestCase {
    func testPlayerChoosesActiveWindowWhenAnotherSceneIsInBackground() async throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else { throw XCTSkip("Requires the dedicated iPad simulator") }
        let app = UIApplication.shared
        let original = try XCTUnwrap(app.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive })
        let existing = Set(app.openSessions.map(\.persistentIdentifier))
        var activationError: Error?
        app.requestSceneSessionActivation(nil, userActivity: nil, options: nil) { activationError = $0 }
        let deadline = Date(timeIntervalSinceNow: 15)
        var second: UIWindowScene?
        while Date() < deadline, activationError == nil {
            second = app.connectedScenes.compactMap { $0 as? UIWindowScene }.first {
                !existing.contains($0.session.persistentIdentifier) && $0.activationState == .foregroundActive
            }
            if second != nil, original.activationState == .background { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertNil(activationError)
        let active = try XCTUnwrap(second, "A second foreground scene must actually exist")
        defer {
            app.requestSceneSessionActivation(original.session, userActivity: nil, options: nil)
            app.requestSceneSessionDestruction(active.session, options: nil)
        }
        XCTAssertEqual(original.activationState, .background, "This test requires a real background scene")
        let previous = active.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: active)
        window.rootViewController = UIViewController(); window.makeKeyAndVisible()
        defer { window.rootViewController?.dismiss(animated: false); window.isHidden = true; previous?.makeKeyAndVisible() }
        let media = try await PlayerMediaFixtures.make()
        defer { try? FileManager.default.removeItem(at: media.folder) }
        let controller = try XCTUnwrap(PlayerPresentation.audio(media.audio))
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(controller.presentingViewController === window.rootViewController)
        XCTAssertTrue(controller.view.window?.windowScene === active)
        XCTAssertFalse(GlobalAudioPlayer.shared.isActive(url: media.audio), "Presentation alone must not start playback")
        controller.dismiss(animated: false)
    }
}
