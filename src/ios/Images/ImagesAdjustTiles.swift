import CoreGraphics
import Foundation
import Observation

/// Adjust's look tiles: the selected layer with each look applied (Warm, Cool, Mono; None is the plain layer thumbnail),
/// read off the main actor through the coordinator's layer preview at `pixelSize`. Keyed by (layer, revision): a tile
/// shows the look on the committed layer, so pending dial values never re-read it. One read at a time, the looks in
/// order. No read starts while `blocked` (a canvas gesture or a dial drag): the request is remembered and the next
/// unblocked one starts it. A tile is only ever returned for the layer it was read for.
/// Android twin: ImagesAdjustTiles.kt (the same rules and tests).
@MainActor
@Observable
final class ImagesAdjustTiles {
    typealias Render = (_ layer: UInt64, _ look: ImagesAdjustLook, _ revision: UInt64) async throws -> CGImage

    /// The read's side in pixels: a 64 pt tile at 3x.
    static let pixelSize = 192
    /// The looks with a tile of their own, in reading order (None is the plain thumbnail).
    static let looks: [ImagesAdjustLook] = [.warm, .cool, .mono]

    /// No read while a canvas gesture or a dial drag is on.
    static func blocked(gesture: Bool, dragging: Bool) -> Bool { gesture || dragging }

    private struct Key: Equatable { let layer: UInt64; let revision: UInt64 }
    private struct Entry { let revision: UInt64; let image: CGImage }
    /// The layer the cached tiles belong to; changing it drops them at once.
    private var layer: UInt64?
    private var images: [ImagesAdjustLook: Entry] = [:]
    @ObservationIgnored private let render: Render
    @ObservationIgnored private var wanted: Key?
    @ObservationIgnored private var holding = false
    /// Looks whose read failed at the wanted key (stale, a closed image): not retried until the key changes.
    @ObservationIgnored private var failed: Set<ImagesAdjustLook> = []
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(render: @escaping Render) { self.render = render }

    /// No read running.
    var isIdle: Bool { worker == nil }

    /// The look's tile for `layer`, nil for None, for any other layer, or before its first read lands. While a new
    /// revision reads, the layer's previous tile stays up.
    func tile(_ look: ImagesAdjustLook, layer: UInt64) -> CGImage? {
        guard look != .none, self.layer == layer else { return nil }
        return images[look]?.image
    }

    /// Tiles for `layer` at `revision`. While `blocked` nothing starts (and a run stops after the read in flight); the
    /// request is remembered, and the next unblocked request starts it.
    func request(layer: UInt64, revision: UInt64, blocked: Bool) {
        let key = Key(layer: layer, revision: revision)
        if key != wanted { failed = [] }
        wanted = key
        holding = blocked
        guard !blocked else { return }
        switchLayer()
        guard worker == nil, next() != nil else { return }
        worker = Task { [weak self] in
            while let self, !self.holding, let look = self.next(), let key = self.wanted {
                let token = self.generation
                do {
                    let image = try await self.render(key.layer, look, key.revision)
                    // Another layer or canvas meanwhile: this read is not for what is shown now.
                    guard token == self.generation, self.layer == key.layer else { continue }
                    self.images[look] = Entry(revision: key.revision, image: image)
                } catch {
                    if token == self.generation, self.wanted == key { self.failed.insert(look) }
                }
                self.switchLayer()
            }
            self?.worker = nil
        }
    }

    /// Another canvas (Smart Object contents): its layer ids mean other layers, so nothing cached applies.
    func reset() {
        generation += 1
        wanted = nil
        failed = []
        layer = nil
        images = [:]
    }

    /// The wanted layer replaces the shown one: the old layer's tiles go before anything else draws.
    private func switchLayer() {
        guard let wanted, wanted.layer != layer else { return }
        generation += 1
        layer = wanted.layer
        images = [:]
    }

    /// The next look due at the wanted key.
    private func next() -> ImagesAdjustLook? {
        guard let wanted, wanted.layer == layer else { return nil }
        return Self.looks.first { images[$0]?.revision != wanted.revision && !failed.contains($0) }
    }
}
