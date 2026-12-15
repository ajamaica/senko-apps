import SwiftUI

/// A 1 pt line between two wide panes with a 44 pt touch target centred on it. Dragging moves it; `grows` says which
/// way widens the pane it sizes (the Files divider widens Files dragging toward the end, the Senko divider widens Senko
/// dragging toward the start). VoiceOver adjusts it in 20 pt steps. A divider that doesn't drag (at a fold) is the line
/// only. Android twin: CodeWidePanes.kt's `CodePaneDivider`.
struct CodePaneDivider: View {
    enum Grows { case towardEnd, towardStart }

    let id: String
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    let grows: Grows
    var drags = true
    let set: (CGFloat) -> Void
    @Environment(\.layoutDirection) private var direction
    @State private var start: CGFloat?

    var body: some View {
        Rectangle().fill(SenkoColor.line).frame(width: CodeLayout.divider)
            .frame(maxHeight: .infinity)
            .overlay {
                if drags {
                    Color.clear.frame(width: CodeLayout.dividerTarget).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                            .onChanged { value in
                                let from = start ?? width
                                start = from
                                set(Self.width(start: from, translation: value.translation.width, grows: grows,
                                               in: direction, range: range))
                            }
                            .onEnded { _ in start = nil })
                        .hoverEffect(.highlight)
                        .accessibilityElement()
                        .accessibilityLabel(Text("Resize"))
                        .accessibilityValue(Text("\(Int(width)) points"))
                        .accessibilityAdjustableAction { step in
                            switch step {
                            case .increment: set(clamped(width + 20))
                            case .decrement: set(clamped(width - 20))
                            @unknown default: break
                            }
                        }
                        .accessibilityIdentifier(id)
                }
            }
            .zIndex(1)
    }

    /// The pane's width after a drag of `translation` (screen points, positive to the right) from `start`: toward the end
    /// widens Files, toward the start widens Senko; the reading direction mirrors both; the result stays in `range`.
    static func width(start: CGFloat, translation: CGFloat, grows: Grows, in direction: LayoutDirection,
                      range: ClosedRange<CGFloat>) -> CGFloat {
        let towardEnd = readingDelta(translation, in: direction)
        let value = start + (grows == .towardEnd ? towardEnd : -towardEnd)
        return min(max(value, range.lowerBound), range.upperBound)
    }

    /// `width(start:translation:grows:in:range:)` with the direction as a flag.
    static func width(start: CGFloat, translation: CGFloat, grows: Grows, rightToLeft: Bool, range: ClosedRange<CGFloat>) -> CGFloat {
        width(start: start, translation: translation, grows: grows, in: rightToLeft ? .rightToLeft : .leftToRight, range: range)
    }

    private func clamped(_ value: CGFloat) -> CGFloat { min(max(value, range.lowerBound), range.upperBound) }
}
