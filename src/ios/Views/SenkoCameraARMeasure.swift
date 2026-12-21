import SwiftUI
#if !targetEnvironment(macCatalyst)
import ARKit
import RealityKit
#endif
import Combine

/// Live AR ruler state. The controller owns the session; SwiftUI only sees summarized values.
@MainActor @Observable
final class SenkoARMeasureModel {
    var ruler = CameraARRuler()
    var metric = Locale.current.measurementSystem == .metric
    /// Whether the center reticle currently rests on a detected surface.
    private(set) var surfaceFound = false
    /// Distance from the open line's end to the reticle, in meters.
    private(set) var liveMeters: Double?
    private(set) var trackingHint: String?
    #if !targetEnvironment(macCatalyst)
    @ObservationIgnored weak var controller: SenkoARMeasureController?

    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }
    #else
    static var isSupported: Bool { false }
    #endif

    var liveReadout: String? {
        if let liveMeters { return CameraARRuler.format(meters: liveMeters, metric: metric) }
        guard let last = ruler.lines.last(where: { $0.count > 1 }) else { return nil }
        return CameraARRuler.format(meters: CameraARRuler.length(last), metric: metric)
    }

    func addPoint() {
        #if !targetEnvironment(macCatalyst)
        guard let point = controller?.currentPoint else { return }
        ruler.add(point)
        SenkoHaptics.play(.lightTap)
        #endif
    }

    func finishLine() { ruler.finishLine(); liveMeters = nil }
    func undo() { ruler.undo() }
    func reset() { ruler.reset(); liveMeters = nil }
    func snapshot() async -> UIImage? {
        #if !targetEnvironment(macCatalyst)
        await controller?.snapshot()
        #else
        nil
        #endif
    }

    fileprivate func report(surface: Bool, live: Double?, hint: String?) {
        if surfaceFound != surface { surfaceFound = surface }
        // Skip sub-millimeter jitter so SwiftUI doesn't re-render every frame.
        if (live == nil) != (liveMeters == nil) || abs((live ?? 0) - (liveMeters ?? 0)) > 0.001 { liveMeters = live }
        if trackingHint != hint { trackingHint = hint }
    }
}

#if targetEnvironment(macCatalyst)
struct SenkoARMeasureView: View {
    let model: SenkoARMeasureModel
    var body: some View { EmptyView() }
}
#else
struct SenkoARMeasureView: UIViewControllerRepresentable {
    let model: SenkoARMeasureModel
    func makeUIViewController(context: Context) -> SenkoARMeasureController {
        // World coordinates restart with every session, so old points can't carry over.
        model.reset()
        let controller = SenkoARMeasureController(model: model)
        model.controller = controller
        return controller
    }
    func updateUIViewController(_ controller: SenkoARMeasureController, context: Context) {}
    static func dismantleUIViewController(_ controller: SenkoARMeasureController, coordinator: ()) {
        controller.arView.session.pause()
    }
}

/// Hosts the AR camera and draws lines, labels, and the reticle as crisp 2D layers.
final class SenkoARMeasureController: UIViewController {
    let arView = ARView(frame: .zero, cameraMode: .ar, automaticallyConfigureSession: false)
    private let model: SenkoARMeasureModel
    private let linesLayer = CAShapeLayer()
    private let liveLayer = CAShapeLayer()
    private let dotsLayer = CAShapeLayer()
    private let reticle = CAShapeLayer()
    private let overlay = CALayer()
    private var labels: [CATextLayer] = []
    private var updates: Cancellable?
    private let coaching = ARCoachingOverlayView()
    private(set) var currentPoint: SIMD3<Float>?

