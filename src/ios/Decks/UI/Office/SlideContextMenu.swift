import CoreGraphics
import Foundation

/// The canvas's object menu (spec §5.2; ruling 8): Cut, Copy, Paste, Duplicate, Delete, Arrange ▸, Edit Text, Alt Text, Ask Senko (last, Ask Senko plan ruling 15), ids
/// `slides.menu.<action>`; and whether a press keeps a multi-selection. Pure; pinned by
/// src/shared/decks/ui/canvas-cases.json. Android twin: decks/office/SlideContextMenu.kt.
enum SlideContextMenu {
    enum Action: String, CaseIterable, Hashable {
        case cut, copy, paste, duplicate, delete, arrange, front, forward, backward, back, group, ungroup
        case editText = "edittext", altText = "alttext", askSenko = "asksenko"

        var id: String { "slides.menu." + rawValue }

        /// The catalog command it runs; nil for Arrange (a submenu), Edit Text (the native text editor, `ui.textDraft`) and
        /// Ask Senko (its card).
        var command: String? {
            switch self {
            case .cut: "edit.cut"
            case .copy: "edit.copy"
            case .paste: "edit.paste"
            case .duplicate: "edit.duplicate"
            case .delete: "edit.delete"
            case .arrange, .editText, .askSenko: nil
            case .front: "arrange.bringToFront"
            case .forward: "arrange.bringForward"
            case .backward: "arrange.sendBackward"
            case .back: "arrange.sendToBack"
            case .group: "arrange.group"
            case .ungroup: "arrange.ungroup"
            case .altText: "shape.altText"
            }
        }
    }

    struct Item: Equatable {
        var action: Action
        var children: [Action] = []
    }

    /// Arrange ▸'s items (the ribbon's Arrange ▾ keeps rotate, flip, align and distribute).
    static let arrange: [Action] = [.front, .forward, .backward, .back, .group, .ungroup]

    /// The menu for a selection kind. `onObject`: the press was on an object; empty slide area offers Paste and Ask Senko.
    static func items(kind: SlideSelectionFormat.Kind, onObject: Bool) -> [Item] {
        guard onObject, kind != .none else { return [Item(action: .paste), Item(action: .askSenko)] }
        var items: [Item] = [.cut, .copy, .paste, .duplicate, .delete].map { Item(action: $0) }
        items.append(Item(action: .arrange, children: arrange))
        if kind == .text || kind == .shape { items.append(Item(action: .editText)) }
        if kind != .mixed { items.append(Item(action: .altText)) }
        items.append(Item(action: .askSenko))
        return items
    }

    /// Whether a press keeps the selection as it is instead of tapping: two or more objects are selected and the press is
    /// inside one of their frames (`box` turned by `rotation`, degrees clockwise about its centre; edges belong to the box),
    /// so Group still works from the menu. `selection` is the selected shapes' snapshot summaries. Everything else is
    /// decided by the engine: the menu opens after `DeckModel.selectAt` (S3 plan ruling 25).
    static func keepsSelection(press: CGPoint, selection: [DeckValue]) -> Bool {
        guard selection.count >= 2 else { return false }
        return selection.contains { object in
            let box = object["box"].array.map(\.number)
            guard box.count == 4 else { return false }
            let (x, y, w, h) = (box[0], box[1], box[2], box[3])
            let cx = x + w / 2, cy = y + h / 2
            let angle = -object["rotation"].number * .pi / 180
            let dx = Double(press.x) - cx, dy = Double(press.y) - cy
            let lx = cx + dx * cos(angle) - dy * sin(angle)
            let ly = cy + dx * sin(angle) + dy * cos(angle)
            return lx >= x && lx <= x + w && ly >= y && ly <= y + h
        }
    }
}
