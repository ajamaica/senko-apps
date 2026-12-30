import SwiftUI

/// Where a dragged row lands on another: above or below it (in display order, top first), or inside a group.
enum ImagesLayerDropEdge: String, Sendable { case above, below, into }

/// One Layers panel row. `parent`/`index`: its group and its place among that group's children, top first;
/// `ancestors`: every enclosing group, outermost first.
struct ImagesLayerRowModel: Identifiable, Equatable, Sendable {
    let id: UInt64
    let depth: Int
    let parent: UInt64?
    let ancestors: [UInt64]
    let index: Int
    let isGroup: Bool
    let expanded: Bool
    let name: String
    let summary: String
    let kind: String
    let hasMask: Bool
    let locked: Bool
    let isBackground: Bool
    let visible: Bool
    let selected: Bool
}

/// The Layers panel's rules, apart from the view: the row list (indent, summary, collapse) and which drops are legal.
enum ImagesLayerTree {
    static func rows(document: ImagesDocument, collapsed: Set<UInt64>) -> [ImagesLayerRowModel] {
        var rows: [ImagesLayerRowModel] = []
        let bottom = document.layers.last?.id
        func walk(_ layers: [ImagesDocument.Layer], ancestors: [UInt64]) {
            for (index, layer) in layers.enumerated() {
                let group = layer.kind == "Group"
                let open = group && !collapsed.contains(layer.id)
                let background = ancestors.isEmpty && layer.id == bottom && isBackground(layer)
                rows.append(ImagesLayerRowModel(
                    id: layer.id, depth: ancestors.count, parent: ancestors.last, ancestors: ancestors, index: index,
                    isGroup: group, expanded: open, name: layer.name, summary: summary(layer), kind: layer.kind,
                    hasMask: layer.hasMask, locked: background || layer.locks?.all == true || layer.locks?.position == true,
                    isBackground: background, visible: layer.visible,
                    selected: layer.selected || layer.id == document.activeLayer))
                if open { walk(layer.children ?? [], ancestors: ancestors + [layer.id]) }
            }
        }
        walk(document.layers, ancestors: [])
        return rows
    }

    /// Photoshop's locked Background (upstream's `is_background`): only ever the bottom top-level layer.
    static func isBackground(_ layer: ImagesDocument.Layer) -> Bool {
        layer.name == "Background" && layer.kind == "Pixel" && layer.locks?.transparency == true && layer.locks?.position == true
    }

    /// "Pixel · Multiply · 60%": the kind, then the blend unless it is the default, then the opacity under 100%.
    static func summary(_ layer: ImagesDocument.Layer) -> String {
        var parts = [kindTitle(layer.kind)]
        if layer.blend != (layer.kind == "Group" ? "Pass Through" : "Normal") {
            let key = ImagesBlendMode.forLayer(layer.blend).map { $0.title == "Normal" ? "Normal (blend mode)" : $0.title } ?? layer.blend
            parts.append(Bundle.main.localizedString(forKey: key, value: layer.blend, table: nil))
        }
        if layer.opacity < 0.995 { parts.append(layer.opacity.formatted(.percent.precision(.fractionLength(0)))) }
        return parts.dropFirst().reduce(parts[0]) { String(localized: "\($0) · \($1)") }
    }

    static func kindTitle(_ kind: String) -> String {
        switch kind {
        case "Pixel": String(localized: "Pixel (layer kind)")
        case "Group": String(localized: "Group")
        case "Adjustment": String(localized: "Adjustment (layer kind)")
        case "Fill": String(localized: "Fill (layer kind)")
        case "Type": String(localized: "Type (layer kind)")
        case "Shape": String(localized: "Shape")
        case "Smart Object": String(localized: "Smart Object")
        default: kind
        }
    }

