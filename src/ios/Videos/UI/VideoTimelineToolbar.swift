import SwiftUI

/// The timeline toolbar's pure rules: which clip actions it carries and when they are live, and the zoom slider's scale.
enum VideoTimelineToolbarRules {
    /// The selected clip's actions on the toolbar (wide and landscape, which show no context bar), in this order.
    static let clipActions: [VideoContextAction] = [.split, .duplicate, .delete]

    /// The clip actions are live with a clip selected, nothing locking the clips (a form, Ask Senko holding the editor) and
    /// no work running; each still asks the model whether it applies now (Split needs the playhead inside the clip).
    static func clipActionsEnabled(selected: Bool, locked: Bool, busy: Bool) -> Bool { selected && !locked && !busy }

    /// The zoom slider runs over `VideoTimelineMath.zoomRange` on a log scale: each step of 1 doubles the zoom.
    static let sliderRange: ClosedRange<Double> = log2(VideoTimelineMath.zoomRange.lowerBound)...log2(VideoTimelineMath.zoomRange.upperBound)
    static func sliderValue(zoom: Double) -> Double { clamp(log2(max(zoom, 1e-9))) }
    /// The factor that takes the zoom from `zoom` to the slider's `slider`: it goes through the buttons' `zoom(by:)`, so the
    /// slider keeps the same anchor (the playhead when in view).
    static func zoomFactor(slider: Double, from zoom: Double) -> Double { pow(2, clamp(slider)) / max(zoom, 1e-9) }
    private static func clamp(_ value: Double) -> Double { min(sliderRange.upperBound, max(sliderRange.lowerBound, value)) }
}

/// The timeline panel's top row, 48 points with a hairline under it: "+ Media" leading (filled ember while the timeline is
/// empty, quiet once it has clips; it never scrolls away), then in wide the selected clip's Split, Duplicate and Delete;
/// trailing the ripple toggle, zoom out, the zoom slider (wide), zoom in and fit. A row too narrow for all of it scrolls
/// everything after "+ Media" sideways. It mirrors like other chrome; the tracks under it stay left to right.
/// It never reads the playhead, so a frame tick does not redraw it (B8).
struct VideoTimelineToolbar: View {
    let model: VideosModel
    let wide: Bool
    /// Split, Duplicate and Delete for the selected clip (wide and landscape).
    let clipActions: Bool
    /// Clip edits wait (a form is open, or Ask Senko holds the editor).
    let locked: Bool
    let addMedia: () -> Void
    let choose: (VideoContextAction) -> Void
    /// Zooms by a factor around the timeline's anchor (`VideoTimeline.zoom(by:)`).
    let zoomBy: (Double) -> Void
    static let height: CGFloat = 48

    var body: some View {
        #if DEBUG
        VideoTimelineProbe.toolbarBuilds += 1
        #endif
        let empty = model.tracks.allSatisfy { $0["items"].array.isEmpty }
        return HStack(spacing: SenkoSpace.s8) {
            // The other forms have the Media tool.
            if wide { mediaPill(empty: empty) }
            ViewThatFits(in: .horizontal) {
                tools(fill: true)
                ScrollView(.horizontal, showsIndicators: false) { tools(fill: false) }
            }
        }
        .frame(height: Self.height)
        .overlay(alignment: .bottom) { Rectangle().fill(SenkoColor.line).frame(height: SenkoBorder.hairline) }
        // The bar's text stops growing past this size; its glyphs are fixed Style icon sizes (as the tool strip).
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("videos.timeline.toolbar")
    }

    /// "+ Media": the compact Style action (40 high in a 48-point target), its label at the base size (`bodyLabel`). Primary
    /// (filled ember) on an empty timeline, secondary with an ember label once it has clips.
    private func mediaPill(empty: Bool) -> some View {
        Button(action: addMedia) { Label("Media", systemImage: "plus").fixedSize() }
        .buttonStyle(.senko(empty ? .primary : .secondary, size: .compact, fullWidth: false, emberLabel: !empty, bodyLabel: true))
        .disabled(locked)
        .accessibilityLabel("Add media")
        .help("Add media")
        .accessibilityIdentifier("videos.timeline.addMedia")
    }

