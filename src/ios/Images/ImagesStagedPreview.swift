import CoreGraphics
import Foundation
import Observation

/// Throttles live (staged) previews: one render in flight, a newer request replaces the queued one.
/// Documents above `largeThreshold` pixels only render `final` requests so dragging stays cheap.
/// `cancel()` drops the queue, the in-flight result and the shown frame, but a new render never starts until the
/// cancelled one has actually finished (the engine call cannot be interrupted).
@MainActor
@Observable
final class ImagesStagedPreview {
    typealias Render = ([[String: ImagesJSON]], UInt64) async throws -> CGImage

    private(set) var image: CGImage?
    @ObservationIgnored private let render: Render
    @ObservationIgnored private let largeThreshold: Int
    @ObservationIgnored private var queued: (steps: [[String: ImagesJSON]], revision: UInt64)?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var generation = 0

    init(render: @escaping Render, largeThreshold: Int = 12_000_000) {
        self.render = render
        self.largeThreshold = largeThreshold
    }

    func request(_ steps: [[String: ImagesJSON]], revision: UInt64, pixels: Int, final: Bool) {
        if pixels > largeThreshold && !final { return }
        queued = (steps, revision)
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while let self, let next = self.queued {
                self.queued = nil
                let token = self.generation
                let out = try? await self.render(next.steps, next.revision)
                if let out, token == self.generation { self.image = out }
            }
            self?.worker = nil
        }
    }

    /// Drops the queue, the in-flight result and the shown frame (the canvas goes back to the live image).
    func cancel() {
        generation += 1
        queued = nil
        image = nil
    }
}
