import XCTest
@testable import Senko

/// App Lock covers every screen (R5b ruling): its own window sits above everything a scene presents,
/// so an editor, a sheet over it or an alert that is already open when the app locks can't show or
/// be touched through the lock, and VoiceOver stays inside it.
@MainActor
final class AppLockWindowTests: XCTestCase {
    private var mainWindow: UIWindow?
    private var previousKey: UIWindow?

    override func tearDown() async throws {
        if let root = mainWindow?.rootViewController, root.presentedViewController != nil {
            root.dismiss(animated: false)
        }
        mainWindow?.isHidden = true
        mainWindow = nil
        previousKey?.makeKey()
    }

    private func store(clock: @escaping () -> Date) -> SessionLockStore {
        let defaults = UserDefaults(suiteName: "applock-window-\(UUID().uuidString)")!
        defaults.set(true, forKey: SessionLockDefaultsKey.appLockEnabled)
        defaults.set(-1, forKey: SessionLockDefaultsKey.appLockIdleSeconds)
        let store = SessionLockStore(defaults: defaults)
        store.now = clock
        store.isForeground = { true }
        return store
    }

    /// The window that takes a touch at `point` (window coordinates): the topmost visible one that hits.
    private func topHit(_ point: CGPoint, in scene: UIWindowScene) -> UIView? {
        for window in scene.windows.filter({ !$0.isHidden }).sorted(by: { $0.windowLevel > $1.windowLevel }) {
            if let view = window.hitTest(window.convert(point, from: nil), with: nil) { return view }
        }
        return nil
    }

