import SwiftUI
import UIKit

/// One read of a clip's filmstrip (host op `clipFrames`): `count` tiles evenly over `duration` ticks of the sequence
/// from `start`, `height` device pixels tall.
struct VideoFilmstripRequest: Hashable {
    let clip: Int64
    let start: Int64
    let duration: Int64
    let count: Int
    let height: Int
}

/// One tile placed in a filmstrip's window: `start..<end` as fractions of its width, and the image it draws (`batch`'s
/// `index`th).
struct VideoFilmstripTile: Equatable {
    let start: Double
    let end: Double
    let batch: Int
    let index: Int
}

/// Filmstrips yield to playback: no read starts while the preview plays or prepares.
enum VideoFilmstripGate {
    static func allowed(playing: Bool, preparing: Bool) -> Bool { !playing && !preparing }
    /// The gate for playback's phase: closed while preparing, playing or stalled.
    static func allowed(_ phase: VideoPlayback.Phase) -> Bool {
        switch phase {
        case .playing, .stalled: allowed(playing: true, preparing: false)
        case .preparing: allowed(playing: false, preparing: true)
        default: allowed(playing: false, preparing: false)
        }
    }
}

extension VideoTimelineMath {
    /// The adapter's bound on one strip, and the most tiles one read asks for (so Play or an edit never waits behind more
    /// than two tile decodes on the engine's worker).
    static let filmstripMaxTiles = 24
    static let filmstripBatchTiles = 2

    /// The tile height to read: the row's height up to the next bucket (48, 64 or 96 points) in device pixels, within
    /// the adapter's 24…160.
    static func filmstripHeight(rowHeight: CGFloat, displayScale: CGFloat) -> Int {
        let bucket: CGFloat = rowHeight <= 48 ? 48 : rowHeight <= 64 ? 64 : 96
        return min(160, max(24, Int((bucket * max(1, displayScale)).rounded())))
    }

    /// The strip that covers `from..<to` (ticks) of a clip `fullWidth` points wide. Tiles are `rowHeight × aspect` wide
    /// (the clip divided into whole tiles from its start, so a scroll keeps each tile where it was); when the window
    /// would need more than 24, tiles are widened by whole multiples until it doesn't. Nil for a clip under 8 points
    /// wide, one outside the window, a title, or one without a picture (`aspect` 0).
    static func filmstripRequest(clip: VideoJSON, fullWidth: CGFloat, rowHeight: CGFloat, aspect: Double, from: Int64, to: Int64,
                                 displayScale: CGFloat = 1) -> VideoFilmstripRequest? {
        let start = clip["start"].int, duration = max(0, clip["end"].int - start)
        let lower = max(from, start), upper = min(to, start + duration)
        guard duration > 0, fullWidth >= 8, rowHeight > 0, aspect.isFinite, aspect > 0, upper > lower,
              !VideoClipContent.hasTextLayer(clip) else { return nil }
        let natural = max(1, Int((Double(fullWidth) / (Double(rowHeight) * aspect)).rounded()))
        let span = Double(duration)
        func range(_ total: Int) -> (first: Int, last: Int) {
            let first = Int((Double(lower - start) / span * Double(total)).rounded(.down))
            let last = Int((Double(upper - start) / span * Double(total)).rounded(.up))
            return (max(0, first), min(total, max(first + 1, last)))
        }
        var widen = 1, total = natural, tiles = range(natural)
        while tiles.last - tiles.first > filmstripMaxTiles {
            widen += 1
            total = max(1, natural / widen)
            tiles = range(total)
        }
        func tick(_ index: Int) -> Int64 {
            index >= total ? start + duration : start + Int64((span * Double(index) / Double(total)).rounded(.down))
        }
        let first = tick(tiles.first)
        return VideoFilmstripRequest(clip: clip["clip"].int, start: first, duration: tick(tiles.last) - first, count: tiles.last - tiles.first,
                                     height: filmstripHeight(rowHeight: rowHeight, displayScale: displayScale))
    }

    /// `request` as consecutive reads of at most `filmstripBatchTiles` (2) tiles, each over its own tiles' share of the range.
    static func filmstripBatches(_ request: VideoFilmstripRequest) -> [VideoFilmstripRequest] {
        guard request.count > 0 else { return [] }
        func tick(_ index: Int) -> Int64 {
            index >= request.count ? request.start + request.duration
                : request.start + Int64((Double(request.duration) * Double(index) / Double(request.count)).rounded(.down))
        }
        return stride(from: 0, to: request.count, by: filmstripBatchTiles).map { first in
            let last = min(request.count, first + filmstripBatchTiles)
            return VideoFilmstripRequest(clip: request.clip, start: tick(first), duration: tick(last) - tick(first), count: last - first,
                                         height: request.height)
        }
    }

