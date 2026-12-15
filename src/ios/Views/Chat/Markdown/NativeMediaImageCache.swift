import ImageIO
import UIKit

/// Image objects are transient; source dimensions survive a new app process.
final class NativeMediaImageCache {
    static let shared = NativeMediaImageCache()

    private let pictures = NSCache<NSString, UIImage>()
    private let metadataLock = NSLock()
    private var failures: [String: CFAbsoluteTime] = [:]
    private var dimensions: [String: CGSize] = [:]
    private let persistenceKey = "SenkoImageSizes_v1"

    private init() {
        pictures.countLimit = 50 // decoded bitmaps are large; don't wait for memory pressure
        guard let encoded = UserDefaults.standard.object(forKey: persistenceKey) as? [String: String] else { return }
        // An inline picture saved by an older build is left behind: its key is the picture itself.
        for (source, pair) in encoded where !Self.isInlinePicture(source) {
            let fields = pair.components(separatedBy: "x")
            guard fields.count == 2,
                  let width = Double(fields[0]), let height = Double(fields[1]) else { continue }
            dimensions[source] = CGSize(width: width, height: height)
        }
    }

    func image(for key: String) -> UIImage? {
        pictures.object(forKey: key as NSString)
    }

    func set(_ image: UIImage, for key: String) {
        pictures.setObject(image, forKey: key as NSString)
    }

    func isRecentlyFailed(_ src: String) -> Bool {
        metadataLock.lock()
        defer { metadataLock.unlock() }
        guard let recorded = failures[src] else { return false }
        if CFAbsoluteTimeGetCurrent() - recorded <= 60 { return true }
        failures.removeValue(forKey: src)
        return false
    }

    func recordFailure(_ src: String) {
        metadataLock.lock()
        defer { metadataLock.unlock() }
        failures[src] = CFAbsoluteTimeGetCurrent()
    }

    func clearFailure(_ src: String) {
        metadataLock.lock()
        defer { metadataLock.unlock() }
        failures.removeValue(forKey: src)
    }

    func size(forSource src: String) -> CGSize? {
        metadataLock.lock()
        defer { metadataLock.unlock() }
        return dimensions[src]
    }

    func recordSize(_ size: CGSize, forSource src: String) {
        metadataLock.lock()
        // Every image load reports its size; a known one must not rewrite the whole map.
        guard dimensions[src] != size else {
            metadataLock.unlock()
            return
        }
        dimensions[src] = size
        let snapshot = dimensions
        // Layout reads sizes on the main thread, so the preferences write happens after unlocking.
        metadataLock.unlock()
        // A `data:` link's size is kept for this launch only: the link is the picture's bytes, which do not
        // belong in the preferences file, where they would outlive the chat.
        let encoded = snapshot.filter { !Self.isInlinePicture($0.key) }.mapValues { value in
            String(Double(value.width)) + "x" + String(Double(value.height))
        }
        UserDefaults.standard.set(encoded, forKey: persistenceKey)
    }

    static func isInlinePicture(_ source: String) -> Bool {
        source.prefix(5).lowercased() == "data:"
    }
}

func downsampleImageData(_ data: Data, maxPixelSize: CGFloat = 2048) -> UIImage? {
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
    ]
    guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
        // A readable image that ImageIO cannot thumbnail still shows through UIKit's decoder.
        return UIImage(data: data)
    }
    return UIImage(cgImage: thumbnail)
}

func displayTargetPixels(for data: Data, screenScale: CGFloat) -> CGFloat {
    guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = properties[kCGImagePropertyPixelWidth] as? NSNumber,
          let height = properties[kCGImagePropertyPixelHeight] as? NSNumber,
          width.doubleValue > 0, height.doubleValue > 0 else { return 2048 }
    let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    let aspect = (5...8).contains(orientation)
        ? width.doubleValue / height.doubleValue
        : height.doubleValue / width.doubleValue
    let target = 400 * max(1, screenScale) * max(1, CGFloat(aspect))
    return min(2048, target)
}
