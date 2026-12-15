import SwiftUI
import UIKit

/// What the editor's Share menu offers: the six export formats, then the project bundle with its media.
enum VideoShareFormat: String, CaseIterable, Identifiable {
    case h264, prores, mjpeg, dnxhr, gif, wav, project

    var id: String { rawValue }
    /// A rendered file: unavailable while the sequence is empty. The project bundle always is.
    var isVideo: Bool { self != .project }
    var title: LocalizedStringKey {
        switch self {
        case .h264: "H.264 · MP4"
        case .prores: "ProRes · MOV"
        case .mjpeg: "Motion JPEG · MOV"
        case .dnxhr: "DNxHR · MOV"
        case .gif: "GIF"
        case .wav: "Audio only · WAV"
        case .project: "Project with media"
        }
    }
    var symbol: String {
        switch self {
        case .h264: "film"
        case .prores: "film.stack"
        case .mjpeg: "photo.on.rectangle.angled"
        case .dnxhr: "rectangle.stack"
        case .gif: "photo.stack"
        case .wav: "waveform"
        case .project: "archivebox"
        }
    }
    /// `videos.share.<format>`; the bundle is `videos.share.project`.
    var testID: String { "videos.share.\(rawValue)" }
}

/// The Videos editor's chrome rules, pure so they are unit-tested (the header itself is `EditorHeaderRules`).
enum VideosChrome {
    /// The header capsule's items, in order (Ask Senko joins in V5). Redo folds into ⋯ below
    /// `EditorHeaderRules.redoMinWidth(itemCount:)`; Share never folds.
    static let headerItems: [EditorHeaderItem] = [.undo, .redo, .ask, .share, .more]
    /// Wide shows Ask Senko as an "Ask Senko" pill from this bar width up; narrower (a fold with the wide seam) the mark.
    static let askPillMinWidth: CGFloat = 600
    static func showsAskPill(wide: Bool, headerWidth: CGFloat) -> Bool { wide && headerWidth >= askPillMinWidth }
    /// How long "Updated by Senko" stays before it dismisses itself.
    static let senkoBannerSeconds: Double = 6

    /// The title row's detail: `0:12 · 1920 × 1080 · 30 fps` (hours appear from an hour up; 29.97 keeps its decimals).
    static func titleDetail(frames: Int64, rateNum: Int64, rateDen: Int64, width: Int64, height: Int64) -> String {
        let duration = durationText(frames: frames, rateNum: rateNum, rateDen: rateDen)
        return "\(duration) · \(width) × \(height) · \(frameRateText(num: rateNum, den: rateDen))"
    }

    /// `30 fps`, `29.97 fps`: whole rates without decimals, others to at most three.
    static func frameRateText(num rateNum: Int64, den rateDen: Int64) -> String {
        let num = max(1, rateNum), den = max(1, rateDen)
        let rate: String
        if num % den == 0 { rate = "\(num / den)" } else {
            var text = String(format: "%.3f", Double(num) / Double(den))
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
            rate = text
        }
        return AppLocalized("\(rate) fps")
    }

    /// The sequence's length, `0:12` (`1:02:05` from an hour up): the title row's detail when the full one doesn't fit.
    static func durationText(frames: Int64, rateNum: Int64, rateDen: Int64) -> String {
        let seconds = max(0, frames) * max(1, rateDen) / max(1, rateNum)
        return seconds >= 3_600
            ? String(format: "%lld:%02lld:%02lld", seconds / 3_600, seconds / 60 % 60, seconds % 60)
            : String(format: "%lld:%02lld", seconds / 60, seconds % 60)
    }

    /// A rename's title: `EditorHeaderRules.validTitle` (trimmed, cut to 80 characters by grapheme), then whole
    /// characters dropped from the end until it is within 80 Unicode scalars too — the adapter cuts by scalar, so a
    /// title it would cut never splits an emoji or a flag. Nil when nothing is left.
    static func validTitle(_ raw: String) -> String? {
        guard var title = EditorHeaderRules.validTitle(raw) else { return nil }
        while title.unicodeScalars.count > EditorHeaderRules.titleLimit { title.removeLast() }
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty ? nil : title
    }

    /// Commands that never change the picture or the project: the playhead and the selection.
    static let pictureNeutral: Set<String> = ["playhead.set", "playhead.step", "timeline.select", "project.select"]
    /// Whether command `id` changes the project (the title row says "Editing…" while it runs): not a playhead move or a selection.
    static func commandEdits(_ id: String) -> Bool { !pictureNeutral.contains(id) }

    /// Tool strip and rail: ink icons and labels, ember only for the selected tool (over a 12 % ember fill);
    /// unavailable tools dim to the secondary ink.
    static func toolTint(selected: Bool, enabled: Bool) -> Color {
        guard enabled else { return SenkoColor.secondary.opacity(0.45) }
        return selected ? SenkoColor.ember : SenkoColor.ink
    }

