import SwiftUI

/// The launch animation: the launch screen's mark flies to its place in Home's header while Home's own pieces
/// settle in. Only the decision and the timings live here; `BootAnimationViews` draws them.
enum BootAnimation {
    /// What is known about this launch. The animation plays only when every field has its default.
    struct Launch: Equatable {
        var coldStart = true
        var landsOnHome = true
        var showsIntroduction = false
        var locked = false
        var mainWindow = true
        var mac = false
        var reduceMotion = false
        var uiTest = false
    }

    static func shouldPlay(_ launch: Launch) -> Bool { launch == Launch() }

    /// Home's pieces, in the order they arrive.
    enum Piece: CaseIterable { case requestEntry, header, tiles, rest }

    /// The mark waits this long at the launch pose, so the hand-off from the launch screen is not seen.
    static let hold = 0.12
    /// The mark's flight to the header.
    static let dock = SenkoMotion.entrance
    /// The gap between one tile and the next.
    static let tileStagger = SenkoMotion.staggerStep
    /// The most time one frame may move the animation on.
    static let longestStep = 1.0 / 30
    /// With no word on where the launch lands by now, the animation plays.
    static let longestWait = 0.6

    /// When a piece starts and how long it takes, in seconds from the first frame.
    static func window(_ piece: Piece) -> (start: Double, duration: Double) {
        switch piece {
        case .requestEntry: (0.28, SenkoMotion.emphasized)
        case .header: (0.45, SenkoMotion.standard)
        case .tiles: (0.50, SenkoMotion.emphasized)
        case .rest: (0.65, SenkoMotion.emphasized)
        }
    }

    /// The moment the last piece (the sixth tile) has landed.
    static var total: Double {
        let tiles = window(.tiles)
        let rest = window(.rest)
        return max(tiles.start + 5 * tileStagger + tiles.duration, rest.start + rest.duration)
    }

    /// How far a piece has come at `time`, eased, 0…1. Tiles pass their place in the card.
    static func progress(_ piece: Piece, index: Int = 0, at time: Double) -> CGFloat {
        let timing = window(piece)
        let start = timing.start + Double(index) * tileStagger
        return eased(time, from: start, to: start + timing.duration)
    }

    /// How far the mark has flown at `time`, eased, 0…1.
    static func dockProgress(at time: Double) -> CGFloat { eased(time, from: hold, to: hold + dock) }

    private static func eased(_ time: Double, from start: Double, to end: Double) -> CGFloat {
        SenkoMotion.step(CGFloat(time), CGFloat(start), CGFloat(end))
    }

    /// The launch image's side in the storyboard, and the mark asset's drawn share of that image.
    static let launchImageSide: CGFloat = 240 // style: exception (Brand marks and mascot: matches the launch storyboard's image, which is not a token)
    static let launchImageViewport: CGFloat = 108
    static let markViewport: CGFloat = 64

    /// Where the launch screen draws its image in a window of this size.
    static func launchImageFrame(in window: CGSize) -> CGRect {
        CGRect(x: (window.width - launchImageSide) / 2, y: (window.height - launchImageSide) / 2,
               width: launchImageSide, height: launchImageSide)
    }

    /// The launch image's frame when its mark sits exactly over a header mark drawn in `mark`.
    static func imageFrame(landingOn mark: CGRect) -> CGRect {
        let side = mark.width * launchImageViewport / markViewport
        return CGRect(x: mark.midX - side / 2, y: mark.midY - side / 2, width: side, height: side)
    }

    /// The flying image's frame and opacity. With nowhere to land it fades out where it is.
    static func flight(from launch: CGRect, to mark: CGRect?, progress: CGFloat) -> (frame: CGRect, opacity: CGFloat) {
        guard let mark else { return (launch, 1 - progress) }
        let end = imageFrame(landingOn: mark)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        return (CGRect(x: mix(launch.minX, end.minX), y: mix(launch.minY, end.minY),
                       width: mix(launch.width, end.width), height: mix(launch.height, end.height)), 1)
    }
}

/// One launch's animation: armed before the first frame, played once the launch is known to stay on Home.
@MainActor final class BootAnimationState: ObservableObject {
    enum Phase { case idle, armed, playing, done }

    @Published private(set) var phase: Phase = .idle
    /// Seconds since the animation started playing.
    @Published private(set) var time: Double = 0
    /// The header mark's frame in the window, reported by `bootMarkTarget()`.
    @Published var markTarget: CGRect?
    /// Set by the first window that arms: a launch animates once per run.
    static var playedThisProcess = false
    /// Stands in where no launch animation is in the environment: everything shows finished.
    static let finished = BootAnimationState()

    private var clock: Task<Void, Never>?
    /// The launch is known to stay on Home.
    private var staysOnHome = false
    /// The window is on screen and active: before that the system's launch screen still covers it.
    private var onScreen = false

    init() {}

    /// Arms when this launch may animate. The launch pose shows from the first frame.
    init(launch: BootAnimation.Launch) {
        guard !Self.playedThisProcess, BootAnimation.shouldPlay(launch) else { return }
        Self.playedThisProcess = true
        phase = .armed
    }

    /// The launch pose is up or the pieces are moving.
    var isActive: Bool { phase == .armed || phase == .playing }

    /// Starts the wait for `resolve`; past `longestWait` the animation plays anyway.
    func startWaiting() {
        guard phase == .armed, clock == nil else { return }
        clock = Task { [weak self] in
            try? await Task.sleep(for: .seconds(BootAnimation.longestWait))
            guard !Task.isCancelled else { return }
            self?.clock = nil
            self?.resolve(landsOnHome: true)
        }
    }

    /// The launch's destination is known: Home plays, anything else shows at once.
    func resolve(landsOnHome: Bool) {
        guard landsOnHome else { return finish() }
        staysOnHome = true
        if onScreen { play() }
    }

    /// The window became active. The animation waits for this, or it would play under the system's launch screen.
    func cameOnScreen() {
        onScreen = true
        if staysOnHome { play() }
    }

    func play() {
        guard phase == .armed else { return }
        clock?.cancel()
        phase = .playing
        var last = ContinuousClock.now
        clock = Task { [weak self] in
            while !Task.isCancelled, let self, self.phase == .playing {
                let now = ContinuousClock.now
                let step = now - last
                last = now
                self.advance(by: Double(step.components.seconds) + Double(step.components.attoseconds) / 1e18)
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// Moves the playing animation on by a frame's worth of time. A stalled main thread (launch work) pauses the
    /// animation instead of skipping it: no step counts for more than `longestStep`.
    func advance(by step: Double) { advance(to: time + min(max(step, 0), BootAnimation.longestStep)) }

    /// Moves the playing animation to `time`; at the end it is done.
    func advance(to time: Double) {
        guard phase == .playing else { return }
        if time >= BootAnimation.total { finish() } else { self.time = time }
    }

    /// Everything jumps to its finished place.
    func finish() {
        guard phase != .done else { return }
        clock?.cancel()
        clock = nil
        phase = .done
    }

    /// The window moved off Home (a chat, a sheet): nothing may be left flying over it.
    func navigationChanged(leftHome: Bool) {
        if leftHome { finish() }
    }

    func progress(_ piece: BootAnimation.Piece, index: Int = 0) -> CGFloat {
        switch phase {
        case .idle, .done: 1
        case .armed: 0
        case .playing: BootAnimation.progress(piece, index: index, at: time)
        }
    }

    var dockProgress: CGFloat { phase == .playing ? BootAnimation.dockProgress(at: time) : (phase == .armed ? 0 : 1) }
}
