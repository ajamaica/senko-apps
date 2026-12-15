import SwiftUI
import UIKit

// The cards the live tool sheet stacks up: command output, file editor,
// diff, memory, browser results. Each takes plain values (never the
// AssistantBlock itself) so a change to the block always reaches the card
// through the sheet's own re-render.

/// Colours of the tool cards that do not follow the app palette: the terminal
/// cards are always dark, the diff uses the conventional red / green.
enum ToolPalette {
    /// Paper-toned text on the dark cards.
    // style: exception (Terminal: the always-dark terminal card palette)
    static let terminalText = Color(red: 0.95, green: 0.92, blue: 0.87)
    // style: exception (Terminal: the always-dark terminal card palette)
    static let shellCard = Color(red: 0.10, green: 0.095, blue: 0.085)
    // style: exception (Terminal: the always-dark terminal card palette)
    static let plainCard = Color(white: 0.12)
    // style: exception (Terminal: the always-dark terminal card palette)
    static let meterStrip = Color(white: 0.08)
    // style: exception (Terminal: the always-dark terminal card palette)
    static let thumbnail = Color(red: 0.12, green: 0.12, blue: 0.14)

    private static func dynamic(dark: (CGFloat, CGFloat, CGFloat), light: (CGFloat, CGFloat, CGFloat)) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            // style: exception (Markdown and code: the diff's conventional red and green)
            return UIColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }

    static let removedText = dynamic(dark: (1, 0.4, 0.4), light: (0.8, 0.1, 0.1))
    static let removedBand = dynamic(dark: (0.3, 0.08, 0.08), light: (1, 0.9, 0.9))
    static let addedText = dynamic(dark: (0.4, 1, 0.4), light: (0.1, 0.6, 0.1))
    static let addedBand = dynamic(dark: (0.08, 0.2, 0.08), light: (0.9, 1, 0.9))
}

/// Minimum card height: three quarters of the card's width in the sheet, a
/// shorter band (at most 240pt) when docked beside the chat.
enum ToolCardHeight {
    static func minimum(containerWidth: CGFloat, docked: Bool) -> CGFloat {
        let card = containerWidth - 24
        return docked ? min(240, card * 0.5) : card * 3.0 / 4.0
    }
}

extension View {
    /// Rounded, hairline-edged clip shared by every tool card.
    func toolCardEdge(radius: CGFloat = SenkoRadius.md) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
    }

    /// The light card used for files, memory, scripts and results.
    func toolSurfaceCard() -> some View {
        background(SenkoColor.surface).toolCardEdge()
    }
}

/// Title strip on top of a card: glyph, name and an optional size.
struct ToolCardTitleBar: View {
    let symbol: String
    var symbolTint: Color = SenkoColor.secondary
    /// A file or action name (verbatim) or a fixed, localised caption.
    let title: Text
    var size: String?
    var sizeHighlighted = false
    /// The diff card keeps its size caption on one line.
    var singleLineSize = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .senkoIcon(SenkoIconSize.small)
                .foregroundStyle(symbolTint)
            title
                .senkoType(.footnote, emphasis: true)
                .foregroundStyle(SenkoColor.ink)
                .lineLimit(1)
            if let size {
                let caption = Text("(\(size))")
                    .font(SenkoType.micro.font())
                    .foregroundStyle(sizeHighlighted ? SenkoColor.ember.opacity(0.8) : SenkoColor.secondary.opacity(0.7))
                if singleLineSize { caption.lineLimit(1) } else { caption }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(SenkoColor.raised)
    }
}

/// One slice of monospaced output on a card.
private struct ToolOutputLine<Line: View>: View {
    let line: Line
    var body: some View {
        line
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
    }
}

extension Text {
    // style: exception (Markdown and code: tool output text keeps its monospaced face)
    func toolMonospaced() -> Text { font(.system(.footnote, design: .monospaced)) }
}

/// "$ command" heading of a shell card.
struct ToolCommandHeading: View {
    let command: String
    var body: some View {
        Text("$ \(command)")
            // style: exception (Terminal: the command line in the terminal card's own face)
            .font(.system(.footnote, design: .monospaced, weight: .bold))
            // style: exception (Terminal: white on the always-dark terminal card)
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .padding(.horizontal, 14)
            // A command line, as in Terminal: left-to-right in every language.
            .keepsLeftToRight()
    }
}

