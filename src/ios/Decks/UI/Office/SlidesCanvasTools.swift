import SwiftUI

/// The canvas's floating control (docs/design/senko-style.md, "Office app shell"): Select Multiple and Draw ▾ in one
/// capsule at the canvas's top-trailing corner, over the slide's surround, with no room kept for it. Draw ▾ lists the six
/// draw tools and shows the current or last one; while one is on, Select heads the list and goes back to selecting. The
/// zoom is in the Document menu. Its glyphs stop growing at xxxLarge (a toolbar's; the large content viewer shows each
/// control's name and symbol bigger). Android twin: SlidesCanvasTools.kt.
struct SlidesCanvasTools: View {
    @Bindable var model: DeckModel
    /// The last draw tool used, for Draw's face, per scene.
    @SceneStorage("slides.lastDrawTool") private var lastDrawRaw = SlideCanvas.Tool.pen.rawValue

    private var tool: SlideCanvas.Tool { SlideCanvas.tool(touchTool: model.touchTool) }
    private var face: SlideCanvas.Tool { SlideCanvas.drawFace(current: tool, last: SlideCanvas.Tool(rawValue: lastDrawRaw)) }
    private var multipleState: String { model.multiselect ? AppLocalized("On") : AppLocalized("Off") }
    /// Draw ▾'s items: Select, the way back, only while something is being drawn.
    private var choices: [SlideCanvas.Tool] { (tool.isDraw ? [.select] : []) + SlideCanvas.drawTools }

