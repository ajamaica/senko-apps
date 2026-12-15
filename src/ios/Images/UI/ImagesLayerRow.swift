import SwiftUI

/// One Layers row (mockup 2): eye · (indent and disclosure) · thumbnail · name and summary · drag handle, or a lock
/// for the Background and position-locked layers. The selected row takes the ember fill and outline; a tap on its
/// name renames it in place.
struct ImagesLayerRow: View {
    let row: ImagesLayerRowModel
    let thumbnail: CGImage?
    /// Some row is a group: every row keeps the disclosure column, so thumbnails line up by depth.
    let hasGroups: Bool
    let renaming: Bool
    @Binding var draft: String
    var nameFocus: FocusState<Bool>.Binding
    /// A legal drop would land on this row here (drawn as a line, or an outline for "into").
    let dropEdge: ImagesLayerDropEdge?
    /// This row is being dragged this far (points).
    let dragOffset: CGFloat?
    let space: String
    let toggleVisible: () -> Void
    let toggleCollapsed: () -> Void
    let tapName: () -> Void
    let commitRename: () -> Void
    let cancelRename: () -> Void
    let dragChanged: (CGPoint, CGFloat) -> Void
    let dragEnded: () -> Void
    /// The drag was cancelled (the system took the touch): the row snaps back, nothing runs.
    let dragCancelled: () -> Void
    let moveUp: (() -> Void)?
    let moveDown: (() -> Void)?

    @GestureState private var dragging = false

    static let indent: CGFloat = 16
    private static let disclosureWidth: CGFloat = 28

    var body: some View {
        HStack(spacing: 4) {
            Button(action: toggleVisible) {
                Image(systemName: row.visible ? "eye" : "eye.slash").senkoIcon(SenkoIconSize.control)
                    .foregroundStyle(row.visible ? SenkoColor.ink : SenkoColor.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.visible ? "Hide \(row.name)" : "Show \(row.name)")
            .accessibilityIdentifier("images.layers.eye.\(row.id)")
            if row.depth > 0 { Color.clear.frame(width: CGFloat(row.depth) * Self.indent, height: 1).accessibilityHidden(true) }
            if row.isGroup {
                Button(action: toggleCollapsed) {
                    disclosureChevron(expanded: row.expanded, iconSize: SenkoIconSize.small, weight: .semibold)
                        .foregroundStyle(SenkoColor.secondary)
                        .frame(width: Self.disclosureWidth, height: 44)
                        // A 44 pt target: the hit area reaches into the gap toward the thumbnail (its trailing side).
                        .widenedHitArea(trailing: 44 - Self.disclosureWidth)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(row.expanded ? "Collapse" : "Expand (layer group)")
                .accessibilityValue(Text(verbatim: row.name))
                .accessibilityIdentifier("images.layers.disclosure.\(row.id)")
            } else if hasGroups {
                Color.clear.frame(width: Self.disclosureWidth, height: 1).accessibilityHidden(true)
            }
            ImagesLayerThumbnail(image: thumbnail, adjustment: row.kind == "Adjustment")
            name
            Spacer(minLength: 0)
            if row.locked {
                Image(systemName: "lock.fill").senkoIcon(SenkoIconSize.small).foregroundStyle(SenkoColor.secondary)
                    .frame(width: row.isBackground ? 44 : 20, height: 44)
                    .accessibilityLabel("Locked")
            }
            if !row.isBackground {
                Image(systemName: "line.3.horizontal").senkoIcon(SenkoIconSize.control).foregroundStyle(SenkoColor.secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
                            .updating($dragging) { _, state, _ in state = true }
                            .onChanged { dragChanged($0.location, $0.translation.height) }
                            .onEnded { _ in dragEnded() }
                    )
                    // A cancelled gesture never calls onEnded; its state resetting still clears the drag.
                    .onChange(of: dragging) { _, now in if !now { dragCancelled() } }
                    .accessibilityHidden(true)
                    .accessibilityIdentifier("images.layers.handle.\(row.id)")
            }
        }
        .padding(.trailing, SenkoSpace.s4)
        .background(row.selected ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay {
            if row.selected {
                RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember.opacity(0.35), lineWidth: SenkoBorder.regular)
            }
        }
        .overlay { dropIndicator }
        .background {
            if dragOffset != nil { RoundedRectangle(cornerRadius: SenkoRadius.md).fill(SenkoColor.surface).shadow(radius: 6, y: 2) }
        }
        .offset(y: dragOffset ?? 0)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var name: some View {
        if renaming {
            // The inline field takes the name's place; its label is its spoken name.
            SenkoField("Layer name", focused: true, showsLabel: false) {
                TextField("Layer name", text: $draft)
                    .focused(nameFocus)
                    .submitLabel(.done)
                    .autocorrectionDisabled()
                    .onSubmit(commitRename)
                    .onKeyPress(.escape) { cancelRename(); return .handled }
                    .accessibilityIdentifier("images.layers.rename")
            }
        } else {
            Button(action: tapName) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.name).senkoType(.headline, plain: true).lineLimit(1)
                        .foregroundStyle(row.visible ? SenkoColor.ink : SenkoColor.secondary)
                    Text(verbatim: row.summary).senkoType(.caption).lineLimit(1).foregroundStyle(SenkoColor.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: row.name))
            .accessibilityValue(Text(verbatim: row.summary))
            .accessibilityAddTraits(row.selected ? .isSelected : [])
            .accessibilityIdentifier("images.layers.row.\(row.id)")
            .accessibilityActions {
                if row.selected { Button("Rename", action: tapName) }
                // Locks are the engine's to judge (a refusal changes nothing); the Background has no step (ImagesLayerTree).
                if let moveUp { Button("Move Up", action: moveUp) }
                if let moveDown { Button("Move Down", action: moveDown) }
            }
        }
    }

    @ViewBuilder private var dropIndicator: some View {
        switch dropEdge {
        case .into: RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember, lineWidth: SenkoBorder.strong)
        case .above: VStack { SenkoColor.ember.frame(height: SenkoBorder.strong); Spacer(minLength: 0) }.offset(y: -1)
        case .below: VStack { Spacer(minLength: 0); SenkoColor.ember.frame(height: SenkoBorder.strong) }.offset(y: 1)
        case nil: EmptyView()
        }
    }
}