/// Grey caption naming what a plain output card shows.
struct ToolContentCaption: View {
    let text: String
    var body: some View {
        Text(text)
            .senkoType(.caption, emphasis: true)
            .foregroundStyle(ChatColors.secondaryText)
            .padding(.bottom, 8)
            .padding(.top, 16)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Shell output slices, links tappable.
struct ToolShellLines: View {
    let chunks: [ToolTextChunk]
    var body: some View {
        ForEach(chunks) { chunk in
            ToolOutputLine(line: Text(ToolOutputText.shellLine(chunk.text)).toolMonospaced().foregroundColor(ToolPalette.terminalText))
        }
        // Terminal output never mirrors.
        .keepsLeftToRight()
    }
}

/// Plain output slices on a dark card.
struct ToolPlainLines: View {
    let chunks: [ToolTextChunk]
    var body: some View {
        ForEach(chunks) { chunk in
            ToolOutputLine(line: Text(chunk.text).toolMonospaced().foregroundColor(ToolPalette.terminalText))
        }
    }
}

/// File or memory text slices on a light card.
struct ToolInkLines: View {
    let chunks: [ToolTextChunk]
    var body: some View {
        ForEach(chunks) { chunk in
            ToolOutputLine(line: Text(chunk.text).toolMonospaced().foregroundStyle(SenkoColor.ink))
        }
    }
}

/// "Load more (N lines)" / "Load all" under a partly revealed output. Reaching
/// it (it appears on screen) loads the next batch by itself too.
struct ToolRevealFooter: View {
    @Binding var revealed: Int
    let total: Int

    var body: some View {
        if revealed < total {
            HStack(spacing: 16) {
                Button {
                    revealed = ToolTextReveal.grown(revealed, total: total)
                } label: {
                    Label("Load more (\(ToolTextReveal.nextBatchLines(revealed: revealed, total: total)) lines)",
                          systemImage: "chevron.down")
                        .senkoType(.footnote, emphasis: true)
                }
                Button {
                    revealed = total
                } label: {
                    Text("Load all")
                        .senkoType(.footnote, emphasis: true)
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .onAppear { revealed = ToolTextReveal.grown(revealed, total: total) }
        }
    }
}

/// CPU / memory readout along the bottom of a running shell card.
struct ToolResourceStrip: View {
    let cpu: String
    let memory: String
    var body: some View {
        HStack(spacing: 12) {
            Text(cpu).foregroundStyle(ToolPalette.terminalText.opacity(0.7))
            Text(memory).foregroundStyle(ToolPalette.terminalText.opacity(0.7))
        }
        // style: exception (Terminal: the meter strip on the terminal card)
        .font(.system(.caption2, design: .monospaced, weight: .medium))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(ToolPalette.meterStrip)
    }
}

// MARK: - Output panes

/// The block's own output: a shell card (command, output, live meter) or a
/// plain card, revealed gradually once finished and following the end while
/// live.
struct ToolOutputPane: View {
    /// The shell command, or nil for any other tool.
    let command: String?
    let caption: String
    let output: String
    let isLive: Bool
    let docked: Bool
    let blockID: UUID
    let meter: (cpu: String, memory: String)
    @Binding var revealed: Int
    /// Sets the reveal window up for the shown block (given all its slices).
    let onReveal: ([ToolTextChunk]) -> Void
    let onBlockChange: () -> Void

    private var allChunks: [ToolTextChunk] {
        let text = output.isEmpty ? " " : output
        return isLive ? ToolOutputText.liveChunks(text) : ToolOutputText.chunks(text)
    }

    var body: some View {
        GeometryReader { geometry in
            let minHeight = ToolCardHeight.minimum(containerWidth: geometry.size.width, docked: docked)
            ScrollViewReader { proxy in
                ScrollView {
                    let all = allChunks
                    let shown = isLive ? all : Array(all.prefix(max(revealed, 1)))
                    if let command {
                        shellCard(command, all: all, shown: shown, minHeight: minHeight)
                    } else {
                        plainCard(all: all, shown: shown, minHeight: minHeight)
                    }
                }
                .onChange(of: output.count) { _ in
                    if isLive { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: blockID) { _ in
                    guard !isLive else { return }
                    onBlockChange()
                }
            }
        }
    }

    @ViewBuilder
    private func trailer(total: Int) -> some View {
        if !isLive { ToolRevealFooter(revealed: $revealed, total: total) }
        Color.clear.frame(height: 1).id("end")
    }

    private func shellCard(_ command: String, all: [ToolTextChunk], shown: [ToolTextChunk], minHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ToolCommandHeading(command: command)
            ToolShellLines(chunks: shown)
            trailer(total: all.count)
        }
        .onAppear { if !isLive { onReveal(all) } }
        .textSelection(.enabled)
        .padding(.bottom, isLive ? 24 : 14)
        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
        .background(ToolPalette.shellCard)
        .overlay(alignment: .bottom) {
            if isLive { ToolResourceStrip(cpu: meter.cpu, memory: meter.memory) }
        }
        .toolCardEdge()
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 16)
    }

    private func plainCard(all: [ToolTextChunk], shown: [ToolTextChunk], minHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !caption.isEmpty { ToolContentCaption(text: caption) }
            VStack(alignment: .leading, spacing: 0) {
                ToolPlainLines(chunks: shown)
                trailer(total: all.count)
            }
            .onAppear { if !isLive { onReveal(all) } }
            .textSelection(.enabled)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
            .background(ToolPalette.plainCard)
            .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 16)
    }
}

/// The last lines a finished tool persisted.
struct ToolSnapshotPane: View {
    let command: String?
    let caption: String
    let text: String
    let docked: Bool

    var body: some View {
        GeometryReader { geometry in
            let minHeight = ToolCardHeight.minimum(containerWidth: geometry.size.width, docked: docked)
            Group {
                if let command {
                    // The snapshot repeats the command on its first line.
                    let heading = "$ \(command)\n"
                    let output = text.hasPrefix(heading) ? String(text.dropFirst(heading.count)) : text
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ToolCommandHeading(command: command)
                            ToolShellLines(chunks: ToolOutputText.chunks(output.isEmpty ? " " : output))
                        }
                        .textSelection(.enabled)
                        .padding(.bottom, 14)
                        .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                        .background(ToolPalette.shellCard)
                        .toolCardEdge()
                        .padding(.horizontal, 12)
                        .padding(.top, 12)
                        .padding(.bottom, 16)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !caption.isEmpty { ToolContentCaption(text: caption) }
                            Text(ToolOutputText.sanitize(text))
                                .toolMonospaced()
                                .foregroundStyle(ToolPalette.terminalText)
                                .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .topLeading)
                                .textSelection(.enabled)
                                .padding(14)
                                .background(ToolPalette.plainCard)
                                .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
                                .padding(.horizontal, 12)
                        }
                        .padding(.bottom, 16)
                    }
                }
            }
        }
    }
}