    /// The engine's `layer.moveTo` for `moving` dropped on `rows[row]` at `edge`, or nil when it is refused: onto
    /// itself or into (beside) its own descendant, the Background moving, anything going under the Background, into a
    /// layer that is not a group, or a drop that leaves it where it is. Other locks are the engine's to judge (an engine
    /// refusal snaps the row back). `.below` a group means below its whole subtree.
    static func drop(_ moving: UInt64, onto row: Int, edge: ImagesLayerDropEdge, rows: [ImagesLayerRowModel]) -> (target: UInt64, position: String)? {
        guard rows.indices.contains(row), let source = rows.first(where: { $0.id == moving }) else { return nil }
        let target = rows[row]
        if target.id == moving || target.ancestors.contains(moving) || source.isBackground { return nil }
        if target.isBackground, edge != .above { return nil }
        if edge == .into, !target.isGroup { return nil }
        if edge == .into, source.parent == target.id, source.index == 0 { return nil }
        if edge != .into, source.parent == target.parent {
            if edge == .above, source.index == target.index - 1 { return nil }
            if edge == .below, source.index == target.index + 1 { return nil }
        }
        return (target.id, edge.rawValue)
    }

    /// A drop carried as the target layer's id (never a row index): resolved against the rows as they are now, and refused
    /// when the image is no longer the one the drag (or VoiceOver step) began on (`began` vs `now`) or the target is gone.
    /// Android twin: ImagesLayerTree.release.
    static func release(_ moving: UInt64, target: UInt64, edge: ImagesLayerDropEdge, rows: [ImagesLayerRowModel],
                        began: ImagesVersion?, now: ImagesVersion) -> (target: UInt64, position: String)? {
        guard let began, began == now, let row = rows.firstIndex(where: { $0.id == target }) else { return nil }
        return drop(moving, onto: row, edge: edge, rows: rows)
    }

    /// The version a drag holds once the rename it committed as it started has finished: adopted only when the rename
    /// succeeded (`own` is not nil) and ran from the very version the drag `began` on, so the new revision is the drag's
    /// own doing; a failed, stale or refused rename adopts nothing, and whatever is current then refuses the drop.
    static func adopt(_ began: ImagesVersion?, own: ImagesOwnEdit?) -> ImagesVersion? {
        if let own, let began, began == own.ranFrom { own.produced } else { began }
    }

    /// Where a drag at `y` lands: the row nearest `y` (ignoring the dragged row, whose frame follows the finger) and the
    /// part of it: a group's middle third is "into", otherwise its upper or lower half. Just below an expanded group's
    /// header is its top ("into"), where the indicator is drawn, not below its whole subtree. Nil when nothing is shown.
    static func dropTarget(at y: CGFloat, frames: [UInt64: CGRect], rows: [ImagesLayerRowModel], moving: UInt64) -> (row: Int, edge: ImagesLayerDropEdge)? {
        let shown = rows.indices.compactMap { index in rows[index].id == moving ? nil : frames[rows[index].id].map { (index, $0) } }
        func distance(_ frame: CGRect) -> CGFloat { y < frame.minY ? frame.minY - y : (y >= frame.maxY ? y - frame.maxY : 0) }
        guard let hit = shown.min(by: { distance($0.1) < distance($1.1) }) else { return nil }
        let row = rows[hit.0], fraction = min(1, max(0, (y - hit.1.minY) / max(1, hit.1.height)))
        if row.isGroup, fraction > 0.3, fraction < 0.7 { return (hit.0, .into) }
        if fraction >= 0.5 { return (hit.0, row.isGroup && row.expanded ? .into : .below) }
        return (hit.0, .above)
    }

    /// VoiceOver's Move Up: above the previous sibling (stepping over a whole group); nil at the top of its level or
    /// when the move is refused.
    static func moveUp(_ id: UInt64, rows: [ImagesLayerRowModel]) -> (row: Int, edge: ImagesLayerDropEdge)? {
        step(id, by: -1, edge: .above, rows: rows)
    }
    /// Move Down: below the next sibling (and its subtree); nil at the bottom of its level or when refused.
    static func moveDown(_ id: UInt64, rows: [ImagesLayerRowModel]) -> (row: Int, edge: ImagesLayerDropEdge)? {
        step(id, by: 1, edge: .below, rows: rows)
    }
    private static func step(_ id: UInt64, by delta: Int, edge: ImagesLayerDropEdge, rows: [ImagesLayerRowModel]) -> (row: Int, edge: ImagesLayerDropEdge)? {
        guard let source = rows.first(where: { $0.id == id }),
              let index = rows.firstIndex(where: { $0.parent == source.parent && $0.index == source.index + delta }),
              drop(id, onto: index, edge: edge, rows: rows) != nil else { return nil }
        return (index, edge)
    }

