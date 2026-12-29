import SwiftUI

/// What the studio shell's tool panel shows: a tool's options, or one command's settings with Cancel and Apply.
struct StudioPanel {
    enum Kind {
        case tool
        case command(canApply: Bool, apply: () -> Void)
    }

    let id: String
    let title: LocalizedStringKey
    var kind: Kind = .tool
    var room: StudioPanelRoom
    /// The content is a Form or a List, which scrolls itself: it gets the height under the header.
    var contentScrolls = false
    /// On a page the tool opened: back to the page before it.
    var back: (() -> Void)?
    /// Close for a tool, Cancel for a command.
    let close: () -> Void
}

/// The studio shell's tool panel (docs/design/senko-style.md, "Studio app shell", zone 7): a header with the title, the
/// app's accessory and Close (Cancel and Apply for a command), over the app's content, which scrolls. `height` is the
/// whole panel's, header included; the shell decides it, and reads `panel.room` to do so. The buttons are always pinned
/// at the top. When the full header would leave less body than a control row, the title and the accessory lead the
/// scrolling content instead. That makes the accessory's view again, so what it must keep is the app's to hold; the
/// content stays the same view. `onFit` hears the height at which nothing would scroll.
///
/// Content that scrolls itself (`panel.contentScrolls`) gets the height under the header and keeps its own place in it: the
/// app says when it starts again. The title can't lead its rows, so where a title on rows of its own has no room only VoiceOver
/// has it, and there is no height at which nothing would scroll: it takes all it can have.
struct StudioToolPanel<Accessory: View, Content: View>: View {
    private let panel: StudioPanel
    private let height: CGFloat
    private let onFit: (CGFloat) -> Void
    private let accessory: Accessory
    private let content: Content
    /// The height of the header with the title and the accessory in it, once it is known.
    @State private var fullHeader: CGFloat = 0
    /// The height of the header with its buttons alone.
    @State private var buttonsHeader: CGFloat = 0
    /// The content's own height, once it is known.
    @State private var contentHeight: CGFloat?

    init(panel: StudioPanel, height: CGFloat, onFit: @escaping (CGFloat) -> Void = { _ in },
         @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.panel = panel
        self.height = height
        self.onFit = onFit
        self.accessory = accessory()
        self.content = content()
    }

    /// The full header over the content and its foot margin, or over a control row when the content is less.
    private var fit: CGFloat? {
        if panel.contentScrolls { return .infinity }
        guard let contentHeight, fullHeader > 0 else { return nil }
        return fullHeader + max(contentHeight + SenkoSpace.s8, SenkoControl.hitArea)
    }

    private var headingScrolls: Bool {
        fullHeader > 0 && height - fullHeader < SenkoControl.hitArea
            // Over a list the title would go for good, so only where it takes height: not beside the buttons, on their row.
            && !(panel.contentScrolls && fullHeader <= buttonsHeader + 1)
    }

    var body: some View {
        VStack(spacing: SenkoSpace.s0) {
            header(headed: !headingScrolls)
            if panel.contentScrolls {
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    VStack(spacing: SenkoSpace.s0) {
                        if headingScrolls {
                            heading.padding(.horizontal, SenkoSpace.s16).padding(.bottom, SenkoSpace.s8)
                        }
                        content.frame(maxWidth: .infinity)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .contentMargins(.bottom, SenkoSpace.s8, for: .scrollContent)
                // Each tool starts at its top.
                .id(panel.id)
            }
        }
        .frame(height: height, alignment: .top)
        // Both headers are measured out of sight, whichever shows.
        .background(alignment: .top) { measure(headed: true) { fullHeader = $0 } }
        .background(alignment: .top) { if panel.contentScrolls { measure(headed: false) { buttonsHeader = $0 } } }
        .onChange(of: fit, initial: true) { _, fit in if let fit { onFit(fit) } }
        .clipped()
        .contentShape(Rectangle())
        .background(SenkoColor.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(panel.title), isEnabled: panel.contentScrolls && headingScrolls)
        .accessibilityIdentifier(panel.id)
        .accessibilityAction(.escape, panel.close)
        .transition(.opacity)
    }

    /// The pinned header: the buttons, after the title and the accessory when `headed`.
    private func header(headed: Bool) -> some View {
        StudioPanelHeader(panel: panel) {
            if headed { heading }
        }
        .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8)
    }

