import SwiftUI
import UIKit

/// The one Add menu: the canvas bar's + Add pill, the blank image's slot and the Layers panel's + all list these items,
/// in this order, from this definition: Image ▸ (From Photos, From Files), Empty layer, Text, Adjustment ▸ (the
/// adjustment layers the engine offers now), Group. Text opens the Text tool. SwiftUI menus show it through
/// `ImagesAddMenuItems`; the blank slot, which the canvas's touch surface opens on a tap, through `uiMenu`.
/// Android twin: ImagesAddMenu.kt.
enum ImagesAddMenu {
    enum Action: Equatable { case photo, file, layer, text, adjustment(String), group }

    struct Entry: Identifiable {
        let id: String
        /// A Localizable.xcstrings key.
        let title: String
        let symbol: String
        /// What VoiceOver says when it differs from the title.
        var spoken: String? = nil
        var action: Action? = nil
        var children: [Entry] = []
    }

    /// The items. `enabledCommands`: the engine's enabled command ids; only those adjustment layers are listed.
    static func entries(enabledCommands: Set<String>) -> [Entry] {
        [
            Entry(id: "images.addImage", title: "Image", symbol: "photo.badge.plus", children: [
                Entry(id: "images.add.photos", title: "From Photos", symbol: "photo.on.rectangle", action: .photo),
                Entry(id: "images.add.files", title: "From Files", symbol: "folder", action: .file),
            ]),
            Entry(id: "images.layers.add.layer", title: "Empty layer", symbol: "square.dashed", spoken: "Add layer", action: .layer),
            Entry(id: "images.layers.add.text", title: "Text", symbol: "textformat", action: .text),
            Entry(id: "images.layers.add.adjustment", title: "Adjustment (layer kind)", symbol: "slider.horizontal.3",
                  children: ImagesLayersPanel.adjustments
                    .filter { enabledCommands.contains("layer.newAdjustmentLayer.\($0.kind)") }
                    .map { Entry(id: "images.layers.add.\($0.kind)", title: $0.title, symbol: $0.symbol, action: .adjustment($0.kind)) }),
            Entry(id: "images.layers.add.group", title: "Group", symbol: "folder", spoken: "Add group", action: .group),
        ]
    }

    @MainActor static func entries(model: ImagesEditorModel) -> [Entry] {
        entries(enabledCommands: Set(model.commands.filter(\.enabled).map(\.id)))
    }

    @MainActor static func perform(_ action: Action, model: ImagesEditorModel, addPhoto: () -> Void, addFile: () -> Void) {
        switch action {
        case .photo: addPhoto()
        case .file: addFile()
        case .text: model.openTool(.text)
        case .layer: Task { await model.run("layer.new.layer") }
        case .group: Task { await model.run("layer.new.group") }
        case .adjustment(let kind): Task { await model.run("layer.newAdjustmentLayer.\(kind)") }
        }
    }

    /// The same items as a UIKit menu (the blank slot's). Everything is disabled while the model is busy or a command's settings hold a change, as the
    /// SwiftUI entry points are.
    @MainActor static func uiMenu(model: ImagesEditorModel, addPhoto: @escaping () -> Void, addFile: @escaping () -> Void) -> UIMenu {
        func element(_ entry: Entry) -> UIMenuElement {
            let image = UIImage(systemName: entry.symbol)
            let title = AppLocalized(String.LocalizationValue(entry.title))
            if !entry.children.isEmpty || entry.action == nil {
                let menu = UIMenu(title: title, image: image, children: entry.children.map(element))
                menu.accessibilityIdentifier = entry.id
                return menu
            }
            let item = UIAction(title: title, image: image) { [weak model] _ in
                guard let model, let action = entry.action else { return }
                perform(action, model: model, addPhoto: addPhoto, addFile: addFile)
            }
            item.accessibilityIdentifier = entry.id
            if let spoken = entry.spoken { item.accessibilityLabel = AppLocalized(String.LocalizationValue(spoken)) }
            if model.busy || model.formChangeWaits { item.attributes = .disabled }
            return item
        }
        return UIMenu(children: entries(model: model).map(element))
    }
}

/// The Add menu's content for a SwiftUI `Menu` (the + Add pill and the Layers +).
// style: exception (System alerts, menus and lists: the rows and submenus of a system Menu; draws nothing of its own)
struct ImagesAddMenuItems: View {
    let model: ImagesEditorModel
    let addPhoto: () -> Void
    let addFile: () -> Void

    var body: some View {
        ForEach(ImagesAddMenu.entries(model: model)) { entry in item(entry) }
    }

    private func item(_ entry: ImagesAddMenu.Entry) -> AnyView {
        if !entry.children.isEmpty || entry.action == nil {
            return AnyView(Menu(LocalizedStringKey(entry.title), systemImage: entry.symbol) {
                ForEach(entry.children) { child in item(child) }
            }.accessibilityIdentifier(entry.id))
        }
        return AnyView(Button {
            if let action = entry.action { ImagesAddMenu.perform(action, model: model, addPhoto: addPhoto, addFile: addFile) }
        } label: {
            Label(LocalizedStringKey(entry.title), systemImage: entry.symbol)
        }
        .accessibilityLabel(Text(LocalizedStringKey(entry.spoken ?? entry.title)))
        .accessibilityIdentifier(entry.id))
    }
}
