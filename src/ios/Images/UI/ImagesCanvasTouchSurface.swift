import SwiftUI
import UIKit

/// What a touch landing on the canvas does (Slides' palm rejection, `SlidesCanvasInputView.start`). With the system's
/// "Only Draw with Apple Pencil" (`UIPencilInteraction.prefersPencilOnlyDrawing`) only the Pencil (or a pointer) edits and
/// a finger pans; a finger or palm resting while the Pencil draws is ignored in either mode.
enum ImagesCanvasInput {
    enum Role: Equatable { case edit, pan, ignore }

    static func role(touchType: UITouch.TouchType, pencilOnly: Bool, pencilActive: Bool) -> Role {
        if pencilActive { return .ignore }
        if touchType == .direct, pencilOnly { return .pan }
        return .edit
    }

    /// The system setting, read when a touch lands (it can change while the editor is open).
    @MainActor static var prefersPencilOnly: Bool { UIPencilInteraction.prefersPencilOnlyDrawing }
}

/// A single native touch owner cancels edits as soon as a second finger arrives.
/// No paint/path/transform command is committed by a pinch, even after one finger lifts.
/// The Pencil draws on its own: fingers and palms resting meanwhile are ignored, and it takes over a finger's stroke.
/// A double tap with a finger fits the image (`onDoubleTap`). A long press or a secondary click opens the canvas menu
/// (`onMenu`, a `UIContextMenuInteraction`) while `menuEnabled` (tools whose press doesn't draw); the menu beginning
/// cancels the edit in progress, so the press never also commits a stroke or a Move drag.
/// A blank image's Add slot (`slot`, in this view's points) takes only a tap: the slot itself never takes a touch, so a
/// pinch, a pan, a double tap or a long press starting on it does what it does on the bare canvas; a single finger tap
/// inside it (once a double tap has failed) opens `slotMenu` there. `slotRequest` going up (VoiceOver's action) opens
/// it whenever the slot is drawn (`slotShown`), whatever tool is open: that path never looks at the touch rect.
struct ImagesCanvasTouchSurface: UIViewRepresentable {
    enum Phase { case began, moved, ended, cancelled }
    let identity: String
    let edits: Bool
    let single: (Phase, CGPoint, CanvasStylus?) -> Void
    let viewport: (CGFloat, CGSize) -> Void
    /// Whether a finger double tap fits (only with tools whose tap doesn't edit).
    var doubleTapFits = false
    var onDoubleTap: () -> Void = {}
    var menuEnabled = false
    var onMenu: (CGPoint) -> UIContextMenuConfiguration? = { _ in nil }
    /// The menu went away (dismissed, or an item ran): whatever its press still waits for is stale.
    var onMenuEnd: () -> Void = {}
    /// Any touch landing on the canvas (a tap, a pan or a stroke), before it does anything else.
    var onTouch: () -> Void = {}
    var onPencil: (CanvasPencilAction) -> Void = { _ in }
    var onHover: (CGPoint?) -> Void = { _ in }
    /// The Add slot's frame while it takes taps (nil: no slot, or a canvas tool owns the touch).
    var slot: CGRect? = nil
    /// The Add slot's frame while it is drawn, whether or not it takes taps (the menu's anchor).
    var slotShown: CGRect? = nil
    var slotMenu: () -> UIMenu = { UIMenu(children: []) }
    var slotRequest = 0

    func makeUIView(context: Context) -> TouchView { Self.makeTouchView() }