    /// The inline rename's name: trimmed; nil when that is empty or the name it already has.
    static func renamed(_ text: String, from current: String) -> String? {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == current ? nil : name
    }
}

/// The Layers tool's panel, Photoshop's arrangement on every layout (Android's ImagesLayersPanel): the selected layer's
/// Blend and Opacity on one line, the rows in their own scroller (at least three shown, up to `rowsMaxHeight`), then an
/// icon toolbar of its actions and the Add (+) menu. Rows rename inline, drag to reorder by their handle, and groups fold.
struct ImagesLayersPanel: View {
    @Bindable var model: ImagesEditorModel
    let addPhoto: () -> Void
    let addFile: () -> Void
    var rowsMaxHeight: CGFloat = .infinity

    /// The phone panel's share of the height (P3's 55% left the canvas about 15%). Android twin:
    /// ImagesEditorLayout.PHONE_LAYERS_SHARE.
    static let phoneShare: CGFloat = 0.45
    /// The studio shell's panel header on one line: its buttons and the space around them.
    static let panelHeader = SenkoControl.hitArea + SenkoSpace.s8 * 2
    /// The phone panel around its rows: the panel's header, Blend + Opacity (44), the hairline and toolbar (1 + 44), the
    /// three 4pt gaps between them and the scroll's 8pt bottom margin.
    static let phoneChrome: CGFloat = panelHeader + 44 + 1 + 44 + 3 * 4 + 8
    /// The wide panel around its rows: its header (56), the Blend + Opacity line, the hairline and toolbar, the gaps
    /// between them and the bottom margin.
    static let wideChrome: CGFloat = 56 + 44 + 1 + 44 + 12 + 8
    /// The least share of the editor the canvas keeps beside the phone panel.
    static let phoneMinCanvasShare: CGFloat = 0.3
    /// What lies between the picture and the panel: the canvas card's inset and Fit's margin inside it.
    static let canvasSurround = SenkoSpace.s8 * 2
    /// The phone panel's height cap (its header included) for an editor `editor` tall over a tool strip `strip` tall, in
    /// a window `window` tall: 45% of the editor, or enough for three rows if that is more, but never past 45% of the
    /// window with the space over it, nor so much that the canvas keeps less than `phoneMinCanvasShare` (a landscape
    /// phone, the keyboard up for Ask): there the rows give way, and scroll. Android's phoneLayersMaxHeight
    /// (ImagesEditorLayout) has no window cap: its header is shorter.
    static func phoneMaxHeight(editor: CGFloat, strip: CGFloat, window: CGFloat) -> CGFloat {
        let wanted = max(editor * phoneShare, phoneChrome + rowHeight * 3)
        return max(0, min(wanted, window * phoneShare - canvasSurround, editor * (1 - phoneMinCanvasShare) - strip))
    }
    /// The most the phone panel's rows take, the rest of `phoneMaxHeight` being its chrome; one row at least.
    static func phoneRowsMaxHeight(editor: CGFloat, strip: CGFloat, window: CGFloat) -> CGFloat {
        max(rowHeight, phoneMaxHeight(editor: editor, strip: strip, window: window) - phoneChrome)
    }
    /// How many whole rows a phone panel `panel` tall shows (the last row needs no gap under it).
    static func phoneRowsShown(panel: CGFloat) -> Int { Int((panel - phoneChrome + 2) / rowHeight) }

    struct Adjustment { let kind: String; let title: String; let symbol: String }
    /// The Add menu's adjustment layers (`layer.newAdjustmentLayer.<kind>`); titles are the curated catalog keys.
    static let adjustments: [Adjustment] = [
        .init(kind: "curves", title: "Curves", symbol: "point.topleft.down.to.point.bottomright.curvepath"),
        .init(kind: "levels", title: "Levels", symbol: "chart.bar"),
        .init(kind: "hueSaturation", title: "Hue and saturation", symbol: "paintpalette"),
        .init(kind: "brightnessContrast", title: "Brightness and contrast", symbol: "sun.max"),
        .init(kind: "exposure", title: "Exposure", symbol: "plusminus.circle"),
        .init(kind: "vibrance", title: "Vibrance", symbol: "drop.halffull"),
        .init(kind: "blackWhite", title: "Black and white", symbol: "circle.lefthalf.filled"),
        .init(kind: "invert", title: "Invert", symbol: "circle.righthalf.filled.inverse"),
    ]

