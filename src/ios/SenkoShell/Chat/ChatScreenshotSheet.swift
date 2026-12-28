import SwiftUI
import UIKit

/// A rendered turn waiting to be shown. Each screenshot gets its own identity, so taking the same
/// turn twice presents the sheet twice.
struct ChatScreenshotPreview: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// One image shown with close, copy, share and save actions.
struct ChatScreenshotPreviewSheet: View {
    @StateObject private var actions: ChatScreenshotActions
    @State private var anchor = ChatScreenshotAnchor()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var sideRail = WindowMetrics.hasSideRail()
    @State private var copies = 0

    init(image: UIImage) {
        _actions = StateObject(wrappedValue: ChatScreenshotActions(image: image))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Image(uiImage: actions.image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.lg, style: .continuous))
                    .shadow(color: colorScheme == .light ? SenkoColor.ink.opacity(0.14) : .clear, radius: 14, y: 4)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                    .accessibilityLabel(Text("Chat screenshot"))
            }
            .background(SenkoColor.paper)
            .overlay(alignment: .bottom) { notice }
            .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
            .background { ChatScreenshotAnchorView(anchor: anchor).frame(width: 0, height: 0) }
            .onDisappear { actions.cancelShare() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(SenkoColor.paper, for: .navigationBar)
            .toolbar {
                if !sideRail {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(action: close) {
                            Label("Close", systemImage: "xmark").labelStyle(.titleAndIcon)
                        }
                        .tint(SenkoColor.ink)
                        .accessibilityIdentifier("chatScreenshot.close")
                    }
                }
            }
            // On iPhone Duo's side rail the Close moves there as the rail's ✕ circle.
            .sideRailActions(sideRail) {
                Button(action: close) { SenkoCircleLabel(symbol: "xmark") }
                    .buttonStyle(.senkoCircle).accessibilityLabel("Close").accessibilityIdentifier("chatScreenshot.close")
            }
            .tracksSideRail($sideRail)
        }
    }

    private func close() {
        actions.cancelShare()
        dismiss()
    }

    @ViewBuilder private var notice: some View {
        if let notice = actions.notice {
            Text(notice)
                .senkoType(.body, emphasis: true)
                .multilineTextAlignment(.center)
                .foregroundStyle(SenkoColor.paper)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(SenkoColor.ink, in: Capsule())
                .padding(16)
                .transition(.opacity)
        }
    }

    private var actionBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { actionButtons }
            VStack(spacing: 0) { actionButtons }
        }
        .buttonStyle(.senko(.secondary, size: .compact, fullWidth: false))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(SenkoColor.paper)
    }

    @ViewBuilder private var actionButtons: some View {
        Button { if actions.copy() { copies += 1 } } label: {
            Label("Copy", systemImage: "doc.on.doc").frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("chatScreenshot.copy")
        .senkoConfirms("Copied", count: copies)
        Button { actions.share { [anchor] in anchor.view?.window } } label: {
            Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
        }
        .disabled(actions.isPreparingShare)
        .accessibilityIdentifier("chatScreenshot.share")
        Button { actions.save() } label: {
            Label("Save", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
        }
        .accessibilityLabel(Text("Save to Photos"))
        .accessibilityIdentifier("chatScreenshot.save")
    }
}

/// Holds a view inside the sheet. The sheet's window comes from it, so a share opens in the window
/// that asked for it when several are open.
@MainActor
private final class ChatScreenshotAnchor {
    weak var view: UIView?
}

private struct ChatScreenshotAnchorView: UIViewRepresentable {
    let anchor: ChatScreenshotAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// The sheet's actions and its short notice.
@MainActor
final class ChatScreenshotActions: ObservableObject {
    /// How long a notice stays after it has faded in.
    static let noticeHold: Duration = .milliseconds(1600)
    private static let fadeIn: Duration = .milliseconds(200)

    let image: UIImage
    @Published private(set) var notice: String?
    @Published private(set) var isPreparingShare = false

    private let pasteboard: UIPasteboard
    private let temporaryDirectory: URL
    private let saver: PhotoSaveQueue
    private let hold: Duration
    private var hideNotice: Task<Void, Never>?
    private var shareTask: Task<Void, Never>?

    init(image: UIImage, pasteboard: UIPasteboard = .general,
         temporaryDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true),
         saver: PhotoSaveQueue = .shared, noticeHold: Duration = ChatScreenshotActions.noticeHold) {
        self.image = image
        self.pasteboard = pasteboard
        self.temporaryDirectory = temporaryDirectory
        self.saver = saver
        hold = noticeHold
    }

    /// Every notice restarts the hide, so an earlier notice's timer cannot clear a later one.
    func show(notice text: String) {
        hideNotice?.cancel()
        withSenkoAnimation(.standard) { notice = text }
        AccessibilityNotification.Announcement(text).post()
        let visible = Self.fadeIn + hold
        hideNotice = Task { [weak self] in
            try? await Task.sleep(for: visible)
            guard !Task.isCancelled, let self else { return }
            withSenkoAnimation(.standard) { self.notice = nil }
        }
    }

    /// The image is on the pasteboard at once. A PNG joins that same item after a background encode,
    /// unless something else was copied in the meantime. It must stay one item: paste handles every
    /// item with an image, so a second one would paste the screenshot twice.
    /// False when there is no image to copy.
    @discardableResult
    func copy() -> Bool {
        // The pasteboard takes an image with no pixels without complaint and then fails to save it.
        guard image.size.width > 0, image.size.height > 0 else { return false }
        pasteboard.image = image
        let copied = pasteboard.changeCount
        let image = image
        let pasteboard = pasteboard
        Task {
            let png = await Task.detached(priority: .userInitiated) { image.pngData() }.value
            guard let png, pasteboard.changeCount == copied else { return }
            var item = pasteboard.items.first ?? [:]
            item["public.png"] = png
            pasteboard.items = [item]
        }
        return true
    }

    /// Writes the share file off the main thread, then presents from the window `window` returns at
    /// that moment. A sheet closed in the meantime cancels this, and nothing opens.
    @discardableResult
    func share(from window: @escaping @MainActor () -> UIWindow?) -> Task<Void, Never>? {
        guard !isPreparingShare else { return nil }
        isPreparingShare = true
        show(notice: AppLocalized("Getting the image ready…"))
        let image = image
        let directory = temporaryDirectory
        let task = Task { [weak self] in
            let file = await Task.detached(priority: .userInitiated) {
                ChatScreenshotFiles.writeShareFile(image, in: directory, now: Date())
            }.value
            self?.isPreparingShare = false
            guard !Task.isCancelled, let file, let presenter = ChatScreenshotFiles.topController(in: window()) else { return }
            let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
            if let popover = sheet.popoverPresentationController {
                popover.sourceView = presenter.view
                popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: 60, width: 0, height: 0)
            }
            presenter.present(sheet, animated: true)
        }
        shareTask = task
        return task
    }

    func cancelShare() {
        shareTask?.cancel()
    }

    func save() {
        saver.save(image) { [weak self] error in
            if let error {
                self?.show(notice: AppLocalized("Couldn't save: \(error.localizedDescription)"))
            } else {
                self?.show(notice: AppLocalized("Added to Photos"))
            }
        }
    }
}

