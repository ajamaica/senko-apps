import CoreGraphics

/// The deck's own guides (`document.guides`: `{"vertical", "pos"}` in slide points) as lines on the canvas. A guide
/// off the slide is left out. Pure; Android twin: SlideGuideLines.kt.
enum SlideGuideLines {
    struct Line: Equatable {
        let from: CGPoint
        let to: CGPoint
    }

    /// `size` is the drawn slide in view points, `scale` view points per slide point.
    static func lines(_ guides: DeckValue, size: CGSize, scale: CGFloat) -> [Line] {
        guides.array.compactMap { guide in
            guard case .number(let pos) = guide["pos"], pos.isFinite else { return nil }
            let at = CGFloat(pos) * scale
            if guide["vertical"].flag {
                guard at >= 0, at <= size.width else { return nil }
                return Line(from: CGPoint(x: at, y: 0), to: CGPoint(x: at, y: size.height))
            }
            guard at >= 0, at <= size.height else { return nil }
            return Line(from: CGPoint(x: 0, y: at), to: CGPoint(x: size.width, y: at))
        }
    }
}
