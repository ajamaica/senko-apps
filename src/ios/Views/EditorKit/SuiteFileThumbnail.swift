import SwiftUI
import QuickLookThumbnailing
import PDFKit

/// Local previews only. The revision key prevents a renamed/edited file reusing stale artwork.
@MainActor
private enum SuitePreviewCache {
    static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()
    private static let gate = SuitePreviewGate()

    static func image(url: URL, key: String, deckID: UUID?) async -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = images.object(forKey: key as NSString) { return cached }
        return try? await gate.run {
            // Another row may have filled the cache while this one waited.
            if let cached = images.object(forKey: key as NSString) { return cached }
            var image: UIImage?
            if let deckID {
                try Task.checkCancellation()
                image = (try? await DeckWorker.shared.agentThumbnail(deckID)).flatMap(UIImage.init(data:))
            } else {
                do { image = try await nativePreview(url: url) }
                catch is CancellationError { throw CancellationError() }
                catch { image = nil }
                try Task.checkCancellation()
                if image == nil {
                    let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 160, height: 160), scale: 2, representationTypes: .thumbnail)
                    image = await withCheckedContinuation { continuation in
                        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { result, _ in
                            continuation.resume(returning: result?.uiImage)
                        }
                    }
                }
            }
            try Task.checkCancellation()
            if let image { images.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4)) }
            return image
        }
    }
    /// Separate read-only sessions never replace the document open in an editor.
    /// Cancellation between every engine call prevents offscreen rows queuing more work.
    private static func nativePreview(url: URL) async throws -> UIImage? {
        try Task.checkCancellation()
        guard let bytes = await Task.detached(priority: .utility, operation: { () -> Data? in
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                  size > 0, size <= 32 << 20 else { return nil }
            return try? Data(contentsOf: url)
        }).value else { return nil }
        try Task.checkCancellation()
        if ["xlsx", "xlsm", "csv", "tsv"].contains(url.pathExtension.lowercased()) {
            let pdf = try await SuitePreviewWork.withSession(
                open: { try await SheetsEngine(name: url.lastPathComponent, file: bytes) },
                close: { try await $0.close() }
            ) { engine in
                // In-memory export only; never writes back to the workbook.
                try await engine.save(as: #"{"format":"pdf","sheet":0,"range":"A1:H18","fit":"page"}"#).bytes
            }
            try Task.checkCancellation()
            return await Task.detached(priority: .utility) {
                PDFDocument(data: pdf)?.page(at: 0)?.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox)
            }.value
        }
        if url.pathExtension.lowercased() == "docx" {
            let raster = try await SuitePreviewWork.withSession(
                open: { try await DocsEngine(name: url.lastPathComponent, file: bytes) },
                close: { try await $0.close() }
            ) { engine in
                let page = try await engine.page(0).json() as? [String: Any]
                try Task.checkCancellation()
                let width = page?["width"] as? Double ?? 612
                let height = page?["height"] as? Double ?? 792
                return try await engine.raster(page: 0, x: 0, y: 0, width: width, height: height, scale: min(240 / width, 320 / height))
            }
            try Task.checkCancellation()
            guard let provider = CGDataProvider(data: raster.pixels as CFData),
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let image = CGImage(width: raster.width, height: raster.height, bitsPerComponent: 8,
                    bitsPerPixel: 32, bytesPerRow: raster.width * 4, space: space,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
            return UIImage(cgImage: image)
        }
        return nil
    }

}

extension UIImage {
    /// True when the image is one flat, light color (an empty page or slide).
    var isBlankPage: Bool {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let cgImage, let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8,
                                                   bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
        var low = 255, high = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let luma = (Int(pixels[index]) * 299 + Int(pixels[index + 1]) * 587 + Int(pixels[index + 2]) * 114) / 1000
            low = min(low, luma); high = max(high, luma)
        }
        return low > 225 && high - low < 12
    }
}

struct SuiteFileThumbnail: View {
    let url: URL
    let modified: Date
    let symbol: String
    var deckID: UUID? = nil
    @State private var image: UIImage?
    private var key: String { "\(url.path)|\(modified.timeIntervalSince1970)" }
    var body: some View {
        SuiteThumbnail {
            Group {
                // The page keeps its own colors; a hairline frame and inset keep a blank white page
                // from reading as a bright block on the dark surface.
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: SenkoRadius.xs))
                        .overlay(RoundedRectangle(cornerRadius: SenkoRadius.xs).strokeBorder(SenkoColor.line, lineWidth: SenkoBorder.hairline))
                        .padding(7)
                }
                else { Image(systemName: symbol).senkoIcon(SenkoIconSize.large).foregroundStyle(SenkoColor.ink) }
            }
        }
        .task(id: key) {
            image = nil
            let next = await SuitePreviewCache.image(url: url, key: key, deckID: deckID)
            guard !Task.isCancelled else { return }
            // A page with nothing on it carries no information and glares on the dark surface;
            // it shows the document type instead. Pages with content keep their own colors.
            image = next.flatMap { $0.isBlankPage ? nil : $0 }
        }
    }
}
