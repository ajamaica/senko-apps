import SwiftUI

struct ToolKindGlyph: View {
    let kind: AssistantBlockKind
    var size: CGFloat = SenkoIconSize.inline

    var body: some View {
        if case .thinking = kind {
            Image("ThinkingIcon").resizable().frame(width: SenkoIconSize.large, height: SenkoIconSize.large)
        } else {
            Image(systemName: symbol).senkoIcon(size)
        }
    }

    private var symbol: String {
        switch kind {
        case .thinking: return ""
        case .text: return "text.alignleft"
        case .info: return "arrow.triangle.2.circlepath"
        case .shellTool: return "terminal"
        case .browserTool: return "globe"
        case .memoryTool: return "brain.head.profile"
        case .fileReadTool: return "doc.text"
        case .fileWriteTool: return "doc.text.fill"
        case .fileEditTool: return "square.and.pencil"
        case .readImageTool: return "photo"
        }
    }
}

struct ToolStatusGlyph: View {
    let status: ToolBlockStatus?
    let spinner: SenkoSpinner.Size
    let glyphSize: CGFloat

    var body: some View {
        switch status {
        case .running?, .streaming?:
            // The value the system spinner had: the step's recorded accessibility tree keeps it, so VoiceOver reads
            // the step as before.
            SenkoSpinner(spinner)
                .accessibilityValue(Text(verbatim: "1"))
        case .success?:
            Image(systemName: "checkmark.circle.fill").senkoIcon(glyphSize).foregroundStyle(
                SenkoColor.secondary)
        case .failed?:
            Image(systemName: "xmark.circle.fill").senkoIcon(glyphSize).foregroundStyle(
                SenkoColor.ember)
        case .cancelled?:
            Image(systemName: "stop.circle.fill").senkoIcon(glyphSize).foregroundStyle(
                SenkoColor.secondary)
        case nil: EmptyView()
        }
    }
}

struct ToolSheetHeader: View {
    let docked: Bool
    let kind: AssistantBlockKind
    let accessory: ToolSheetAccessory
    let copied: Bool
    let dockedOpensBrowser: Bool
    @Binding var showTerminal: Bool
    let sessionId: String?
    let terminalCommand: String?
    let onClose: () -> Void
    let onDockedClose: () -> Void
    let onTakeOver: () -> Void
    let onBrowser: () -> Void
    let onCopy: () -> Void
    let onDockedOpen: () -> Void
    @State private var sideRail = WindowMetrics.hasSideRail()

    var body: some View {
        Group {
            if docked { dockedBar } else { expandedBar }
        }.background(SenkoColor.paper)
        // On iPhone Duo's side rail the sheet's ✕ and its tool action stack there as rail circles (#1193).
        .sideRailActions(!docked && sideRail) {
            closeButton.buttonStyle(.plain)
            expandedAction.buttonStyle(.plain)
        }
        .tracksSideRail($sideRail)
        // On the header itself, full screen: the docked bar opens the terminal through the same binding.
        .fullScreenCover(isPresented: $showTerminal) {
            NavigationStack {
                LinuxTerminalView(
                    sessionId: sessionId, showCloseButton: true, initCommand: terminalCommand)
            }
        }
    }

    private var closeButton: some View {
        Button(action: onClose) { SenkoCircleLabel(symbol: "xmark") }
            .buttonStyle(.senkoCircle)
            .accessibilityLabel("Close Senko Computer")
    }

    private var expandedBar: some View {
        HStack(spacing: 0) {
            if !sideRail { closeButton }
            Spacer(minLength: 8)
            Text("Senko Computer").senkoType(.headline).multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if !sideRail { expandedAction }
        }
        .buttonStyle(.plain)
        // Keeps the bar its usual height with the buttons in the rail.
        .frame(minHeight: SenkoControl.hitArea)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func actionBadge<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ToolActionBadge(content: content())
    }

