import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A rail tile being dragged (declared in Info.plist): only Slides' own tiles reorder slides (final review M3).
    static let slidesRailSlide = UTType(exportedAs: "com.usesenko.app.slides-rail-slide")
}

/// What a rail tile drags: its deck and slide index, as a private type, so text dropped from another app (a "2"
/// dragged from Notes in Split View) is never read as a slide to move.
struct SlidesRailDrag: Codable, Transferable, Equatable {
    let project: UUID
    let index: Int

    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .slidesRailSlide) }

    /// The slide to move onto `target`: nil for a tile of another deck, or the tile dropped on itself.
    func source(onto target: Int, project current: UUID?) -> Int? {
        project == current && index != target ? index : nil
    }
}

/// The slide thumbnails (spec §3.3): a rail on the leading edge when wide, a strip under the canvas on a phone.
/// Each tile is the rendered slide with its number; hidden slides are dimmed with an eye-slash; the current
/// one has an ember ring. Long press / right-click: New Slide, Duplicate, Hide or Show, Move Up/Down, Delete.
struct SlidesRail: View {
    @Bindable var model: DeckModel
    let vertical: Bool
    @Environment(\.officeShellLayout) private var layout
    /// The strip grows with text size so the slide number stays legible (capped, so the canvas keeps its room).
    @ScaledMetric(relativeTo: .caption) private var growth = 1.0
    private var stripHeight: Double { SlidesLayout.stripHeight(layout) * max(1, min(growth, SlidesLayout.stripGrowth)) }

