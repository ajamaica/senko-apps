import SwiftUI

/// The Info card at a position (the keyboard bar's Info key at the caret, or a pointer resting on the text on iPad): the
/// diagnostics there, then a running server's hover as plain text parts and monospaced code parts. Nothing in it acts:
/// the server's Markdown, links, URIs and HTML are their text (`CodeServerText`: hidden and bidi characters shown as
/// escapes, at most 64 KiB in all); there is no link, no image and no attributed text. With no server and no diagnostic
/// there it says so. Close has an icon and a label. `code.hover.card`. Android twin: code/ui/CodeHoverCard.kt.
struct CodeHoverCard: View {
    /// One shown part.
    enum Row: Equatable, Sendable {
        case text(String)
        case code(String)
    }

    let shown: CodeHoverShown
    let close: () -> Void
    @State private var contentHeight: CGFloat = 0

    static let maxWidth: CGFloat = 360
    static let maxHeight: CGFloat = 260

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(SenkoColor.secondary).accessibilityHidden(true)
                Text("Info (hover)").senkoType(.footnote, emphasis: true).foregroundStyle(SenkoColor.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button(action: close) {
                    Label("Close", systemImage: "xmark").senkoType(.caption, emphasis: true)
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.plain).foregroundStyle(SenkoColor.secondary)
                .frame(minHeight: 32)
                .accessibilityIdentifier("code.hover.close")
            }
            .padding(.horizontal, 12).padding(.top, 6)
            // As tall as its text, up to the cap; past it, the text scrolls.
            ScrollView {
                column(scrolls: false)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(contentHeight, 24), Self.maxHeight - 40))
        }
        .frame(maxWidth: Self.maxWidth, alignment: .topLeading)
        .background(SenkoColor.surface, in: RoundedRectangle(cornerRadius: SenkoRadius.md))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular))
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, y: SenkoSpace.s4)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("code.hover.card")
    }

    private func column(scrolls: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .padding(.horizontal, 12).padding(.bottom, 10).padding(.top, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: !scrolls)
    }

    @ViewBuilder private var content: some View {
        ForEach(Array(shown.diagnostics.prefix(8).enumerated()), id: \.offset) { index, diagnostic in
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: diagnostic.severity.symbol).foregroundStyle(diagnostic.severity.color).accessibilityHidden(true)
                Text(verbatim: CodeProblemsPanel.message(diagnostic))
                    .senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text(verbatim: "\(diagnostic.severity.title): \(CodeProblemsPanel.message(diagnostic))"))
            .accessibilityIdentifier("code.hover.diagnostic.\(index)")
        }
        if !shown.rows.isEmpty {
            ForEach(Array(shown.rows.enumerated()), id: \.offset) { index, row in
                switch row {
                case .text(let text):
                    Text(verbatim: text).senkoType(.footnote).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("code.hover.part.\(index)")
                case .code(let code):
                    Text(verbatim: code).senkoMono(.footnote).foregroundStyle(SenkoColor.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                        .background(SenkoColor.raised, in: RoundedRectangle(cornerRadius: SenkoRadius.sm))
                        .accessibilityIdentifier("code.hover.part.\(index)")
                }
            }
        }
        if shown.loading {
            SenkoSpinner().frame(maxWidth: .infinity).accessibilityIdentifier("code.hover.loading")
        } else if shown.diagnostics.isEmpty, shown.rows.isEmpty {
            Text("Nothing to show here.").senkoType(.footnote).foregroundStyle(SenkoColor.secondary)
                .accessibilityIdentifier("code.hover.empty")
        }
    }

    /// The hover's parts as shown: plain text and code, each through `CodeServerText`, all of them together cut at
    /// 64 KiB.
    nonisolated static func rows(_ hover: CodeHover) -> [Row] {
        var budget = CodeServerText.hoverBytes
        var rows: [Row] = []
        for part in hover.parts where budget > 0 {
            let raw: String
            switch part {
            case .text(let text): raw = text.trimmingCharacters(in: .newlines)
            case .code(let code, _): raw = code.trimmingCharacters(in: .newlines)
            }
            guard !raw.isEmpty else { continue }
            let shown = CodeServerText.shown(raw, bytes: budget)
            budget -= min(budget, raw.utf8.count)
            switch part {
            case .text: rows.append(.text(shown))
            case .code: rows.append(.code(shown))
            }
        }
        return rows
    }
}
