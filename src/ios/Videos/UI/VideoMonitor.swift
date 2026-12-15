import SwiftUI

/// The preview. Senko's own surface (no system player view), so the frame stays ours for direct
/// manipulation. Shows, in order: the small scrub frame while the ruler is dragged, the playback
/// frame (kept after a stop until the full still replaces it), the full paused still. The neutral
/// black surround stays in both appearances so the warm chrome cannot bias colour judgement. An empty project shows only a
/// quiet film glyph. The viewer panel (`VideosScreen`) rounds its corners.
/// While a color row's eyedropper is armed it shows the crosshair state: an ember frame, a crosshair and the prompt with
/// Cancel (Esc); a tap on the picture picks its color from the paused still.
struct VideoMonitor: View {
    let model: VideosModel
    let height: CGFloat
    @State private var size = CGSize.zero
    /// A touch is down on the picture (the preview tool's gesture): its first change begins it.
    @State private var touching = false
    @GestureState private var pressing = false
    var body: some View {
        let sampling = model.samplingID != nil
        // An empty sequence still renders a black still: the glyph shows instead.
        let empty = model.snapshot["sequence"]["durationFrames"].int == 0
        Group {
            if empty { emptyGlyph }
            else if !sampling, let scrub = model.scrubImage { Image(uiImage: scrub).resizable().scaledToFit() }
            else if !sampling, let frame = model.playback.frameImage { Image(decorative: frame, scale: 1).resizable().scaledToFit() }
            else if let still = model.previewImage { Image(uiImage: still).resizable().scaledToFit() }
            else { emptyGlyph }
        }.frame(maxWidth: .infinity).frame(height: height)
            // style: exception (Camera and media overlays: the picture's neutral black surround, the same in both appearances)
            .background(.black)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .contentShape(Rectangle())
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in model.sample(at: tap.location, in: size) }, including: sampling ? .all : .none)
            // The preview tool (paused): tap selects, drag moves / scales / rotates, a quick second tap plays or pauses.
            .gesture(previewDragGesture, including: sampling ? .none : .all)
            .simultaneousGesture(SpatialTapGesture().onEnded { tap in model.previewTap(at: tap.location, in: size) }, including: sampling ? .none : .all)
            // Held 0.35 s and lifted in place on the selected item: its clip's menu (a hold that moves is the drag above).
            .gesture(VideoHoldDrag(simultaneous: true, allowableMovement: CGFloat(VideosModel.previewTapSlop), began: { _ in if !sampling { model.previewHoldBegan() } },
                                   ended: { end, point in if !sampling { model.previewHoldEnded(end, at: point, in: size) } }))
            .onChange(of: pressing) { _, down in
                // The system took the touch (no end): drop the gesture without committing.
                if !down, touching { touching = false; model.cancelPreviewGesture(); model.previewTouch = nil }
            }
            .accessibilityLabel(empty ? Text("Preview is empty") : Text("Video preview, frame \(model.frame)"))
            .accessibilityHint(sampling ? Text("Tap the preview to pick a color") : Text(verbatim: ""))
            .accessibilityIdentifier("videos.monitor")
            // Above the tap target: the prompt's Cancel takes its own taps.
            // Handles over the picture: physical, as the picture and the drag are.
            .overlay { if !sampling { VideoPreviewOverlay(model: model, size: size).keepsLeftToRight() } }
            .overlay { if sampling { samplingOverlay } }
    }

    /// The quiet film glyph of an empty preview (or one whose first still is not ready yet).
    private var emptyGlyph: some View {
        Image(systemName: "film").senkoIcon(SenkoIconSize.display).foregroundStyle(SenkoColor.onOverlay.opacity(0.45)).accessibilityHidden(true)
    }

    /// Drags past a few points move, scale or rotate (taps are the tap gesture's: each tap of a double tap arrives).
    private var previewDragGesture: some Gesture {
        DragGesture(minimumDistance: VideosModel.previewTapSlop)
            .updating($pressing) { _, state, _ in state = true }
            .onChanged { value in
                if !touching { touching = true; model.previewTouchBegan(at: value.startLocation, in: size) }
                model.previewTouchMoved(to: value.location, in: size)
            }
            .onEnded { value in
                guard touching else { return }
                touching = false
                model.previewTouchEnded(at: value.location, in: size)
            }
    }

    private var samplingOverlay: some View {
        ZStack {
            // style: exception (Camera and media overlays: the armed eyedropper's 3-point ember frame around the picture)
            RoundedRectangle(cornerRadius: SenkoRadius.md).strokeBorder(SenkoColor.ember, lineWidth: 3).allowsHitTesting(false)
            Image(systemName: "plus.viewfinder").senkoIcon(SenkoIconSize.display, weight: .light).foregroundStyle(SenkoColor.onOverlay.opacity(0.85))
                // style: exception (Camera and media overlays: the crosshair's dark halo keeps it readable on any frame)
                .shadow(color: .black.opacity(0.5), radius: 2).allowsHitTesting(false).accessibilityHidden(true)
            VStack {
                HStack(spacing: 6) {
                    Label("Tap the preview to pick a color", systemImage: "eyedropper").senkoType(.footnote, emphasis: true).lineLimit(1)
                        // style: exception (Camera and media overlays: the eyedropper hint over the picture shrinks rather than cover more of the frame)
                        .minimumScaleFactor(0.8)
                    Button { model.endSampling() } label: {
                        Image(systemName: "xmark").senkoIcon(SenkoIconSize.small, weight: .bold).frame(width: 32, height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Cancel").help("Cancel").accessibilityIdentifier("videos.preview.sampling.cancel")
                }
                .foregroundStyle(SenkoColor.ink)
                .padding(.leading, SenkoSpace.s12).padding(.trailing, SenkoSpace.s4).padding(.vertical, SenkoSpace.s2)
                .background(SenkoColor.surface, in: Capsule())
                .padding(.top, SenkoSpace.s8)
                Spacer().allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("videos.preview.sampling")
    }
}