    var body: some View {
        let slides = Array(model.state["document"]["slides"].array.enumerated())
        let current = Int(model.state["document"]["selection"]["slide"].number)
        ScrollViewReader { proxy in
            ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
                let layout = vertical ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    ForEach(slides, id: \.offset) { index, slide in
                        tile(index: index, count: slides.count, slide: slide, current: index == current).id(index)
                    }
                }
                .padding(.horizontal, vertical ? SenkoSpace.s12 : SenkoSpace.s8).padding(.vertical, vertical ? SenkoSpace.s12 : SenkoSpace.s6)
            }
            .onAppear { proxy.scrollTo(current, anchor: .center) }
            .onChange(of: current) { _, index in withSenkoAnimation { proxy.scrollTo(index, anchor: .center) } }
        }
        .frame(width: vertical ? SlidesLayout.railWidth : nil, height: vertical ? nil : stripHeight)
        // The strip keeps to its own bounds, so Duo's rail beside it stays the editor's one colour.
        .background(SenkoColor.surface, ignoresSafeAreaEdges: vertical ? .all : [])
        // A hairline, not a colour shift, separates the cream rail from the grey canvas; the strip has the shell's.
        .overlay(alignment: .trailing) {
            if vertical { Rectangle().fill(SenkoColor.line).frame(width: SenkoBorder.regular) }
        }
        .accessibilityIdentifier("slides.rail")
    }

    private func tile(index: Int, count: Int, slide: DeckValue, current: Bool) -> some View {
        let hidden = slide["hidden"].flag
        let title = slide["title"].text
        return Button { Task { await model.command("slide.go", ["index": .number(Double(index))]) } } label: {
            HStack(alignment: .top, spacing: 6) {
                if vertical {
                    Text("\(index + 1)").senkoType(.footnote).monospacedDigit().foregroundStyle(SenkoColor.secondary).frame(width: 24, alignment: .trailing)
                }
                DeckThumbnail(model: model, index: index)
                    .frame(width: vertical ? SlidesLayout.railWidth - 54 : nil, height: vertical ? nil : stripHeight - 2 * SenkoSpace.s6)
                    // Dimmed over a backing, so a hidden slide reads as hidden on the light cream too (white at 45% over cream looked unchanged).
                    .opacity(hidden ? 0.45 : 1)
                    .background(SenkoColor.raised)
                    .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
                    .overlay(alignment: .bottomTrailing) {
                        if hidden {
                            Image(systemName: "eye.slash").senkoIcon(SenkoIconSize.small, weight: .semibold).foregroundStyle(SenkoColor.ink)
                                .padding(SenkoSpace.s4).background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.xs)).padding(3)
                        }
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: SenkoRadius.sm)
                            .strokeBorder(current ? SenkoColor.ember : SenkoColor.line, lineWidth: current ? SenkoBorder.strong : SenkoBorder.regular)
                    }
                    .overlay(alignment: .topLeading) {
                        if !vertical { Text("\(index + 1)").senkoType(.caption).monospacedDigit().foregroundStyle(SenkoColor.ink).padding(3).background(SenkoColor.surface.opacity(0.9), in: RoundedRectangle(cornerRadius: SenkoRadius.xs)).padding(3) }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
        .hoverEffect(.highlight)
        .accessibilityLabel(label(index: index, count: count, title: title, hidden: hidden))
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("slides.rail.slide.\(index + 1)")
        // Drag a tile onto another to reorder (spec §3.3); Move Up/Down stay as the VoiceOver path.
        .draggable(SlidesRailDrag(project: model.snapshot?.projectID ?? UUID(), index: index))
        .dropDestination(for: SlidesRailDrag.self) { items, _ in
            guard let from = items.first?.source(onto: index, project: model.snapshot?.projectID), !model.busy else { return false }
            Task { await model.command("slide.move", ["from": .number(Double(from)), "to": .number(Double(index))]) }
            return true
        }
        .accessibilityAction(named: Text("Move Up")) { if index > 0 { run(index, "slide.move", ["to": .number(Double(index - 1))]) } }
        .accessibilityAction(named: Text("Move Down")) { if index < count - 1 { run(index, "slide.move", ["to": .number(Double(index + 1))]) } }
        .contextMenu { menu(index: index, count: count, hidden: hidden).disabled(model.busy) }
    }

    private func label(index: Int, count: Int, title: String, hidden: Bool) -> String {
        var parts = [String(format: AppLocalized("Slide %lld of %lld"), index + 1, count)]
        if !title.isEmpty { parts.append(title) }
        if hidden { parts.append(AppLocalized("Hidden")) }
        return parts.joined(separator: ", ")
    }

    /// Each action selects its slide first: the slide commands act on the current slide.
    @ViewBuilder private func menu(index: Int, count: Int, hidden: Bool) -> some View {
        Button { run(index, "slide.new", ["at": .number(Double(index + 1))]) } label: { Label("New Slide", systemImage: "plus.rectangle") }
        Button { run(index, "slide.duplicate") } label: { Label("Duplicate Slide", systemImage: "plus.square.on.square") }
        Button { run(index, "slide.hide") } label: { Label(hidden ? AppLocalized("Show Slide") : AppLocalized("Hide Slide"), systemImage: hidden ? "eye" : "eye.slash") }
        if index > 0 { Button { run(index, "slide.move", ["to": .number(Double(index - 1))]) } label: { Label("Move Up", systemImage: "arrow.up") } }
        if index < count - 1 { Button { run(index, "slide.move", ["to": .number(Double(index + 1))]) } label: { Label("Move Down", systemImage: "arrow.down") } }
        Divider()
        Button(role: .destructive) { run(index, "slide.delete") } label: { Label("Delete Slide", systemImage: "trash") }
            .disabled(count < 2)
    }

    private func run(_ index: Int, _ id: String, _ params: [String: DeckValue] = [:]) {
        guard !model.busy else { return }
        Task {
            await model.command("slide.go", ["index": .number(Double(index))])
            // A dropped slide.go (busy, stale revision) must not let a destructive command hit the old slide.
            guard !model.busy, Int(model.state["document"]["selection"]["slide"].number) == index else { return }
            await model.command(id, params)
        }
    }
}
