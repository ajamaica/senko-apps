import CoreGraphics
import Foundation
import Observation

/// The Layers panel's per-layer thumbnails, rendered off the main actor through the coordinator and cached by
/// (layer, revision). Only the rows on screen ask (`request`), one render runs at a time, and a newer request
/// replaces the queue (the render already running finishes). A layer keeps showing its last image until the new
/// revision's one lands, so an edit never blanks the list.
@MainActor
@Observable
final class ImagesThumbnails {
    typealias Render = (_ layer: UInt64, _ revision: UInt64) async throws -> CGImage

    /// The rendered side in pixels: a 40 pt thumbnail at 3x.
    static let pixelSize = 120

    private struct Entry { let revision: UInt64; let image: CGImage }
    private var images: [UInt64: Entry] = [:]
    @ObservationIgnored private let render: Render
    @ObservationIgnored private var queue: [UInt64] = []
    @ObservationIgnored private var queueRevision: UInt64 = 0
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(render: @escaping Render) { self.render = render }

    /// No render running or queued.
    var isIdle: Bool { worker == nil }

    /// The layer's latest thumbnail (possibly from an earlier revision while the new one renders).
    func thumbnail(for id: UInt64) -> CGImage? { images[id]?.image }
    /// The layers with a cached image.
    var cachedLayers: Set<UInt64> { Set(images.keys) }

    /// Renders `ids` (the visible rows, top first) at `revision`, skipping those already cached at it.
    func request(_ ids: [UInt64], revision: UInt64) {
        var seen = Set<UInt64>()
        queue = ids.filter { seen.insert($0).inserted && images[$0]?.revision != revision }
        queueRevision = revision
        guard worker == nil, !queue.isEmpty else { return }
        worker = Task { [weak self] in
            while let self, !self.queue.isEmpty {
                let id = self.queue.removeFirst(), revision = self.queueRevision, token = self.generation
                guard self.images[id]?.revision != revision else { continue }
                let image = try? await self.render(id, revision)
                if let image, token == self.generation { self.images[id] = Entry(revision: revision, image: image) }
            }
            self?.worker = nil
        }
    }

    /// Adds one layer to the renders due at `revision` (the canvas bar's chip), keeping what the rows asked for. A request
    /// at another revision starts the queue over with it; the rows' next `request` replaces the queue as usual.
    func include(_ id: UInt64, revision: UInt64) {
        guard images[id]?.revision != revision else { return }
        if queueRevision != revision { queue = []; queueRevision = revision }
        if !queue.contains(id) { queue.append(id) }
        request(queue, revision: revision)
    }

    /// Deleted or merged layers: their cached images go (Android twin: retain).
    func retain(_ ids: Set<UInt64>) {
        guard images.keys.contains(where: { !ids.contains($0) }) else { return }
        images = images.filter { ids.contains($0.key) }
    }

    /// Another canvas (Smart Object contents): its layer ids mean other layers, so nothing cached applies.
    func reset() {
        generation += 1
        queue = []
        images = [:]
    }
}