    /// Every point the user can touch goes to the lock, the lock is key, VoiceOver is kept in it, and
    /// what it draws is opaque (nothing of the red editor shows through).
    private func assertCovered(_ lock: UIWindow, in scene: UIWindowScene, _ what: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        try await Task.sleep(for: .milliseconds(300))
        lock.layoutIfNeeded()
        XCTAssertFalse(lock.isHidden, what, file: file, line: line)
        XCTAssertTrue(lock.isKeyWindow, "\(what): the lock is the key window", file: file, line: line)
        for other in scene.windows where other !== lock && !other.isHidden {
            XCTAssertGreaterThan(lock.windowLevel, other.windowLevel, "\(what): above every other window", file: file, line: line)
        }
        let bounds = scene.coordinateSpace.bounds
        for point in [CGPoint(x: bounds.midX, y: bounds.midY), CGPoint(x: 5, y: 5), CGPoint(x: bounds.maxX - 5, y: bounds.maxY - 5),
                      CGPoint(x: 20, y: bounds.maxY - 40)] {
            let hit = topHit(point, in: scene)
            XCTAssertTrue(hit?.window === lock, "\(what): a touch at \(point) reaches the lock, not \(String(describing: hit))", file: file, line: line)
        }
        XCTAssertEqual(lock.rootViewController?.view.accessibilityViewIsModal, true, "\(what): VoiceOver stays in the lock", file: file, line: line)
        let image = UIGraphicsImageRenderer(bounds: lock.bounds).image { _ in
            lock.drawHierarchy(in: lock.bounds, afterScreenUpdates: true)
        }
        let cg = try XCTUnwrap(image.cgImage)
        let pixel = UnsafeMutablePointer<UInt8>.allocate(capacity: 4)
        defer { pixel.deallocate() }
        let bitmap = try XCTUnwrap(CGContext(data: pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (x, y) in [(0.5, 0.15), (0.1, 0.9), (0.9, 0.5)] {
            pixel.initialize(repeating: 0, count: 4)
            bitmap.draw(cg, in: CGRect(x: -CGFloat(cg.width) * x, y: -CGFloat(cg.height) * (1 - y), width: CGFloat(cg.width), height: CGFloat(cg.height)))
            let (red, green, blue, alpha) = (pixel[0], pixel[1], pixel[2], pixel[3])
            XCTAssertEqual(alpha, 255, "\(what): the lock is opaque at (\(x), \(y))", file: file, line: line)
            XCTAssertFalse(red > 200 && green < 60 && blue < 60, "\(what): nothing of the editor shows at (\(x), \(y)): \(red) \(green) \(blue)",
                           file: file, line: line)
        }
    }

    /// App Lock round 4 (cold launch): the first evaluation can come before the launch's biometrics probe
    /// has landed (`BiometricAuth.isAvailable` still false). The app starts locked all the same, stays
    /// locked until an unlock, and returns locked after the grace; the probe never decides.
    func testAColdLaunchBeforeTheBiometricsProbeStartsLocked() async throws {
        BiometricAuth.setProbeForTesting(nil)
        defer { BiometricAuth.prewarm() }
        XCTAssertFalse(BiometricAuth.isAvailable, "the probe is still pending")
        var clock = Date(timeIntervalSince1970: 7_000_000)
        let store = store { clock }
        XCTAssertTrue(store.appIsLocked, "locked from the first frame")
        XCTAssertTrue(store.isLockDueNow)
        XCTAssertTrue(store.refreshedAppLock(), "the first foreground read evaluates: locked")
        store.evaluateAppLock()
        XCTAssertTrue(store.appIsLocked, "the scene's own evaluation: still locked")
        // The probe lands saying no biometrics (a passcode-only device): still locked.
        BiometricAuth.setProbeForTesting((false, "Biometrics"))
        store.evaluateAppLock()
        XCTAssertTrue(store.appIsLocked, "availability never unlocks")
        // Only a successful unlock opens it; past the grace it locks again, whatever the probe says.
        store.noteAppUnlock()
        XCTAssertFalse(store.appIsLocked)
        BiometricAuth.setProbeForTesting(nil)
        store.noteAppBackgrounded()
        store.noteSceneBackgrounded()
        clock += SessionLockStore.lockOnExitGraceSeconds + 1
        XCTAssertTrue(store.isLockDueNow)
        XCTAssertTrue(store.refreshedAppLock(), "back past the grace with the probe pending: locked")
        // App Lock off: never locked.
        let off = self.store { clock }
        off.appLockEnabled = false
        off.evaluateAppLock()
        XCTAssertFalse(off.appIsLocked)
    }

    /// Per-chat covers must remain recoverable when authentication becomes
    /// unavailable. The saved lock and the separate whole-app lock survive.
    func testChatCoverTracksAuthenticationAvailabilityWithoutErasingTheLock() {
        let suite = "session-cover-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer {
            defaults.removePersistentDomain(forName: suite)
            BiometricAuth.prewarm()
        }
        defaults.set(true, forKey: SessionLockDefaultsKey.enabled)
        defaults.set(true, forKey: SessionLockDefaultsKey.appLockEnabled)
        defaults.set(30, forKey: SessionLockDefaultsKey.idleSeconds)
        let store = SessionLockStore(defaults: defaults)
        var clock = Date(timeIntervalSince1970: 8_000_000)
        store.now = { clock }
        store.lock("protected-chat")

        BiometricAuth.setProbeForTesting((true, "Face ID"))
        XCTAssertTrue(store.isVisuallyLocked("protected-chat"))
        XCTAssertFalse(store.isVisuallyLocked("ordinary-chat"))

        for available in [false, true, false, true] {
            BiometricAuth.setProbeForTesting((available, "Face ID"))
            XCTAssertEqual(store.isVisuallyLocked("protected-chat"), available)
            XCTAssertTrue(store.isLocked("protected-chat"), "membership is retained")
            XCTAssertFalse(store.isCurrentlyUnlocked("protected-chat"), "no unlock is granted")
            XCTAssertTrue(store.appIsLocked, "the whole-app lock remains independent")
        }

        store.noteUnlock("protected-chat")
        XCTAssertFalse(store.isVisuallyLocked("protected-chat"))
        clock += 31
        XCTAssertTrue(store.isVisuallyLocked("protected-chat"), "the grant expires")
        BiometricAuth.setProbeForTesting((false, "Biometrics"))
        XCTAssertFalse(store.isVisuallyLocked("protected-chat"), "an expired grant cannot create an unreachable cover")
        XCTAssertTrue(store.isLocked("protected-chat"))
        BiometricAuth.setProbeForTesting((true, "Face ID"))
        XCTAssertTrue(store.isVisuallyLocked("protected-chat"))
        store.globalEnabled = false
        XCTAssertFalse(store.isVisuallyLocked("protected-chat"))
        XCTAssertTrue(store.isLocked("protected-chat"))
    }

    func testTheLockCoversAnOpenEditorASheetAndAnAlertAndReLocksAfterTheGrace() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first, "the test host's scene")
        var clock = Date(timeIntervalSince1970: 5_000_000)
        let store = store { clock }
        store.evaluateAppLock()
        store.noteAppUnlock()
        let windows = AppLockWindows(store: store, authenticatesOnShow: false)
        windows.attach(to: scene)
        windows.sceneChanged(UIScene.didActivateNotification, scene)  // the host may still be launching
        let lock = try XCTUnwrap(windows.window(for: scene))
        XCTAssertTrue(lock.isHidden, "unlocked: no lock window")
        XCTAssertGreaterThan(lock.windowLevel, UIWindow.Level.alert + 1, "above the permission prompt's window too")

