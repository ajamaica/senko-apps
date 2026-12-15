import CoreGraphics

/// Where a new text box or shape goes: the spot that covers the least of what is already on the slide
/// (placeholders included), closest to the slide centre. A slide covered everywhere falls back to a
/// cascade from the centre so repeated inserts stay visible. Mirrors DeckPlacement.kt; slide points.
enum DeckPlacement {
    static let margin: CGFloat = 24
    static let step: CGFloat = 24
    static let gap: CGFloat = 8

    static func rect(size: CGSize, slide: CGSize, occupied: [CGRect]) -> CGRect {
        let w = min(size.width, slide.width - 2 * margin), h = min(size.height, slide.height - 2 * margin)
        let cx = ((slide.width - w) / 2).rounded(), cy = ((slide.height - h) / 2).rounded()
        // Steps out from the centre plus both edges, so narrow bands beside placeholders are reachable.
        func offsets(_ centre: CGFloat, _ length: CGFloat, _ total: CGFloat) -> [CGFloat] {
            let low = margin, high = total - margin - length
            guard high > low else { return [max(0, centre)] }
            let count = Int(((high - low) / step).rounded(.up))
            return Array(Set((-count...count).map { centre + CGFloat($0) * step }.filter { $0 >= low && $0 <= high } + [low, high]))
        }
        let blocked = occupied.map { $0.insetBy(dx: -gap, dy: -gap) }
        func covered(_ rect: CGRect) -> CGFloat { blocked.reduce(0) { sum, box in let i = rect.intersection(box); return i.isNull ? sum : sum + i.width * i.height } }
        let best = offsets(cy, h, slide.height).flatMap { y in offsets(cx, w, slide.width).map { CGRect(x: $0, y: y, width: w, height: h) } }
            .map { (rect: $0, covered: covered($0), distance: pow($0.minX - cx, 2) + pow($0.minY - cy, 2)) }
            .min { a, b in (a.covered, a.distance, a.rect.minY, a.rect.minX) < (b.covered, b.distance, b.rect.minY, b.rect.minX) }
        if let best, best.covered < w * h { return best.rect }
        let shift = CGFloat(occupied.count % 6) * step
        return CGRect(x: min(cx + shift, slide.width - w), y: min(cy + shift, slide.height - h), width: w, height: h)
    }

    /// Boxes of every object on the current slide, from the engine state's `slide.shapes[].box`.
    static func occupied(_ state: DeckValue) -> [CGRect] {
        state["slide"]["shapes"].array.compactMap { object in
            let box = object["box"].array.map { CGFloat($0.number) }
            return box.count == 4 ? CGRect(x: box[0], y: box[1], width: box[2], height: box[3]) : nil
        }
    }

    /// The `rect` parameter for an insert command on the current slide.
    static func parameter(width: CGFloat, height: CGFloat, state: DeckValue) -> DeckValue {
        let size = state["document"]["slideSize"].array.map { CGFloat($0.number) }
        let slide = size.count == 2 && size[0] > 0 && size[1] > 0 ? CGSize(width: size[0], height: size[1]) : CGSize(width: 960, height: 540)
        let rect = rect(size: CGSize(width: width, height: height), slide: slide, occupied: occupied(state))
        return .array([rect.minX, rect.minY, rect.width, rect.height].map { .number(Double($0)) })
    }
}
