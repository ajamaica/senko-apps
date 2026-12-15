import SwiftUI
import UIKit
import WebKit

/// The tool bar floating over the composer while a turn runs: the shown
/// step's status and title, a pager across the turn's steps, and (unless
/// turned off in settings) a live thumbnail. Tapping opens Senko Computer —
/// as a sheet, or through `openSenkoComputer` when the chat docks it.
struct FloatingToolBar: View {
    let toolBlocks: [AssistantBlock]
    var toolSnapshots: [ToolSnapshotItem] = []
    var browserPool: BrowserTabPool?
    var onBrowserTakeover: (() -> Void)?
    var onTakeoverDone: (() -> Void)?

    @State private var pinnedIndex: Int?
    @State private var sheetShown = false
    @Environment(\.openSenkoComputer) private var openComputer
    @AppStorage("toolPreviewEnabled") private var showsThumbnail: Bool = true

    private static let thumbnailWidth: CGFloat = 100

    init(toolBlocks: [AssistantBlock], toolSnapshots: [ToolSnapshotItem] = [], browserPool: BrowserTabPool? = nil,
         onBrowserTakeover: (() -> Void)? = nil, onTakeoverDone: (() -> Void)? = nil) {
        self.toolBlocks = toolBlocks
        self.toolSnapshots = toolSnapshots
        self.browserPool = browserPool
        self.onBrowserTakeover = onBrowserTakeover
        self.onTakeoverDone = onTakeoverDone
    }

    private var shownIndex: Int { ToolBarSelection.displayedIndex(selected: pinnedIndex, blocks: toolBlocks) }

    private var shownBlock: AssistantBlock { toolBlocks[shownIndex] }

    private var shownSnapshot: ToolSnapshotItem? {
        guard let id = shownBlock.toolUseId else { return nil }
        return toolSnapshots.first { $0.id == id }
    }

    /// Opening goes to the docked computer when the chat offers one.
    private var opening: Binding<Bool> {
        Binding(get: { sheetShown }, set: { open in
            if open, let openComputer { openComputer(shownBlock.id) } else { sheetShown = open }
        })
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ToolStatusBar(block: shownBlock, toolBlocks: toolBlocks, displayedIdx: shownIndex,
                          expanded: opening, selectedIdx: $pinnedIndex,
                          leadingInset: showsThumbnail ? Self.thumbnailWidth + 18 : 0)
            if showsThumbnail {
                ToolPreviewThumbnail(block: shownBlock, snapshot: shownSnapshot, browserPool: browserPool,
                                     onTap: { opening.wrappedValue = true })
                    .offset(x: 10)
            }
        }
        .senkoAnimation(.quick, value: shownIndex)
        .sheet(isPresented: $sheetShown) {
            ToolLiveSheet(toolBlocks: toolBlocks, initialIdx: shownIndex, toolSnapshots: toolSnapshots,
                          browserPool: browserPool, onBrowserTakeover: onBrowserTakeover, onTakeoverDone: onTakeoverDone)
        }
    }
}

/// Solid paper keeps live activity readable over the scrolling transcript.
private struct ToolStatusBarSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SenkoRadius.md, style: .continuous)
        content
            .background(shape.fill(SenkoColor.surface))
            .clipShape(shape)
            .overlay(shape.strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.regular).allowsHitTesting(false))
    }
}

/// Status, title (tap to open) and the step pager.
private struct ToolStatusBar: View {
    @ObservedObject var block: AssistantBlock
    let toolBlocks: [AssistantBlock]
    let displayedIdx: Int
    @Binding var expanded: Bool
    @Binding var selectedIdx: Int?
    var leadingInset: CGFloat = 0

    var body: some View {
        HStack(spacing: 2) {
            ToolStatusGlyph(status: block.toolStatus, spinner: .small, glyphSize: SenkoIconSize.inline)
            Text(ToolKindLabels.barTitle(block))
                .senkoType(.footnote, emphasis: true)
                .truncationMode(.tail)
                .lineLimit(1)
                .foregroundStyle(ChatColors.secondaryText)
                .contentShape(Rectangle())
                .onTapGesture { withSenkoAnimation { expanded = true } }
            Spacer(minLength: 1)
            if toolBlocks.count > 1 { pager }
        }
        .padding(.vertical, 5)
        .padding(.trailing, 12)
        .padding(.leading, leadingInset > 0 ? leadingInset : 12)
        .frame(maxWidth: .infinity, minHeight: 38)
        .modifier(ToolStatusBarSurface())
    }

    /// Pins the step before / after the one the pager counts from.
    private func step(by delta: Int) {
        let target = (selectedIdx ?? displayedIdx) + delta
        let inRange = delta < 0 ? target >= 0 : target < toolBlocks.count
        if inRange { withSenkoAnimation { selectedIdx = target } }
    }