    /// The pixel under `tap` on a monitor `view` big that shows an `image`-sized picture scaled to fit and centred; nil
    /// outside the picture (the black surround).
    static func imagePixel(tap: CGPoint, view: CGSize, image: CGSize) -> CGPoint? {
        guard view.width > 0, view.height > 0, image.width > 0, image.height > 0 else { return nil }
        let scale = min(view.width / image.width, view.height / image.height)
        let shown = CGSize(width: image.width * scale, height: image.height * scale)
        let origin = CGPoint(x: (view.width - shown.width) / 2, y: (view.height - shown.height) / 2)
        let x = (tap.x - origin.x) / scale, y = (tap.y - origin.y) / scale
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        return CGPoint(x: x.rounded(.down), y: y.rounded(.down))
    }

    /// The color of `image` under `tap` on a monitor `view` big (the eyedropper), opaque; nil outside the picture.
    static func sampleColor(_ image: UIImage, at tap: CGPoint, in view: CGSize) -> UIColor? {
        guard let cg = image.cgImage else { return nil }
        let pixels = CGSize(width: cg.width, height: cg.height)
        guard let point = imagePixel(tap: tap, view: view, image: pixels) else { return nil }
        var rgba = [UInt8](repeating: 0, count: 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            // Draw the picture so the wanted pixel lands on the context's one pixel (CoreGraphics' origin is bottom-left).
            context.draw(cg, in: CGRect(x: -point.x, y: point.y - pixels.height + 1, width: pixels.width, height: pixels.height))
            return true
        }
        guard drawn else { return nil }
        let alpha = CGFloat(rgba[3]) / 255
        func channel(_ v: UInt8) -> CGFloat { alpha > 0 ? min(1, CGFloat(v) / 255 / alpha) : 0 }
        // style: exception (Document and canvas content: the colour sampled from the picture, the eyedropper's value)
        return UIColor(red: channel(rgba[0]), green: channel(rgba[1]), blue: channel(rgba[2]), alpha: 1)
    }

    #if DEBUG
    /// `-videosDebugEditorWidth <points>`: lays the editor out at this width (UI tests and screenshots of narrower phones).
    /// `-videosDebugEditorHeight <points>`: lays the editor out at most this tall (a short phone on a tall simulator).
    static var debugEditorHeight: CGFloat? {
        let value = UserDefaults.standard.double(forKey: "videosDebugEditorHeight")
        return value > 0 ? CGFloat(value) : nil
    }
    static var debugEditorWidth: CGFloat? {
        let value = UserDefaults.standard.double(forKey: "videosDebugEditorWidth")
        return value > 0 ? CGFloat(value) : nil
    }
    /// `-videosDebugKeyboardHeight <points>`: lays the editor out as if an on-screen keyboard this tall covered its
    /// bottom (the workspace loses that height; the mode counts it back, as for a real keyboard).
    static var debugKeyboardHeight: CGFloat? {
        let value = UserDefaults.standard.double(forKey: "videosDebugKeyboardHeight")
        return value > 0 ? CGFloat(value) : nil
    }
    #endif
}

#if DEBUG
/// `-videosUITestTimelineProbe YES`: a 1-point element, `videos.debug.timelineState`, whose value is the layout mode, the
/// timeline zoom, its leading frame, the shape the preview shows, the title typing session and the eyedropper's field
/// (`mode=compact zoom=8 leading=120 shape=point typing=3 sampling=none`), so a UI test can check that a layout change keeps them
/// (the shape and the session whatever the monitor's size). Its own view, so only it redraws as the leading frame changes.
struct VideoTimelineStateProbe: View {
    let model: VideosModel
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "videosUITestTimelineProbe") }
    /// The key window's bottom safe inset (the home indicator's), for the History sheet's test.
    private static var safeBottom: Int {
        Int(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { $0.isKeyWindow }?.safeAreaInsets.bottom ?? -1)
    }
    private var shape: String {
        switch model.previewTarget {
        case .point?: "point"
        case .mask?: "mask"
        default: "none"
        }
    }
    var body: some View {
        SenkoColor.ink.opacity(0.01).frame(width: 1, height: 1)
            .accessibilityElement()
            .accessibilityLabel(Text(verbatim: "Timeline state"))
            .accessibilityValue(Text(verbatim: "mode=\(model.layoutMode.rawValue) zoom=\(String(format: "%g", model.timelineZoom)) leading=\(model.timelineLeadingFrame) shape=\(shape) typing=\(model.titleEditing.map { String($0.session) } ?? "none") sampling=\(model.samplingID ?? "none") safeBottom=\(Self.safeBottom)"))
            .accessibilityIdentifier("videos.debug.timelineState")
            .allowsHitTesting(false)
    }
}
#endif
