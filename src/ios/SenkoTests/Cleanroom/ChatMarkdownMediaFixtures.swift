import AVFoundation
import UIKit
import XCTest
@testable import Senko

/// Local files and small helpers shared by the media and math attachment contract tests
/// (`docs/cleanroom/ios/chat-markdown-media-attachments.md`). Nothing here touches the network.
@MainActor
enum MediaFixtures {
    /// A new empty folder below the temporary directory.
    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("media-contract-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// PNG bytes of an opaque picture with exactly `width` x `height` pixels.
    static func pngData(_ width: Int, _ height: Int, color: UIColor = .systemTeal) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    @discardableResult
    static func png(_ width: Int, _ height: Int, at url: URL) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pngData(width, height).write(to: url)
        return url
    }

    /// A silent mono 16-bit PCM WAV file of `seconds` at 8 kHz.
    @discardableResult
    static func wav(seconds: Int, at url: URL) throws -> URL {
        let rate: UInt32 = 8_000
        let byteCount = UInt32(seconds) * rate * 2
        var bytes = Data()
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) } }
        bytes.append(contentsOf: Array("RIFF".utf8)); append32(36 + byteCount)
        bytes.append(contentsOf: Array("WAVE".utf8))
        bytes.append(contentsOf: Array("fmt ".utf8)); append32(16); append16(1); append16(1)
        append32(rate); append32(rate * 2); append16(2); append16(16)
        bytes.append(contentsOf: Array("data".utf8)); append32(byteCount)
        bytes.append(Data(count: Int(byteCount)))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
        return url
    }

    /// A three-frame H.264 movie with `width` x `height` pixels and no rotation.
    static func movie(_ width: Int, _ height: Int, at url: URL, codec: AVVideoCodecType = .h264,
                      fileType: AVFileType = .mp4, turned: CGAffineTransform = .identity) async throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: codec, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
        ])
        input.transform = turned
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<3 {
            var made: CVPixelBuffer?
            CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA,
                                [kCVPixelBufferIOSurfacePropertiesKey as String: [:]] as CFDictionary, &made)
            guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) {
                memset(base, 0x60, CVPixelBufferGetBytesPerRow(buffer) * height)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            var waited = 0
            while !input.isReadyForMoreMediaData, waited < 500 {
                try await Task.sleep(nanoseconds: 10_000_000)
                waited += 1
            }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// Writes the movie while spinning the main run loop, so a test that is not `async` can use it.
    /// (Loads started from inside an `async` test body never get their turn on the main thread.)
    static func writeMovie(_ width: Int, _ height: Int, at url: URL, turned: CGAffineTransform = .identity) throws {
        final class Outcome { var done = false; var error: Error? }
        let outcome = Outcome()
        Task { @MainActor in
            do { try await movie(width, height, at: url, turned: turned) } catch { outcome.error = error }
            outcome.done = true
        }
        guard spin(until: 30, { outcome.done }) else { throw CocoaError(.fileWriteUnknown) }
        if let error = outcome.error { throw error }
    }

    /// The folder a chat's `senko://<host>/…` links are read from.
    static func sessionFolder(_ session: String, host: String = "workspace") -> URL {
        AIChatViewModel.senkoPersistentBase.appendingPathComponent(session, isDirectory: true)
            .appendingPathComponent(host, isDirectory: true)
    }

    static func removeSession(_ session: String) {
        try? FileManager.default.removeItem(
            at: AIChatViewModel.senkoPersistentBase.appendingPathComponent(session, isDirectory: true))
    }

    /// What the text system gets for a line of `width`. The other arguments are never used by any kind.
    static func bounds(_ attachment: NSTextAttachment, _ width: CGFloat, container: NSTextContainer? = nil) -> CGRect {
        attachment.attachmentBounds(for: container, proposedLineFragment: CGRect(x: 7, y: 9, width: width, height: 50),
                                    glyphPosition: CGPoint(x: 3, y: 4), characterIndex: 5)
    }

    static func spin(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Spins the main run loop until `condition` holds or `timeout` passes.
    @discardableResult
    static func spin(until timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return true
    }

    /// A visible window with a root view controller, for views that present something when tapped.
    static func host(width: CGFloat = 390) -> (window: UIWindow, controller: UIViewController) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow(frame: .zero)
        window.frame = CGRect(x: 0, y: 0, width: width, height: 800)
        let controller = UIViewController()
        window.rootViewController = controller
        window.isHidden = false
        controller.view.layoutIfNeeded()
        return (window, controller)
    }

    static func close(_ host: (window: UIWindow, controller: UIViewController)) {
        host.controller.dismiss(animated: false)
        host.window.isHidden = true
        host.window.rootViewController = nil
    }

    static func symbol(_ name: String, _ pointSize: CGFloat, _ weight: UIImage.SymbolWeight) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight))
    }

    static func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

