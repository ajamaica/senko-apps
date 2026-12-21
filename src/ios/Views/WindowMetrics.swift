import os
import SwiftUI
import UIKit

/// The size of the window a view lives in — the unit layout caps like "half the
/// screen" should be expressed in.
///
/// [T-foldable-window-metrics] `UIScreen.main.bounds` is the wrong source for
/// those caps. It is deprecated, it ignores iPad multitasking / Stage Manager /
/// Mac Catalyst windows, and on a foldable iPhone (iPhone Duo, iOS 27.1) the
/// app moves between an outer 466×678pt screen and an inner 669×951pt one
/// without relaunching — a cap computed from the screen reported at launch is
/// stale after the first fold or unfold. These helpers read the window instead.
enum WindowMetrics {
    /// The foreground key window, or the first window of the foreground scene.
    @MainActor static var keyWindow: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active = scenes.filter { $0.activationState == .foregroundActive }
        return active.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? active.first?.windows.first
    }

    /// Bounds of `window` (or the key window). Falls back to the last bounds
    /// read on the main thread when there is no window yet (early launch,
    /// previews) or when called off the main thread.
    ///
    /// Nonisolated because TextKit attachment callbacks (`attachmentBounds`,
    /// `viewProvider` sizing) are nonisolated yet run on the main thread; they
    /// get the live window there and the cached value anywhere else.
    nonisolated static func bounds(of window: UIWindow? = nil) -> CGRect {
        guard Thread.isMainThread else { return cache.withLock { $0.bounds } }
        return MainActor.assumeIsolated {
            let live = (window ?? keyWindow).flatMap { w in
                w.bounds.width > 0 ? w.bounds : w.windowScene?.screen.bounds
            }
            guard let live else { return cache.withLock { $0.bounds } }
            cache.withLock { $0.bounds = live }
            return live
        }
    }

    /// Pixel scale of the display hosting `window` (or the key window).
    nonisolated static func displayScale(of window: UIWindow? = nil) -> CGFloat {
        guard Thread.isMainThread else { return cache.withLock { $0.scale } }
        return MainActor.assumeIsolated {
            guard let s = (window ?? keyWindow)?.traitCollection.displayScale, s > 0 else {
                return cache.withLock { $0.scale }
            }
            cache.withLock { $0.scale = s }
            return s
        }
    }

    /// Last values read on the main thread. Seeded with a 3x phone-sized
    /// screen so pre-window callers still get a plausible cap.
    private static let cache = OSAllocatedUnfairLock(initialState: (
        bounds: CGRect(x: 0, y: 0, width: 402, height: 874), scale: CGFloat(3)
    ))
}

extension EnvironmentValues {
    /// The hosting window's size, injected at the scene root by
    /// `tracksWindowSize()`. Re-renders readers when the window resizes (fold /
    /// unfold, rotation, iPad multitasking) — unlike reading `WindowMetrics`
    /// from a computed property, which SwiftUI cannot observe.
    @Entry var windowSize: CGSize = .zero
}

extension View {
    /// Measures the window this view fills and publishes it as
    /// `\.windowSize` to the subtree. Apply once, at the scene root.
    func tracksWindowSize() -> some View {
        modifier(WindowSizeTracker())
    }
}

private struct WindowSizeTracker: ViewModifier {
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { proxy in
                // The root is laid out inside the safe area; add the insets
                // back to get the full window size.
                let i = proxy.safeAreaInsets
                return CGSize(width: proxy.size.width + i.leading + i.trailing,
                              height: proxy.size.height + i.top + i.bottom)
            } action: { size = $0 }
            .environment(\.windowSize, size)
    }
}

extension WindowMetrics {
    /// iPad, or a phone window with iPad-mini-class room on both axes — the
    /// unfolded iPhone Duo (669×951pt). Gates iPad-only affordances on the
    /// space they need rather than on the device idiom, which stays `.phone`
    /// on a foldable. Excludes every slab iPhone in either orientation (a Pro
    /// Max in landscape is still only 440pt tall).
    static func isExpanded(windowSize: CGSize, idiom: UIUserInterfaceIdiom) -> Bool {
        idiom == .pad || idiom == .mac || min(windowSize.width, windowSize.height) >= 600
    }

    /// Keeps Home and the chat composer in the detail column on an unfolded
    /// phone, including the Duo's 669pt portrait display. Read the full window
    /// size so the keyboard cannot collapse navigation while the user types.
    static func usesSplitNavigation(windowSize: CGSize, idiom: UIUserInterfaceIdiom) -> Bool {
        (idiom == .phone && isExpanded(windowSize: windowSize, idiom: idiom))
            || (windowSize.width >= 700 && windowSize.height >= 480)
    }

    /// Where the fold crosses a view (local y), when the device is in tabletop
    /// posture: hinge half-open, the inner display in landscape, and the view
    /// spanning the crease with room on both halves. nil otherwise.
    ///
    /// The SDK reports hinge status but not hinge geometry, so the crease is
    /// taken as the window's horizontal midline — the fold of a book-style
    /// foldable held in landscape. Only trusted when the window is the inner
    /// display (both sides ≥ 600pt).
    static func tabletopCrease(posture: HingePosture, windowSize: CGSize, frameInWindow frame: CGRect) -> CGFloat? {
        guard posture == .partiallyOpen,
              windowSize.width > windowSize.height,
              min(windowSize.width, windowSize.height) >= 600,
              frame.height > 0 else { return nil }
        let crease = windowSize.height / 2 - frame.minY
        guard crease > 160, frame.height - crease > 140 else { return nil }
        return crease
    }
}