enum ChatScreenshotFiles {
    private static let prefix = "screenshot_"
    private static let maximumAge: TimeInterval = 24 * 60 * 60

    /// Share files stay in place after the share ends, because a consumer on Mac reads them once
    /// the popover has closed. They are swept here instead, on the next share.
    static func sweepShareFiles(in directory: URL, now: Date) {
        let files = FileManager.default
        let contents = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in contents where file.lastPathComponent.hasPrefix(prefix) {
            guard let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
                  now.timeIntervalSince(modified) > maximumAge else { continue }
            try? files.removeItem(at: file)
        }
    }

    /// Runs off the main thread: PNG encoding a long turn takes too long there.
    static func writeShareFile(_ image: UIImage, in directory: URL, now: Date) -> URL? {
        sweepShareFiles(in: directory, now: now)
        let file = directory.appendingPathComponent("\(prefix)\(UUID().uuidString).png")
        guard let png = image.pngData(), (try? png.write(to: file, options: .atomic)) != nil else { return nil }
        return ShareURLPreparation.prepare(file) ?? file
    }

    /// The controller on top of this window's presentation stack.
    @MainActor
    static func topController(in window: UIWindow?) -> UIViewController? {
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// Saves to the photo library one image at a time. Results arrive in the order of the requests.
@MainActor
final class PhotoSaveQueue {
    typealias Finish = @MainActor @Sendable (Error?) -> Void
    typealias Write = @MainActor (UIImage, @escaping Finish) -> Void

    static let shared = PhotoSaveQueue(write: PhotoAlbumWrite.start)

    private let write: Write
    private var waiting: [(image: UIImage, finish: Finish)] = []
    private var isWriting = false

    init(write: @escaping Write) {
        self.write = write
    }

    func save(_ image: UIImage, finish: @escaping Finish) {
        waiting.append((image, finish))
        writeNext()
    }

    private func writeNext() {
        guard !isWriting, !waiting.isEmpty else { return }
        isWriting = true
        let next = waiting.removeFirst()
        write(next.image) { [weak self] error in
            next.finish(error)
            self?.isWriting = false
            self?.writeNext()
        }
    }
}

/// The target of one `UIImageWriteToSavedPhotosAlbum` call. It keeps itself alive until UIKit calls
/// back, because the call does not document that it retains its target.
private final class PhotoAlbumWrite: NSObject, @unchecked Sendable {
    private let finish: PhotoSaveQueue.Finish
    private var keepAlive: PhotoAlbumWrite?

    private init(finish: @escaping PhotoSaveQueue.Finish) {
        self.finish = finish
    }

    @MainActor
    static func start(_ image: UIImage, finish: @escaping PhotoSaveQueue.Finish) {
        let call = PhotoAlbumWrite(finish: finish)
        call.keepAlive = call
        UIImageWriteToSavedPhotosAlbum(image, call, #selector(image(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func image(_ image: UIImage, didFinishSavingWithError error: NSError?, contextInfo: UnsafeMutableRawPointer?) {
        let failure: Error? = error
        DispatchQueue.main.async { [self] in
            finish(failure)
            keepAlive = nil
        }
    }
}