    /// This panel, as the owner of the model's rename in progress (`ImagesEditorModel.layerRename`).
    @State private var panelID = UUID()
    /// The field's text, typed here (writing the model on every keystroke re-renders the panel mid-typing and drops fast
    /// keys) and handed to the model's rename whenever this panel lets it go or commits it.
    @State private var draft = ""
    @FocusState private var nameFocused: Bool
    @State private var visible: Set<UInt64> = []
    @State private var frames: [UInt64: CGRect] = [:]
    @State private var drag: Drag?
    @State private var autoScroll: Task<Void, Never>?
    /// The rows' own scroller (only the rows scroll) and their laid-out height.
    @State private var rowsScroll = ScrollPosition(edge: .top)
    @State private var rowsBox = ImagesLayersRowsScrollBox()
    @State private var rowsContentHeight = ImagesLayersPanel.rowHeight * 3
    @Environment(\.displayScale) private var displayScale
    /// A row's height and the gap under it (`ImagesLayerRow`'s 52pt, 2pt spacing).
    static let rowHeight: CGFloat = 54

    /// The scroll view the rows sit in, as the drag sees it: the rows' own.
    private var scroller: ImagesLayersRowsScroller {
        let position = $rowsScroll
        return ImagesLayersRowsScroller(box: rowsBox) { y in position.wrappedValue.scrollTo(y: y) }
    }

    /// A row being dragged: the finger (`location`, in the scroll viewport), how far it moved, how far the list scrolled
    /// under it meanwhile, the image it began on, and the legal drop it would make, by the target layer's id (re-resolved
    /// against the rows on release, as Android's `ImagesLayerTree.release`).
    struct Drag: Equatable {
        let id: UInt64
        var location: CGFloat
        var translation: CGFloat
        var began: ImagesVersion?
        var scrolled: CGFloat = 0
        var target: UInt64?
        var edge: ImagesLayerDropEdge?
        var offset: CGFloat { translation + scrolled }
    }

    var body: some View {
        let rows = model.layerRows
        content(rows)
        .onChange(of: nameFocused) { _, focused in
            // Focus alone never commits: a resign while the field is still here (a scroll, a menu or another control,
            // a re-render racing the keyboard) leaves the rename open with its text. Return, another row, the canvas,
            // another tool, Done or the panel going away apply it. The editor stays in typing mode meanwhile.
            model.textEditing = focused || model.layerRename?.owner == panelID
        }
        // The rename ended elsewhere (Undo, a History jump, its layer gone, another image): the field lets go.
        .onChange(of: model.layerRename == nil) { _, ended in if ended { nameFocused = false } }
        // The panel this one took over from handed its last text over as it went away.
        .onChange(of: model.layerRename?.draft) { _, text in
            if let text, model.layerRename?.owner == panelID, text != draft { draft = text }
        }
        .onAppear {
            // The layout switched mid-rename: this panel takes over the field with what was typed.
            if model.claimLayerRename(panelID) {
                draft = model.layerRename?.draft ?? ""
                ownRenameText()
                Task { @MainActor in nameFocused = true }
            }
        }
        .onDisappear {
            // The panel went away mid-drag (tool switch, panel closed, layout switch): its gesture never ends, so release
            // here; nothing is dropped. A rename commits only if no other panel takes it over.
            dragCancelled()
            model.releaseLayerRename(panelID, draft: draft)
            model.textEditing = false
        }
    }

