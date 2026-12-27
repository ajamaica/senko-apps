import SwiftUI
@preconcurrency import AVFoundation
import Vision

/// What the live camera noticed while framing: a likely subject or a scannable link.
struct CameraLiveInsight: Equatable, Sendable {
    var label: String?
    var link: String?
}

/// Preview and photo output share an explicitly serialized capture session.
struct SenkoCameraPreview: UIViewControllerRepresentable {
    let captureID: Int
    let frontCamera: Bool
    let flash: Bool
    var zoom: CGFloat = 1
    var onZoom: (CGFloat) -> Void = { _ in }
    var onInsight: (CameraLiveInsight) -> Void = { _ in }
    let onReady: () -> Void
    let onFailure: (String) -> Void
    let onCapture: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> SenkoCaptureController {
        let coordinator = context.coordinator
        let engine = SenkoCaptureEngine(front: frontCamera, ready: { [weak coordinator] in
            coordinator?.controller?.view.setNeedsLayout()
            coordinator?.parent.onReady()
        }, failure: { [weak coordinator] message in
            coordinator?.parent.onFailure(message)
        }, captured: { [weak coordinator] data in
            coordinator?.parent.onCapture(data)
        }, insight: { [weak coordinator] insight in
            coordinator?.parent.onInsight(insight)
        })
        coordinator.lastCaptureID = captureID
        coordinator.lastZoom = zoom
        let controller = SenkoCaptureController(engine: engine) { [weak coordinator] zoom in
            coordinator?.lastZoom = zoom
            coordinator?.parent.onZoom(zoom)
        }
        coordinator.controller = controller
        return controller
    }

    func updateUIViewController(_ controller: SenkoCaptureController, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastCaptureID != captureID {
            context.coordinator.lastCaptureID = captureID
            controller.capture(flash: flash)
        }
        if abs(context.coordinator.lastZoom - zoom) > 0.01 {
            context.coordinator.lastZoom = zoom
            controller.engine.setZoom(display: zoom, animated: true)
        }
    }

    static func dismantleUIViewController(_ controller: SenkoCaptureController, coordinator: Coordinator) {
        controller.engine.stop()
    }

    final class Coordinator {
        var parent: SenkoCameraPreview
        var lastCaptureID = 0
        var lastZoom: CGFloat = 1
        weak var controller: SenkoCaptureController?
        init(_ parent: SenkoCameraPreview) { self.parent = parent }
    }
}

final class SenkoCaptureController: UIViewController {
    let engine: SenkoCaptureEngine
    private let preview = AVCaptureVideoPreviewLayer()
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private let onZoom: (CGFloat) -> Void
    private var pinchStartZoom: CGFloat = 1
    private let focusSquare = CAShapeLayer()
    init(engine: SenkoCaptureEngine, onZoom: @escaping (CGFloat) -> Void) {
        self.engine = engine; self.onZoom = onZoom
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidLoad() {
        super.viewDidLoad()
        // style: exception (Camera and media overlays: the preview's black backdrop)
        view.backgroundColor = .black
        preview.session = engine.session
        // Fill the screen edge to edge like the system Camera.
        preview.videoGravity = .resizeAspectFill
        view.layer.addSublayer(preview)
        // style: exception (Camera and media overlays: the yellow focus square drawn on the viewfinder, like the system Camera)
        focusSquare.path = UIBezierPath(roundedRect: CGRect(x: -40, y: -40, width: 80, height: 80), cornerRadius: 4).cgPath
        // style: exception (Camera and media overlays: the yellow focus square drawn on the viewfinder, like the system Camera)
        focusSquare.strokeColor = UIColor.systemYellow.cgColor
        focusSquare.fillColor = nil
        focusSquare.lineWidth = 1.5
        focusSquare.opacity = 0
        view.layer.addSublayer(focusSquare)
        if let device = engine.device {
            // https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: preview)
            rotationCoordinator = coordinator
            rotationObservation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak self] coordinator, _ in
                let angle = coordinator.videoRotationAngleForHorizonLevelPreview
                Task { @MainActor in self?.setPreviewRotation(angle) }
            }
        }
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(focus(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); engine.start() }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); engine.stop() }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        preview.frame = view.bounds
        setPreviewRotation(rotationCoordinator?.videoRotationAngleForHorizonLevelPreview ?? 90)
        CATransaction.commit()
    }
    private func setPreviewRotation(_ angle: CGFloat) {
        if let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }
    func capture(flash: Bool) {
        engine.capture(rotation: rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90, flash: flash)
    }
    @objc private func focus(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: view)
        engine.focus(at: preview.captureDevicePointConverted(fromLayerPoint: location))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focusSquare.position = location
        CATransaction.commit()
        let pulse = CAKeyframeAnimation(keyPath: "opacity")
        pulse.values = [1, 1, 0.5, 1, 0]
        pulse.keyTimes = [0, 0.3, 0.5, 0.7, 1]
        pulse.duration = 1.2
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1.4
        shrink.toValue = 1
        // style: exception (Motion: the focus square's one-off, a 0.25 s shrink inside its 1.2 s fade)
        shrink.duration = 0.25
        focusSquare.add(pulse, forKey: "pulse")
        focusSquare.add(shrink, forKey: "shrink")
    }
    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began: pinchStartZoom = engine.displayZoom
        case .changed:
            let zoom = engine.setZoom(display: pinchStartZoom * gesture.scale, animated: false)
            onZoom(zoom)
        default: break
        }
    }
}