    static func makeTouchView() -> TouchView {
        let view = TouchView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        let tap = UITapGestureRecognizer(target: view, action: #selector(TouchView.doubleTapped))
        tap.numberOfTapsRequired = 2
        // Fingers only: the Pencil's strokes are never delayed by a tap recognizer.
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        tap.isEnabled = false
        view.addGestureRecognizer(tap)
        view.doubleTap = tap
        view.pencilInput.isDrawing = { [weak view] in view?.pencilDown == true }
        view.addInteraction(view.pencilInput.interaction)
        view.addGestureRecognizer(UIHoverGestureRecognizer(target: view, action: #selector(TouchView.hovered(_:))))
        // The slot's tap: one finger (or a pointer click) inside the slot, after a double tap has failed. It never
        // cancels the touches the view tracks (a tap with no edit tool does nothing else there).
        let slotTap = UITapGestureRecognizer(target: view, action: #selector(TouchView.slotTapped))
        slotTap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue),
                                     NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        slotTap.cancelsTouchesInView = false
        slotTap.require(toFail: tap)
        view.addGestureRecognizer(slotTap)
        view.slotTap = slotTap
        view.slotButton.showsMenuAsPrimaryAction = true
        view.slotButton.preferredMenuElementOrder = .fixed
        view.slotButton.isAccessibilityElement = false
        view.addSubview(view.slotButton)
        return view
    }
    func updateUIView(_ view: TouchView, context: Context) {
        if view.identity != identity { view.cancelEdit() }
        view.identity = identity
        view.edits = edits
        view.single = single
        view.viewport = viewport
        view.onDoubleTap = onDoubleTap
        view.doubleTap?.isEnabled = doubleTapFits
        view.onMenu = onMenu
        view.onMenuEnd = onMenuEnd
        view.onTouch = onTouch
        view.pencilInput.onAction = onPencil
        view.onHover = onHover
        view.menuEnabled = menuEnabled
        view.slotRect = slot
        view.slotShownRect = slotShown
        view.slotMenu = slotMenu
        if view.slotRequest != slotRequest {
            view.slotRequest = slotRequest
            // Not from inside a view update: the menu is presented on the next main-queue turn.
            DispatchQueue.main.async { [weak view] in view?.slotRequested() }
        }
    }

    final class TouchView: UIView, UIContextMenuInteractionDelegate {
        var identity = ""
        var edits = false
        var single: ((Phase, CGPoint, CanvasStylus?) -> Void)?
        var viewport: ((CGFloat, CGSize) -> Void)?
        var onDoubleTap: (() -> Void)?
        weak var doubleTap: UITapGestureRecognizer?
        weak var slotTap: UITapGestureRecognizer?
        var onMenu: ((CGPoint) -> UIContextMenuConfiguration?)?
        var onMenuEnd: (() -> Void)?
        var onTouch: (() -> Void)?
        var onHover: ((CGPoint?) -> Void)?
        /// The Add slot's tap rect (see the type's note): nil while a canvas tool owns the touch.
        var slotRect: CGRect?
        /// The drawn slot, and the invisible button its menu is shown from, over it.
        var slotShownRect: CGRect? {
            didSet {
                guard slotShownRect != oldValue else { return }
                slotButton.frame = slotShownRect ?? .zero
                slotButton.isHidden = slotShownRect == nil
            }
        }
        var slotMenu: (() -> UIMenu)?
        var slotRequest = 0
        let slotButton = UIButton(type: .custom)
        let pencilInput = CanvasPencilInput()
        var pencilDown: Bool { pencil != nil }
        var menuEnabled = false {
            didSet {
                guard menuEnabled != oldValue else { return }
                if menuEnabled { addInteraction(menuInteraction) } else { removeInteraction(menuInteraction) }
            }
        }
        private(set) lazy var menuInteraction = UIContextMenuInteraction(delegate: self)
        var pencilOnly: () -> Bool = { ImagesCanvasInput.prefersPencilOnly }
        /// Finger (and pointer) touches that pan, pinch or edit.
        private var touches: [ObjectIdentifier: CGPoint] = [:]
        /// Touches that do nothing until they lift: palms and fingers resting while the Pencil draws.
        private var ignored: Set<ObjectIdentifier> = []
        /// Finger touches that landed as pans (only the Pencil draws): one of them alone pans.
        private var panning: Set<ObjectIdentifier> = []
        private weak var pencil: UITouch?
        private var multiple = false
        private var editing = false

        func cancelEdit() {
            if editing { single?(.cancelled, .zero, nil) }
            editing = false
            // Keep the gesture cancelled until every finger is lifted.
            if !touches.isEmpty { multiple = true }
        }
        @objc func hovered(_ recognizer: UIHoverGestureRecognizer) {
            onHover?(CanvasHover.location(state: recognizer.state, zOffset: recognizer.zOffset, at: recognizer.location(in: self),
                                          preview: UIPencilInteraction.prefersHoverToolPreview))
        }
        /// Whether a tap at `point` is the slot's.
        func slotTapBegins(at point: CGPoint) -> Bool { slotRect?.contains(point) ?? false }
        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard recognizer === slotTap else { return super.gestureRecognizerShouldBegin(recognizer) }
            return slotTapBegins(at: recognizer.location(in: self))
        }
        /// The slot is drawn above this view but never takes a touch; neither does its button: every touch is this view's.
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let hit = super.hitTest(point, with: event)
            return hit === slotButton ? self : hit
        }
        /// Whether the Add menu opens: a tap needs the tap rect; a request (VoiceOver) needs only the slot drawn.
        func slotMenuOpens(request: Bool) -> Bool { request ? slotShownRect != nil : slotRect != nil }
        @objc func slotTapped() { presentSlotMenu(request: false) }
        func slotRequested() { presentSlotMenu(request: true) }
        private func presentSlotMenu(request: Bool) {
            guard slotMenuOpens(request: request), let menu = slotMenu?() else { return }
            slotButton.menu = menu
            slotButton.performPrimaryAction()
        }
        @objc func doubleTapped() {
            cancelEdit()
            onDoubleTap?()
        }
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                    configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
            // Asked early (before the press is long): a slow Move drag that started meanwhile goes on until the menu shows.
            onMenu?(location)
        }
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willDisplayMenuFor configuration: UIContextMenuConfiguration,
                                    animator: UIContextMenuInteractionAnimating?) {
            // The press that opened the menu never edits: its stroke or Move drag is cancelled (and stays so until lifted).
            cancelEdit()
        }
        func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
                                    animator: UIContextMenuInteractionAnimating?) {
            onMenuEnd?()
        }
        override func touchesBegan(_ new: Set<UITouch>, with event: UIEvent?) {
            onTouch?()
            let only = pencilOnly()
            for touch in new {
                let key = ObjectIdentifier(touch)
                let role = ImagesCanvasInput.role(touchType: touch.type, pencilOnly: only, pencilActive: pencil != nil)
                if role == .ignore { ignored.insert(key); continue }
                if touch.type == .pencil {
                    // The Pencil replaces a finger's stroke or pan (the palm landed first) and draws at once.
                    cancelEdit()
                    ignored.formUnion(touches.keys); touches.removeAll(); panning.removeAll(); multiple = false
                    pencil = touch
                    if edits { editing = true; single?(.began, touch.location(in: self), CanvasStylus(touch, in: self)) }
                    continue
                }
                touches[key] = touch.location(in: self)
                if role == .pan || !edits { panning.insert(key) }
                if touches.count > 1 { cancelEdit(); multiple = true }
                else if !multiple, role == .edit, edits { editing = true; single?(.began, touch.location(in: self), nil) }
            }
        }
        override func touchesMoved(_ moved: Set<UITouch>, with event: UIEvent?) {
            if let pencil, moved.contains(pencil) {
                if editing {
                    for sample in event?.coalescedTouches(for: pencil) ?? [pencil] { single?(.moved, sample.location(in: self), CanvasStylus(sample, in: self)) }
                }
                return
            }
            let fingers = moved.filter { touches[ObjectIdentifier($0)] != nil }
            guard !fingers.isEmpty else { return }
            let before = Array(touches.sorted { $0.key.hashValue < $1.key.hashValue }.map(\.value))
            for touch in fingers { touches[ObjectIdentifier(touch)] = touch.location(in: self) }
            let after = Array(touches.sorted { $0.key.hashValue < $1.key.hashValue }.map(\.value))
            if touches.count > 1, before.count == after.count {
                cancelEdit();multiple = true
                let a = before.prefix(2), b = after.prefix(2)
                let old = hypot(before[1].x-before[0].x,before[1].y-before[0].y)
                let distance = hypot(after[1].x-after[0].x,after[1].y-after[0].y)
                let dx = b.reduce(0){$0+$1.x}/2-a.reduce(0){$0+$1.x}/2
                let dy = b.reduce(0){$0+$1.y}/2-a.reduce(0){$0+$1.y}/2
                viewport?(old > 1 ? distance/old : 1, CGSize(width:dx,height:dy))
            } else if !multiple, let point = after.first {
                if editing {
                    if let touch = fingers.first, let samples = event?.coalescedTouches(for: touch) {
                        for sample in samples { single?(.moved,sample.location(in:self),nil) }
                    } else { single?(.moved,point,nil) }
                } else if let previous = before.first, let key = touches.keys.first, panning.contains(key) {
                    // No edit tool, or a finger while only the Pencil draws: one finger pans. A finger whose edit
                    // was cancelled mid-drag (the tool or image changed) doesn't start panning.
                    viewport?(1,CGSize(width:point.x-previous.x,height:point.y-previous.y))
                }
            }
        }
        override func touchesEnded(_ ended: Set<UITouch>, with event: UIEvent?) {
            for touch in ended {
                let key = ObjectIdentifier(touch)
                if touch === pencil {
                    pencil = nil
                    if editing { editing = false; single?(.ended, touch.location(in: self), CanvasStylus(touch, in: self)) }
                } else if ignored.remove(key) == nil {
                    if editing, !multiple, pencil == nil, touches[key] != nil {
                        editing = false;single?(.ended,touch.location(in:self),nil)
                    }
                    touches.removeValue(forKey:key)
                }
                panning.remove(key)
            }
            if touches.isEmpty { multiple = false; if pencil == nil { editing = false } }
        }
        override func touchesCancelled(_ cancelled: Set<UITouch>, with event: UIEvent?) {
            for touch in cancelled {
                let key = ObjectIdentifier(touch)
                if touch === pencil { cancelEdit(); pencil = nil }
                else if ignored.remove(key) == nil {
                    // A palm the system cancels doesn't end the Pencil's stroke.
                    if pencil == nil { cancelEdit() }
                    touches.removeValue(forKey:key)
                }
                panning.remove(key)
            }
            if touches.isEmpty { multiple = false }
        }
    }
}

