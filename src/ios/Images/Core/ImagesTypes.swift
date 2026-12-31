import SwiftUI
import Foundation

struct ImagesProjectID: Codable, Hashable, Sendable, Identifiable {
    let rawValue: UUID
    init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
    var id: UUID { rawValue }
}

struct ImagesVersion: Equatable, Sendable {
    let project: ImagesProjectID
    let session: UUID
    let revision: UInt64
}

struct ImagesSnapshot: Sendable {
    let version: ImagesVersion
    let title: String
    let width: Int
    let height: Int
    let rgba: Data
    let savedRevision: UInt64?
    let canUndo: Bool
    let canRedo: Bool
    var document: ImagesDocument? = nil
    var agentRevision: UInt64? = nil
    var isSaved: Bool { savedRevision == version.revision }
}

struct ImagesSaveReceipt: Sendable {
    let version: ImagesVersion
    func matches(_ current: ImagesVersion) -> Bool { version == current }
}

struct ImagesSummary: Identifiable, Sendable {
    let id: ImagesProjectID
    let title: String
    let modified: Date
    let thumbnail: Data
}

struct ImagesLibraryListing: Sendable {
    var projects: [ImagesSummary] = []
    var unreadableCount = 0
}

enum ImagesFailure: LocalizedError, Equatable {
    case invalidPath, storage(String), corrupt, stale, notOpen, busy, invalidName
    var errorDescription: String? {
        switch self {
        case .invalidPath: "The image location is unsafe or unavailable."
        case .storage(let reason): "Couldn’t store the image: \(reason)"
        case .corrupt: "This project is damaged or uses an unsupported format. Its file has been preserved."
        case .stale: "The project changed. Refresh it before trying again."
        case .notOpen: "This editing session has closed. Reopen the project."
        case .busy: "Close this project’s editor before deleting it."
        case .invalidName: "Enter a name between 1 and 120 characters."
        }
    }
}

/// Convenience operations share the same versioned workspace as native controls
/// and the permission-gated agent. Files remain owned by the coordinator.
enum ImagesOperation: Sendable {
    case resize(Int, Int), rotate(Int), flipHorizontal, flipVertical, invert, undo, redo
    var json: String {
        switch self {
        case .resize(let w, let h): "{\"op\":\"resize\",\"width\":\(w),\"height\":\(h)}"
        case .rotate(let degrees): "{\"op\":\"rotate\",\"degrees\":\(degrees)}"
        case .flipHorizontal: "{\"op\":\"flip_horizontal\"}"
        case .flipVertical: "{\"op\":\"flip_vertical\"}"
        case .invert: "{\"op\":\"invert\"}"
        case .undo: "{\"op\":\"undo\"}"
        case .redo: "{\"op\":\"redo\"}"
        }
    }
    /// Undo or Redo: moves through History rather than adding a step.
    var isHistoryStep: Bool {
        switch self { case .undo, .redo: true; default: false }
    }
}

struct ImagesTool: Identifiable, Sendable {
    enum Inspector: String, Sendable { case layers, move, crop, paint, erase, selection, text, paths, adjustments, effects, channels, commands, image }
    let id: Inspector
    let title: String
    let symbol: String
    /// A tool of its own only on wide layouts (Erase: a phone keeps Brush's Paint/Erase switch to save strip space).
    var wideOnly = false
    /// A tool only on the phone strip (Layers: the wide layout's Layers panel is always open).
    var phoneOnly = false
    /// Mirrors src/shared/images/ui/tools.json (ImagesChromeTests keeps them equal).
    static let supported: [Self] = [
        .init(id: .move, title: "Move", symbol: "arrow.up.and.down.and.arrow.left.and.right"),
        .init(id: .selection, title: "Select", symbol: "rectangle.dashed"),
        .init(id: .crop, title: "Crop", symbol: "crop"),
        .init(id: .paint, title: "Brush", symbol: "paintbrush.pointed"),
        .init(id: .erase, title: "Erase", symbol: "eraser", wideOnly: true),
        .init(id: .text, title: "Text", symbol: "textformat"),
        .init(id: .paths, title: "Paths", symbol: "point.topleft.down.curvedto.point.bottomright.up"),
        .init(id: .adjustments, title: "Adjust", symbol: "slider.horizontal.3"),
        .init(id: .effects, title: "Effects", symbol: "camera.filters"),
        .init(id: .layers, title: "Layers", symbol: "square.3.layers.3d", phoneOnly: true),
        .init(id: .channels, title: "Channels", symbol: "rectangle.split.3x1"),
        .init(id: .commands, title: "More", symbol: "square.grid.2x2")
    ]
    /// The tools the strip (compact) or column (wide) shows.
    static func visible(compact: Bool) -> [Self] { supported.filter { compact ? !$0.wideOnly : !$0.phoneOnly } }
    // Adapter v1 policy, not a permanent project-model or product limit.
    static let resizeRange = 1...16384
}

