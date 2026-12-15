import UIKit

/// The canvas's object menu as UIKit builds it (spec §5.2; rulings 8, 25): a deferred element that first lets the engine
/// select what is under the press (`DeckModel.selectAt`, the Select tool's own tap) unless the press is inside a
/// multi-selection (`SlideContextMenu.keepsSelection`), waits for the model, then lists SlideContextMenu's items for the new
/// selection with the engine's enabled states (an empty selection: Paste only). Ids `slides.menu.<action>`; the words are
/// the ribbon's. Android twin: SlidesCanvasMenu.kt.
@MainActor
enum SlidesCanvasMenu {
    /// One canvas's menu presses (DeckCanvas owns one): the latest press. A new press on that canvas, or its menu ending
    /// (`SlidesCanvasInputView.onMenuEnd`), makes every earlier one stale: its deferred work stops without selecting
    /// anything. Another canvas's presses never touch these.
    @MainActor
    final class Presses {
        private(set) var generation = 0
        fileprivate var pending: Task<Void, Never>?

        /// A new press: earlier ones are stale.
        @discardableResult func press() -> Press {
            invalidate()
            return Press(presses: self, generation: generation)
        }

        /// The menu went away (or a newer press came): whatever an earlier press still waits for never runs.
        func invalidate() {
            generation &+= 1
            pending?.cancel()
            pending = nil
        }
    }

    /// One press's token.
    @MainActor
    struct Press {
        let presses: Presses
        let generation: Int
        var isCurrent: Bool { generation == presses.generation }
    }