// MARK: - Files and memory

/// A file as an editor would show it, with its path under finished reads and writes.
struct ToolEditorPane: View {
    let fileName: String
    let symbol: String
    let sizeLabel: String
    let streaming: Bool
    let chunks: [ToolTextChunk]
    let footerPath: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    ToolCardTitleBar(symbol: symbol, title: Text(fileName), size: sizeLabel, sizeHighlighted: streaming)
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        ToolInkLines(chunks: chunks)
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 14)
                }
                .toolSurfaceCard()
                .padding(.horizontal, 12)
                .padding(.top, 12)
                if let footerPath {
                    ToolPathFooter(path: footerPath, size: sizeLabel)
                }
            }
            .padding(.bottom, 16)
        }
    }
}

/// "ⓘ /full/path …… 12 KB" under an editor card.
private struct ToolPathFooter: View {
    let path: String
    let size: String
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .senkoIcon(SenkoIconSize.small)
                .foregroundStyle(SenkoColor.secondary)
            Text(path)
                .senkoType(.caption).monospaced()
                .foregroundStyle(SenkoColor.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            Text(size)
                .senkoType(.caption).monospaced()
                .foregroundStyle(SenkoColor.secondary.opacity(0.7))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(SenkoColor.raised)
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}

struct ToolMemoryPane: View {
    let action: String
    let sizeLabel: String
    let streaming: Bool
    let text: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(spacing: 0) {
                    ToolCardTitleBar(symbol: "brain.head.profile", title: Text(action), size: sizeLabel, sizeHighlighted: streaming)
                    Divider()
                    VStack(alignment: .leading, spacing: 0) {
                        let source = text.isEmpty ? " " : text
                        ToolInkLines(chunks: streaming ? ToolOutputText.liveChunks(source) : ToolOutputText.chunks(source))
                    }
                    .textSelection(.enabled)
                    .padding(.vertical, 14)
                }
                .toolSurfaceCard()
                .padding(.horizontal, 12)
                .padding(.top, 12)
            }
            .padding(.bottom, 16)
        }
    }
}