    private func pagerChevron(_ name: String, enabled: Bool) -> some View {
        Image(systemName: name)
            .senkoIcon(SenkoIconSize.small, weight: .semibold)
            .foregroundStyle(enabled ? ChatColors.primaryText : ChatColors.tertiaryText)
            .frame(width: 20, height: 20)
            .contentShape(Rectangle())
    }

    private var pager: some View {
        HStack(spacing: 2) {
            let hasEarlier = displayedIdx > 0
            let hasLater = displayedIdx < toolBlocks.count - 1
            Button { step(by: -1) } label: { pagerChevron("chevron.backward", enabled: hasEarlier) }
                .disabled(!hasEarlier)
            Text("\(displayedIdx + 1)/\(toolBlocks.count)")
                .senkoType(.micro, emphasis: true).monospaced()
                .foregroundStyle(ChatColors.secondaryText)
            Button { step(by: 1) } label: { pagerChevron("chevron.forward", enabled: hasLater) }
                .disabled(!hasLater)
        }
    }
}

/// The 100×65 preview beside the bar: a snapshot image, a few lines of output
/// or diff, or the live browser.
private struct ToolPreviewThumbnail: View {
    @ObservedObject var block: AssistantBlock
    var snapshot: ToolSnapshotItem?
    var browserPool: BrowserTabPool?
    var onTap: () -> Void
    @State private var browserImage: UIImage?
    @State private var browserTimer: Timer?
    @StateObject private var resourceMonitor = SystemResourceMonitor()

    private static let size = CGSize(width: 100, height: 65)
    /// Decoded at 2× the point size.
    private static let decodedPixels: CGFloat = 200

    private var isLive: Bool { block.isToolLive }

    private var isShell: Bool {
        if case .shellTool = block.kind { return true }
        return false
    }

    var body: some View {
        Group {
            if let snapshot, let image = snapshotImage(snapshot) {
                filled(image)
            } else if let snapshot, case .text = snapshot.snapshot.type, let text = snapshot.snapshot.text {
                if case .fileEditTool = block.kind {
                    diffLines
                } else {
                    outputLines(text)
                }
            } else {
                switch block.kind {
                case .browserTool: browserThumbnail
                case .fileEditTool: diffLines
                default: outputLines(liveText)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.sm).stroke(SenkoColor.line, lineWidth: SenkoBorder.hairline))
        .overlay(alignment: .bottom) {
            if monitorsResources {
                // Two readings, not words: shown as they are in every language, two spaces apart.
                Text(verbatim: "\(resourceMonitor.formattedCPU)  \(resourceMonitor.formattedMem(compact: true))")
                    // style: exception (Terminal: the live preview draws the terminal's own text and canvas at thumbnail scale)
                    .foregroundStyle(.white.opacity(0.8))
                    // style: exception (Terminal: the live preview draws the terminal's own text and canvas at thumbnail scale)
                    .font(.system(size: 5, weight: .medium, design: .monospaced))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 2)
                    // style: exception (Terminal: the live preview draws the terminal's own text and canvas at thumbnail scale)
                    .background(Color.black.opacity(0.6),
                                in: UnevenRoundedRectangle(bottomLeadingRadius: SenkoRadius.sm, bottomTrailingRadius: SenkoRadius.sm))
            }
        }
        .contentShape(Rectangle())
        .shadow(color: SenkoColor.shadow, radius: SenkoElevation.popup, x: 0, y: 3)
        .onTapGesture(perform: onTap)
        .onChange(of: isLive) { nowLive in
            // The value handed in decides, not what the view last saw.
            let sample = nowLive && isShell
            if sample { resourceMonitor.start() } else { resourceMonitor.stop() }
        }
        .onDisappear { resourceMonitor.stop() }
        .onAppear { if monitorsResources { resourceMonitor.start() } }
    }

    /// CPU and memory are sampled for a running shell step only.
    private var monitorsResources: Bool { isLive && isShell }

    /// Streamed file text while a write / edit is still arriving, else the output.
    private var liveText: String {
        switch block.kind {
        case .fileWriteTool, .fileEditTool:
            if let streamed = block.streamingFileContent, !streamed.isEmpty { return streamed }
        default:
            break
        }
        return block.content
    }