    init(model: SenkoARMeasureModel) { self.model = model; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // style: exception (Camera and media overlays: the AR view's black backdrop)
        view.backgroundColor = .black
        arView.renderOptions = [.disableMotionBlur, .disableDepthOfField, .disableHDR]
        arView.frame = view.bounds
        arView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(arView)

        // style: exception (Camera and media overlays: the white measuring lines drawn on the AR scene)
        linesLayer.strokeColor = UIColor.white.cgColor
        linesLayer.lineWidth = 3
        linesLayer.lineCap = .round
        linesLayer.fillColor = nil
        linesLayer.shadowOpacity = 0.4
        linesLayer.shadowRadius = 2
        linesLayer.shadowOffset = .zero
        // style: exception (Camera and media overlays: the white measuring lines drawn on the AR scene)
        liveLayer.strokeColor = UIColor.white.cgColor
        liveLayer.lineWidth = 3
        liveLayer.lineDashPattern = [8, 6]
        liveLayer.fillColor = nil
        // style: exception (Camera and media overlays: the white measuring lines drawn on the AR scene)
        dotsLayer.fillColor = UIColor.white.cgColor
        reticle.fillColor = nil
        reticle.lineWidth = 2.5
        [linesLayer, liveLayer, dotsLayer, reticle].forEach(overlay.addSublayer)
        overlay.frame = view.bounds
        arView.layer.addSublayer(overlay)

        coaching.session = arView.session
        coaching.goal = .anyPlane
        coaching.activatesAutomatically = true
        coaching.frame = view.bounds
        coaching.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(coaching)

        updates = arView.scene.subscribe(to: SceneEvents.Update.self) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        let configuration = ARWorldTrackingConfiguration()
        configuration.planeDetection = [.horizontal, .vertical]
        // LiDAR devices get meshed surfaces and depth, which make edges and corners accurate.
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            configuration.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            configuration.frameSemantics.insert(.smoothedSceneDepth)
        }
        arView.session.run(configuration)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        arView.session.pause()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        overlay.frame = view.bounds
        CATransaction.commit()
    }

    private func raycastCenter() -> SIMD3<Float>? {
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        let hit = arView.raycast(from: center, allowing: .existingPlaneGeometry, alignment: .any).first
            ?? arView.raycast(from: center, allowing: .estimatedPlane, alignment: .any).first
        guard let transform = hit?.worldTransform else { return nil }
        return SIMD3(transform.columns.3.x, transform.columns.3.y, transform.columns.3.z)
    }

    private func tick() {
        let tracking = arView.session.currentFrame?.camera.trackingState
        var hint: String?
        if case .limited(let reason)? = tracking {
            switch reason {
            case .excessiveMotion: hint = "Slow down."
            case .insufficientFeatures: hint = "Point at a surface with more detail or light."
            default: hint = "Move iPhone slowly to find surfaces."
            }
        }
        var hit: SIMD3<Float>?
        if case .normal? = tracking { hit = raycastCenter().map(model.ruler.snapped) }
        currentPoint = hit

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let lines = UIBezierPath()
        let dots = UIBezierPath()
        var labelIndex = 0
        for line in model.ruler.lines {
            let projected = line.map { arView.project($0) }
            for (index, point) in projected.enumerated() {
                guard let point else { continue }
                dots.append(UIBezierPath(arcCenter: point, radius: 5, startAngle: 0, endAngle: .pi * 2, clockwise: true))
                guard index > 0, let previous = projected[index - 1] else { continue }
                lines.move(to: previous)
                lines.addLine(to: point)
                let meters = Double(simd_distance(line[index - 1], line[index]))
                place(label: labelIndex, text: CameraARRuler.format(meters: meters, metric: model.metric), between: previous, and: point)
                labelIndex += 1
            }
        }
        let live = UIBezierPath()
        var liveMeters: Double?
        let center = CGPoint(x: arView.bounds.midX, y: arView.bounds.midY)
        if let start = model.ruler.activeEnd, let hit, let from = arView.project(start) {
            live.move(to: from)
            live.addLine(to: center)
            liveMeters = Double(simd_distance(start, hit))
            place(label: labelIndex, text: CameraARRuler.format(meters: liveMeters ?? 0, metric: model.metric), between: from, and: center)
            labelIndex += 1
        }
        for (index, label) in labels.enumerated() { label.isHidden = index >= labelIndex }
        linesLayer.path = lines.cgPath
        dotsLayer.path = dots.cgPath
        liveLayer.path = live.cgPath

        let ring = UIBezierPath(arcCenter: center, radius: hit == nil ? 18 : 12, startAngle: 0, endAngle: .pi * 2, clockwise: true)
        ring.append(UIBezierPath(arcCenter: center, radius: 3, startAngle: 0, endAngle: .pi * 2, clockwise: true))
        reticle.path = ring.cgPath
        // style: exception (Camera and media overlays: the white reticle drawn on the AR scene)
        reticle.strokeColor = UIColor.white.withAlphaComponent(hit == nil ? 0.5 : 1).cgColor
        reticle.lineDashPattern = hit == nil ? [4, 4] : nil
        CATransaction.commit()

        model.report(surface: hit != nil, live: liveMeters, hint: hint)
    }

    private func place(label index: Int, text: String, between a: CGPoint, and b: CGPoint) {
        if index >= labels.count {
            let label = CATextLayer()
            label.contentsScale = view.traitCollection.displayScale
            label.fontSize = 15
            // style: exception (Camera and media overlays: the length labels drawn on the AR scene)
            label.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
            label.alignmentMode = .center
            // style: exception (Camera and media overlays: the length labels drawn on the AR scene)
            label.foregroundColor = UIColor.black.cgColor
            // style: exception (Camera and media overlays: the length labels drawn on the AR scene)
            label.backgroundColor = UIColor.white.cgColor
            // style: exception (Camera and media overlays: the length labels drawn on the AR scene)
            label.cornerRadius = 11
            overlay.addSublayer(label)
            labels.append(label)
        }
        let label = labels[index]
        if label.string as? String != text { label.string = text }
        // style: exception (Camera and media overlays: the length labels drawn on the AR scene)
        let width = (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 15, weight: .semibold)]).width + 20
        label.bounds = CGRect(x: 0, y: 0, width: width, height: 22)
        label.position = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 16)
    }

    /// Camera frame plus the drawn measurements, at screen resolution.
    func snapshot() async -> UIImage? {
        reticle.isHidden = true
        defer { reticle.isHidden = false }
        let frame: UIImage? = await withCheckedContinuation { continuation in
            arView.snapshot(saveToHDR: false) { continuation.resume(returning: $0) }
        }
        guard let frame else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = frame.scale
        return UIGraphicsImageRenderer(size: view.bounds.size, format: format).image { context in
            frame.draw(in: view.bounds)
            overlay.render(in: context.cgContext)
        }
    }
}
#endif
