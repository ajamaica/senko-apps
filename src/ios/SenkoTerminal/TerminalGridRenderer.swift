import Metal
import QuartzCore

/// What to draw: a snapshot, where it is scrolled to and what goes on top.
struct TerminalGridFrame {
    var snapshot: TerminalGridSnapshot
    /// The document position (points) at the view's top edge.
    var top: CGFloat
    /// The grid's inset (points) from the document's top and left edges.
    var padding: CGFloat
    var showsCursor: Bool
    var links: [TerminalGridLink]
}

@MainActor
protocol TerminalGridDrawing: AnyObject {
    var device: MTLDevice? { get }
    /// Rebuilds the atlas when the scale changes; ignores one that is not positive.
    func setScale(_ scale: CGFloat)
    /// False when the frame was skipped (no drawable, for one) and has to be drawn again.
    @discardableResult
    func draw(_ frame: TerminalGridFrame, in layer: CAMetalLayer) -> Bool
}

/// The shader reads the same layout, 32 bytes. Everything is in pixels.
private struct TerminalGridUniforms {
    var cell: SIMD2<Float>
    var viewport: SIMD2<Float>
    var origin: SIMD2<Float>
    var scale: Float
    var pad: Float = 0
}

/// Draws the visible lines of a snapshot with one instanced draw call.
@MainActor
final class TerminalGridRenderer: TerminalGridDrawing {
    /// Frames the GPU may still be reading while the next one is written.
    private static let framesInFlight = 3

    var device: MTLDevice? { gpu }

    private let gpu: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let metrics: TerminalCellMetrics
    private let atlasSide: Int
    private let clearColour: MTLClearColor
    private var atlas: TerminalGlyphAtlas
    private var cells: [TerminalGridCell] = []
    /// One instance buffer per frame in flight, used in turn.
    private var cellBuffers = [MTLBuffer?](repeating: nil, count: framesInFlight)
    private var nextBuffer = 0
    private let freeBuffers = DispatchSemaphore(value: framesInFlight)

    /// Nil when Metal setup fails or `scale` is not positive. `atlasSide` is the glyph texture's side in pixels.
    init?(metrics: TerminalCellMetrics = .shared, scale: CGFloat, atlasSide: Int = TerminalGlyphAtlas.side) {
        guard scale > 0, let gpu = MTLCreateSystemDefaultDevice(),
              let queue = gpu.makeCommandQueue(),
              let library = try? gpu.makeDefaultLibrary(bundle: .main),
              let atlas = TerminalGlyphAtlas(device: gpu, metrics: metrics, scale: scale, side: atlasSide)
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cell_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cell_fragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? gpu.makeRenderPipelineState(descriptor: descriptor) else { return nil }

        self.gpu = gpu
        self.queue = queue
        self.pipeline = pipeline
        self.metrics = metrics
        self.atlasSide = atlasSide
        self.atlas = atlas
        let background = TerminalGridCells.pack(TerminalPalette.defaultBackground)
        func component(_ shift: UInt32) -> Double { Double((background >> shift) & 255) / 255 }
        clearColour = MTLClearColor(red: component(0), green: component(8), blue: component(16), alpha: 1)
    }

    /// First visible document line and row count for a view height (points).
    static func visibleRows(top: CGFloat, padding: CGFloat, viewHeight: CGFloat,
                            cellHeight: CGFloat) -> (firstLine: Int, rowCount: Int) {
        (Int(((top - padding) / cellHeight).rounded(.down)), Int((viewHeight / cellHeight).rounded(.up)) + 1)
    }

    func setScale(_ scale: CGFloat) {
        guard scale > 0, scale != atlas.scale,
              let atlas = TerminalGlyphAtlas(device: gpu, metrics: metrics, scale: scale, side: atlasSide)
        else { return }
        self.atlas = atlas
    }

