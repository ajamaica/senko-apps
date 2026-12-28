import SwiftUI

/// The frame of a studio editor's row (docs/design/senko-style.md, "Studio chrome (iOS)"): `.bar`, 48 tall, for the stage
/// bar and the context bar; `.status`, 30 tall, for a line of small text and chips. `surface`, with a `line` hairline on
/// one edge. The row brings its own controls and side padding; the bar grows only for a row that needs more height (one
/// that stacks at the accessibility text sizes).
struct SenkoStageBar<Content: View>: View {
    enum Form { case bar, status }

    let form: Form
    let line: VerticalEdge
    let content: Content

    init(_ form: Form = .bar, line: VerticalEdge = .top, @ViewBuilder content: () -> Content) {
        self.form = form
        self.line = line
        self.content = content()
    }

    var body: some View {
        HStack(spacing: SenkoSpace.s0) { content }
            .frame(maxWidth: .infinity, minHeight: form == .bar ? StudioShellMetrics.stageBar : StudioShellMetrics.statusLine,
                   alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .background(SenkoColor.surface)
            .overlay(alignment: line == .top ? .top : .bottom) {
                Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.regular).accessibilityHidden(true)
            }
    }
}