    var body: some View {
        HStack(spacing: 0) {
            Button { multiple.wrappedValue.toggle() } label: {
                segment(on: model.multiselect) { Image(systemName: SlidesCanvasWords.multipleSymbol) }
            }
            .buttonStyle(.plain)
            .accessibilityShowsLargeContentViewer { Label(AppLocalized("Select Multiple"), systemImage: SlidesCanvasWords.multipleSymbol) }
            .accessibilityLabel(AppLocalized("Select Multiple"))
            .accessibilityValue(multipleState)
            .accessibilityAddTraits(model.multiselect ? .isSelected : [])
            .accessibilityIdentifier("slides.canvas.tool.select.multiple")
            separator
            Menu {
                ForEach(choices, id: \.self) { item in
                    Button { choose(item) } label: {
                        Label(SlidesCanvasWords.tool(item), systemImage: item == tool ? "checkmark" : SlidesCanvasWords.symbol(item))
                    }
                    .accessibilityIdentifier(item.id)
                }
            } label: {
                segment(on: tool.isDraw) { Image(systemName: SlidesCanvasWords.symbol(face)); chevron }
            }
            .accessibilityShowsLargeContentViewer { Label(SlidesCanvasWords.tool(face), systemImage: SlidesCanvasWords.symbol(face)) }
            .accessibilityLabel(AppLocalized("Draw"))
            .accessibilityValue(SlidesCanvasWords.tool(face))
            .accessibilityAddTraits(tool.isDraw ? .isSelected : [])
            .accessibilityIdentifier("slides.canvas.tool.draw")
            .popover(isPresented: $model.showsPencilTools) { pencilTools }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .background(SenkoColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AppLocalized("Canvas Tools"))
        .accessibilityIdentifier("slides.canvas.tools")
        // The Pencil switches tools too: Draw's face follows it.
        .onChange(of: model.touchTool) { if tool.isDraw { lastDrawRaw = tool.rawValue } }
    }

    /// Draw ▾'s list for the Pencil's palette action (a SwiftUI `Menu` can't be opened from code).
    private var pencilTools: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(choices, id: \.self) { item in
                Button {
                    choose(item)
                    model.showsPencilTools = false
                } label: {
                    Label(SlidesCanvasWords.tool(item), systemImage: item == tool ? "checkmark" : SlidesCanvasWords.symbol(item))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .accessibilityAddTraits(item == tool ? .isSelected : [])
                .accessibilityIdentifier("slides.canvas.pencil.\(item.rawValue)")
            }
        }
        .foregroundStyle(SenkoColor.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .presentationCompactAdaptation(.popover)
    }

    /// Select Multiple: turning it on also chooses Select, the only tool it means something for.
    private var multiple: Binding<Bool> {
        Binding(get: { model.multiselect }, set: { on in
            model.multiselect = on
            if on { model.touchTool = SlideCanvas.Tool.select.touchTool }
        })
    }

    private var chevron: some View { Image(systemName: "chevron.down").senkoIcon(SenkoIconSize.small, weight: .semibold) }

    private func segment<Face: View>(on: Bool, @ViewBuilder _ face: () -> Face) -> some View {
        HStack(spacing: 2) { face() }
            .foregroundStyle(on ? SenkoColor.ember : SenkoColor.ink)
            .padding(.horizontal, SenkoSpace.s8)
            .frame(minWidth: SenkoControl.hitArea, minHeight: SenkoControl.hitArea)
            .background(on ? SenkoColor.ember.opacity(SenkoOpacity.toneFill) : .clear, in: Capsule())
            .contentShape(Capsule())
            .hoverEffect(.highlight)
    }

    private var separator: some View { Rectangle().fill(SenkoColor.line).frame(width: 1, height: 24).accessibilityHidden(true) }

    private func choose(_ item: SlideCanvas.Tool) {
        Self.choose(item, in: model)
        if item.isDraw { lastDrawRaw = item.rawValue }
    }

    /// Draw ▾'s choice: a draw tool also ends Select Multiple, so Select's face and the toggle aren't lit beside it.
    static func choose(_ item: SlideCanvas.Tool, in model: DeckModel) {
        model.touchTool = item.touchTool
        if item.isDraw { model.multiselect = false }
    }
}

/// The freeform path's Finish / Close / Cancel while a path is being drawn (ruling 12). A row, or a column when the row
/// doesn't fit (a phone at a large text size).
struct SlidesPathRow: View {
    let model: DeckModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 4) { buttons }
            VStack(alignment: .trailing, spacing: 0) { buttons }
        }
        .padding(.horizontal, 4)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
    }

    @ViewBuilder private var buttons: some View {
        button(AppLocalized("Finish Path"), "slides.canvas.tool.path.finish") { await model.finishPath() }
        button(AppLocalized("Close Path"), "slides.canvas.tool.path.close") { await model.finishPath(closed: true) }
        button(AppLocalized("Cancel Path"), "slides.canvas.tool.path.cancel") { await model.finishPath(cancel: true) }
    }

    private func button(_ title: String, _ id: String, _ action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: { Text(title).senkoType(.body).padding(.horizontal, SenkoSpace.s10).frame(minHeight: 44) }
            .buttonStyle(.plain)
            .foregroundStyle(SenkoColor.ink)
            .hoverEffect(.highlight)
            .disabled(model.busy)
            .accessibilityIdentifier(id)
    }
}

/// The control's words and symbols.
enum SlidesCanvasWords {
    static func tool(_ tool: SlideCanvas.Tool) -> String {
        switch tool {
        case .select: AppLocalized("Select (canvas tool)")
        case .pen: AppLocalized("Pen")
        case .highlighter: AppLocalized("Highlighter")
        case .eraser: AppLocalized("Eraser")
        case .scribble: AppLocalized("Scribble")
        case .freeform: AppLocalized("Freeform")
        case .curve: AppLocalized("Curve")
        }
    }

    static let multipleSymbol = "checklist"

    static func symbol(_ tool: SlideCanvas.Tool) -> String {
        switch tool {
        case .select: "cursorarrow"
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .eraser: "eraser"
        case .scribble: "scribble"
        case .freeform: "pencil.and.scribble"
        case .curve: "point.topleft.down.curvedto.point.bottomright.up"
        }
    }
}
