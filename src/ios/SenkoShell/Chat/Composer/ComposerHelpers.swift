import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The swipe-up-to-send cue over the composer: an arrow above the finger and
/// a "Release to send" (or "queue", while busy) capsule that fades in as the
/// swipe nears the point where letting go sends.
struct SwipeToSendHint: View {
    let progress: CGFloat
    let armFraction: CGFloat
    let location: CGPoint
    let isEnqueue: Bool

    private static let arrowSide: CGFloat = 36

    /// 0 until 0.4 before the arm point, then up to 1 at it.
    private var capsuleOpacity: CGFloat {
        let start = max(0, armFraction - 0.4)
        guard armFraction > start else { return progress >= armFraction ? 1 : 0 }
        return min(1, max(0, (progress - start) / (armFraction - start)))
    }

    @Environment(\.layoutDirection) private var direction

    var body: some View {
        if progress > 0 {
            // `location` is the drag's point, and SwiftUI geometry stays physical in right-to-left while offsets mirror
            // (DragGestureDirectionTests), so the cue is placed in a left-to-right island that fills the composer. Its
            // row keeps the reading direction, its start (the arrow) on an arrow-sized anchor that it scales around.
            Color.clear
                .frame(width: Self.arrowSide, height: Self.arrowSide)
                .overlay(alignment: .leading) { row }
                .environment(\.layoutDirection, direction)
                .scaleEffect(0.9 + 0.18 * progress)
                .opacity(min(1, progress * 1.4))
                // The arrow's centre sits 60 pt above the fingertip.
                .offset(x: location.x - Self.arrowSide / 2, y: location.y - 60 - Self.arrowSide / 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .keepsLeftToRight()
                .allowsHitTesting(false)
                .senkoAnimation(.standard, value: progress >= armFraction)
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.up")
                // style: exception (Chat content: the composer's swipe-to-send hint)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(SenkoColor.paper)
                .frame(width: Self.arrowSide, height: Self.arrowSide)
                .background(SenkoColor.ember, in: Circle())
                .accessibilityHidden(true)
            // Two literals, so each is looked up in the string catalog.
            (isEnqueue ? Text("Release to queue") : Text("Release to send"))
                // style: exception (Chat content: the composer's swipe-to-send hint)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(SenkoColor.paper)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(SenkoColor.ember, in: Capsule())
                .opacity(capsuleOpacity)
        }
        .fixedSize()
    }
}

/// The system camera, or the photo library where there is none (the
/// simulator). Hands back the original image and closes on capture or cancel.
struct CameraPicker: UIViewControllerRepresentable {
    let onCapture: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    init(onCapture: @escaping (UIImage) -> Void) {
        self.onCapture = onCapture
    }

    func makeCoordinator() -> Coordinator { Coordinator(picker: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {
        context.coordinator.picker = self
    }

    @MainActor
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var picker: CameraPicker

        init(picker: CameraPicker) {
            self.picker = picker
        }

        func imagePickerController(_ controller: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { picker.onCapture(image) }
            picker.dismiss()
        }

        func imagePickerControllerDidCancel(_ controller: UIImagePickerController) {
            picker.dismiss()
        }
    }
}
