import SwiftUI

/// The keyboard toggle rule shared by a tap on the screen and the accessory key.
enum TerminalKeyboardFocus {
    /// A visible keyboard is dismissed. Otherwise focus is taken; if it is
    /// already held (a hardware keyboard is attached), it is dropped and taken
    /// again on the next run-loop turn so the software keyboard comes back.
    @MainActor
    static func toggle(active: Bool, softwareKeyboardVisible: Bool, set: @escaping @MainActor (Bool) -> Void) {
        if softwareKeyboardVisible {
            set(false)
        } else if active {
            set(false)
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { set(true) }
            }
        } else {
            set(true)
        }
    }
}

/// The key bar pinned above the keyboard: keyboard toggle, Paste, a scroller
/// of terminal keys, and Stop command pinned at the right.
struct TerminalKeyboardAccessory: View {
    static let keySize: CGFloat = 48
    static let verticalPadding: CGFloat = 4
    static var height: CGFloat { keySize + 2 * verticalPadding }

    let onInput: (Data) -> Void
    /// DECCKM, read when an arrow is tapped.
    let applicationCursorKeys: () -> Bool
    @Binding var ctrlActive: Bool
    /// Kept for callers; the bar has no buttons for these.
    var onShowFileBrowser: () -> Void = {}
    var onShowRootfsManagement: () -> Void = {}
    @Binding var keyboardActive: Bool
    let softwareKeyboardVisible: Bool
    let onPaste: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            key(softwareKeyboardVisible ? "Hide keyboard" : "Show keyboard",
                icon: softwareKeyboardVisible ? "keyboard.chevron.compact.down" : "keyboard") {
                let binding = $keyboardActive
                TerminalKeyboardFocus.toggle(active: keyboardActive, softwareKeyboardVisible: softwareKeyboardVisible) {
                    binding.wrappedValue = $0
                }
            }
            key("Paste", icon: "doc.on.clipboard", action: onPaste)
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    key("Esc", icon: "escape") { onInput(Data(TerminalKeyEncoder.escape)) }
                    // direction: absolute (Tab key sent to the terminal, which stays left-to-right)
                    key("Tab", icon: "arrow.right.to.line") { onInput(Data(TerminalKeyEncoder.tab)) }
                    key("Control", icon: "control", selected: ctrlActive) { ctrlActive.toggle() }
                        .accessibilityValue(Text(ctrlActive ? "On" : "Off"))
                    key("Return", icon: "return") { onInput(Data(TerminalKeyEncoder.carriageReturn)) }
                    arrow("Up arrow", icon: "arrow.up", .up)
                    arrow("Down arrow", icon: "arrow.down", .down)
                    arrow("Left arrow", icon: "arrow.left", .left) // direction: absolute (physical arrow key sent to the terminal)
                    arrow("Right arrow", icon: "arrow.right", .right) // direction: absolute (physical arrow key sent to the terminal)
                    key("End of input", icon: "arrow.down.to.line") { onInput(Data(TerminalKeyEncoder.endOfInput)) }
                    key("Suspend", icon: "pause") { onInput(Data(TerminalKeyEncoder.suspend)) }
                }
            }
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Terminal keys"))
            key("Stop command", icon: "stop.circle", tint: SenkoColor.error) {
                onInput(Data(TerminalKeyEncoder.interrupt))
            }
        }
        .padding(.vertical, Self.verticalPadding)
        .frame(height: Self.height)
        .background(SenkoColor.paper)
        .overlay(alignment: .top) {
            Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.hairline)
        }
        .environment(\.colorScheme, .dark)
    }

    private func arrow(_ label: LocalizedStringKey, icon: String, _ direction: ArrowDirection) -> some View {
        key(label, icon: icon) {
            onInput(Data(TerminalKeyEncoder.arrow(direction, applicationCursorKeys: applicationCursorKeys())))
        }
    }

    private func key(_ label: LocalizedStringKey, icon: String, selected: Bool = false,
                     tint: Color = SenkoColor.ink, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .senkoIcon(SenkoIconSize.control)
                .foregroundStyle(selected ? SenkoColor.paper : tint)
                .frame(width: Self.keySize, height: Self.keySize)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous).fill(SenkoColor.ember).padding(SenkoSpace.s4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityShowsLargeContentViewer {
            Label(label, systemImage: icon)
        }
    }
}