    @ViewBuilder private var expandedAction: some View {
        switch accessory {
        case .takeOver:
            Button(action: onTakeOver) {
                actionBadge {
                    takeoverMark
                }
            }
        case .browser:
            Button(action: onBrowser) { actionBadge { ToolKindGlyph(kind: kind) } }
        case .terminal:
            Button {
                showTerminal = true
            } label: {
                actionBadge { ToolKindGlyph(kind: kind) }
            }
            .accessibilityLabel(Text(AppLocalized("Open terminal")))
        case .copyWrite, .copyRead, .copyEdit, .copyImage, .copyMemory:
            Button(action: onCopy) {
                actionBadge {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").senkoIcon(SenkoIconSize.inline).foregroundStyle(
                        copied ? SenkoColor.ember : SenkoColor.ink)
                }
            }
            .accessibilityLabel(Text(AppLocalized(copied ? "Copied" : "Copy")))
        }
    }

    private var takeoverMark: some View {
        ZStack {
            // direction: absolute (the composite is laid out left-to-right and mirrored as a whole below)
            Image(systemName: "hand.point.up.left")
                .senkoIcon(SenkoIconSize.small, weight: .semibold).offset(x: -2, y: -1)
            Image(systemName: "globe")
                .senkoIcon(SenkoIconSize.small, weight: .bold).offset(x: 5, y: 5)
        }
        // Flipped whole in right-to-left; the offsets come out mirrored once (ReadingOffsetRenderTests).
        .mirroredInRightToLeft()
    }

    // The 44pt box is the button's label, so the whole box takes the tap.
    private func dockedGlyph(_ symbol: String) -> some View {
        Image(systemName: symbol).senkoIcon(SenkoIconSize.inline, weight: .medium)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private var dockedBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "desktopcomputer").senkoIcon(SenkoIconSize.inline, weight: .medium).foregroundStyle(
                SenkoColor.ember)
            Text("Computer").senkoType(.headline).foregroundStyle(SenkoColor.ink)
            Spacer()
            Button {
                if case .terminal = accessory, !dockedOpensBrowser { showTerminal = false }
                onDockedOpen()
            } label: {
                dockedGlyph("arrow.up.forward.square")
            }
            .accessibilityLabel(dockedOpensBrowser ? "Open browser" : "Open terminal")
            Button(action: onDockedClose) { dockedGlyph("xmark") }
                .accessibilityLabel("Close Senko Computer")
        }
        .foregroundStyle(SenkoColor.secondary)
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

struct ToolSheetFooter: View {
    let status: ToolBlockStatus?
    let title: String
    let subtitle: String
    let duration: String?
    let startedAt: String?
    let position: ToolStepPosition
    let isLive: Bool
    let onBack: () -> Void
    let onForward: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                ToolStatusGlyph(status: status, spinner: .small, glyphSize: SenkoIconSize.control)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).senkoType(.body, emphasis: true).foregroundStyle(
                        SenkoColor.ink
                    ).lineLimit(1)
                    Text(subtitle).senkoType(.footnote).foregroundColor(SenkoColor.secondary).lineLimit(
                        1)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    if let duration { Text(duration).senkoType(.micro).monospaced() }
                    if let startedAt {
                        Text(startedAt).senkoType(.caption).monospaced().foregroundStyle(
                            SenkoColor.secondary.opacity(0.75))
                    }
                }.foregroundColor(SenkoColor.secondary)
            }.padding(.horizontal, 16).padding(.vertical, 10)
            if position.showsStepper(isLive: isLive) {
                HStack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.backward").senkoIcon(SenkoIconSize.control, weight: .medium)
                            .foregroundStyle(position.canGoBack ? SenkoColor.ink : SenkoColor.secondary)
                            .frame(width: 48, height: 48).contentShape(Rectangle())
                    }.accessibilityLabel("Previous step").disabled(!position.canGoBack)
                    Spacer()
                    if isLive {
                        HStack(spacing: 4) {
                            Circle().fill(SenkoColor.ember).frame(width: 7, height: 7)
                            Text("Live").senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ink)
                        }
                    } else {
                        Text("Step \(position.index + 1) of \(position.count)").senkoType(.footnote, emphasis: true).monospaced()
                    }
                    Spacer()
                    Button(action: onForward) {
                        Image(systemName: "chevron.forward").senkoIcon(SenkoIconSize.control, weight: .medium)
                            .foregroundStyle(position.canGoForward ? SenkoColor.ink : SenkoColor.secondary)
                            .frame(width: 48, height: 48).contentShape(Rectangle())
                    }.accessibilityLabel("Next step").disabled(!position.canGoForward)
                }
                .foregroundStyle(SenkoColor.secondary)
                .buttonStyle(.plain)
                .padding(.horizontal, 24).padding(.vertical, 4)
            }
        }.background(SenkoColor.paper)
    }
}

/// A tool action's 40pt circle in the sheet's bar; the rail's circle in iPhone Duo's side rail.
private struct ToolActionBadge<Content: View>: View {
    let content: Content
    @Environment(\.isInSideRail) private var inSideRail

    var body: some View {
        if inSideRail {
            content.sideRailCircle()
        } else {
            content.foregroundStyle(SenkoColor.ink)
                .frame(width: SenkoControl.Circle.diameter, height: SenkoControl.Circle.diameter).background(SenkoColor.surface)
                .clipShape(Circle())
                .overlay { Circle().strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline) }
                .frame(width: SenkoControl.hitArea, height: SenkoControl.hitArea).contentShape(Rectangle())
        }
    }
}
