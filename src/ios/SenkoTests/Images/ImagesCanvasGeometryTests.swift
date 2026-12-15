import XCTest
@testable import Senko

/// Canvas geometry (handles, hit-test, drag, snap, crop, matrix) pinned by the shared cases file the
/// Android twin also reads, plus the staged-preview throttle.
final class ImagesCanvasGeometryTests: XCTestCase {
    private func nums(_ v: DeckValue) -> [Double] { v.array.map(\.number) }
    private func rect(_ v: DeckValue) -> CGRect { let n = nums(v); return CGRect(x: n[0], y: n[1], width: n[2], height: n[3]) }
    private func point(_ v: DeckValue) -> CGPoint { let n = nums(v); return CGPoint(x: n[0], y: n[1]) }
    private func near(_ a: Double, _ b: Double, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a, b, accuracy: 0.01, label, file: file, line: line)
    }
    private func nearRect(_ a: CGRect, _ b: CGRect, _ label: String) {
        near(a.minX, b.minX, "\(label) x"); near(a.minY, b.minY, "\(label) y")
        near(a.width, b.width, "\(label) w"); near(a.height, b.height, "\(label) h")
    }

    /// A box wider than the pane (a layer past the canvas edge): handles past the visible area are drawn, and hit, at its
    /// edge, so they stay on screen and grabbable; without `visible` nothing changes.
    func testHandlesPastThePaneAreKeptAtItsEdge() {
        let box = CGRect(x: -21, y: 100, width: 642, height: 25), visible = CGRect(x: 0, y: 0, width: 600, height: 400)
        let free = ImagesCanvasGeometry.handles(rect: box, angle: 0, scale: 1)
        let kept = ImagesCanvasGeometry.handles(rect: box, angle: 0, scale: 1, visible: visible)
        XCTAssertEqual(free.map(\.0), kept.map(\.0))
        XCTAssertTrue(free.contains { !visible.contains($0.1) })
        for (_, p) in kept { XCTAssertTrue(visible.insetBy(dx: -1e-9, dy: -1e-9).contains(p), "\(p)") }
        XCTAssertEqual(ImagesCanvasGeometry.hit(CGPoint(x: 599, y: 112.5), rect: box, angle: 0, scale: 1, visible: visible), .right)
        XCTAssertNil(ImagesCanvasGeometry.hit(CGPoint(x: 560, y: 160), rect: box, angle: 0, scale: 1, visible: visible))
    }

    func testCanvasGeometryMatchesSharedCases() throws {
        let cases = try SlidesSharedCases.json("shared/images/ui/canvas-geometry-cases.json")
        XCTAssertFalse(cases["_doc"].text.isEmpty)
        var total = 0
        for (i, c) in cases["handles"].array.enumerated() {
            let got = ImagesCanvasGeometry.handles(rect: rect(c["rect"]), angle: c["angle"].number, scale: c["scale"].number)
            let want = c["expect"].array
            XCTAssertEqual(got.map { $0.0.rawValue }, want.map { $0.array[0].text }, "handles[\(i)] names")
            for (g, w) in zip(got, want) {
                near(Double(g.1.x), w.array[1].number, "handles[\(i)] \(g.0.rawValue) x")
                near(Double(g.1.y), w.array[2].number, "handles[\(i)] \(g.0.rawValue) y")
            }
            total += 1
        }
        for (i, c) in cases["hit"].array.enumerated() {
            let got = ImagesCanvasGeometry.hit(point(c["point"]), rect: rect(c["rect"]), angle: c["angle"].number, scale: c["scale"].number)
            XCTAssertEqual(got?.rawValue ?? "none", c["expect"].text, "hit[\(i)]")
            total += 1
        }
        for (i, c) in cases["drag"].array.enumerated() {
            let name = c["handle"].text
            let got = ImagesCanvasGeometry.drag(ImagesHandle(rawValue: name), from: point(c["from"]), to: point(c["to"]),
                                                rect: rect(c["rect"]), angle: c["angle"].number, lockAspect: c["lock"].number != 0)
            nearRect(got.rect, rect(c["expect"]["rect"]), "drag[\(i)] \(name)")
            near(got.angle, c["expect"]["angle"].number, "drag[\(i)] angle")
            total += 1
        }
        for (i, c) in cases["snap"].array.enumerated() {
            let others = c["others"].array.map { rect($0) }
            let size = nums(c["canvas"])
            let got = c["threshold"] == .null
                ? ImagesCanvasGeometry.snap(rect(c["rect"]), canvas: CGSize(width: size[0], height: size[1]), others: others, scale: c["scale"].number)
                : ImagesCanvasGeometry.snap(rect(c["rect"]), canvas: CGSize(width: size[0], height: size[1]), others: others, scale: c["scale"].number, threshold: c["threshold"].number)
            let delta = nums(c["expect"]["delta"])
            near(Double(got.delta.dx), delta[0], "snap[\(i)] dx"); near(Double(got.delta.dy), delta[1], "snap[\(i)] dy")
            let guides = c["expect"]["guides"].array
            XCTAssertEqual(got.guides.count, guides.count, "snap[\(i)] guide count")
            for (g, w) in zip(got.guides, guides) {
                XCTAssertEqual(g.vertical, w["vertical"].number != 0, "snap[\(i)] orientation")
                near(g.position, w["position"].number, "snap[\(i)] position")
                near(g.from, w["from"].number, "snap[\(i)] from"); near(g.to, w["to"].number, "snap[\(i)] to")
            }
            total += 1
        }
        for (i, c) in cases["crop"].array.enumerated() {
            let size = nums(c["canvas"])
            let aspect = c["aspect"].number
            let got = ImagesCanvasGeometry.crop(rect(c["rect"]), canvas: CGSize(width: size[0], height: size[1]),
                                                aspect: aspect > 0 ? aspect : nil, angle: c["angle"].number,
                                                slide: c["move"].number == 1)
            nearRect(got, rect(c["expect"]), "crop[\(i)]")
            // Every corner of the frame turned about its own centre stays on the canvas.
            let t = c["angle"].number * .pi / 180
            for (sx, sy) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
                let lx = sx * got.width / 2, ly = sy * got.height / 2
                let x = got.midX + lx * cos(t) - ly * sin(t), y = got.midY + lx * sin(t) + ly * cos(t)
                XCTAssertTrue(x >= -0.01 && x <= size[0] + 0.01 && y >= -0.01 && y <= size[1] + 0.01, "crop[\(i)] corner (\(x), \(y))")
            }
            total += 1
        }
        for (i, c) in cases["matrix"].array.enumerated() {
            let got = ImagesCanvasGeometry.matrix(from: rect(c["from"]), to: rect(c["to"]), angle: c["angle"].number)
            let want = nums(c["expect"])
            XCTAssertEqual(got.count, 6)
            for (k, (g, w)) in zip(got, want).enumerated() { near(g, w, "matrix[\(i)][\(k)]") }
            total += 1
        }
        XCTAssertGreaterThanOrEqual(total, 30)
    }

    @MainActor
    private func waitUntil(_ what: String, timeout: TimeInterval = 5, _ condition: () async -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for \(what)")
    }

    private func step(_ n: Double) -> [[String: ImagesJSON]] { [["op": .number(n)]] }

    @MainActor
    func testStagedPreviewThrottleKeepsOnlyLatest() async throws {
        let renders = RenderLog(held: [1])
        let preview = ImagesStagedPreview(render: { steps, revision in
            await renders.record(steps, revision)
            return try Self.makeImage(width: Int(revision))
        })
        preview.request(step(1), revision: 1, pixels: 1_000, final: false)
        await waitUntil("render 1 in flight") { await renders.log.count == 1 }
        preview.request(step(2), revision: 2, pixels: 1_000, final: false)
        preview.request(step(3), revision: 3, pixels: 1_000, final: false)
        await renders.release(1)
        await waitUntil("render of request 3") { await renders.log.count == 2 && preview.image?.width == 3 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let log = await renders.log
        XCTAssertEqual(log.map(\.1), [1, 3], "one in flight, newer replaces queued")
        if case .number(let n)? = log.last?.0.first?["op"] { XCTAssertEqual(n, 3) } else { XCTFail("steps of request 3 expected") }
    }

    @MainActor
    func testStagedPreviewLargeDocumentsOnlyRenderFinal() async throws {
        let renders = RenderLog(held: [])
        let preview = ImagesStagedPreview(render: { steps, revision in
            await renders.record(steps, revision)
            return try Self.makeImage(width: 1)
        })
        preview.request(step(4), revision: 4, pixels: 13_000_000, final: false)
        try await Task.sleep(nanoseconds: 100_000_000)
        let skipped = await renders.log.count
        XCTAssertEqual(skipped, 0, "large non-final request renders nothing")
        XCTAssertNil(preview.image)
        preview.request(step(5), revision: 5, pixels: 13_000_000, final: true)
        await waitUntil("final render") { preview.image != nil }
        let rendered = await renders.log.count
        XCTAssertEqual(rendered, 1)
    }

    @MainActor
    func testCancelWaitsForInFlightRenderAndDropsItsResult() async throws {
        let renders = RenderLog(held: [1, 2])
        let preview = ImagesStagedPreview(render: { steps, revision in
            await renders.record(steps, revision)
            return try Self.makeImage(width: Int(revision))
        })
        preview.request(step(1), revision: 1, pixels: 1_000, final: false)
        await waitUntil("render 1 in flight") { await renders.log.count == 1 }
        preview.cancel()
        preview.request(step(2), revision: 2, pixels: 1_000, final: false)
        try await Task.sleep(nanoseconds: 150_000_000)
        let early = await renders.log.count
        XCTAssertEqual(early, 1, "no second render while the cancelled one is still running")
        await renders.release(1)
        await waitUntil("render 2 started") { await renders.log.count == 2 }
        XCTAssertNil(preview.image, "the cancelled render's result never lands")
        await renders.release(2)
        await waitUntil("render 2 result") { preview.image != nil }
        XCTAssertEqual(preview.image?.width, 2)
    }

    private static func makeImage(width: Int) throws -> CGImage {
        let ctx = CGContext(data: nil, width: max(1, width), height: 1, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return try XCTUnwrap(ctx?.makeImage())
    }
}

private actor RenderLog {
    private(set) var log: [([[String: ImagesJSON]], UInt64)] = []
    private var held: Set<UInt64>
    private var waiting: [UInt64: CheckedContinuation<Void, Never>] = [:]
    /// Renders for the `held` revisions suspend until `release(_:)`.
    init(held: Set<UInt64>) { self.held = held }
    func record(_ steps: [[String: ImagesJSON]], _ revision: UInt64) async {
        log.append((steps, revision))
        if held.contains(revision) { await withCheckedContinuation { waiting[revision] = $0 } }
    }
    func release(_ revision: UInt64) {
        held.remove(revision)
        waiting.removeValue(forKey: revision)?.resume()
    }
}