/// Mutable session state is accessed only on `queue`. Preview-layer binding is the
/// sole main-thread access; AVFoundation supports displaying a session while it runs.
final class SenkoCaptureEngine: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "senko.camera.capture", qos: .userInitiated)
    private let output = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let metadataOutput = AVCaptureMetadataOutput()
    /// Analysis state is accessed only on `analysisQueue`.
    private let analysisQueue = DispatchQueue(label: "senko.camera.analysis", qos: .utility)
    private var lastAnalysis = ContinuousClock.now - .seconds(5)
    private var lastInsight = CameraLiveInsight()
    private var lastLinkSeen = ContinuousClock.now - .seconds(5)
    private let insight: @MainActor @Sendable (CameraLiveInsight) -> Void
    /// Display zoom factors as the system Camera labels them, such as 0.5, 1, 2, and 5.
    let zoomPresets: [CGFloat]
    private let ready: @MainActor @Sendable () -> Void
    private let failure: @MainActor @Sendable (String) -> Void
    private let captured: @MainActor @Sendable (Data) -> Void
    private var configured = false
    private var active = false
    private var captureID: Int64?
    let device: AVCaptureDevice?
    private var observers: [NSObjectProtocol] = []

    init(front: Bool, ready: @escaping @MainActor @Sendable () -> Void,
         failure: @escaping @MainActor @Sendable (String) -> Void,
         captured: @escaping @MainActor @Sendable (Data) -> Void,
         insight: @escaping @MainActor @Sendable (CameraLiveInsight) -> Void = { _ in }) {
        self.ready = ready; self.failure = failure; self.captured = captured; self.insight = insight
        self.device = Self.device(front: front)
        self.zoomPresets = device.map(Self.presets(for:)) ?? [1]
        super.init()
        if let device {
            observers.append(NotificationCenter.default.addObserver(
                forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: device, queue: nil
            ) { [weak self] _ in
                self?.focus(at: CGPoint(x: 0.5, y: 0.5))
            })
        }
        for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: session, queue: nil) { [weak self] _ in
                guard let self else { return }
                self.queue.async {
                    guard self.active else { return }
                    self.captureID = nil
                    Task { @MainActor in self.failure("Camera interrupted. Close other camera apps, then tap Retry camera.") }
                }
            })
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    func start() {
        queue.async {
            self.active = true
            do {
                if !self.configured { try self.configure() }
                try self.configureFocus(at: CGPoint(x: 0.5, y: 0.5))
                self.session.startRunning()
                guard self.session.isRunning, !self.session.isInterrupted else {
                    throw CaptureFailure.unavailable
                }
                Task { @MainActor in self.ready() }
            } catch {
                Task { @MainActor in self.failure("Couldn’t start the camera. Tap Retry camera or choose a photo.") }
            }
        }
    }

    func stop() {
        queue.async {
            self.active = false
            self.captureID = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private enum CaptureFailure: Error { case unavailable }
    private func configure() throws {
        guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
              let device else {
            throw CaptureFailure.unavailable
        }
        let input = try AVCaptureDeviceInput(device: device)
        // Start at the familiar 1× framing while leaving lens switching automatic.
        if device.maxAvailableVideoZoomFactor > device.minAvailableVideoZoomFactor,
           device.displayVideoZoomFactorMultiplier > 0 {
            try device.lockForConfiguration()
            let naturalZoom = 1 / device.displayVideoZoomFactorMultiplier
            device.videoZoomFactor = min(device.maxAvailableVideoZoomFactor, max(device.minAvailableVideoZoomFactor, naturalZoom))
            device.unlockForConfiguration()
        }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input) else { throw CaptureFailure.unavailable }
        session.addInput(input)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            throw CaptureFailure.unavailable
        }
        session.addOutput(output)
        // Live assistance is optional; photo capture works without it.
        if session.canAddOutput(videoOutput) {
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: analysisQueue)
            session.addOutput(videoOutput)
        }
        if session.canAddOutput(metadataOutput) {
            session.addOutput(metadataOutput)
            if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
                metadataOutput.metadataObjectTypes = [.qr]
                metadataOutput.setMetadataObjectsDelegate(self, queue: analysisQueue)
            }
        }
        configured = true
    }

    static var hasCamera: Bool {
        #if targetEnvironment(macCatalyst)
        AVCaptureDevice.default(for: .video) != nil
        #else
        UIImagePickerController.isSourceTypeAvailable(.camera)
        #endif
    }

    static var hasMultipleCameras: Bool {
        #if targetEnvironment(macCatalyst)
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .continuityCamera, .external]
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices.count > 1
        #else
        UIImagePickerController.isCameraDeviceAvailable(.front)
        #endif
    }

    static func device(front: Bool) -> AVCaptureDevice? {
        #if targetEnvironment(macCatalyst)
        let types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera, .continuityCamera, .external]
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified).devices
        if devices.count > 1 { return front ? devices.last : devices.first }
        return devices.first ?? AVCaptureDevice.default(for: .video)
        #else
        if front { return AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) }
        // A virtual rear camera can switch to its close-focusing lens automatically.
        return AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        #endif
    }

    static func presets(for device: AVCaptureDevice) -> [CGFloat] {
        let multiplier = device.displayVideoZoomFactorMultiplier
        let raw = [device.minAvailableVideoZoomFactor, 2 / multiplier]
            + device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat($0.doubleValue) }
        let display = raw.filter { $0 >= device.minAvailableVideoZoomFactor && $0 <= device.maxAvailableVideoZoomFactor }
            .map { ($0 * multiplier * 10).rounded() / 10 }
        return Array(Set(display)).sorted()
    }

    var displayZoom: CGFloat {
        guard let device else { return 1 }
        return device.videoZoomFactor * device.displayVideoZoomFactorMultiplier
    }

    /// Returns the display zoom that will be applied after clamping.
    @discardableResult
    func setZoom(display: CGFloat, animated: Bool) -> CGFloat {
        guard let device else { return 1 }
        let multiplier = device.displayVideoZoomFactorMultiplier
        let upper = min(device.maxAvailableVideoZoomFactor, 15 / multiplier)
        let raw = min(upper, max(device.minAvailableVideoZoomFactor, display / multiplier))
        queue.async {
            guard (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            if animated { device.ramp(toVideoZoomFactor: raw, withRate: 12) }
            else { device.cancelVideoZoomRamp(); device.videoZoomFactor = raw }
        }
        return raw * multiplier
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = ContinuousClock.now
        guard now - lastAnalysis > .milliseconds(900), let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastAnalysis = now
        let request = VNClassifyImageRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right).perform([request])
        // Only name confident, specific subjects; broad scene labels aren't helpful hints.
        let broad: Set<String> = ["structure", "material", "indoor", "outdoor", "people", "adult", "wood_processed", "textile", "document", "machine"]
        let top = request.results?.first { $0.confidence > 0.55 && !broad.contains($0.identifier) }
        var next = lastInsight
        next.label = top.map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
        if now - lastLinkSeen > .seconds(2) { next.link = nil }
        publish(next)
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let code = metadataObjects.compactMap({ ($0 as? AVMetadataMachineReadableCodeObject)?.stringValue }).first else { return }
        lastLinkSeen = .now
        var next = lastInsight
        next.link = code
        publish(next)
    }

    private func publish(_ next: CameraLiveInsight) {
        guard next != lastInsight else { return }
        lastInsight = next
        Task { @MainActor in self.insight(next) }
    }

    func capture(rotation: CGFloat, flash: Bool) {
        queue.async {
            guard self.active, self.session.isRunning, !self.session.isInterrupted, self.captureID == nil else {
                Task { @MainActor in self.failure("The camera isn’t ready. Tap Retry camera.") }
                return
            }
            if let connection = self.output.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(rotation) { connection.videoRotationAngle = rotation }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
            }
            let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            if self.output.supportedFlashModes.contains(.on), flash { settings.flashMode = .on }
            else { settings.flashMode = .off }
            self.captureID = settings.uniqueID
            self.output.capturePhoto(with: settings, delegate: self)
        }
    }

    func focus(at point: CGPoint) {
        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return }
        queue.async {
            guard self.active else { return }
            do {
                try self.configureFocus(at: point)
            } catch { /* Keep the current focus if the device is temporarily unavailable. */ }
        }
    }

    /// Called only on the capture queue. Tapping chooses a subject without locking focus.
    private func configureFocus(at point: CGPoint) throws {
        guard let device else { return }
        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }
        if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
        if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .none }
        if device.isFocusModeSupported(.continuousAutoFocus) {
            device.focusMode = .continuousAutoFocus
        } else if device.isFocusModeSupported(.autoFocus) {
            device.focusMode = .autoFocus
        }
        if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
        if device.isExposureModeSupported(.continuousAutoExposure) {
            device.exposureMode = .continuousAutoExposure
        }
        device.isSubjectAreaChangeMonitoringEnabled = true
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let id = photo.resolvedSettings.uniqueID
        let data = error == nil ? photo.fileDataRepresentation() : nil
        finish(id: id, data: data)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if error != nil { finish(id: resolvedSettings.uniqueID, data: nil) }
    }

    private func finish(id: Int64, data: Data?) {
        queue.async {
            guard self.active, self.captureID == id else { return }
            self.captureID = nil
            Task { @MainActor in
                if let data { self.captured(data) }
                else { self.failure("Couldn’t capture the photo. Tap Retry camera.") }
            }
        }
    }
}