        // The app with an editor open full screen (red, with a button that must not be reachable).
        previousKey = scene.windows.first { $0.isKeyWindow }
        let main = UIWindow(windowScene: scene)
        main.frame = scene.coordinateSpace.bounds
        main.rootViewController = UIViewController()
        main.makeKeyAndVisible()
        mainWindow = main
        let editor = UIViewController()
        editor.view.backgroundColor = .red
        let button = UIButton(type: .system)
        button.frame = editor.view.bounds
        button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        editor.view.addSubview(button)
        editor.modalPresentationStyle = .fullScreen
        main.rootViewController?.present(editor, animated: false)

        // Lock on exit: away past the grace, back: locked.
        func leaveAndComeBack() {
            store.noteAppBackgrounded()
            store.noteSceneBackgrounded()
            clock += SessionLockStore.lockOnExitGraceSeconds + 30
            XCTAssertTrue(store.refreshedAppLock())
        }
        leaveAndComeBack()
        try await assertCovered(lock, in: scene, "an editor open")

        // Unlock: the lock goes, and the app's window is key again.
        store.noteAppUnlock()
        XCTAssertTrue(lock.isHidden)
        XCTAssertTrue(main.isKeyWindow, "the app's window is key again")
        XCTAssertNotNil(main.hitTest(CGPoint(x: 200, y: 400), with: nil), "the editor takes touches again")
        XCTAssertTrue(main.isKeyWindow)

        // A sheet over the editor, then an alert over the sheet; re-lock after the grace each time.
        let sheet = UIViewController()
        sheet.view.backgroundColor = .red
        sheet.modalPresentationStyle = .pageSheet
        editor.present(sheet, animated: false)
        leaveAndComeBack()
        try await assertCovered(lock, in: scene, "a sheet presented")
        store.noteAppUnlock()
        let alert = UIAlertController(title: "Under the lock", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        sheet.present(alert, animated: false)
        leaveAndComeBack()
        try await assertCovered(lock, in: scene, "an alert presented")
        store.noteAppUnlock()
        XCTAssertTrue(lock.isHidden)
        windows.detach(scene)
    }

