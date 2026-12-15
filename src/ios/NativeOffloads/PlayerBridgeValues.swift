import Foundation

struct PlayerBridgeFailure: Error, Sendable, Equatable {
    let message: String
}

enum PlayerMediaType: String, Sendable { case audio, video }

struct PlayerSnapshot: Sendable {
    let id: String
    let file: String
    let mediaType: PlayerMediaType
    let status: String
    let currentTime: Double
    let duration: Double
    let rate: Float

    func object(includeRate: Bool) -> [String: Any] {
        var value: [String: Any] = ["session_id": id, "file": file, "media_type": mediaType.rawValue,
            "status": status, "current_time": currentTime, "duration": duration]
        if includeRate { value["rate"] = rate }
        return value
    }
}

enum PlayerBridgeValue: Sendable {
    case opened(id: String, file: String, type: PlayerMediaType, duration: Double, codec: String, width: Int, height: Int, status: String)
    case changed(id: String, status: String, time: Double)
    case stopped(id: String)
    case status(PlayerSnapshot)
    case sessions([PlayerSnapshot])

    var object: [String: Any] {
        switch self {
        case .opened(let id, let file, let type, let duration, let codec, let width, let height, let status):
            return ["session_id": id, "file": file, "media_type": type.rawValue, "duration": duration,
                    "codec": codec, "width": width, "height": height, "status": status]
        case .changed(let id, let status, let time): return ["session_id": id, "status": status, "current_time": time]
        case .stopped(let id): return ["session_id": id, "status": "stopped"]
        case .status(let value): return value.object(includeRate: true)
        case .sessions(let values): return ["count": values.count, "sessions": values.map { $0.object(includeRate: false) }]
        }
    }
}

typealias PlayerBridgeResult = Result<PlayerBridgeValue, PlayerBridgeFailure>

enum PlayerMetadataUpdate: Sendable {
    case duration(Double)
    case track(index: Int, video: Bool, codec: String?, width: Double?, height: Double?)
}

/// Track order, rather than callback arrival order, determines codec precedence.
struct PlayerMetadataSummary {
    var duration: Double = 0
    private var firstVideo: Int?
    private var codecs: [Int: String] = [:]
    private var sizeTrack: Int?
    private(set) var width = 0
    private(set) var height = 0

    var codec: String {
        if let firstVideo { return codecs[firstVideo] ?? "unknown" }
        return codecs.keys.min().flatMap { codecs[$0] } ?? "unknown"
    }

    mutating func accept(_ update: PlayerMetadataUpdate) {
        switch update {
        case .duration(let seconds): duration = Self.finite(seconds)
        case .track(let index, let video, let codec, let width, let height):
            if let codec { codecs[index] = codec }
            if video {
                firstVideo = min(firstVideo ?? index, index)
                if let width, let height, sizeTrack == nil || index >= sizeTrack! {
                    self.width = Int(exactly: width.rounded(.towardZero)) ?? 0
                    self.height = Int(exactly: height.rounded(.towardZero)) ?? 0
                    sizeTrack = index
                }
            }
        }
    }

    static func finite(_ value: Double) -> Double { value.isFinite ? value : 0 }
}

struct PlayerSceneCandidate {
    enum Activation { case active, inactive, background, unattached }
    let activation: Activation
    let hasKeyWindow: Bool
    let hasWindow: Bool
}

enum PlayerSceneSelection {
    static func index(in candidates: [PlayerSceneCandidate]) -> Int? {
        let usable = candidates.indices.filter { candidates[$0].hasWindow }
        return usable.first { candidates[$0].activation == .active && candidates[$0].hasKeyWindow }
            ?? usable.first { candidates[$0].activation == .active || candidates[$0].activation == .inactive }
            ?? usable.first
    }
}