    private func measure(headed: Bool, _ measured: @escaping (CGFloat) -> Void) -> some View {
        header(headed: headed).fixedSize(horizontal: false, vertical: true).hidden()
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured($0) }
    }

    /// The title and the accessory at the reading start: side by side, or the accessory under the title when they don't
    /// fit.
    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SenkoSpace.s12) {
                title
                accessory
            }
            VStack(alignment: .leading, spacing: SenkoSpace.s10) {
                title
                accessory
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: some View { StudioPanelTitle(title: panel.title) }
}

/// A panel's title in its header.
struct StudioPanelTitle: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .senkoType(.headline)
            .foregroundStyle(SenkoColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A panel's header: `heading` at the reading start, after Back on a page the tool opened, then the panel's own buttons,
/// Close for a tool, Cancel and Apply for a command. `StudioToolPanel` has it on top; where the panel's content is in the
/// inspector, the app puts it there. A long heading costs Cancel its word first, then Apply its own (VoiceOver still speaks them); only when two icons don't fit
/// beside it are the buttons on a row of their own.
struct StudioPanelHeader<Heading: View>: View {
    let panel: StudioPanel
    @ViewBuilder let heading: Heading

    var body: some View {
        if let back = panel.back {
            HStack(alignment: .top, spacing: SenkoSpace.s0) {
                SenkoIconButton("chevron.backward", label: "Back", action: back).accessibilityIdentifier("studio.panel.back")
                    // The glyph, not its target, is at the heading's margin.
                    .padding(.leading, -SenkoSpace.s12)
                main
            }
        } else {
            main
        }
    }

    @ViewBuilder private var main: some View {
        switch panel.kind {
        case .tool:
            SenkoPanelHeader { heading } actions: {
                SenkoCloseButton(action: panel.close).accessibilityIdentifier("studio.panel.close")
            }
        case let .command(canApply, apply):
            ViewThatFits(in: .horizontal) {
                row { buttons(canApply, apply) }
                row { buttons(canApply, apply, cancelWord: false) }
                row { buttons(canApply, apply, cancelWord: false, applyWord: false) }
                // The row didn't fit with any of them, so this stacks, with the most words that fit.
                SenkoPanelHeader { heading.frame(maxWidth: .infinity, alignment: .leading) } actions: {
                    ViewThatFits(in: .horizontal) {
                        buttons(canApply, apply)
                        buttons(canApply, apply, cancelWord: false)
                        buttons(canApply, apply, cancelWord: false, applyWord: false)
                    }
                }
            }
        }
    }

    /// `SenkoPanelHeader`'s one row.
    private func row<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(spacing: SenkoSpace.s0) {
            heading.fixedSize()
            Spacer(minLength: SenkoSpace.s12)
            buttons()
        }
    }

    /// Cancel and Apply, each its icon and word, or its icon alone.
    private func buttons(_ canApply: Bool, _ apply: @escaping () -> Void, cancelWord: Bool = true, applyWord: Bool = true) -> some View {
        HStack(spacing: SenkoSpace.s8) {
            Button(action: panel.close) { label("Cancel", "xmark", word: cancelWord) }
                .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                .accessibilityIdentifier("studio.panel.cancel")
            Button(action: apply) { label("Apply", "checkmark", word: applyWord) }
                .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
                .disabled(!canApply)
                .accessibilityIdentifier("studio.panel.apply")
        }
    }

    @ViewBuilder private func label(_ title: LocalizedStringKey, _ symbol: String, word: Bool) -> some View {
        if word { Label(title, systemImage: symbol) } else { Label(title, systemImage: symbol).labelStyle(.iconOnly) }
    }
}