    /// The tiles that draw `from..<to` (sequence ticks) from the batches loaded so far, placed through the clip's current
    /// `clock`: each batch's tiles evenly over the sequence range its source range maps to now, as fractions of the
    /// window. A moved, rippled or trimmed clip draws its earlier tiles at the same pictures. Later batches draw over
    /// earlier ones.
    static func filmstripTiles(_ loaded: [(span: VideoFilmstripSpan, count: Int)], clock: VideoFilmstripClock, from: Int64, to: Int64)
        -> [VideoFilmstripTile] {
        guard to > from else { return [] }
        let window = Double(to - from)
        return loaded.enumerated().flatMap { batch, part -> [VideoFilmstripTile] in
            guard part.count > 0 else { return [] }
            let a = clock.sequence(part.span.from), b = clock.sequence(part.span.to)
            let step = (b - a) / Double(part.count)
            guard abs(step) > 0 else { return [] }
            return (0..<part.count).compactMap { index in
                let p = a + Double(index) * step, q = p + step
                let lower = min(p, q) - Double(from), upper = max(p, q) - Double(from)
                guard lower < window, upper > 0 else { return nil }
                return VideoFilmstripTile(start: lower / window, end: upper / window, batch: batch, index: index)
            }
        }
    }

    /// What a filmstrip shows after a pass: the batches read in this pass (`read`, in `wanted` order; an empty answer
    /// is a real one and draws the flat colour), over the previous batches of the same media that still reach the wanted
    /// range and that no batch read in this pass covers. A batch not in `read` (a failed read, or one not started while
    /// playback holds the reads) keeps the previous tiles there. Merging the same reads again changes nothing, so a
    /// cancelled pass followed by another never doubles tiles.
    static func filmstripMerge(previous: VideoFilmstripStore.Loaded, wanted: [VideoFilmstripSpan],
                               read: [VideoFilmstripSpan: [UIImage]]) -> VideoFilmstripStore.Loaded {
        guard let item = wanted.first?.item else { return [] }
        let fresh: VideoFilmstripStore.Loaded = wanted.compactMap { span in read[span].map { (span, $0) } }
        let kept = previous.filter { old in
            old.span.item == item && wanted.contains { old.span.overlaps($0) } && !fresh.contains { old.span.overlaps($0.span) }
        }
        return kept + fresh
    }
}

/// A clip's mapping between sequence time and its media's source time (speed, direction), from its snapshot JSON.
struct VideoFilmstripClock: Equatable {
    let start: Int64
    let sourceIn: Int64
    let sourceOut: Int64
    let speed: Double
    let reverse: Bool

    init(clip: VideoJSON) {
        start = clip["start"].int
        sourceIn = clip["sourceIn"].int
        sourceOut = clip["sourceOut"].int
        speed = max(abs(clip["speed"] == .null ? 1 : clip["speed"].double), 1e-9)
        reverse = clip["reverse"].flag
    }
    /// The source tick shown at sequence tick `t`. Exact for the same offset into the clip, so a moved clip maps its
    /// tiles to the same source ticks.
    func source(_ t: Int64) -> Int64 {
        let offset = Int64((Double(t - start) * speed).rounded(.down))
        return reverse ? sourceOut - offset : sourceIn + offset
    }
    /// The sequence tick (fractional) where source tick `s` shows.
    func sequence(_ s: Int64) -> Double {
        Double(start) + Double(reverse ? sourceOut - s : s - sourceIn) / speed
    }
}

/// One batch's place in its media: the source ticks at the start and end of its sequence range (in sequence order, so
/// `from > to` on a reversed clip), its tile count and height. Tiles are kept and placed by this, never by sequence time.
struct VideoFilmstripSpan: Hashable {
    let item: Int64
    let from: Int64
    let to: Int64
    let count: Int
    let height: Int

    init(item: Int64, from: Int64, to: Int64, count: Int, height: Int) {
        self.item = item; self.from = from; self.to = to; self.count = count; self.height = height
    }
    init(_ request: VideoFilmstripRequest, clock: VideoFilmstripClock, item: Int64) {
        self.init(item: item, from: clock.source(request.start), to: clock.source(request.start + request.duration), count: request.count,
                  height: request.height)
    }
    func overlaps(_ other: Self) -> Bool {
        item == other.item && min(from, to) < max(other.from, other.to) && min(other.from, other.to) < max(from, to)
    }
}