/// A blend mode as the panels list it. `layer` is what `layer.setProps` takes (the title);
/// `brush` is the engine's lowercase paint mode, nil for modes the brush engine lacks.
/// Mirrors src/shared/images/ui/blend-modes.json (ImagesChromeTests keeps them equal).
struct ImagesBlendMode: Identifiable, Sendable {
    let title: String
    let layer: String
    let brush: String?
    var id: String { title }
    /// The name as the menus show it (a catalog key; the engine values above never change). "Normal" has a
    /// context key because the app's plain "Normal" is the paragraph style, which some locales translate otherwise.
    var displayTitle: LocalizedStringKey { LocalizedStringKey(title == "Normal" ? "Normal (blend mode)" : title) }
    /// A group's own mode, and its default: only a group's Blend menu lists it, first, so a group can go back to it. Not in
    /// `all` (blend-modes.json lists the modes any layer can take). Android twin: ImagesBlendModes.passThrough.
    static let passThrough = Self("Pass Through", brush: nil)
    /// The Layers Blend menu: a group's starts with Pass Through.
    static func menu(group: Bool) -> [Self] { group ? [passThrough] + all : all }
    static func forLayer(_ value: String) -> Self? { all.first { $0.layer == value } }
    static func forBrush(_ value: String) -> Self? { all.first { $0.brush == value } }
    private init(_ title: String, brush: String?) { self.title = title; layer = title; self.brush = brush }
    static let all: [Self] = [
        .init("Normal", brush: "normal"), .init("Multiply", brush: "multiply"), .init("Screen", brush: "screen"),
        .init("Overlay", brush: "overlay"), .init("Soft Light", brush: nil), .init("Hard Light", brush: nil),
        .init("Darken", brush: "darken"), .init("Lighten", brush: "lighten"), .init("Difference", brush: "difference"),
        .init("Color", brush: nil), .init("Luminosity", brush: nil)
    ]
}

/// Supported commands only. Add future validated operations here as bridge
/// capabilities expand; unsupported upstream catalog entries never become buttons.
struct ImagesCommand: Identifiable, Sendable {
    let id: String
    let title: String
    let symbol: String
    let inspector: ImagesTool.Inspector
    let operation: ImagesOperation
    static let supported: [Self] = [
        // direction: absolute (rotation direction)
        .init(id: "rotate90", title: "Rotate 90° Clockwise", symbol: "rotate.right", inspector: .image, operation: .rotate(90)),
        // direction: absolute (rotation direction)
        .init(id: "rotate270", title: "Rotate 90° Counterclockwise", symbol: "rotate.left", inspector: .image, operation: .rotate(270)),
        .init(id: "rotate180", title: "Rotate 180°", symbol: "arrow.clockwise", inspector: .image, operation: .rotate(180)),
        .init(id: "flipH", title: "Flip Horizontal", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", inspector: .image, operation: .flipHorizontal),
        .init(id: "flipV", title: "Flip Vertical", symbol: "arrow.up.and.down.righttriangle.up.righttriangle.down", inspector: .image, operation: .flipVertical),
        .init(id: "invert", title: "Invert Colors", symbol: "circle.lefthalf.filled", inspector: .adjustments, operation: .invert)
    ]
}

/// Starting sizes that follow the image. A fixed 48 pt of type or a 24 px brush is a hairline on a 12-megapixel photo:
/// the text's Move handles collapse onto each other and the stroke is barely seen.
enum ImagesStartSizes {
    /// Pixels to a point of type: the engine draws a point as `resolution / 72` pixels (72 when the file says nothing).
    static func pixelsPerPoint(_ resolution: Double?) -> Double {
        guard let resolution, resolution.isFinite, resolution > 0 else { return 1 }
        return resolution / 72
    }
    /// New text's size in points: about a twelfth of the image's short side, never under the 48 pt small images get.
    static func textSize(width: Int, height: Int, resolution: Double?) -> Double {
        max(48, (Double(min(width, height)) / 12 / pixelsPerPoint(resolution)).rounded())
    }
    /// The top of the text size slider: half the short side, never under 300 pt.
    static func textSizeLimit(width: Int, height: Int, resolution: Double?) -> Double {
        max(300, (Double(min(width, height)) / 2 / pixelsPerPoint(resolution)).rounded())
    }
    /// New text's anchor for centred type: the middle of the image, the baseline a little under it so the line sits on
    /// the middle.
    static func textAnchor(width: Int, height: Int, size: Double, resolution: Double?) -> (x: Double, y: Double) {
        (Double(width) / 2, (Double(height) / 2 + size * pixelsPerPoint(resolution) * 0.35).rounded())
    }
    /// The brush's size in pixels when an image opens: a fortieth of its short side, inside the slider's 24 to 500.
    static func brushSize(width: Int, height: Int) -> Double {
        min(500, max(24, (Double(min(width, height)) / 40).rounded()))
    }
}

/// Where a brush stroke goes. The engine paints pixel layers (and masks); a photo that was added, text, a shape, a
/// group and a fill hold no pixels to paint.
enum ImagesPaintRules {
    /// True when a stroke on this active layer needs a layer of its own: the layer is not a pixel layer, has no mask, and
    /// no channel (an alpha channel or Quick Mask) is taking the paint instead.
    static func needsOwnLayer(kind: String?, hasMask: Bool, editsChannel: Bool) -> Bool {
        guard let kind, !editsChannel else { return false }
        return kind != "Pixel" && !hasMask
    }
    /// Whether paint goes to a channel: Quick Mask, or an alpha channel chosen in Channels.
    static func editsChannel(quickMask: Bool?, target: String?) -> Bool { quickMask == true || target == "alpha" }
    /// The engine's History label for a stroke, so a stroke that brings its own layer reads as one in History.
    static let historyLabel = "Brush Tool"
}