    /// The menu for a press at `point` (slide points) on the canvas whose presses are `presses`, or nil while a draw tool is on.
    static func configuration(model: DeckModel, router: SlidesRouter, at point: CGPoint, tolerance: Double,
                              presses: Presses) -> UIContextMenuConfiguration? {
        guard model.snapshot != nil, SlideCanvas.tool(touchTool: model.touchTool) == .select else { return nil }
        let token = presses.press()
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [UIDeferredMenuElement.uncached { completion in
                presses.pending?.cancel()
                presses.pending = Task { @MainActor in
                    completion(await load(model: model, router: router, at: point, tolerance: tolerance, press: token))
                }
            }])
        }
    }

    /// What the deferred element lists for press `press`: the items for the selection the press leaves (Paste only when
    /// it leaves none, or the model stayed busy), or nothing at all when the press went stale meanwhile.
    static func load(model: DeckModel, router: SlidesRouter, at point: CGPoint, tolerance: Double, press: Press,
                     timeout: Duration = .seconds(10)) async -> [UIMenuElement] {
        guard let kind = await select(model: model, at: point, tolerance: tolerance, timeout: timeout, live: { press.isCurrent }) else { return [] }
        return elements(SlideContextMenu.items(kind: kind, onObject: kind != .none), model: model, router: router)
    }

    /// Selects what a menu press at `point` is on and returns the selection's kind once the model is idle. The engine
    /// decides (ruling 25); a press inside a multi-selection keeps it. A text box the engine's tap puts under a caret is
    /// selected as a box instead (Task 3 carry), so the menu's Cut, Copy and Delete act on the box, not its text.
    ///
    /// nil: the press went stale while it waited (cancelled, `live` false — a newer press or the menu ended — or another
    /// deck is open); then it never runs `selectAt` or `edit.select`. `.none` without selecting: the model stayed busy for
    /// `timeout`, so the menu offers Paste only (disabled while busy) rather than items for a selection it couldn't make.
    static func select(model: DeckModel, at point: CGPoint, tolerance: Double, timeout: Duration = .seconds(10),
                       live: @escaping () -> Bool = { true }) async -> SlideSelectionFormat.Kind? {
        let project = model.snapshot?.projectID
        func current() -> Bool { !Task.isCancelled && live() && model.snapshot != nil && model.snapshot?.projectID == project }
        var idle = await waitIdle(model, timeout: timeout)
        guard current() else { return nil }
        guard idle else { return SlideSelectionFormat.Kind.none }
        let selected = model.state["slide"]["shapes"].array.filter { model.selected.contains($0["id"]) }
        if !SlideContextMenu.keepsSelection(press: point, selection: selected) {
            await model.selectAt(point, tolerance: tolerance)
            idle = await waitIdle(model, timeout: timeout)
            guard current() else { return nil }
            guard idle else { return SlideSelectionFormat.Kind.none }
            let selection = model.state["document"]["selection"]
            if selection["text"] != .null {
                await model.command("edit.select", ["ids": .array(selection["shapes"].array), "toggle": .bool(false)])
                idle = await waitIdle(model, timeout: timeout)
                guard current() else { return nil }
                guard idle else { return SlideSelectionFormat.Kind.none }
            }
        }
        return model.selectionFormat.kind
    }

    /// Waits up to `timeout` for the task in flight, so the selection and enabled states are the engine's latest. False
    /// when the model is still busy (or the wait was cancelled).
    private static func waitIdle(_ model: DeckModel, timeout: Duration) async -> Bool {
        let end = ContinuousClock.now + timeout
        while model.busy {
            guard ContinuousClock.now < end else { return false }
            do { try await Task.sleep(for: .milliseconds(30)) } catch { return false }
        }
        return true
    }

    /// Every element carries `slides.menu.<action>` — the `UIAction`s, the Paste `UICommand` and the Arrange `UIMenu` —
    /// through `UIMenuElement.accessibilityIdentifier` (UIAccessibilityIdentification, iOS 27 SDK; pre-flight C2).
    static func elements(_ items: [SlideContextMenu.Item], model: DeckModel, router: SlidesRouter) -> [UIMenuElement] {
        items.map { item in
            guard !item.children.isEmpty else { return element(item.action, model: model, router: router) }
            let menu = UIMenu(title: title(item.action), image: UIImage(systemName: symbol(item.action)),
                              children: item.children.map { element($0, model: model, router: router) })
            menu.accessibilityIdentifier = item.action.id
            return menu
        }
    }

    private static func element(_ action: SlideContextMenu.Action, model: DeckModel, router: SlidesRouter) -> UIMenuElement {
        // Ask Senko shows the Senko mark, never a sparkle (Ask Senko plan; .impeccable.md).
        let image = action == .askSenko ? SenkoMark.uiImage(size: .control) : UIImage(systemName: symbol(action))
        if action == .paste {
            let command = UICommand(title: title(.paste), image: image, action: #selector(UIResponderStandardEditActions.paste(_:)))
            command.attributes = enabled(.paste, model: model) ? [] : [.disabled]
            command.accessibilityIdentifier = action.id
            return command
        }
        let item = UIAction(title: title(action), image: image) { _ in run(action, model: model, router: router) }
        var attributes: UIMenuElement.Attributes = action == .delete ? [.destructive] : []
        if !enabled(action, model: model) { attributes.insert(.disabled) }
        item.attributes = attributes
        item.accessibilityIdentifier = action.id
        return item
    }

    private static func enabled(_ action: SlideContextMenu.Action, model: DeckModel) -> Bool {
        switch action {
        case .editText, .askSenko: !model.busy
        case .arrange: true
        default: action.command.map { model.enabled($0) } ?? false
        }
    }

    /// What a menu item does. Edit Text and Alt Text present a sheet; UIKit is still dismissing the menu when the action
    /// runs, so they wait a beat (a sheet asked for in the same turn can be dropped).
    static func run(_ action: SlideContextMenu.Action, model: DeckModel, router: SlidesRouter) {
        switch action {
        case .editText:
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { router.present { Task { await model.beginText() } } }
        case .altText:
            guard let control = SlideMoreTools.control(.id, "shape.altText", in: model.snapshot?.catalog ?? .null) else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { router.form(control) }
        case .askSenko:
            // UIKit is still dismissing the menu; the card opens with the selection on its chip (spec §4).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { model.openAsk(withSelection: true) }
        default:
            if let command = action.command { Task { await model.command(command) } }
        }
    }

    /// The ribbon's own words.
    static func title(_ action: SlideContextMenu.Action) -> String {
        switch action {
        case .cut: SlidesWords.tool(.cut).name
        case .copy: SlidesWords.tool(.copy).name
        case .paste: SlidesWords.tool(.paste).name
        case .duplicate: AppLocalized("Duplicate (object)")
        case .delete: AppLocalized("Delete")
        case .arrange: SlidesWords.tool(.arrange).name
        case .front, .forward, .backward, .back, .group, .ungroup: SlidesWords.arrange(action.rawValue)
        case .editText: SlidesWords.tool(.editText).name
        case .altText: SlidesWords.tool(.altText).name
        case .askSenko: AppLocalized("Ask Senko")
        }
    }

    static func symbol(_ action: SlideContextMenu.Action) -> String {
        switch action {
        case .cut: SlidesSymbols.tool(.cut)
        case .copy: SlidesSymbols.tool(.copy)
        case .paste: SlidesSymbols.tool(.paste)
        case .duplicate: "plus.square.on.square"
        case .delete: "trash"
        case .arrange: SlidesSymbols.tool(.arrange)
        case .front, .forward, .backward, .back, .group, .ungroup: SlidesSymbols.arrange(action.rawValue)
        case .editText: SlidesSymbols.tool(.editText)
        case .altText: SlidesSymbols.tool(.altText)
        // Kept only for callers that need an SF name; the menu shows the Senko mark.
        case .askSenko: "bubble.left.and.text.bubble.right"
        }
    }
}
