import SwiftUI
import UIKit

/// The slide's input layer (spec §5.1–5.2; rulings 8, 9, 17). One finger or the Pencil draws or selects through the
/// model's gesture (the same engine ops as before); two fingers, a trackpad or a mouse wheel pan while a pinch zooms (both at
/// once); a long press or a secondary click opens the object menu (`UIContextMenuInteraction`, Select tool only). A second
/// touch of the stroke's own type, a pan, a pinch or the menu cancels a stroke in progress, so it never commits; a finger or
/// palm resting while the Pencil draws doesn't (palm rejection). With a draw tool and the system's "Only Draw with Apple
/// Pencil", a finger pans instead of drawing (Photos' rule, `ImagesCanvasInput`); Select, Shape and Text still take fingers.
/// Every touch that lands on the slide is a canvas touch (`onTouch`), the fingers that start a pan or a pinch included.
/// Hidden from VoiceOver: the canvas's representation lists the objects.
struct SlidesCanvasInput: UIViewRepresentable {
    var onStroke: (SlidesCanvasInputView.Phase, CGPoint, CanvasStylus?) -> Void
    var onPan: (CGSize, UIGestureRecognizer.State) -> Void
    var onPinch: (CGFloat, UIGestureRecognizer.State, CGPoint) -> Void
    var onMenu: (CGPoint) -> UIContextMenuConfiguration?
    /// The view the touch landed on, so the canvas can tell the editor's own text inputs from anything else's.
    var onTouch: (SlidesCanvasInputView) -> Void
    var canPaste: () -> Bool
    var onPaste: () -> Void
    /// The menu went away (dismissed, or an item ran): its deferred work is stale.
    var onMenuEnd: () -> Void = {}
    /// The long-press menu is on only with the Select tool (a long press while drawing is ink).
    var menuEnabled: Bool
    /// A draw tool is chosen: "Only Draw with Apple Pencil" applies.
    var drawing = false
    var onPencil: (CanvasPencilAction) -> Void = { _ in }
    var onHover: (CGPoint?) -> Void = { _ in }

    func makeUIView(context: Context) -> SlidesCanvasInputView {
        let view = SlidesCanvasInputView(frame: .zero)
        update(view)
        return view
    }

    func updateUIView(_ view: SlidesCanvasInputView, context: Context) { update(view) }

    private func update(_ view: SlidesCanvasInputView) {
        view.onStroke = onStroke
        view.onPan = onPan
        view.onPinch = onPinch
        view.onMenu = onMenu
        view.onTouch = onTouch
        view.canPaste = canPaste
        view.onPaste = onPaste
        view.onMenuEnd = onMenuEnd
        view.menuEnabled = menuEnabled
        view.drawing = drawing
        view.pencilInput.onAction = onPencil
        view.onHover = onHover
    }
}

final class SlidesCanvasInputView: UIView, UIContextMenuInteractionDelegate, UIGestureRecognizerDelegate {
    enum Phase: Equatable { case began, moved, ended, cancelled }

    /// What a touch that lands does to the stroke.
    enum Start: Equatable {
        /// It starts a stroke.
        case track
        /// It is ignored: a finger or palm resting while the Pencil draws.
        case ignore
        /// It ends the stroke in progress without a gesture (or starts none): a second touch of its type, two fingers.
        case cancel
        /// It ends the stroke in progress without a gesture and starts its own: the Pencil landing on a finger's or a
        /// palm's stroke (the palm landed first), so the Pencil's stroke begins at once.
        case replace
    }

    /// The stroke rule (palm rejection). `tracking`: the type of the stroke's touch, if one is down; `sameTypeDown`: how
    /// many touches of the new touch's type are down, the new one included.
    /// `fingerPans`: a finger doesn't draw at all (`fingerPans(pencilOnly:drawing:)`).
    static func start(tracking: UITouch.TouchType?, new: UITouch.TouchType, sameTypeDown: Int, fingerPans: Bool = false) -> Start {
        if fingerPans, new == .direct { return .ignore }
        if let tracking {
            if tracking == .pencil { return new == .pencil ? .cancel : .ignore }
            return new == .pencil && sameTypeDown == 1 ? .replace : .cancel
        }
        return sameTypeDown > 1 ? .cancel : .track
    }

    static func fingerPans(pencilOnly: Bool, drawing: Bool) -> Bool { pencilOnly && drawing }

    var onStroke: (Phase, CGPoint, CanvasStylus?) -> Void = { _, _, _ in }
    var onPan: (CGSize, UIGestureRecognizer.State) -> Void = { _, _ in }
    var onPinch: (CGFloat, UIGestureRecognizer.State, CGPoint) -> Void = { _, _, _ in }
    var onMenu: (CGPoint) -> UIContextMenuConfiguration? = { _ in nil }
    var onTouch: (SlidesCanvasInputView) -> Void = { _ in }
    var canPaste: () -> Bool = { false }
    var onPaste: () -> Void = {}
    var onMenuEnd: () -> Void = {}
    var onHover: (CGPoint?) -> Void = { _ in }
    var drawing = false
    /// The system setting, read when a touch lands (it can change while the editor is open).
    var pencilOnly: () -> Bool = { ImagesCanvasInput.prefersPencilOnly }
    let pencilInput = CanvasPencilInput()
    private var fingerPans: Bool { Self.fingerPans(pencilOnly: pencilOnly(), drawing: drawing) }
    var menuEnabled = true {
        didSet {
            guard menuEnabled != oldValue else { return }
            if menuEnabled { addInteraction(menuInteraction) } else { removeInteraction(menuInteraction) }
        }
    }
    var hasMenuInteraction: Bool { interactions.contains { $0 === menuInteraction } }