    /// The privacy cover: App Lock on and the scene not active shows a blank cover (no lock screen), and
    /// unlocked and active shows nothing. An unlock that lands while the Face ID prompt still has the
    /// scene inactive shows no cover, until the scene's next change.
    func testTheModesFollowTheLockAndTheScene() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let clock = Date(timeIntervalSince1970: 6_000_000)
        let store = store { clock }
        store.evaluateAppLock()
        let windows = AppLockWindows(store: store, authenticatesOnShow: false)
        windows.attach(to: scene)
        // The scene's own notifications go straight in (posting UIKit's names would reach the whole app).
        func post(_ name: Notification.Name) async throws { windows.sceneChanged(name, scene) }
        try await post(UIScene.didActivateNotification)
        XCTAssertEqual(windows.mode(for: scene), .locked)
        try await post(UIScene.willDeactivateNotification)  // the Face ID prompt
        XCTAssertEqual(windows.mode(for: scene), .locked, "locked wins over the cover")
        store.noteAppUnlock()
        XCTAssertEqual(windows.mode(for: scene), .hidden, "unlocked while the prompt goes away: no cover flashes")
        try await post(UIScene.didActivateNotification)
        XCTAssertEqual(windows.mode(for: scene), .hidden)
        try await post(UIScene.willDeactivateNotification)  // the task switcher
        XCTAssertEqual(windows.mode(for: scene), .cover, "a blank cover while the scene isn't active")
        XCTAssertFalse(try XCTUnwrap(windows.window(for: scene)).isHidden)
        try await post(UIScene.didActivateNotification)
        XCTAssertEqual(windows.mode(for: scene), .hidden)
        windows.detach(scene)
    }

    /// Unlocked, then away past the grace: the stored flag still says unlocked.
    private func unlockedThenAway(_ store: SessionLockStore, advance: () -> Void) {
        store.evaluateAppLock()
        store.noteAppUnlock()
        store.noteAppBackgrounded()
        store.noteSceneBackgrounded()
        advance()
        XCTAssertFalse(store.appIsLocked, "the stored flag is stale until evaluated")
    }

    /// W1: on a foreground return the lock window never comes off on the stale flag. The scene's own
    /// didActivate decides the lock (no other call), and even before an evaluation a lock that is due
    /// counts as locked.
    func testAForegroundReturnPastTheGraceShowsTheLockFirst() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        var clock = Date(timeIntervalSince1970: 8_000_000)
        let store = store { clock }
        unlockedThenAway(store) { clock += SessionLockStore.lockOnExitGraceSeconds + 30 }
        let windows = AppLockWindows(store: store, authenticatesOnShow: false)
        windows.attach(to: scene)
        windows.sceneChanged(UIScene.didActivateNotification, scene)
        XCTAssertEqual(windows.mode(for: scene), .locked)
        XCTAssertFalse(try XCTUnwrap(windows.window(for: scene)).isHidden, "the lock window is up")
        XCTAssertTrue(store.appIsLocked, "didActivate evaluated and published the lock")
        windows.detach(scene)

        // Before any evaluation (a read that can't evaluate yet): the due lock still counts.
        var later = Date(timeIntervalSince1970: 9_000_000)
        let stale = self.store { later }
        unlockedThenAway(stale) { later += SessionLockStore.lockOnExitGraceSeconds + 30 }
        stale.isForeground = { false }
        let other = AppLockWindows(store: stale, authenticatesOnShow: false)
        other.attach(to: scene)
        XCTAssertEqual(other.mode(for: scene), .locked, "isLockDueNow is locked")
        XCTAssertFalse(try XCTUnwrap(other.window(for: scene)).isHidden)
        other.detach(scene)
    }

    /// W2, W3, W4: locking ends editing under the lock, takes key status back from any window that gets
    /// it, and hides the windows under it from VoiceOver until unlock.
    func testTheLockEndsEditingKeepsKeyAndHidesTheAppFromVoiceOver() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        var clock = Date(timeIntervalSince1970: 10_000_000)
        let store = store { clock }
        store.evaluateAppLock()
        store.noteAppUnlock()
        let windows = AppLockWindows(store: store, authenticatesOnShow: false)
        windows.attach(to: scene)
        windows.sceneChanged(UIScene.didActivateNotification, scene)
        let lock = try XCTUnwrap(windows.window(for: scene))
        previousKey = scene.windows.first { $0.isKeyWindow }
        let main = UIWindow(windowScene: scene)
        main.frame = scene.coordinateSpace.bounds
        let root = UIViewController()
        let field = UITextField(frame: CGRect(x: 20, y: 100, width: 200, height: 44))
        root.view.addSubview(field)
        main.rootViewController = root
        main.makeKeyAndVisible()
        mainWindow = main
        XCTAssertTrue(field.becomeFirstResponder())

        store.noteAppBackgrounded()
        store.noteSceneBackgrounded()
        clock += SessionLockStore.lockOnExitGraceSeconds + 30
        windows.sceneChanged(UIScene.didActivateNotification, scene)
        XCTAssertFalse(lock.isHidden)
        XCTAssertFalse(field.isFirstResponder, "W2: typing under the lock ended")
        XCTAssertTrue(main.accessibilityElementsHidden, "W4: the app's window is hidden from VoiceOver")
        XCTAssertFalse(lock.accessibilityElementsHidden)

        // W3: a prompt window takes key status under the lock: the lock takes it back.
        let prompt = UIWindow(windowScene: scene)
        prompt.windowLevel = .alert + 1
        prompt.rootViewController = UIViewController()
        prompt.makeKeyAndVisible()
        windows.keyChanged(prompt)
        XCTAssertTrue(lock.isKeyWindow, "the lock stays key")

        // Unlock: VoiceOver sees the app again, and the prompt (above the app's window) gets key status.
        store.noteAppUnlock()
        XCTAssertTrue(lock.isHidden)
        XCTAssertFalse(main.accessibilityElementsHidden)
        XCTAssertTrue(prompt.isKeyWindow, "W6: the prompt that came up under the lock is key after unlock")
        prompt.isHidden = true
        windows.detach(scene)
    }

    /// Voice chat and Camera chat (quick actions, the widget's voice button) wait while locked and start
    /// once after unlock; New Chat isn't held.
    func testVoiceAndCameraQuickActionsWaitForUnlock() throws {
        var clock = Date(timeIntervalSince1970: 11_000_000)
        let store = store { clock }
        store.evaluateAppLock()
        XCTAssertTrue(store.appIsLocked)
        let router = QuickActionRouter(lockStore: store)
        let before = router.newChatTrigger
        for type in [QuickActionRouter.ShortcutType.voiceChat, QuickActionRouter.ShortcutType.cameraChat] {
            XCTAssertTrue(router.handle(UIApplicationShortcutItem(type: type, localizedTitle: type)))
        }
        router.openWidget(voice: true)
        XCTAssertEqual(router.newChatTrigger, before, "nothing starts under the lock")
        XCTAssertNotNil(router.heldWhileLocked)
        store.noteAppUnlock()
        router.releaseHeld()
        XCTAssertEqual(router.newChatTrigger, before + 1, "the latest one runs, once")
        router.releaseHeld()
        XCTAssertEqual(router.newChatTrigger, before + 1)
        XCTAssertTrue(router.handle(UIApplicationShortcutItem(type: QuickActionRouter.ShortcutType.voiceChat, localizedTitle: "Voice")))
        XCTAssertEqual(router.newChatTrigger, before + 2, "unlocked: at once")
        QuickActionWorkflow.shared.reset(reason: "test")
        _ = clock
    }

    /// The Videos monitor's player (Senko's own; no Picture in Picture) pauses the moment the app
    /// locks, and reports where it stopped so the playhead is committed there.
    func testThePlayerPausesWhenTheAppLocks() async throws {
        var clock = Date(timeIntervalSince1970: 12_000_000)
        let store = store { clock }
        store.evaluateAppLock()
        store.noteAppUnlock()
        let project = try VideoPlaybackFixture.make()
        defer { try? FileManager.default.removeItem(at: project.root) }
        let worker = VideosWorker()
        _ = try await worker.open(project)
        let playback = VideoPlayback(worker: worker, lock: store)
        var stoppedAt: Int64?
        playback.onStop = { stoppedAt = $0 }
        await playback.start(at: 0)
        XCTAssertTrue(playback.isActive, "phase \(playback.phase)")
        store.noteAppBackgrounded()
        store.noteSceneBackgrounded()
        clock += SessionLockStore.lockOnExitGraceSeconds + 30
        XCTAssertTrue(store.refreshedAppLock())
        XCTAssertEqual(playback.phase, .idle, "paused on lock")
        XCTAssertNotNil(stoppedAt)
        try await worker.close()
    }
}