    private func filled(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: Self.size.width, height: Self.size.height)
            .clipped()
    }

    private func outputLines(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ToolKindLabels.thumbnailHeader(block.kind))
                // style: exception (Terminal: the live preview draws the terminal's own text and canvas at thumbnail scale)
                .font(.system(size: 6, weight: .bold, design: isShell ? .monospaced : .default))
                // style: exception (Terminal: the live preview draws the terminal's own text and canvas at thumbnail scale)
                .foregroundStyle(isShell ? Color.white : Color.white.opacity(0.45))
                .lineLimit(1)
                .padding(.horizontal, 4)
                .padding(.top, 4)
                .padding(.bottom, 1)
            Text(ToolOutputText.tail(text, lines: 12))
                .lineLimit(12)
                // style: exception (Terminal: the live preview draws the terminal's own text and canvas at thumbnail scale)
                .font(.system(size: 4, design: .monospaced))
                .foregroundStyle(ToolKindLabels.thumbnailAccent(block.kind).opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 3)
                .padding(.horizontal, 4)
        }
        .thumbnailCanvas(Self.size)
    }

    private func diffSide(_ text: String, prefix: String, tint: Color) -> some View {
        let lines = ToolOutputText.tail(text, lines: 6).split(separator: "\n", omittingEmptySubsequences: false)
        return Text(lines.map { prefix + $0 }.joined(separator: "\n"))
            // style: exception (Terminal: the live preview draws the terminal's own text and canvas at thumbnail scale)
            .font(.system(size: 4, design: .monospaced))
            .foregroundStyle(tint.opacity(0.85))
            .lineLimit(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private var diffLines: some View {
        let edit = ToolCallArguments(block).edit
        let removed = edit?.old ?? block.streamingFileContent ?? ""
        let added = edit?.new ?? ""
        return VStack(alignment: .leading, spacing: 0) {
            Text(ToolKindLabels.thumbnailHeader(block.kind))
                .lineLimit(1)
                // style: exception (Document and canvas content: the edit thumbnail's header, drawn at thumbnail scale on its dark canvas)
                .foregroundStyle(.white.opacity(0.45))
                // style: exception (Document and canvas content: the edit thumbnail's header, drawn at thumbnail scale on its dark canvas)
                .font(.system(size: 6, weight: .bold))
                .padding(.horizontal, 4)
                .padding(.top, 4)
                .padding(.bottom, 1)
            // style: exception (Markdown and code: diff colours in the live edit preview)
            if !removed.isEmpty { diffSide(removed, prefix: "- ", tint: Color(red: 1, green: 0.4, blue: 0.4)) }
            // style: exception (Markdown and code: diff colours in the live edit preview)
            if !added.isEmpty { diffSide(added, prefix: "+ ", tint: Color(red: 0.4, green: 1, blue: 0.4)) }
        }
        .thumbnailCanvas(Self.size)
    }

    private var browserThumbnail: some View {
        Group {
            if let browserImage {
                filled(browserImage)
            } else {
                ZStack {
                    ToolPalette.thumbnail
                    Image(systemName: "globe")
                        .senkoIcon(SenkoIconSize.inline)
                        // style: exception (Document and canvas content: the site thumbnail's placeholder globe on its dark canvas)
                        .foregroundStyle(.white.opacity(0.2))
                }
                .frame(width: Self.size.width, height: Self.size.height)
            }
        }
        .onAppear {
            startBrowserTimer()
            loadSavedScreenshot()
        }
        .onDisappear { stopBrowserTimer() }
        .onChange(of: block.imageFilePath) { _ in loadSavedScreenshot() }
    }

    /// A snapshot's image, downsampled once and cached by path.
    private func snapshotImage(_ item: ToolSnapshotItem) -> UIImage? {
        guard case .image = item.snapshot.type, let ref = item.snapshot.mediaRef else { return nil }
        let url = item.mediaResolver(ref)
        let key = "thumb:\(url.path)"
        if let cached = NativeMediaImageCache.shared.image(for: key) { return cached }
        guard let data = try? Data(contentsOf: url),
              let thumbnail = downsampleImageData(data, maxPixelSize: Self.decodedPixels) else { return nil }
        NativeMediaImageCache.shared.set(thumbnail, for: key)
        return thumbnail
    }

    /// The step's saved screenshot, decoded off the main thread unless cached.
    private func loadSavedScreenshot() {
        guard browserImage == nil, let path = block.imageFilePath else { return }
        let key = "thumb:\(path)"
        if let cached = NativeMediaImageCache.shared.image(for: key) {
            browserImage = cached
            return
        }
        let pixels = Self.decodedPixels
        Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let thumbnail = downsampleImageData(data, maxPixelSize: pixels) else { return }
            NativeMediaImageCache.shared.set(thumbnail, for: key)
            await MainActor.run { self.browserImage = thumbnail }
        }
    }

    private func startBrowserTimer() {
        captureBrowser()
        browserTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in captureBrowser() }
    }

    private func stopBrowserTimer() {
        browserTimer?.invalidate()
        browserTimer = nil
    }

    private func captureBrowser() {
        guard let manager = browserPool?.activeManager else { return }
        Task { @MainActor in
            if let image = try? await manager.webView.takeSnapshot(configuration: WKSnapshotConfiguration()) {
                browserImage = image
            }
        }
    }
}

private extension View {
    /// Thumbnail text area: fixed size, top-aligned, clipped, on the dark base.
    func thumbnailCanvas(_ size: CGSize) -> some View {
        frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .background(ToolPalette.thumbnail)
    }
}
