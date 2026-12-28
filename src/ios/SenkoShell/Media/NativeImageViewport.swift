import AVFoundation
import SwiftUI
import UIKit

/// Pinch, double-tap and pull-to-dismiss around one image.
struct ImagePreviewContent: UIViewRepresentable {
    let image: UIImage
    let onDismiss: () -> Void
    var horizontalDragLocked = false
    var onSingleTap: (() -> Void)?
    var maximumScale: CGFloat = 3

    func makeUIView(context: Context) -> NativeImageViewport { NativeImageViewport() }

    func updateUIView(_ view: NativeImageViewport, context: Context) {
        view.configure(image: image, maximum: maximumScale,
                       verticalOnly: horizontalDragLocked, dismiss: onDismiss, tap: onSingleTap)
    }
}

final class NativeImageViewport: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    private static let defaultMaximum: CGFloat = 3

    let scroll = UIScrollView()
    let picture = UIImageView()
    private let shade = UIView()
    private lazy var pull = UIPanGestureRecognizer(target: self, action: #selector(pulled(_:)))
    /// The bounds the picture was last fitted to.
    private var viewport = CGSize.zero
    /// The pull has gone far enough that letting go dismisses.
    private var pullArmed = false
    private var verticalOnly = false
    private var dismiss: (() -> Void)?
    private var tap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        buildHierarchy()
        installGestures()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func buildHierarchy() {
        // style: exception (Camera and media overlays: the black behind the zoomed image)
        shade.backgroundColor = .black
        addSubview(shade)
        addSubview(scroll)
        scroll.addSubview(picture)
        scroll.delegate = self
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.maximumZoomScale = Self.defaultMaximum
        picture.contentMode = .scaleAspectFit
        picture.isAccessibilityElement = true
        picture.accessibilityLabel = AppLocalized("Image")
        picture.accessibilityIdentifier = "image.canvas"
    }

    private func installGestures() {
        pull.maximumNumberOfTouches = 1
        pull.delegate = self
        addGestureRecognizer(pull)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(tappedTwice(_:)))
        doubleTap.numberOfTapsRequired = 2
        let singleTap = UITapGestureRecognizer(target: self, action: #selector(tappedOnce))
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(doubleTap)
        addGestureRecognizer(singleTap)
    }

    func configure(image: UIImage, maximum: CGFloat, verticalOnly: Bool,
                   dismiss: @escaping () -> Void, tap: (() -> Void)?) {
        self.dismiss = dismiss
        self.tap = tap
        self.verticalOnly = verticalOnly
        scroll.maximumZoomScale = maximum.isFinite ? max(1, maximum) : Self.defaultMaximum
        guard picture.image !== image else { return }
        picture.image = image
        viewport = .zero
        scroll.setZoomScale(1, animated: false)
        restorePull(animated: false)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        shade.frame = bounds
        // Bounds and center stay meaningful while a pull transform is applied.
        scroll.bounds.size = bounds.size
        scroll.center = CGPoint(x: bounds.midX, y: bounds.midY)
        if viewport != bounds.size, !bounds.isEmpty { fitPicture() }
        centerContent()
    }

    private func fitPicture() {
        viewport = bounds.size
        scroll.setZoomScale(1, animated: false)
        let size = picture.image?.size ?? .zero
        let fitted = size.width > 0 && size.height > 0 ? AVMakeRect(aspectRatio: size, insideRect: bounds).size : .zero
        picture.frame = CGRect(origin: .zero, size: fitted)
        scroll.contentSize = fitted
    }

    private func centerContent() {
        let x = max(0, (scroll.bounds.width - scroll.contentSize.width) / 2)
        let y = max(0, (scroll.bounds.height - scroll.contentSize.height) / 2)
        scroll.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        picture.accessibilityValue = Double(scroll.zoomScale).formatted(.percent.precision(.fractionLength(0)))
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }

    @objc private func tappedOnce() { tap?() }

    @objc private func tappedTwice(_ sender: UITapGestureRecognizer) {
        guard scroll.zoomScale <= 1.01 else {
            scroll.setZoomScale(1, animated: true)
            return
        }
        let width = scroll.bounds.width / scroll.maximumZoomScale
        let height = scroll.bounds.height / scroll.maximumZoomScale
        let point = sender.location(in: picture)
        scroll.zoom(to: CGRect(x: point.x - width / 2, y: point.y - height / 2, width: width, height: height),
                    animated: true)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pull else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        return Self.acceptsPull(zoom: scroll.zoomScale, direction: pull.velocity(in: self), verticalOnly: verticalOnly)
    }

    static func acceptsPull(zoom: CGFloat, direction: CGPoint, verticalOnly: Bool) -> Bool {
        zoom <= 1.01 && (!verticalOnly || abs(direction.y) >= abs(direction.x))
    }

    @objc private func pulled(_ gesture: UIPanGestureRecognizer) {
        updatePull(gesture.state, translation: gesture.translation(in: self), velocity: gesture.velocity(in: self))
    }

    func updatePull(_ phase: UIGestureRecognizer.State, translation delta: CGPoint, velocity: CGPoint = .zero) {
        switch phase {
        case .began, .changed:
            if phase == .began { SenkoHaptics.prepare(.thresholdCrossed) }
            let armed = DismissGesture.isArmed(translation: delta.y)
            if armed, !pullArmed { SenkoHaptics.play(.thresholdCrossed) }
            pullArmed = armed
            scroll.transform = CGAffineTransform(translationX: delta.x / 2, y: delta.y)
            shade.alpha = 1 - min(1, max(0, delta.y / DismissGesture.distance(for: .fullScreen))) * 0.6
        case .ended where DismissGesture.shouldDismiss(translation: delta.y, velocity: velocity.y):
            pullArmed = false
            dismiss?()
        case .ended, .cancelled, .failed:
            pullArmed = false
            restorePull(animated: true)
        default:
            break
        }
    }

    private func restorePull(animated: Bool) {
        let settle = {
            self.scroll.transform = .identity
            self.shade.alpha = 1
        }
        if animated, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(SenkoMotion.settle, changes: settle)
        } else {
            settle()
        }
    }
}