/// Filmstrip tiles kept across culling and edits, keyed by where they are in the media (`VideoFilmstripSpan`): a moved
/// or rippled clip asks for the same spans and reads nothing again, and the project version never clears them (the
/// adapter keeps decoded tiles by media and time too, so a trim's new spans are cheap). Decoded bitmaps are bounded by
/// bytes (48 MiB by default), least recently used first out, and dropped on a memory warning. Each clip's last spans
/// are remembered so a tile that scrolls back in shows them at once.
///
/// Reads go to the engine one at a time, store-wide: the engine's worker also runs Play and every edit, so a batch of
/// tile reads per visible clip would hold Play up. Further requests wait here (the latest per strip; a strip that left
/// the screen drops its own), and `gate` (not playing, not preparing) is asked again as each read is sent, so once Play
/// is pressed at most the one read already sent runs. `removeAll()` (a project opening or closing, a relink, a memory
/// warning) moves `generation` on, which the strips read so they read again.
@MainActor @Observable
final class VideoFilmstripStore {
    typealias Loaded = [(span: VideoFilmstripSpan, images: [UIImage])]
    private struct Entry { let images: [UIImage]; let cost: Int; var used: UInt64 }
    private struct Pending {
        let id: UInt64
        let owner: Int64
        let request: VideoFilmstripRequest
        let span: VideoFilmstripSpan
        let continuation: CheckedContinuation<[UIImage]?, Never>
    }
    /// Moves on with every `removeAll()`: part of each strip's read key, so the strips on screen read again.
    private(set) var generation = 0
    @ObservationIgnored private let fetch: @MainActor (VideoFilmstripRequest) async throws -> [UIImage]
    @ObservationIgnored private let gate: @MainActor () -> Bool
    @ObservationIgnored private let budget: Int
    @ObservationIgnored private var entries: [VideoFilmstripSpan: Entry] = [:]
    /// The one read sent to the engine, and whoever waits for its span.
    @ObservationIgnored private var current: (span: VideoFilmstripSpan, waiters: [CheckedContinuation<[UIImage]?, Never>])?
    /// Requests not sent yet, oldest first; at most one a strip.
    @ObservationIgnored private var queue: [Pending] = []
    @ObservationIgnored private var nextID: UInt64 = 0
    @ObservationIgnored private var watchingGate = false
    @ObservationIgnored private var clips: [Int64: [VideoFilmstripSpan]] = [:]
    @ObservationIgnored private var clipOrder: [Int64] = []
    @ObservationIgnored private var clock: UInt64 = 0
    @ObservationIgnored private var warning: NSObjectProtocol?
    /// Reads sent to the engine (a test probe).
    @ObservationIgnored private(set) var fetches = 0
    /// Bytes of decoded bitmaps kept.
    @ObservationIgnored private(set) var bytes = 0
    /// Requests waiting to be sent (a test probe).
    var queued: Int { queue.count }
    @ObservationIgnored private let maxClips = 256

