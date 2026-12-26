import QuartzCore
import UIKit

/// The view the terminal grid is drawn in.
final class TerminalMetalLayerView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.isOpaque = true
        // Until the next frame a resized view shows the last one unstretched.
        metalLayer.contentsGravity = .topLeft
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
}

/// Reports when a touch starts and when the last one ends. It never
/// recognises, so no other gesture waits for it or is blocked by it.
final class TerminalTouchHoldRecognizer: UIGestureRecognizer {
    var onTouchDown: (() -> Void)?
    var onTouchEnd: (() -> Void)?

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    /// Another gesture taking over must not hide the end of the touch.
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if !hasTouches(besides: touches, in: event) { onTouchDown?() }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if !hasTouches(besides: touches, in: event) { onTouchEnd?() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if !hasTouches(besides: touches, in: event) { onTouchEnd?() }
    }

    override func reset() {
        super.reset()
        onTouchEnd?()
    }

    private func hasTouches(besides touches: Set<UITouch>, in event: UIEvent) -> Bool {
        (event.touches(for: self) ?? []).subtracting(touches)
            .contains { $0.phase != .ended && $0.phase != .cancelled }
    }
}

/// A display link's target. The link keeps its target alive, so it is this
/// and not the view.
@MainActor
final class TerminalFrameTick: NSObject {
    private let onTick: () -> Void

    init(_ onTick: @escaping () -> Void) {
        self.onTick = onTick
    }

    @objc func tick() { onTick() }
}