/// A layer's 40 pt thumbnail on a checkerboard (radius 8, 4 when small); an adjustment layer shows a symbol instead.
struct ImagesLayerThumbnail: View {
    let image: CGImage?
    let adjustment: Bool
    /// 40 in a Layers row; the canvas bar's chip uses a smaller one.
    var side: CGFloat = 40
    var body: some View {
        ZStack {
            if adjustment {
                SenkoColor.raised
                Image(systemName: "slider.horizontal.3").senkoIcon(SenkoIconSize.inline).foregroundStyle(SenkoColor.secondary)
            } else {
                ImagesCheckerboard(square: ImagesCanvasStyle.thumbnailSquare)
                if let image { Image(decorative: image, scale: 1).resizable().interpolation(.medium).aspectRatio(contentMode: .fit) }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side < 40 ? SenkoRadius.xs : SenkoRadius.sm))
        .overlay {
            RoundedRectangle(cornerRadius: side < 40 ? SenkoRadius.xs : SenkoRadius.sm).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline)
        }
        .accessibilityHidden(true)
    }
}

extension View {
    /// Widens the hit area sideways (a target larger than the glyph's frame, never taller) without changing layout.
    /// `leading` and `trailing` are padding, so they follow the reading direction by layout, for drawing and hit testing
    /// alike, rather than relying on how a custom content `Shape` drawing past its rect is mirrored
    /// (ImagesHitAreaDirectionTests).
    func widenedHitArea(leading: CGFloat = 0, trailing: CGFloat = 0) -> some View {
        widened(leading: leading, trailing: trailing) { $0.contentShape(Rectangle()) }
    }

    /// The widened area as a view `mark` decorates (the hit area's content shape; a fill in tests), laid out as `self`.
    func widened<V: View>(leading: CGFloat, trailing: CGFloat, _ mark: (AnyView) -> V) -> some View {
        mark(AnyView(padding(.leading, leading).padding(.trailing, trailing)))
            .padding(.leading, -leading)
            .padding(.trailing, -trailing)
    }
}