    /// Everything after "+ Media": the clip actions, then the zoom group trailing (`fill`: spread over the row; else packed,
    /// in the scroll view).
    private func tools(fill: Bool) -> some View {
        HStack(spacing: 0) {
            if clipActions {
                let ref = model.selectedClipRef
                ForEach(VideoTimelineToolbarRules.clipActions) { action in clipButton(action, ref) }
            }
            if fill { Spacer(minLength: 8) } else { Color.clear.frame(width: 8) }
            zoomGroup
        }
    }

    private func clipButton(_ action: VideoContextAction, _ ref: VideoClipRef?) -> some View {
        let enabled = VideoTimelineToolbarRules.clipActionsEnabled(selected: ref != nil, locked: locked, busy: model.busy)
            && ref.map { model.contextActionEnabled(action, $0) } == true
        return SenkoIconButton(action.symbol, spoken: Text(action.label), tone: action.isDestructive ? .error : .ink) { choose(action) }
            .disabled(!enabled)
            .help(Text(action.label))
            .accessibilityIdentifier("videos.timeline.\(action.rawValue)")
            .videoToolbarSlot()
    }

    /// Ripple, zoom out, the slider (wide), zoom in, fit: one group, each in a 44-point bar slot (zoom and fit keep their
    /// base ember tone).
    private var zoomGroup: some View {
        let zoom = model.timelineZoom, range = VideoTimelineMath.zoomRange
        let ripple = model.timelineRipple
        return HStack(spacing: 0) {
            SenkoIconButton("arrow.left.and.right.square", label: "Ripple trim", isSelected: ripple, tone: ripple ? .ember : .ink) {
                model.timelineRipple.toggle()
            }
                .help("Ripple trim")
                .accessibilityHint("Later clips follow a trimmed edge.")
                .accessibilityIdentifier("videos.timeline.ripple")
                .videoToolbarSlot()
            SenkoIconButton("minus.magnifyingglass", label: "Zoom out", tone: .ember) { zoomBy(0.5) }
                .help("Zoom out").disabled(zoom <= range.lowerBound)
                .accessibilityIdentifier("videos.timeline.zoomOut")
                .videoToolbarSlot()
            if wide {
                SenkoSliderRow("Zoom", value: Binding(get: { VideoTimelineToolbarRules.sliderValue(zoom: model.timelineZoom) },
                                                     set: { zoomBy(VideoTimelineToolbarRules.zoomFactor(slider: $0, from: model.timelineZoom)) }),
                               in: VideoTimelineToolbarRules.sliderRange,
                               format: { _ in "\(zoom.formatted(.number.precision(.fractionLength(0...2))))×" })
                    .hidingLabel()
                    .sliderIdentifier("videos.timeline.zoomSlider")
                    .frame(width: 90, height: VideosLayout.barSlot)
                    .help("Zoom")
            }
            SenkoIconButton("plus.magnifyingglass", label: "Zoom in", tone: .ember) { zoomBy(2) }
                .help("Zoom in").disabled(zoom >= range.upperBound)
                .accessibilityIdentifier("videos.timeline.zoomIn")
                .videoToolbarSlot()
            SenkoIconButton("arrow.up.left.and.arrow.down.right", label: "Fit timeline", tone: .ember) { zoomBy(1 / model.timelineZoom) }
                .help("Fit timeline").disabled(zoom == 1)
                .accessibilityIdentifier("videos.timeline.fit")
                .videoToolbarSlot()
        }
    }
}

private extension View {
    /// A Style icon button in the toolbar's 44-point slot: the bar keeps the width it had, and the button's 48-point target
    /// reaches 2 points into each neighbour's slot.
    func videoToolbarSlot() -> some View { frame(width: VideosLayout.barSlot, height: VideosLayout.barSlot) }
}
