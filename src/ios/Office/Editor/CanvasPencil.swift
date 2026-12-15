import Observation
import SwiftUI
import UIKit

/// What the Pencil adds to a sample of a stroke. A finger or a pointer has none, and draws at a constant width.
struct CanvasStylus: Equatable {
    /// How far the stroke swells, 0.25…1: resting lightly stays visible, and an ordinary firm stroke (about half the
    /// Pencil's range) reaches full width.
    var pressure: Double
    /// The lean in degrees, along x and y (the engine's W3C `tiltX` and `tiltY`).
    var tiltX: Double
    var tiltY: Double

    init?(_ touch: UITouch, in view: UIView) {
        guard touch.type == .pencil else { return nil }
        let azimuth = touch.azimuthAngle(in: view)
        self.init(force: Double(touch.force), maximum: Double(touch.maximumPossibleForce),
                  altitude: Double(touch.altitudeAngle), azimuth: Double(azimuth))
    }

    init(force: Double, maximum: Double, altitude: Double, azimuth: Double) {
        pressure = maximum > 0 ? 0.25 + 0.75 * min(1, max(0, force / maximum) / 0.5) : 1
        let lean = 1 / tan(max(altitude, 0.01))
        tiltX = atan(lean * cos(azimuth)) * 180 / .pi
        tiltY = atan(lean * sin(azimuth)) * 180 / .pi
    }
}

/// What the Pencil's double tap or squeeze asks of a canvas: the action chosen in Settings › Apple Pencil, in the
/// canvas's own terms. A system shortcut runs without the app, and Ignore does nothing.
enum CanvasPencilAction: Equatable {
    case eraser, previousTool, palette

    init?(preferred: UIPencilPreferredAction) {
        switch preferred {
        case .switchEraser: self = .eraser
        case .switchPrevious: self = .previousTool
        case .showColorPalette, .showInkAttributes, .showContextualPalette: self = .palette
        default: return nil
        }
    }
}

/// The Pencil's double tap and squeeze for a canvas view, which adds `interaction` and says when it is drawing: a squeeze
/// during a stroke doesn't change the tool under it.
@MainActor
final class CanvasPencilInput: NSObject, UIPencilInteractionDelegate {
    var isDrawing: () -> Bool = { false }
    var onAction: (CanvasPencilAction) -> Void = { _ in }
    private(set) lazy var interaction = UIPencilInteraction(delegate: self)

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        perform(UIPencilInteraction.preferredTapAction)
    }

    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        if squeeze.phase == .ended { perform(UIPencilInteraction.preferredSqueezeAction) }
    }

    func perform(_ preferred: UIPencilPreferredAction) {
        guard !isDrawing(), let action = CanvasPencilAction(preferred: preferred) else { return }
        onAction(action)
    }
}

/// Where the Pencil hovers over a canvas. A small object of its own: only the ring reads it, so the hover doesn't run the
/// canvas's body 120 times a second.
@Observable
@MainActor
final class CanvasHover {
    var location: CGPoint?

    /// Where a hover recognizer's update puts the ring: nowhere for a pointer (no height over the screen), once the
    /// hover ends, or with Hover Tool Preview off in Settings.
    static func location(state: UIGestureRecognizer.State, zOffset: CGFloat, at point: CGPoint, preview: Bool) -> CGPoint? {
        guard preview, zOffset > 0, state == .began || state == .changed else { return nil }
        return point
    }
}

/// The tool's footprint under a hovering Pencil, in two tones so it reads on any picture or slide.
struct CanvasHoverRing: View {
    let hover: CanvasHover
    let diameter: CGFloat

    var body: some View {
        if let location = hover.location {
            // style: exception (Document and canvas content: the Pencil hover ring's light tone over the canvas)
            Circle().strokeBorder(.white, lineWidth: 2)
                // style: exception (Document and canvas content: the Pencil hover ring's dark tone over the canvas)
                .overlay(Circle().strokeBorder(.black, lineWidth: 1))
                .frame(width: diameter, height: diameter)
                .position(location)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
