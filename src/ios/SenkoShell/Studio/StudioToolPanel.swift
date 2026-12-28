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
    /// Close for a tool, Cancel for a command.
    let close: () -> Void
}

/// The studio shell's tool panel (docs/design/senko-style.md, "Studio app shell", zone 7): a header with the title, the
/// app's accessory and Close (Cancel and Apply for a command), over the app's content, which scrolls. `height` is the
/// whole panel's, header included; the shell decides it, and reads `panel.room` to do so.
struct StudioToolPanel<Accessory: View, Content: View>: View {
    private let panel: StudioPanel
    private let height: CGFloat
    private let accessory: Accessory
    private let content: Content

    init(panel: StudioPanel, height: CGFloat, @ViewBuilder accessory: () -> Accessory, @ViewBuilder content: () -> Content) {
        self.panel = panel
        self.height = height
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        VStack(spacing: SenkoSpace.s0) {
            SenkoPanelHeader {
                // The title and the accessory: side by side, or the accessory under the title when they don't fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: SenkoSpace.s12) {
                        title
                        accessory
                    }
                    VStack(alignment: .leading, spacing: SenkoSpace.s10) {
                        title
                        accessory
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } actions: {
                actions
            }
            .padding(.horizontal, SenkoSpace.s16).padding(.vertical, SenkoSpace.s8)
            ScrollView {
                content.frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentMargins(.bottom, SenkoSpace.s8, for: .scrollContent)
        }
        .frame(height: height, alignment: .top)
        .clipped()
        .background(SenkoColor.surface)
        .overlay(alignment: .top) {
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(panel.id)
        .accessibilityAction(.escape, panel.close)
        .transition(.opacity)
    }

    private var title: some View {
        Text(panel.title)
            .senkoType(.headline)
            .foregroundStyle(SenkoColor.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var actions: some View {
        switch panel.kind {
        case .tool:
            SenkoCloseButton(action: panel.close)
                .accessibilityIdentifier("studio.panel.close")
        case let .command(canApply, apply):
            HStack(spacing: SenkoSpace.s8) {
                Button(action: panel.close) { Label("Cancel", systemImage: "xmark") }
                    .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
                    .accessibilityIdentifier("studio.panel.cancel")
                Button(action: apply) { Label("Apply", systemImage: "checkmark") }
                    .buttonStyle(.senko(.primary, size: .compact, fullWidth: false))
                    .disabled(!canApply)
                    .accessibilityIdentifier("studio.panel.apply")
            }
        }
    }
}