    /// `layer` must have this renderer's `device`, the pixel format
    /// `.bgra8Unorm` and its `drawableSize` set.
    @discardableResult
    func draw(_ frame: TerminalGridFrame, in layer: CAMetalLayer) -> Bool {
        var drawable: CAMetalDrawable?
        let commands = encode(frame, size: layer.drawableSize) {
            drawable = layer.nextDrawable()
            return drawable?.texture
        }
        guard let commands, let drawable else { return false }
        commands.present(drawable)
        commands.commit()
        return true
    }

    /// Same drawing into a texture, for tests; returns when the GPU is done.
    func draw(_ frame: TerminalGridFrame, into texture: MTLTexture) {
        let size = CGSize(width: texture.width, height: texture.height)
        guard let commands = encode(frame, size: size, target: { texture }) else { return }
        commands.commit()
        commands.waitUntilCompleted()
    }

    /// Commands that draw `frame` into a target `size` pixels large; nil when
    /// the frame has to be skipped. `target` is asked for last, so a drawable
    /// is not held while the cells are built. The caller must commit the
    /// commands: that is what frees the instance buffer again.
    private func encode(_ frame: TerminalGridFrame, size: CGSize, target: () -> MTLTexture?) -> MTLCommandBuffer? {
        let scale = atlas.scale
        let visible = Self.visibleRows(top: frame.top, padding: frame.padding,
                                       viewHeight: size.height / scale, cellHeight: metrics.cellHeight)
        buildCells(frame, firstLine: visible.firstLine, rowCount: visible.rowCount)

        freeBuffers.wait()
        var isEncoded = false
        defer { if !isEncoded { freeBuffers.signal() } }
        guard let instances = fillBuffer(), let commands = queue.makeCommandBuffer(),
              let texture = target() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = clearColour
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }

        if !cells.isEmpty {
            let firstRow = frame.padding + CGFloat(visible.firstLine) * metrics.cellHeight - frame.top
            var uniforms = TerminalGridUniforms(
                cell: SIMD2(Float(atlas.cellWidth), Float(atlas.cellHeight)),
                viewport: SIMD2(Float(size.width), Float(size.height)),
                origin: SIMD2(Float((frame.padding * scale).rounded()), Float((firstRow * scale).rounded())),
                scale: Float(scale))
            let length = MemoryLayout<TerminalGridUniforms>.stride
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(instances, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: length, index: 1)
            encoder.setFragmentBytes(&uniforms, length: length, index: 1)
            encoder.setFragmentTexture(atlas.texture, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: cells.count)
        }
        encoder.endEncoding()
        commands.addCompletedHandler { @Sendable [freeBuffers] _ in freeBuffers.signal() }
        // Only now: a skipped frame must not use up its turn, or the next one
        // could get a buffer the GPU still reads.
        nextBuffer = (nextBuffer + 1) % Self.framesInFlight
        isEncoded = true
        return commands
    }

    private func buildCells(_ frame: TerminalGridFrame, firstLine: Int, rowCount: Int) {
        func build() {
            TerminalGridCells.build(frame.snapshot, firstLine: firstLine, rowCount: rowCount,
                                    showsCursor: frame.showsCursor, links: frame.links,
                                    slot: atlas.slot, into: &cells)
        }
        let generation = atlas.generation
        build()
        // The atlas started over part way: earlier cells may point at slots
        // that now hold other glyphs.
        if atlas.generation != generation { build() }
    }

    /// Copies the cells into the next instance buffer, growing it by doubling.
    /// Nil when the buffer cannot be created.
    private func fillBuffer() -> MTLBuffer? {
        let needed = cells.count * MemoryLayout<TerminalGridCell>.stride
        let current = cellBuffers[nextBuffer]?.length ?? 0
        if current < max(needed, 1) {
            var length = max(current, 1 << 16)
            while length < needed { length *= 2 }
            cellBuffers[nextBuffer] = gpu.makeBuffer(length: length, options: .storageModeShared)
        }
        guard let buffer = cellBuffers[nextBuffer] else { return nil }
        cells.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            buffer.contents().copyMemory(from: base, byteCount: bytes.count)
        }
        return buffer
    }
}