    private(set) lazy var menuInteraction = UIContextMenuInteraction(delegate: self)
    private(set) var panRecognizer: UIPanGestureRecognizer!
    private(set) var pinchRecognizer: UIPinchGestureRecognizer!
    private weak var tracking: UITouch?

    /// The Slides editor this view is in: the outermost controller containing it (the cover DeckScreen is presented in).
    /// What it presents (its sheets) is the editor too.
    var editorController: UIViewController? {
        var responder: UIResponder? = self
        while let next = responder?.next {
            if var controller = next as? UIViewController {
                while let parent = controller.parent { controller = parent }
                return controller
            }
            responder = next
        }
        return nil
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        // Fingers, trackpads and mice pan and zoom; the Pencil never does, so a palm and the Pencil aren't two fingers.
        let touchTypes = [UITouch.TouchType.direct, .indirect, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.minimumNumberOfTouches = 2
        pan.allowedScrollTypesMask = .all
        pan.allowedTouchTypes = touchTypes
        pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.allowedTouchTypes = touchTypes
        pinch.delegate = self
        addGestureRecognizer(pan)
        addGestureRecognizer(pinch)
        panRecognizer = pan
        pinchRecognizer = pinch
        addInteraction(menuInteraction)
        pencilInput.isDrawing = { [weak self] in self?.tracking != nil }
        addInteraction(pencilInput.interaction)
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouch(self)
        guard let touch = touches.first(where: { $0.type == .pencil }) ?? touches.first else { return }
        let down = (event?.allTouches ?? touches).union(touches)
            .filter { $0.type == touch.type && $0.phase != .ended && $0.phase != .cancelled }.count
        let fingerPans = self.fingerPans
        // The Pencil takes over from a finger panning (the palm landed first), as it does from a finger's stroke.
        if fingerPans, touch.type == .pencil, panRecognizer.state == .began || panRecognizer.state == .changed {
            panRecognizer.isEnabled = false
            panRecognizer.isEnabled = true
        }
        switch Self.start(tracking: tracking?.type, new: touch.type, sameTypeDown: down, fingerPans: fingerPans) {
        case .ignore: return
        case .cancel: cancelStroke()
        case .replace:
            cancelStroke()
            tracking = touch
            onStroke(.began, touch.location(in: self), CanvasStylus(touch, in: self))
        case .track:
            tracking = touch
            onStroke(.began, touch.location(in: self), CanvasStylus(touch, in: self))
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracking, touches.contains(tracking) else { return }
        for sample in event?.coalescedTouches(for: tracking) ?? [tracking] { onStroke(.moved, sample.location(in: self), CanvasStylus(sample, in: self)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracking, touches.contains(tracking) else { return }
        self.tracking = nil
        onStroke(.ended, tracking.location(in: self), CanvasStylus(tracking, in: self))
    }

    /// Only the stroke's own touch cancels it (a palm the system cancels doesn't).
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let tracking, touches.contains(tracking) else { return }
        cancelStroke()
    }

    /// Ends a stroke without a gesture.
    func cancelStroke() {
        guard tracking != nil else { return }
        tracking = nil
        onStroke(.cancelled, .zero, nil)
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        // In the window's space: this view moves with the pan.
        let translation = recognizer.translation(in: window)
        pan(recognizer.state, by: CGSize(width: translation.x, height: translation.y))
    }

    @objc private func pinched(_ recognizer: UIPinchGestureRecognizer) {
        pinch(recognizer.state, scale: recognizer.scale, at: recognizer.location(in: self))
    }

    /// A pan step: its start cancels a stroke in progress.
    func pan(_ state: UIGestureRecognizer.State, by translation: CGSize) {
        if state == .began { cancelStroke() }
        onPan(translation, state)
    }

    /// A pinch step: its start cancels a stroke in progress. `at` is where the fingers are, in this view (it covers the
    /// slide box and moves with the pan); it is reported from the view's centre, and none is the centre (S4 carry).
    func pinch(_ state: UIGestureRecognizer.State, scale: CGFloat, at location: CGPoint? = nil) {
        if state == .began { cancelStroke() }
        let point = location.map { CGPoint(x: $0.x - bounds.midX, y: $0.y - bounds.midY) } ?? .zero
        onPinch(scale, state, point)
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        onHover(CanvasHover.location(state: recognizer.state, zOffset: recognizer.zOffset, at: recognizer.location(in: self),
                                     preview: UIPencilInteraction.prefersHoverToolPreview))
    }

    /// A finger pans alone while it can't draw (one touch, not two). A pointer's drag still draws then, and a palm under
    /// the Pencil moves nothing.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === panRecognizer else { return true }
        let fingerPans = self.fingerPans
        panRecognizer.minimumNumberOfTouches = fingerPans ? 1 : 2
        return !fingerPans || (touch.type == .direct && tracking?.type != .pencil)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !(gestureRecognizer === panRecognizer && panRecognizer.minimumNumberOfTouches == 1 && tracking?.type == .pencil)
    }

    /// Two fingers pan while they pinch (ruling 9); nothing else runs alongside them.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        let ours: [UIGestureRecognizer] = [panRecognizer, pinchRecognizer]
        return ours.contains { $0 === gestureRecognizer } && ours.contains { $0 === other }
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        cancelStroke()
        return onMenu(location)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                animator: UIContextMenuInteractionAnimating?) {
        onMenuEnd()
    }

    // The menu's Paste is the standard paste: (no Allow Paste question); the key host answers it as well, whichever UIKit asks.
    override func paste(_ sender: Any?) { onPaste() }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        action == #selector(UIResponderStandardEditActions.paste(_:)) ? canPaste() : super.canPerformAction(action, withSender: sender)
    }
}