/// file_edit as removed (red) and added (green) lines, with the outcome under it.
struct ToolDiffPane: View {
    let model: ToolDiffModel
    let streaming: Bool
    let docked: Bool

    var body: some View {
        GeometryReader { geometry in
            let minHeight = ToolCardHeight.minimum(containerWidth: geometry.size.width, docked: docked)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 0) {
                        ToolCardTitleBar(symbol: "square.and.pencil", symbolTint: SenkoColor.ember, title: Text(model.fileName),
                                         size: model.sizeLabel, sizeHighlighted: streaming, singleLineSize: true)
                        Divider()
                        // Bands sit flush so the red / green reads as one ribbon.
                        VStack(alignment: .leading, spacing: 0) {
                            if !model.removed.isEmpty {
                                ToolDiffSide(chunks: ToolOutputText.diffChunks(model.removed, prefix: "- "),
                                             ink: ToolPalette.removedText, band: ToolPalette.removedBand)
                            }
                            if !model.added.isEmpty {
                                ToolDiffSide(chunks: ToolOutputText.diffChunks(model.added, prefix: "+ "),
                                             ink: ToolPalette.addedText, band: ToolPalette.addedBand)
                            }
                        }
                        .textSelection(.enabled)
                        if !streaming {
                            // Pushes the outcome to the card's bottom on short diffs.
                            Spacer(minLength: 0)
                            Divider()
                            ToolDiffOutcome(model: model)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity, alignment: .topLeading)
                    .toolSurfaceCard()
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                }
                .padding(.bottom, 16)
            }
        }
    }
}

private struct ToolDiffSide: View {
    let chunks: [ToolTextChunk]
    let ink: Color
    let band: Color
    var body: some View {
        ForEach(chunks) { chunk in
            Text(chunk.text)
                .toolMonospaced()
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
                .background(band)
        }
    }
}

/// "Edited <path> (1 replacement)", or the failure and the error the agent saw.
private struct ToolDiffOutcome: View {
    let model: ToolDiffModel