    init(budget: Int = 48 << 20, gate: @escaping @MainActor () -> Bool = { true },
         fetch: @escaping @MainActor (VideoFilmstripRequest) async throws -> [UIImage]) {
        self.budget = budget
        self.gate = gate
        self.fetch = fetch
        warning = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.removeAll() }
        }
    }
    isolated deinit {
        if let warning { NotificationCenter.default.removeObserver(warning) }
        for pending in queue { pending.continuation.resume(returning: nil) }
        for waiter in current?.waiters ?? [] { waiter.resume(returning: nil) }
    }

    /// A decoded bitmap's bytes (4 a pixel).
    static func cost(_ images: [UIImage]) -> Int {
        images.reduce(0) { $0 + Int($1.size.width * $1.scale) * Int($1.size.height * $1.scale) * 4 }
    }

    /// A span already read (never starts a read); marks it recently used.
    func cached(_ span: VideoFilmstripSpan) -> [UIImage]? {
        guard var entry = entries[span] else { return nil }
        clock += 1; entry.used = clock; entries[span] = entry
        return entry.images
    }

    /// Reads `request` (whose place in the media is `span`), once: readers of the same span share the read. Nil when the
    /// read failed, was replaced by the strip's next request, or the caller was cancelled before it was sent: nothing is
    /// kept, so the next pass reads again. An empty answer (no picture, unreadable media) is kept.
    func frames(_ request: VideoFilmstripRequest, span: VideoFilmstripSpan) async -> [UIImage]? {
        if let images = cached(span) { return images }
        nextID &+= 1
        let id = nextID
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<[UIImage]?, Never>) in
                if Task.isCancelled { return continuation.resume(returning: nil) }
                if current?.span == span { current?.waiters.append(continuation); return }
                // The strip's latest request wins.
                if let index = queue.firstIndex(where: { $0.owner == request.clip }) {
                    queue.remove(at: index).continuation.resume(returning: nil)
                }
                queue.append(Pending(id: id, owner: request.clip, request: request, span: span, continuation: continuation))
                pump()
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.drop(id) }
        }
    }

    /// A strip that left the screen (its read pass was cancelled): its request is never sent.
    private func drop(_ id: UInt64) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        queue.remove(at: index).continuation.resume(returning: nil)
    }

    /// Sends the oldest waiting request when nothing is in flight and the gate is open now.
    func resume() { pump() }

    private func pump() {
        guard current == nil, !queue.isEmpty else { return }
        guard gate() else { return watchGate() }
        let next = queue.removeFirst()
        if let images = cached(next.span) { next.continuation.resume(returning: images); return pump() }
        current = (next.span, [next.continuation])
        fetches += 1
        let fetch = self.fetch, sent = generation
        Task { @MainActor [weak self] in
            var images = try? await fetch(next.request)
            guard let self else { return }
            // Read for a project (or file) that is gone since: neither kept nor shown.
            if sent != self.generation { images = nil }
            if let images { self.insert(images, for: next.span) }
            let waiters = self.current?.waiters ?? []
            self.current = nil
            for waiter in waiters { waiter.resume(returning: images) }
            self.pump()
        }
    }

    /// Sends the waiting requests when the gate (playback's phase) opens again.
    private func watchGate() {
        guard !watchingGate else { return }
        watchingGate = true
        withObservationTracking { _ = gate() } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.watchingGate = false
                self?.pump()
            }
        }
    }

    private func insert(_ images: [UIImage], for span: VideoFilmstripSpan) {
        let cost = Self.cost(images)
        guard cost <= budget else { return }
        if let old = entries.removeValue(forKey: span) { bytes -= old.cost }
        clock += 1
        entries[span] = Entry(images: images, cost: cost, used: clock)
        bytes += cost
        while bytes > budget, let oldest = entries.min(by: { $0.value.used < $1.value.used })?.key {
            bytes -= entries.removeValue(forKey: oldest)?.cost ?? 0
        }
    }

    func remember(clip: Int64, _ spans: [VideoFilmstripSpan]) {
        clips[clip] = spans
        clipOrder.removeAll { $0 == clip }
        clipOrder.append(clip)
        if clipOrder.count > maxClips { clips[clipOrder.removeFirst()] = nil }
    }
    /// A clip's last tiles still kept.
    func last(clip: Int64) -> Loaded {
        (clips[clip] ?? []).compactMap { span in entries[span].map { (span, $0.images) } }
    }
    /// Forgets every tile and remembered clip and moves `generation` on. A read in flight finishes but is not kept.
    func removeAll() {
        entries = [:]; bytes = 0; clips = [:]; clipOrder = []
        generation &+= 1
        let waiting = queue
        queue = []
        for pending in waiting { pending.continuation.resume(returning: nil) }
    }
}

/// A video clip's filmstrip over the culled window `from..<to` (ticks): the flat video colour, then each tile as it
/// arrives, edge to edge with a 2-point paper divider. Tiles are placed by their source time through the clip's
/// current mapping, so after a move, ripple or trim the previous tiles stay at the right pictures until new ones
/// arrive (an edit never blanks it). No read starts while `allowed` is false; the reads stop when the tile leaves the
/// culling window; a failed read keeps the previous tiles and is tried again.
struct VideoClipFilmstrip: View {
    let store: VideoFilmstripStore
    let clip: Int64
    let item: Int64
    let clock: VideoFilmstripClock
    let request: VideoFilmstripRequest?
    let from: Int64
    let to: Int64
    let allowed: Bool
    /// The store's `generation`: a clear (another project, a relink) reads again and drops what was shown.
    let generation: Int
    @State private var loaded: VideoFilmstripStore.Loaded
    @State private var loadedGeneration: Int

    init(store: VideoFilmstripStore, clip: Int64, item: Int64, clock: VideoFilmstripClock, request: VideoFilmstripRequest?, from: Int64, to: Int64,
         allowed: Bool, generation: Int) {
        self.store = store; self.clip = clip; self.item = item; self.clock = clock; self.request = request
        self.from = from; self.to = to; self.allowed = allowed; self.generation = generation
        _loaded = State(initialValue: store.last(clip: clip))
        _loadedGeneration = State(initialValue: generation)
    }

