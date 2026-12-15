import UIKit

/// JPEG re-encoding for images headed to a provider.
enum ImageReencoder {
    /// The ladder tried when an image is over its byte budget, gentlest
    /// first. Every step starts from the original bytes so artefacts don't stack.
    static let ladder: [(maxEdge: CGFloat, quality: CGFloat)] = [
        (2000, 0.80), (1600, 0.75), (1280, 0.70), (1024, 0.65), (800, 0.55), (640, 0.45),
    ]

    /// The first step that fits `limit`, else the smallest result. Bytes
    /// already under the limit come back untouched (`didCompress` false).
    static func underBudget(_ data: Data, limit: Int) -> (data: Data, didCompress: Bool) {
        guard data.count > limit else { return (data, false) }
        var smallest = data
        for step in ladder {
            guard let encoded = jpeg(data, maxEdge: step.maxEdge, quality: step.quality) else { continue }
            if encoded.count <= limit { return (encoded, true) }
            if encoded.count < smallest.count { smallest = encoded }
        }
        return (smallest, true)
    }

    /// Always re-encodes, scaling down (never up) so the long edge is at most `maxEdge` pixels.
    static func jpeg(_ data: Data, maxEdge: CGFloat, quality: CGFloat) -> Data? {
        guard let image = UIImage(data: data), let pixels = image.cgImage else { return nil }
        let size = CGSize(width: pixels.width, height: pixels.height)
        return render(image, at: fitted(size, maxEdge: maxEdge) ?? size).jpegData(compressionQuality: quality)
    }

    /// A JPEG at 0.85 when the long edge is over `maxEdge`; nil when it is already within it.
    static func shrunk(_ data: Data, maxEdge: CGFloat) -> Data? {
        guard let image = UIImage(data: data), image.cgImage != nil,
              let target = fitted(pointPixels(image), maxEdge: maxEdge) else { return nil }
        return render(image, at: target).jpegData(compressionQuality: 0.85)
    }

    /// A camera capture as JPEG: full-resolution captures saved as PNG ran to
    /// 15–25 MB, so the long edge is capped (to whole pixels) before encoding.
    static func camera(_ image: UIImage, maxEdge: CGFloat, quality: CGFloat) -> Data? {
        guard image.cgImage != nil, let target = fitted(pointPixels(image), maxEdge: maxEdge) else {
            return image.jpegData(compressionQuality: quality)
        }
        let rounded = CGSize(width: target.width.rounded(), height: target.height.rounded())
        return render(image, at: rounded).jpegData(compressionQuality: quality)
    }

    /// The size scaled to `maxEdge` on its long side; nil when it already fits.
    private static func fitted(_ size: CGSize, maxEdge: CGFloat) -> CGSize? {
        let longest = max(size.width, size.height)
        guard longest > maxEdge else { return nil }
        let scale = maxEdge / longest
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private static func pointPixels(_ image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    private static func render(_ image: UIImage, at size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