    private var titleColor: Color {
        switch model.outcome {
        case .edited: return SenkoColor.ink
        case .failed: return SenkoColor.ember
        case .cancelled: return SenkoColor.secondary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(model.outcome.title)
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(titleColor)
                Text(model.path)
                    .senkoType(.caption).monospaced()
                    .foregroundStyle(SenkoColor.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }
            if let error = model.errorText {
                Text(error)
                    .senkoType(.caption).monospaced()
                    .foregroundStyle(SenkoColor.secondary)
                    .lineLimit(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            } else if let detail = model.resultDetail {
                Text(detail)
                    .senkoType(.caption)
                    .foregroundStyle(SenkoColor.secondary.opacity(0.7))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - Browser

/// Tap to copy the page URL; flashes "Copied!".
struct CopyableURLCapsule: View {
    let url: String
    @State private var flashing = false

    var body: some View {
        Text(flashing ? "Copied!" : url)
            .senkoType(.caption, emphasis: flashing)
            .foregroundStyle(flashing ? SenkoColor.onEmber : SenkoColor.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(flashing ? SenkoColor.ember : SenkoColor.raised)
            .clipShape(Capsule())
            .senkoAnimation(.standard, value: flashing)
            .onTapGesture {
                UIPasteboard.general.string = url
                flashing = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { flashing = false }
            }
    }
}

/// The browser action and page URL as capsules.
struct ToolBrowserCapsules: View {
    let action: String
    let url: String

    var body: some View {
        HStack(spacing: 8) {
            if !action.isEmpty {
                Text(action)
                    .senkoType(.caption, emphasis: true)
                    .foregroundStyle(SenkoColor.onEmber)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(SenkoColor.ember)
                    .clipShape(Capsule())
            }
            if !url.isEmpty { CopyableURLCapsule(url: url) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }
}

/// execute_js source.
struct ToolScriptCard: View {
    let script: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "chevron.left.forwardslash.chevron.right")
                    .senkoIcon(SenkoIconSize.small)
                    .foregroundStyle(SenkoColor.ember.opacity(0.8))
                Text("JavaScript")
                    .senkoType(.footnote, emphasis: true)
                    .foregroundStyle(SenkoColor.ember)
                    .lineLimit(1)
                Spacer()
                Text(ToolOutputText.byteCount(script.utf8.count))
                    .senkoType(.micro)
                    .foregroundStyle(SenkoColor.secondary.opacity(0.7))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(SenkoColor.raised)
            Divider()
            Text(script)
                // style: exception (Markdown and code: the script source in its code face)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(SenkoColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(12)
        }
        .toolSurfaceCard()
        .padding(.horizontal, 12)
    }
}

/// A screenshot (or read image) on a shadowed card; long-press to copy it.
/// `scaledToFit` within the width keeps it inside the viewport at any size.
struct ToolScreenshotCard: View {
    let image: UIImage

    var body: some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.md))
            .overlay(RoundedRectangle(cornerRadius: SenkoRadius.md).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
            .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, x: 0, y: SenkoSpace.s4)
            .contextMenu {
                Button { UIPasteboard.general.image = image } label: {
                    Label("Copy Image", systemImage: "doc.on.doc")
                }
            }
            .padding(.horizontal, 12)
    }
}

/// "Result" card holding a tool's text output.
struct ToolResultCard: View {
    let text: String

    var body: some View {
        VStack(spacing: 0) {
            ToolCardTitleBar(symbol: "globe", title: Text("Result"))
            Divider()
            Text(text)
                .toolMonospaced()
                .foregroundStyle(SenkoColor.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .padding(14)
        }
        .toolSurfaceCard()
        .padding(.horizontal, 12)
    }
}

/// A finished browser (or image) step: capsules, script, image and result.
struct ToolBrowserResultPane: View {
    let action: String
    let url: String
    let script: String?
    /// The screenshot, when there is one.
    let image: UIImage?
    /// The result card's text, already in display form.
    let result: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let hasCapsules = !action.isEmpty || !url.isEmpty
                if hasCapsules { ToolBrowserCapsules(action: action, url: url) }
                if let script { ToolScriptCard(script: script) }
                if let image {
                    ToolScreenshotCard(image: image)
                        .padding(.top, hasCapsules ? 0 : 12)
                }
                if !result.isEmpty { ToolResultCard(text: result) }
            }
            .padding(.bottom, 16)
        }
    }
}

/// The running browser: its latest screenshot, or a placeholder until one exists.
struct ToolLiveBrowserPane: View {
    let action: String
    let url: String
    let script: String?
    let image: UIImage?

    var body: some View {
        VStack(spacing: 0) {
            if let image {
                screenshot(image)
            } else {
                placeholder
            }
        }
    }

    private func screenshot(_ image: UIImage) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !action.isEmpty || !url.isEmpty { ToolBrowserCapsules(action: action, url: url) }
                if let script { ToolScriptCard(script: script) }
                ToolScreenshotCard(image: image)
            }
            .padding(.bottom, 16)
        }
    }

    private var placeholder: some View {
        Group {
            VStack(spacing: 0) {
                if !action.isEmpty || !url.isEmpty {
                    ToolBrowserCapsules(action: action, url: url)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let script {
                    ToolScriptCard(script: script)
                        .padding(.top, 12)
                }
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "globe")
                        .senkoIcon(SenkoIconSize.display)
                        .foregroundStyle(ChatColors.tertiaryText)
                    Text("Loading...")
                        .senkoType(.footnote)
                        .foregroundStyle(ChatColors.tertiaryText)
                }
                Spacer()
            }
        }
    }
}
