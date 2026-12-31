import Foundation
import CoreGraphics

enum ImagesJSON: Codable, Equatable, Sendable {
    case string(String), number(Double), bool(Bool), array([ImagesJSON]), object([String: ImagesJSON]), null
    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let v = try? value.decode(Bool.self) { self = .bool(v) }
        else if let v = try? value.decode(Double.self) { self = .number(v) }
        else if let v = try? value.decode(String.self) { self = .string(v) }
        else if let v = try? value.decode([ImagesJSON].self) { self = .array(v) }
        else { self = .object(try value.decode([String: ImagesJSON].self)) }
    }
    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .string(let v): try value.encode(v)
        case .number(let v): try value.encode(v)
        case .bool(let v): try value.encode(v)
        case .array(let v): try value.encode(v)
        case .object(let v): try value.encode(v)
        case .null: try value.encodeNil()
        }
    }
}

struct ImagesCommandRequest: Codable, Equatable, Sendable {
    let id: String
    var params: [String: ImagesJSON] = [:]
}

struct ImagesDocument: Decodable, Sendable {
    struct Layer: Decodable, Identifiable, Sendable {
        struct Text: Decodable, Sendable { let text: String; let font: String; let sizePt: Double; let colorRGBA: [Double]? }
        let id: UInt64
        let name: String
        let kind: String
        let visible: Bool
        let opacity: Double
        let blend: String
        let hasMask: Bool
        let selected: Bool
        let children: [Layer]?
        let text: Text?
        let adjustmentKind: String?
        let adjustmentParams: [String:ImagesJSON]?
        /// The layer's own locks (not an enclosing group's).
        struct Locks: Decodable, Equatable, Sendable { let all: Bool; let position: Bool; let pixels: Bool; let transparency: Bool }
        let locks: Locks?
        /// A group's own disclosure state in the file (the Layers panel keeps its own; see `collapsedLayers`).
        let expanded: Bool?
        /// The content box as `[x, y, width, height]` (nil for a group or an empty layer).
        let bounds: [Double]?
        var flattened: [Layer] { [self] + (children ?? []).flatMap(\.flattened) }
    }
    struct Channels: Decodable, Sendable {
        struct Color: Decodable, Sendable { let name: String; let visible: Bool }
        struct Alpha: Decodable, Sendable, Identifiable { let index: Int; let name: String; let visible: Bool; var id: Int { index } }
        struct Target: Decodable, Sendable { let kind: String; let index: Int? }
        let composite: String
        let colors: [Color]
        let alpha: [Alpha]
        let target: Target
        let compositeVisible: Bool
        /// The edited channel as the banner names it, localized ("Red channel", "layer mask"); an alpha
        /// channel keeps the name it was given.
        var targetName: String? {
            if target.kind == "color",let index = target.index,colors.indices.contains(index) {
                let name = Bundle.main.localizedString(forKey: colors[index].name, value: colors[index].name, table: nil)
                return String(localized: "\(name) channel")
            }
            if target.kind == "alpha",let index = target.index,let channel = alpha.first(where: { $0.index == index }) { return channel.name }
            if target.kind == "layerMask" { return String(localized: "layer mask") }
            return nil
        }
    }
    let channels: Channels?
    let quickMask: Bool?
    let vectorPaths: [ImagesVectorPath]?
    let transformTargets: [ImagesTransformTarget]?
    /// A visible leaf layer's whole content box (never clipped to the selection), top-most first. `locked`: `edit.transform`
    /// would refuse it (its own or an enclosing group's Lock All / Lock Position; never the Background's, which a transform
    /// turns into "Layer 0"). `background`: Photoshop's locked Background. Move's Auto-Select picks neither.
    struct LayerBound: Decodable, Sendable {
        let id: UInt64
        let bounds: [Double]
        let locked: Bool
        let background: Bool?
        var pickable: Bool { !locked && background != true }
        var rect: CGRect {
            guard bounds.count == 4 else { return .null }
            return CGRect(x: bounds[0], y: bounds[1], width: bounds[2] - bounds[0], height: bounds[3] - bounds[1])
        }
    }
    let layerBounds: [LayerBound]?
    struct MaskView: Decodable, Sendable { let layer: UInt64; let mode: String }
    let layerMaskView: MaskView?
    let contentsParent: String?
    let canvasId: UInt64?
    let name: String
    let width: Int
    let height: Int
    let mode: String
    let depth: Int
    /// Pixels per inch; the engine draws a point of type as `resolution / 72` pixels.
    var resolution: Double? = nil
    let activeLayer: UInt64?
    let layers: [Layer]
    let canUndo: Bool
    let canRedo: Bool
    /// History's step labels, oldest first; the last is the current step (`historyIndex` = `history.count - 1`).
    let history: [String]
    let historyIndex: Int?
    /// The undone steps Redo would bring back, the next redo first (History's greyed rows).
    let redoHistory: [String]?
    let hasSelection: Bool
    let selectionBounds: [Int]?
    /// The selection's edge for the marching ants, in document pixels: one flat `x,y,x,y,…` list per closed
    /// polyline whose last point repeats the first. Absent with no selection or one too detailed to trace.
    let selectionOutline: [[Double]]?
    let revision: UInt64
    let warnings: [String]
    var flattenedLayers: [Layer] { layers.flatMap(\.flattened) }
    var active: Layer? { flattenedLayers.first { $0.id == activeLayer } }
}

struct ImagesRegisteredCommand: Decodable, Identifiable, Sendable {
    let id: String
    let label: String
    let menu: [String]
    let params: String
    let enabled: Bool
    let disabledReason: String?
    let journal: Bool
    /// False: the engine refuses it in a batch (a tool or preference setting), so Ask Senko isn't offered it.
    var batch: Bool? = nil
}