/// The canvas menu as UIKit builds it (Slides' `SlidesCanvasMenu` pattern): a deferred element that first lets the model
/// commit an open free transform and, in Move with Auto-Select, pick the layer under the press (`prepareMenu`), then
/// lists `ImagesMenuAction`s for the layer that leaves, with the engine's enabled states. A press that went stale (a newer
/// press, or the menu ended) stops without touching the document. Ids `images.menu.<action>`.
@MainActor
enum ImagesCanvasMenu {
    /// One canvas's presses: a new press, or its menu ending, makes every earlier one stale.
    @MainActor
    final class Presses {
        private(set) var generation = 0
        fileprivate var pending: Task<Void, Never>?
        @discardableResult func press() -> Int {
            invalidate()
            return generation
        }
        func invalidate() {
            generation &+= 1
            pending?.cancel()
            pending = nil
        }
    }

    /// The menu for a press at `point` (document pixels; nil off the image).
    static func configuration(model: ImagesEditorModel, at point: CGPoint?, presses: Presses) -> UIContextMenuConfiguration? {
        let token = presses.press()
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [UIDeferredMenuElement.uncached { completion in
                presses.pending?.cancel()
                presses.pending = Task { @MainActor in
                    await model.waitUntilIdle()
                    guard !Task.isCancelled, token == presses.generation else { return completion([]) }
                    await model.prepareMenu(at: point)
                    guard !Task.isCancelled, token == presses.generation else { return completion([]) }
                    completion(elements(model: model))
                }
            }])
        }
    }

    static func elements(model: ImagesEditorModel) -> [UIMenuElement] {
        let items = model.menuItems
        var out: [UIMenuElement] = items.filter { !ImagesMenuAction.arrange.contains($0) && $0 != .askSenko }.map { element($0, model: model) }
        let arrange = UIMenu(title: AppLocalized("Arrange"), image: UIImage(systemName: "square.3.layers.3d"),
                             children: ImagesMenuAction.arrange.map { element($0, model: model) })
        arrange.accessibilityIdentifier = "images.menu.arrange"
        // Arrange after Duplicate and Delete, before Edit Contents (as the Layers panel orders them).
        let at = out.firstIndex { ($0 as? UIAction)?.accessibilityIdentifier == ImagesMenuAction.editContents.id } ?? out.endIndex
        out.insert(arrange, at: at)
        // Ask Senko ends the menu, in its own section (P4 Task 5).
        if items.contains(.askSenko) { out.append(UIMenu(options: .displayInline, children: [element(.askSenko, model: model)])) }
        return out
    }

    private static func element(_ action: ImagesMenuAction, model: ImagesEditorModel) -> UIMenuElement {
        let image = action == .askSenko ? (SenkoMark.uiImage(size: .control) ?? UIImage(systemName: action.symbol)) : UIImage(systemName: action.symbol)
        let item = UIAction(title: AppLocalized(action.title), image: image) { _ in
            if action == .askSenko {
                // UIKit is still dismissing the menu; the panel opens with the selection on its chip (as Slides).
                // Weak: the editor may close (and drop Ask) meanwhile; nothing then keeps it alive or reopens Ask on it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak model] in
                    guard let model, !model.isEnded else { return }
                    model.openAsk(withSelection: true)
                }
                return
            }
            Task { await model.menuAction(action) }
        }
        var attributes: UIMenuElement.Attributes = action == .delete ? [.destructive] : []
        if !model.menuEnabled(action) { attributes.insert(.disabled) }
        item.attributes = attributes
        item.accessibilityIdentifier = action.id
        return item
    }
}