    private struct Read: Equatable {
        let batches: [VideoFilmstripRequest]
        let spans: [VideoFilmstripSpan]
        let allowed: Bool
        let generation: Int
    }
    /// Passes after a failed read: each waits a little longer.
    private static let retries = 3

    var body: some View {
        // Until the next read pass runs, a clear shows the flat colour, never the earlier project's tiles.
        let loaded = loadedGeneration == generation ? self.loaded : []
        let tiles = VideoTimelineMath.filmstripTiles(loaded.map { ($0.span, $0.images.count) }, clock: clock, from: from, to: to)
        let batches = request.map(VideoTimelineMath.filmstripBatches) ?? []
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(VideoClipColors.video))
            var edges: [CGFloat] = []
            for tile in tiles {
                let rect = CGRect(x: tile.start * size.width, y: 0, width: (tile.end - tile.start) * size.width, height: size.height)
                let image = loaded[tile.batch].images[tile.index]
                let natural = image.size
                guard natural.width > 0, natural.height > 0 else { continue }
                // Fill the tile, centred, cropped to it.
                let fill = max(rect.width / natural.width, rect.height / natural.height)
                let drawn = CGSize(width: natural.width * fill, height: natural.height * fill)
                context.drawLayer { layer in
                    layer.clip(to: Path(rect))
                    layer.draw(Image(uiImage: image), in: CGRect(x: rect.midX - drawn.width / 2, y: rect.midY - drawn.height / 2,
                                                                 width: drawn.width, height: drawn.height))
                }
                edges.append(rect.maxX)
            }
            for x in edges where x > 1 && x < size.width - 1 {
                context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(SenkoColor.paper))
            }
        }
        .accessibilityHidden(true)
        .task(id: Read(batches: batches, spans: batches.map { VideoFilmstripSpan($0, clock: clock, item: item) }, allowed: allowed,
                       generation: generation)) {
            await read(batches)
        }
    }

    private func read(_ batches: [VideoFilmstripRequest]) async {
        // Tiles from before a clear belong to another project or file.
        if loadedGeneration != generation { loaded = store.last(clip: clip); loadedGeneration = generation }
        guard !batches.isEmpty else { loaded = []; return }
        let spans = batches.map { VideoFilmstripSpan($0, clock: clock, item: item) }
        for attempt in 0...Self.retries {
            if attempt > 0 {
                try? await Task.sleep(for: .seconds(Double(attempt)))
                if Task.isCancelled { return }
            }
            var got: [VideoFilmstripSpan: [UIImage]] = [:]
            var failed = false
            for (batch, span) in zip(batches, spans) {
                if let images = store.cached(span) { got[span] = images; continue }
                // Playing or preparing (or this pass is over): no read starts; the previous tiles stay there.
                guard allowed, !Task.isCancelled else { continue }
                if let images = await store.frames(batch, span: span) { got[span] = images } else { failed = true }
                // Fill in as each batch lands, over the previous tiles.
                loaded = VideoTimelineMath.filmstripMerge(previous: loaded, wanted: spans, read: got)
            }
            loaded = VideoTimelineMath.filmstripMerge(previous: loaded, wanted: spans, read: got)
            store.remember(clip: clip, loaded.map(\.span))
            guard failed, allowed, !Task.isCancelled else { return }
        }
    }
}

extension VideoClipFilmstrip: Equatable {
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.store === b.store && a.clip == b.clip && a.item == b.item && a.clock == b.clock && a.request == b.request && a.from == b.from
            && a.to == b.to && a.allowed == b.allowed && a.generation == b.generation
    }
}

/// Reads playback's phase for one filmstrip, so starting or stopping playback (and a preparing progress tick) never
/// rebuilds the timeline's rows (B8): only this leaf re-evaluates, and the strip below only when the gate flips.
struct VideoGatedFilmstrip: View {
    let model: VideosModel
    let clip: VideoJSON
    let request: VideoFilmstripRequest?
    let from: Int64
    let to: Int64

    var body: some View {
        VideoClipFilmstrip(store: model.filmstrips, clip: clip["clip"].int, item: clip["item"].int, clock: VideoFilmstripClock(clip: clip),
                                  request: request, from: from, to: to, allowed: VideoFilmstripGate.allowed(model.playback.phase),
                                  generation: model.filmstrips.generation)
            .equatable()
    }
}