// MARK: - Hinge posture (foldable iPhone, iOS 27.1+)

/// Coarse hinge state, mirroring `DeviceHinge.Status` so callers don't need
/// the iOS 27.1 SDK. `.unavailable` covers every non-foldable device, older
/// OS versions, and builds made with an SDK that predates the hinge API.
enum HingePosture: Equatable {
    case unavailable, closed, partiallyOpen, fullyOpen
}

extension View {
    /// Calls `action` with the hinge posture on appear and whenever it changes.
    func onHingePostureChange(_ action: @escaping (HingePosture) -> Void) -> some View {
        modifier(HingePostureReader(action: action))
    }
}

private struct HingePostureReader: ViewModifier {
    let action: (HingePosture) -> Void

    func body(content: Content) -> some View {
        #if DEBUG
        // Lets screenshots / UI tests exercise hinge layouts on any device:
        // `-debug.hingePosture partiallyOpen`.
        if let forced = Self.debugOverride {
            content.onAppear { action(forced) }
        } else {
            live(content)
        }
        #else
        live(content)
        #endif
    }

    @ViewBuilder
    private func live(_ content: Content) -> some View {
        // `DeviceHinge` ships in the iOS 27.1 SDK (SwiftUICore 8.0.85). CI builds
        // with Xcode 27.1, but local Xcode 27.0 builds must still compile, and both
        // toolchains report Swift 6.4, so the module version is the only reliable
        // compile-time gate.
        #if canImport(SwiftUICore, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            content.onHingeChange { _, new in action(HingePosture(new.hinge)) }
        } else {
            content
        }
        #else
        content
        #endif
    }

    #if DEBUG
    private static var debugOverride: HingePosture? {
        switch UserDefaults.standard.string(forKey: "debug.hingePosture") {
        case "closed": .closed
        case "partiallyOpen": .partiallyOpen
        case "fullyOpen": .fullyOpen
        default: nil
        }
    }
    #endif
}

#if canImport(SwiftUICore, _version: 8.0.85)
@available(iOS 27.1, *)
private extension HingePosture {
    /// `DeviceHinge.Status` is an open struct, not an enum — compare, don't switch.
    init(_ hinge: DeviceHinge?) {
        guard let status = hinge?.status else { self = .unavailable; return }
        self = status == .closed ? .closed
            : status == .partiallyOpen ? .partiallyOpen
            : status == .fullyOpen ? .fullyOpen
            : .unavailable
    }
}
#endif

extension CGSize {
    /// `self` when it has been measured, otherwise the key window's size.
    /// Lets `\.windowSize` readers work during the first layout pass, before
    /// the root has reported.
    @MainActor var orKeyWindowSize: CGSize {
        width > 0 && height > 0 ? self : WindowMetrics.bounds().size
    }
}

extension WindowMetrics {
    /// Whether `window` (or the key window) shows iPhone Duo's side rail on its right: a phone window whose right
    /// safe-area inset is wider than its left. Plain iPhones have no side insets in portrait and equal ones (the
    /// island's and its mirror) turned sideways; the Duo's rail column is one-sided, in portrait and in landscape (the
    /// unfolded display turned sideways is 951×669 with the rail on the right; turned the other way the rail sits on
    /// the left, which `sideRailActions` doesn't draw, so that stays the plain bar). Read from the window, not a view's
    /// geometry: a full-bleed screen (Terminal) reports no insets of its own.
    @MainActor static func hasSideRail(_ window: UIWindow? = nil) -> Bool {
        guard let window = window ?? keyWindow, window.traitCollection.userInterfaceIdiom == .phone else { return false }
        return window.safeAreaInsets.right > window.safeAreaInsets.left
    }
}

extension View {
    /// Keeps `isSideRail` in step with `WindowMetrics.hasSideRail()` as the window changes (fold, unfold, rotation).
    /// Seed the state with `WindowMetrics.hasSideRail()` rather than `false`, so the first layout is already right.
    ///
    /// A view that doesn't reach the rail (a card-sized sheet on the unfolded display turned sideways) reports no rail,
    /// so its ✕ stays in its own bar instead of being drawn beside it, outside the sheet, where it would be clipped.
    func tracksSideRail(_ isSideRail: Binding<Bool>) -> some View {
        background {
            Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                var rail = WindowMetrics.hasSideRail()
                if rail, let window = WindowMetrics.keyWindow, frame.width > 0 {
                    rail = frame.maxX >= window.bounds.width - window.safeAreaInsets.right - 2
                }
                if isSideRail.wrappedValue != rail { isSideRail.wrappedValue = rail }
            }
        }
    }
}

// The Duo side rail helpers (`isInSideRail`, `sideRailActions`, `sideRailSlot`) live in
// SenkoStyle/Components/SideRail.swift.