    /// One Blend + Opacity line, the rows in their own scroller, the icon toolbar.
    private func content(_ rows: [ImagesLayerRowModel]) -> some View {
        let shown = Self.rowHeight * CGFloat(min(rows.count, 3))
        return VStack(alignment: .leading, spacing: 4) {
            if let layer = model.snapshot.document?.active {
                HStack(spacing: 8) {
                    blendMenu(layer).frame(maxWidth: .infinity, alignment: .leading)
                    ImagesLayerOpacity(layer: layer, model: model).id(layer.id).frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
            }
            ScrollView {
                rowList(rows).padding(.horizontal, 16)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsContentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .modifier(ImagesLayersRowsScrolling(position: $rowsScroll, box: rowsBox))
            // As tall as the rows, at least three of them when there are, up to `rowsMaxHeight` (which only a squeezed
            // panel sets below three rows).
            .frame(height: min(rowsMaxHeight, max(shown, rowsContentHeight)))
            .accessibilityIdentifier("images.panel.layers.rows")
            SenkoColor.line.frame(height: 1 / displayScale)
            HStack(spacing: 0) {
                if let layer = model.snapshot.document?.active {
                    toolbar(layer, background: rows.first { $0.id == layer.id }?.isBackground == true)
                }
                addMenu.frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 8)
        }
        // images.panel.layers: the panel itself (Blend line to toolbar) on every layout, as on Android; its rows scroller
        // is images.panel.layers.rows.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("images.panel.layers")
    }

    /// Every row is laid out (a dragged row must outlive scrolling), but only those on screen ask for thumbnails.
    private func rowList(_ rows: [ImagesLayerRowModel]) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                layerRow(row, index: index, rows: rows)
            }
        }
        .onChange(of: ThumbnailKey(visible: visible, revision: model.snapshot.version.revision, rows: rows.map(\.id)), initial: true) { _, key in
            frames = frames.filter { key.rows.contains($0.key) }
            // The dragged row went away (undo, collapse, an agent edit): the drag ends with nothing run.
            if let dragged = drag?.id, !key.rows.contains(dragged) { dragCancelled() }
            requestThumbnails(rows)
        }
    }

    /// The selected layer's blend menu: its icon and value only (the label "Blend mode" is spoken), so the value stays
    /// readable in the half-width slot ("Pass Through", "Hindurchwirken"). A group's menu starts with Pass Through.
    private func blendMenu(_ layer: ImagesDocument.Layer) -> some View {
        let value = ImagesBlendMode.forLayer(layer.blend)?.displayTitle ?? LocalizedStringKey(layer.blend)
        return Menu {
            ForEach(ImagesBlendMode.menu(group: layer.kind == "Group")) { mode in
                Button { Task { await model.run("layer.setProps", ["blend": .string(mode.layer)]) } } label: {
                    if layer.blend == mode.layer { Label(mode.displayTitle, systemImage: "checkmark") } else { Text(mode.displayTitle) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "square.2.layers.3d").senkoIcon(SenkoIconSize.inline).accessibilityHidden(true)
                Text(value).senkoType(.headline, plain: true).lineLimit(1).senkoFit(.moderate)
                Image(systemName: "chevron.up.chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold)
            }.foregroundStyle(SenkoColor.ember).frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("Blend mode").accessibilityValue(value)
        .accessibilityIdentifier("images.panel.layers.blend")
    }

    private struct ThumbnailKey: Equatable { let visible: Set<UInt64>; let revision: UInt64; let rows: [UInt64] }

    /// The rows on screen, top first; adjustment layers draw a symbol instead.
    private func requestThumbnails(_ rows: [ImagesLayerRowModel]) {
        model.thumbnails.request(rows.filter { visible.contains($0.id) && $0.kind != "Adjustment" }.map(\.id),
                                 revision: model.snapshot.version.revision)
    }

    private func layerRow(_ row: ImagesLayerRowModel, index: Int, rows: [ImagesLayerRowModel]) -> some View {
        ImagesLayerRow(
            row: row, thumbnail: model.thumbnails.thumbnail(for: row.id), hasGroups: rows.contains(where: \.isGroup),
            renaming: model.layerRename?.id == row.id,
            draft: $draft, nameFocus: $nameFocused,
            dropEdge: drag?.target == row.id ? drag?.edge : nil, dragOffset: drag?.id == row.id ? drag?.offset : nil,
            space: ImagesLayersRowsScroller.space,
            toggleVisible: { Task { await model.run("layer.setProps", ["layer": .number(Double(row.id)), "visible": .bool(!row.visible)]) } },
            toggleCollapsed: { model.toggleCollapsed(row.id) },
            tapName: { tapName(row) },
            commitRename: { commitRename() },
            cancelRename: { model.cancelLayerRename(); nameFocused = false },
            dragChanged: { location, translation in dragChanged(row, location: location.y, translation: translation) },
            dragEnded: { dragEnded() },
            dragCancelled: { dragCancelled() },
            moveUp: ImagesLayerTree.moveUp(row.id, rows: rows).map { step in { Task { await model.reorderLayer(row.id, onto: step.row, edge: step.edge) } } },
            moveDown: ImagesLayerTree.moveDown(row.id, rows: rows).map { step in { Task { await model.reorderLayer(row.id, onto: step.row, edge: step.edge) } } }
        )
        .zIndex(drag?.id == row.id ? 1 : 0)
        .onScrollVisibilityChange(threshold: 0.01) { shown in
            if shown { visible.insert(row.id) } else { visible.remove(row.id) }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(ImagesLayersRowsScroller.space)) } action: { frames[row.id] = $0 }
    }

    private func tapName(_ row: ImagesLayerRowModel) {
        if row.selected {
            // Begin first: a rename open on another layer is applied with what the field shows now.
            model.beginLayerRename(row.id, name: row.name, owner: panelID)
            draft = row.name
            ownRenameText()
            Task { @MainActor in nameFocused = true }
        } else {
            let rename = model.commitLayerRename(draft: draft)
            Task { await rename?.value; await model.run("layer.select", ["layer": .number(Double(row.id))]) }
        }
    }

    /// Lets a commit from outside the field read what is typed here.
    private func ownRenameText() {
        let text = $draft
        model.layerRenameSource = (panelID, { text.wrappedValue })
    }

    private func commitRename() {
        model.commitLayerRename(draft: draft)
        nameFocused = false
    }

    // MARK: Drag to reorder

    private func dragChanged(_ row: ImagesLayerRowModel, location: CGFloat, translation: CGFloat) {
        // A drag holds the autosave like a canvas gesture: a save starting mid-drag would disable the panel and cancel it.
        let starting = drag == nil
        if starting { model.layerDragBegan() }
        var next = drag?.id == row.id ? drag! : Drag(id: row.id, location: location, translation: translation, began: model.snapshot.version)
        next.location = location; next.translation = translation
        drag = resolved(next)
        updateAutoScroll()
        // An open rename commits first: its new revision is this drag's own, so the drag adopts it once it lands (a drop
        // released before then is refused, the image being busy). Android twin: ImagesLayerTree.adopt.
        if starting, let rename = model.commitLayerRename(draft: draft) {
            nameFocused = false
            let id = row.id
            Task { @MainActor in
                let own = await rename.value
                if var current = drag, current.id == id { current.began = ImagesLayerTree.adopt(current.began, own: own); drag = current }
            }
        }
    }

    /// The drag's legal target now (none: the release snaps back).
    private func resolved(_ value: Drag) -> Drag {
        var value = value
        let rows = model.layerRows
        value.target = nil; value.edge = nil
        if let hit = ImagesLayerTree.dropTarget(at: value.location, frames: frames, rows: rows, moving: value.id),
           ImagesLayerTree.drop(value.id, onto: hit.row, edge: hit.edge, rows: rows) != nil {
            value.target = rows[hit.row].id; value.edge = hit.edge
        }
        return value
    }

    /// Near the inspector's top or bottom edge the list scrolls under the finger (the panel scrolls with the inspector).
    private func updateAutoScroll() {
        guard autoScroll == nil, drag != nil, scroller.viewport > 0 else { return }
        let scroller = scroller
        autoScroll = Task { @MainActor in
            while !Task.isCancelled, let current = drag {
                let zone: CGFloat = 44
                let step: CGFloat = current.location < zone ? -8 : (current.location > scroller.viewport - zone ? 8 : 0)
                if step == 0 { break }
                let moved = scroller.scrollBy(step)
                if moved == 0 { break }
                var next = current
                next.scrolled += moved
                drag = next
                try? await Task.sleep(for: .milliseconds(16))
                if let latest = drag { drag = resolved(latest) }
            }
            autoScroll = nil
        }
    }

    /// The release: a legal drop is one step; anything else snaps back with no change.
    private func dragEnded() {
        autoScroll?.cancel(); autoScroll = nil
        guard let ended = drag else { return }
        withSenkoAnimation(.standard) { drag = nil }
        model.layerDragEnded()
        guard let target = ended.target, let edge = ended.edge else { return }
        // By id against the rows and image as they are now; a drag that began on another image is refused.
        Task { await model.reorderLayer(ended.id, target: target, edge: edge, began: ended.began) }
    }

    private func dragCancelled() {
        autoScroll?.cancel(); autoScroll = nil
        guard drag != nil else { return }
        withSenkoAnimation(.standard) { drag = nil }
        model.layerDragEnded()
    }

    // MARK: Actions

    /// The four actions as icon buttons, each with its spoken label, a pointer tooltip and the large content viewer
    /// (Android's toolbar: TalkBack label and long-press tooltip).
    @ViewBuilder private func toolbar(_ layer: ImagesDocument.Layer, background: Bool) -> some View {
        tool("Duplicate (layer)", symbol: "plus.square.on.square", id: "images.layers.dup") { await model.run("layer.duplicate") }
        tool(layer.hasMask ? "Remove mask" : "Add mask", symbol: "circle.square", id: "images.layers.mask") {
            await model.run(layer.hasMask ? "layer.layerMask.delete" : "layer.layerMask.revealAll")
        }
        tool("Group", symbol: "folder.badge.plus", id: "images.layers.group") {
            await model.run("layer.groupLayers", ["layer": .number(Double(layer.id))])
        }.disabled(background)
        tool("Delete", symbol: "trash", role: .destructive, id: "images.layers.delete") { await model.deleteActiveLayer() }
    }

    private func tool(_ title: LocalizedStringKey, symbol: String, role: ButtonRole? = nil, id: String,
                      action: @escaping () async -> Void) -> some View {
        SenkoIconButton(symbol, label: title, fillSlot: true, tone: role == .destructive ? .error : .ink, role: role) { Task { await action() } }
        .help(title)
        .accessibilityIdentifier(id)
    }

    /// The one Add menu (`ImagesAddMenu`): the canvas bar's + Add and the blank slot list the same items.
    private var addMenu: some View {
        Menu {
            ImagesAddMenuItems(model: model, addPhoto: addPhoto, addFile: addFile)
        } label: {
            Image(systemName: "plus").senkoIcon(SenkoIconSize.control, weight: .semibold).foregroundStyle(SenkoColor.ember)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        // Icon only, like the toolbar beside it: spoken, a pointer tooltip and the large content viewer.
        .help("Add")
        .accessibilityLabel("Add")
        .accessibilityShowsLargeContentViewer { Label("Add", systemImage: "plus") }
        .accessibilityIdentifier("images.layers.add")
        .disabled(model.busy || model.formChangeWaits)
    }
}

/// The inspector's scroll geometry, updated as it scrolls without invalidating any view.
@MainActor final class ImagesLayersRowsScrollBox {
    var geometry: ScrollGeometry?
}

/// The inspector's scroll view, as the Layers panel's drag sees it: its coordinate space (the visible viewport), that
/// viewport's height and a way to scroll it. Without one (height 0) the drag never auto-scrolls.
struct ImagesLayersRowsScroller {
    static let space = "images.layers.rows.scroll"
    var box: ImagesLayersRowsScrollBox?
    var scrollTo: @MainActor (CGFloat) -> Void = { _ in }

    @MainActor var viewport: CGFloat { box?.geometry?.containerSize.height ?? 0 }

    /// Scrolls by `delta` points within the content; returns how far it actually moved.
    @MainActor func scrollBy(_ delta: CGFloat) -> CGFloat {
        guard let now = box?.geometry else { return 0 }
        let lower = -now.contentInsets.top
        let upper = max(lower, now.contentSize.height + now.contentInsets.bottom - now.containerSize.height)
        let target = min(upper, max(lower, now.contentOffset.y + delta))
        guard target != now.contentOffset.y else { return 0 }
        scrollTo(target)
        return target - now.contentOffset.y
    }
}

