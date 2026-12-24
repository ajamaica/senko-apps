import SwiftUI
import UIKit

private struct BootAnimationKey: EnvironmentKey {
    @MainActor static let finished = BootAnimationState.finished
    static var defaultValue: BootAnimationState { MainActor.assumeIsolated { finished } }
}

extension EnvironmentValues {
    /// This window's launch animation; outside a launching window, one that is already finished.
    var bootAnimation: BootAnimationState {
        get { self[BootAnimationKey.self] }
        set { self[BootAnimationKey.self] = newValue }
    }
}

extension View {
    /// Fades in and rises on the piece's turn in the launch animation. The request entry also grows from the centre.
    func bootReveal(_ piece: BootAnimation.Piece, index: Int = 0) -> some View {
        modifier(BootReveal(piece: piece, index: index))
    }

    /// Marks the header mark the launch screen's mark lands on. It stays hidden until the flying copy arrives.
    func bootMarkTarget() -> some View { modifier(BootMarkTarget()) }

    /// Owns the window's launch animation: the flying mark, the launch backdrop, and a touch that ends it.
    func bootAnimationHost(_ state: BootAnimationState) -> some View { modifier(BootAnimationHost(state: state)) }
}

private struct BootReveal: ViewModifier {
    @Environment(\.bootAnimation) private var state
    let piece: BootAnimation.Piece
    let index: Int

    func body(content: Content) -> some View { content.modifier(Driven(state: state, piece: piece, index: index)) }

    /// Reads the clock here, so only this modifier redraws on each frame.
    private struct Driven: ViewModifier {
        @ObservedObject var state: BootAnimationState
        let piece: BootAnimation.Piece
        let index: Int

        func body(content: Content) -> some View {
            let progress = state.progress(piece, index: index)
            content
                .scaleEffect(piece == .requestEntry ? BootRevealMetrics.startScale + (1 - BootRevealMetrics.startScale) * progress : 1)
                .offset(y: (1 - progress) * BootRevealMetrics.rise)
                .opacity(progress)
        }
    }
}

private enum BootRevealMetrics {
    /// How far a piece rises into place.
    static let rise = SenkoSpace.s12
    /// The request entry's size when it starts to open.
    static let startScale: CGFloat = 0.6
}

private struct BootMarkTarget: ViewModifier {
    @Environment(\.bootAnimation) private var state

    func body(content: Content) -> some View { content.modifier(Driven(state: state)) }

    private struct Driven: ViewModifier {
        @ObservedObject var state: BootAnimationState

        func body(content: Content) -> some View {
            content
                .opacity(state.isActive ? 0 : 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    if state.isActive, frame.width > 0 { state.markTarget = frame }
                }
        }
    }
}

private struct BootAnimationHost: ViewModifier {
    @ObservedObject var state: BootAnimationState
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .environment(\.bootAnimation, state)
            .overlay { if state.isActive { BootAnimationOverlay(state: state) } }
            // Any touch lands on Home as usual and ends the animation.
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in state.finish() },
                                 including: state.isActive ? .all : .subviews)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in state.finish() }
            .onAppear {
                state.startWaiting()
                if scenePhase == .active { state.cameOnScreen() }
            }
            .onChange(of: scenePhase) { if $1 == .active { state.cameOnScreen() } }
    }
}

/// The launch screen, redrawn over the window: its paper fades away as its mark flies to the header.
private struct BootAnimationOverlay: View {
    @ObservedObject var state: BootAnimationState
    /// The launch screen follows the system's appearance, whatever appearance the app is set to.
    private let launchScheme: ColorScheme = UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light

    var body: some View {
        GeometryReader { proxy in
            let origin = proxy.frame(in: .global).origin
            let progress = state.dockProgress
            let target = state.markTarget?.offsetBy(dx: -origin.x, dy: -origin.y)
            let flight = BootAnimation.flight(from: BootAnimation.launchImageFrame(in: proxy.size), to: target, progress: progress)
            ZStack(alignment: .topLeading) {
                Color("SenkoLaunchPaper").opacity(1 - progress)
                Image("SenkoLaunchMark").resizable()
                    .frame(width: flight.frame.width, height: flight.frame.height)
                    .offset(x: flight.frame.minX, y: flight.frame.minY)
                    .opacity(flight.opacity)
            }
            .environment(\.colorScheme, launchScheme)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
