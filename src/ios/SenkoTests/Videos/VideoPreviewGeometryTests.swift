import XCTest
@testable import Senko

/// Preview geometry (picture fit, mapping, hit test, handles, snapping, drag values) pinned by the shared cases file the
/// Android twin (VideoPreviewGeometryTest.kt) also reads.
final class VideoPreviewGeometryTests: XCTestCase {
    private func nums(_ v: DeckValue) -> [Double] { v.array.map(\.number) }
    private func point(_ v: DeckValue) -> CGPoint { let n = nums(v); return CGPoint(x: n[0], y: n[1]) }
    private func size(_ v: DeckValue) -> CGSize { let n = nums(v); return CGSize(width: n[0], height: n[1]) }
    private func rect(_ v: DeckValue) -> CGRect { let n = nums(v); return CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) }
    private func quad(_ v: DeckValue) -> [CGPoint] { v.array.map(point) }
    private func near(_ a: Double, _ b: Double, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a, b, accuracy: 0.01, label, file: file, line: line)
    }
    private func near(_ a: CGPoint?, _ b: DeckValue, _ label: String) {
        if b == .null { XCTAssertNil(a, label); return }
        guard let a else { XCTFail("\(label) is nil"); return }
        let w = point(b); near(Double(a.x), Double(w.x), "\(label) x"); near(Double(a.y), Double(w.y), "\(label) y")
    }
    private func nearHandles(_ got: [VideoHandle: CGPoint], _ want: DeckValue, _ label: String) {
        XCTAssertEqual(got.count, VideoHandle.allCases.count, "\(label) count")
        for h in VideoHandle.allCases { near(got[h], want[h.rawValue], "\(label) \(h.rawValue)") }
    }

    /// A size that is not laid out yet (NaN or zero) maps nothing instead of producing NaN coordinates.
    func testUnlaidSizesMapNothing() {
        let frame = CGSize(width: 1920, height: 1080)
        for view in [CGSize(width: CGFloat.nan, height: 300), CGSize(width: 400, height: 0), CGSize.zero] {
            let r = VideoPreviewGeometry.pictureRect(view: view, frame: frame)
            XCTAssertEqual(r.width, 0, "\(view)"); XCTAssertEqual(r.height, 0, "\(view)")
            XCTAssertFalse(r.minX.isNaN || r.minY.isNaN, "\(view)")
            XCTAssertNil(VideoPreviewGeometry.toSequence(CGPoint(x: 10, y: 10), view: view, frame: frame), "\(view)")
        }
        XCTAssertEqual(VideoPreviewGeometry.pictureRect(view: CGSize(width: 400, height: 300), frame: CGSize(width: CGFloat.nan, height: 1080)).width, 0)
    }

    func testSharedCases() throws {
        let file = try SlidesSharedCases.json("shared/videos/ui/preview-geometry-cases.json")
        XCTAssertFalse(file["_doc"].text.isEmpty)
        let cases = file["cases"].array
        let names = Set(cases.map { $0["name"].text })
        for required in ["fit-16x9-in-16x9", "portrait-pillarbox", "letterbox", "tap-in-bar", "hit-top-most-wins",
                         "hit-within-slop", "hit-miss", "rotated-45-scaled-50", "tiny-box-handles-spread", "snap-centre",
                         "snap-title-safe-left", "no-snap-beyond-threshold", "scale-double", "scale-clamp", "rotate-90-snap",
                         "rotate-free", "move-through-parent-scaled-200", "hit-degenerate-quad", "hit-in-bar",
                         "rotate-accumulate-190", "rotate-snap-360", "rotate-step-across-seam", "snap-right-angle"] {
            XCTAssertTrue(names.contains(required), "missing case \(required)")
        }
        for c in cases {
            let name = c["name"].text
            switch c["op"].text {
            case "picture":
                let view = size(c["view"]), frame = size(c["frame"])
                let got = VideoPreviewGeometry.pictureRect(view: view, frame: frame), want = rect(c["expect"])
                near(got.minX, want.minX, "\(name) x"); near(got.minY, want.minY, "\(name) y")
                near(got.width, want.width, "\(name) w"); near(got.height, want.height, "\(name) h")
                for (i, p) in c["toView"].array.enumerated() {
                    near(VideoPreviewGeometry.toView(point(p["seq"]), view: view, frame: frame), p["expect"], "\(name) toView[\(i)]")
                }
                for (i, p) in c["toSequence"].array.enumerated() {
                    near(VideoPreviewGeometry.toSequence(point(p["view"]), view: view, frame: frame), p["expect"], "\(name) toSequence[\(i)]")
                }
            case "hit":
                let quads = c["quads"].array.map(quad)
                for (i, p) in c["probes"].array.enumerated() {
                    let got = VideoPreviewGeometry.hit(point(p["point"]), quads: quads, picture: p["picture"] == .null ? nil : rect(p["picture"]))
                    XCTAssertEqual(got, p["expect"] == .null ? nil : Int(p["expect"].number), "\(name) probe[\(i)]")
                }
            case "handles":
                nearHandles(VideoPreviewGeometry.handles(quad: quad(c["quad"])), c["expect"], name)
            case "item":
                let view = size(c["view"]), frame = size(c["frame"]), m = VideoAffine(json: nums(c["matrix"])), r = rect(c["rect"])
                let local = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
                let q = local.map { VideoPreviewGeometry.toView(m.apply($0), view: view, frame: frame) }
                for (i, w) in c["expect"]["quad"].array.enumerated() { near(q[i], w, "\(name) quad[\(i)]") }
                near(VideoPreviewGeometry.toView(m.apply(point(c["anchor"])), view: view, frame: frame), c["expect"]["pivot"], "\(name) pivot")
                nearHandles(VideoPreviewGeometry.handles(quad: q), c["expect"]["handles"], name)
            case "handleAt":
                let q = quad(c["quad"])
                for (i, p) in c["probes"].array.enumerated() {
                    XCTAssertEqual(VideoPreviewGeometry.handle(at: point(p["point"]), quad: q)?.rawValue ?? "none", p["expect"].text, "\(name) probe[\(i)]")
                }
            case "snapMove":
                let got = VideoPreviewGeometry.snapMove(quad: quad(c["quad"]), delta: point(c["delta"]), picture: rect(c["picture"]))
                near(got.delta, c["expect"]["delta"], "\(name) delta")
                let want = c["expect"]["guides"].array
                XCTAssertEqual(got.guides.count, want.count, "\(name) guide count")
                for (g, w) in zip(got.guides, want) {
                    switch g {
                    case .vertical(let x): XCTAssertNotEqual(w["vertical"], .null, "\(name) orientation"); near(x, w["vertical"].number, "\(name) vertical")
                    case .horizontal(let y): XCTAssertNotEqual(w["horizontal"], .null, "\(name) orientation"); near(y, w["horizontal"].number, "\(name) horizontal")
                    }
                }
            case "scale":
                for (i, p) in c["probes"].array.enumerated() {
                    near(VideoPreviewGeometry.scale(from: point(p["start"]), to: point(p["now"]), pivot: point(p["pivot"]), startScale: p["startScale"].number),
                         p["expect"].number, "\(name) probe[\(i)]")
                }
            case "rotation":
                // The caller contract: an unwrapped running total of per-sample steps, snapped only for the result.
                for (i, p) in c["probes"].array.enumerated() {
                    var last = point(p["start"]), total = 0.0
                    for next in p["points"].array.map(point) {
                        total += VideoPreviewGeometry.rotationStep(previous: last, now: next, pivot: point(p["pivot"])); last = next
                    }
                    near(VideoPreviewGeometry.snapRightAngle(p["startRotation"].number + total), p["expect"].number, "\(name) probe[\(i)]")
                }
            case "rotationStep":
                for (i, p) in c["probes"].array.enumerated() {
                    near(VideoPreviewGeometry.rotationStep(previous: point(p["previous"]), now: point(p["now"]), pivot: point(p["pivot"])),
                         p["expect"].number, "\(name) probe[\(i)]")
                }
            case "snapRightAngle":
                for (i, p) in c["probes"].array.enumerated() {
                    near(VideoPreviewGeometry.snapRightAngle(p["angle"].number), p["expect"].number, "\(name) probe[\(i)]")
                }
            case "moveValue":
                let got = VideoPreviewGeometry.moveValue(position: point(c["position"]), viewDelta: point(c["viewDelta"]),
                                                         parent: VideoAffine(json: nums(c["parent"])), view: size(c["view"]), frame: size(c["frame"]))
                near(got, c["expect"], name)
            case "affine":
                let m = VideoAffine(json: nums(c["matrix"]))
                if c["expect"]["inverted"] == .null { XCTAssertNil(m.inverted(), "\(name) inverted") }
                else if let inv = m.inverted() {
                    for (g, w) in zip([inv.a, inv.b, inv.c, inv.d, inv.tx, inv.ty], nums(c["expect"]["inverted"])) { near(g, w, "\(name) inverted") }
                } else { XCTFail("\(name) inverted is nil") }
                for (i, p) in c["apply"].array.enumerated() { near(m.apply(point(p["point"])), p["expect"], "\(name) apply[\(i)]") }
                for (i, p) in c["applyVector"].array.enumerated() { near(m.applyVector(point(p["point"])), p["expect"], "\(name) applyVector[\(i)]") }
            default:
                XCTFail("\(name): unknown op \(c["op"].text)")
            }
        }
    }
}
