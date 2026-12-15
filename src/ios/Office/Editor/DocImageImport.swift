import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Turns picked bytes into what a document stores (plan "Formats"): PNG or
/// JPEG only. A JPEG or PNG whose long edge is at most 4096 px and which is
/// upright (EXIF orientation 1) is kept as is; anything else is re-encoded as
/// JPEG at quality 0.85 with a long edge of at most 2048 px. Decoding goes through ImageIO thumbnails, so a large photo is
/// never decoded at full size. Runs off the main thread.
enum DocImageImport {
    struct Prepared: Sendable {
        var data: Data
        /// "png" or "jpeg".
        var ext: String
        /// The upright size in pixels, for OfficeChrome.pictureWidth.
        var pixelWidth: Int
        var pixelHeight: Int
    }

    static let keepLimit = 4096
    static let reencodeLimit = 2048
    static let quality: CGFloat = 0.85

    /// Nil when `data` isn't a picture ImageIO can read. `reencode` forces the
    /// JPEG path (a camera capture has no source format to keep).
    nonisolated static func prepare(_ data: Data, reencode: Bool = false) -> Prepared? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        let type = CGImageSourceGetType(source) as String?
        let ext: String? = switch type {
        case UTType.jpeg.identifier?: "jpeg"
        case UTType.png.identifier?: "png"
        default: nil
        }
        // A rotated or mirrored picture (EXIF orientation other than 1) is re-encoded
        // upright, so readers that ignore EXIF don't show it squashed or turned.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if !reencode, let ext, max(width, height) <= keepLimit, orientation == 1 {
            return Prepared(data: data, ext: ext, pixelWidth: width, pixelHeight: height)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(reencodeLimit, max(width, height)),
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let flat = flattened(thumbnail) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Prepared(data: out as Data, ext: "jpeg", pixelWidth: flat.width, pixelHeight: flat.height)
    }

    /// A camera capture: re-encoded as JPEG like any other non-file source.
    nonisolated static func prepare(photo: UIImage) -> Prepared? {
        guard let data = photo.jpegData(compressionQuality: 1) else { return nil }
        return prepare(data, reencode: true)
    }

    /// JPEG has no transparency: transparent areas become white, as on the page.
    nonisolated private static func flattened(_ image: CGImage) -> CGImage? {
        guard image.alphaInfo != .none, image.alphaInfo != .noneSkipLast, image.alphaInfo != .noneSkipFirst else { return image }
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // style: exception (Document and canvas content: a picture's transparent areas flattened to white, as on the page)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

}