/// Collects `.senkoAttachmentSizeChanged` posts whose object is `source`.
final class SizeChangeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var threads: [Bool] = []
    private var token: NSObjectProtocol?

    init(source: String) {
        token = NotificationCenter.default.addObserver(forName: .senkoAttachmentSizeChanged, object: nil, queue: nil) {
            [weak self] note in
            guard let self, note.object as? String == source else { return }
            self.lock.lock()
            self.threads.append(Thread.isMainThread)
            self.lock.unlock()
        }
    }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }

    var count: Int { lock.lock(); defer { lock.unlock() }; return threads.count }
    var allOnMain: Bool { lock.lock(); defer { lock.unlock() }; return !threads.contains(false) }
}

/// Remembers the size the shared cache holds for `source` at each `.senkoAttachmentSizeChanged` post for it.
final class RecordedSizeLog: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [CGSize?] = []
    private var token: NSObjectProtocol?

    init(source: String) {
        token = NotificationCenter.default.addObserver(forName: .senkoAttachmentSizeChanged, object: nil, queue: nil) {
            [weak self] note in
            guard let self, note.object as? String == source else { return }
            let size = NativeMediaImageCache.shared.size(forSource: source)
            self.lock.lock()
            self.seen.append(size)
            self.lock.unlock()
        }
    }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }

    var sizes: [CGSize?] { lock.lock(); defer { lock.unlock() }; return seen }
}

/// Collects the gallery requests a tapped picture posts.
final class GalleryTapLog: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [(UUID?, String?, Bool)] = []
    private var token: NSObjectProtocol?

    init() {
        let messageKey = MarkdownImageTapRouter.messageIdKey
        let sourceKey = MarkdownImageTapRouter.sourceURLKey
        token = NotificationCenter.default.addObserver(
            forName: MarkdownImageTapRouter.tappedNotification, object: nil, queue: nil
        ) { [weak self] note in
            guard let self else { return }
            let entry = (note.userInfo?[messageKey] as? UUID, note.userInfo?[sourceKey] as? String, Thread.isMainThread)
            self.lock.lock()
            self.seen.append(entry)
            self.lock.unlock()
        }
    }

    deinit { if let token { NotificationCenter.default.removeObserver(token) } }

    var count: Int { lock.lock(); defer { lock.unlock() }; return seen.count }
    var messages: [UUID?] { lock.lock(); defer { lock.unlock() }; return seen.map(\.0) }
    var sources: [String?] { lock.lock(); defer { lock.unlock() }; return seen.map(\.1) }
    var allOnMain: Bool { lock.lock(); defer { lock.unlock() }; return !seen.contains { !$0.2 } }
}

/// Counts calls of an attachment's `onLoad` and remembers whether each came on the main thread.
@MainActor
final class LoadLog {
    private(set) var count = 0
    private(set) var allOnMain = true
    func note() {
        count += 1
        if !Thread.isMainThread { allOnMain = false }
    }
}
