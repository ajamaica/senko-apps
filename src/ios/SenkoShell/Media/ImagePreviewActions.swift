import Photos
import UIKit

/// Copy, save and share for one image preview. The gallery and the full-screen
/// preview share it.
@MainActor
final class ImagePreviewActions: ObservableObject {
    enum SaveState {
        case ready, saving, saved, failed
        /// Photos access is off; only Settings can turn it back on.
        case denied

        var symbol: String {
            switch self {
            case .ready: "square.and.arrow.down"
            case .saving: "hourglass"
            case .saved: "checkmark"
            case .failed: "exclamationmark.triangle"
            case .denied: "lock"
            }
        }
    }

    @Published private(set) var saveState = SaveState.ready
    @Published var copied = false
    @Published var shareURL: URL?
    @Published var shareFailed = false
    /// Raised when Photos access is off, to explain it and offer Settings.
    @Published var asksForPhotosAccess = false
    /// The share allowed to publish. Replacing it orphans any encode in flight.
    private var shareRequest = UUID()
    private let writer: @Sendable (UIImage, URL) async -> URL?

    init(writer: @escaping @Sendable (UIImage, URL) async -> URL? = { image, directory in
        ImagePreviewActions.writePNG(image, in: directory)
    }) {
        self.writer = writer
    }

    func copy(_ image: UIImage, to pasteboard: UIPasteboard = .general) {
        pasteboard.image = image
        copied = true
    }

    func save(_ image: UIImage,
              authorize: @MainActor () async -> PHAuthorizationStatus = {
                  await PHPhotoLibrary.requestAuthorization(for: .addOnly)
              },
              write: @MainActor (UIImage) async throws -> Void = { image in
                  try await PHPhotoLibrary.shared().performChanges {
                      PHAssetChangeRequest.creationRequestForAsset(from: image)
                  }
              }) async {
        // A denied save asks again: the user may have allowed access in Settings since.
        guard saveState == .ready || saveState == .failed || saveState == .denied else { return }
        saveState = .saving
        let permission = await authorize()
        guard !Task.isCancelled else {
            saveState = .ready
            return
        }
        guard permission == .authorized || permission == .limited else {
            // Denied or restricted: the system will not ask again, so a retry is futile.
            saveState = .denied
            asksForPhotosAccess = true
            return
        }
        do {
            try await write(image)
            saveState = .saved
        } catch {
            saveState = .failed
        }
    }

    func resetSaveFeedback() {
        if saveState == .saved { saveState = .ready }
    }

    /// Encodes and writes a PNG off the main actor. A share overtaken by
    /// `clearShare` or a newer share removes its own file and publishes nothing.
    func share(_ image: UIImage, directory: URL = FileManager.default.temporaryDirectory) async {
        clearShare()
        let request = UUID()
        shareRequest = request
        let writer = writer
        let written = await Task.detached(priority: .userInitiated) {
            await writer(image, directory)
        }.value
        guard request == shareRequest, !Task.isCancelled else {
            if let written { await Self.discard(written) }
            return
        }
        if let written {
            shareURL = written
        } else {
            shareFailed = true
        }
    }

    func clearShare() {
        shareRequest = UUID()
        if let shareURL { try? FileManager.default.removeItem(at: shareURL) }
        shareURL = nil
        shareFailed = false
    }

    /// The app's page in Settings, where Photos access is turned back on.
    func openPhotosSettings(open: @MainActor (URL) -> Void = { UIApplication.shared.open($0) }) {
        asksForPhotosAccess = false
        if let url = URL(string: UIApplication.openSettingsURLString) { open(url) }
    }

    nonisolated static func writePNG(_ image: UIImage, in directory: URL) -> URL? {
        guard let data = image.pngData() else { return nil }
        let url = directory.appendingPathComponent("senko-image-\(UUID()).png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private nonisolated static func discard(_ url: URL) async {
        await Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: url) }.value
    }
}
