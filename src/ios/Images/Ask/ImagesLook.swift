import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The photo as Ask Senko sees it: a small JPEG of what the canvas shows, and measurements of the same pixels for a model
/// that can't take pictures. Android twin: images/ask/ImagesLook.kt; both measure as src/shared/images/look-cases.json.
struct ImagesLook: Sendable {
    let jpeg: Data
    let measurements: [String: ImagesJSON]

    /// The picture's long side: enough to judge light, color and content without spending the chat's window on it.
    static let maxEdge = 1024
    /// Pixels below this alpha count as transparent.
    static let opaque: UInt8 = 250

    static func render(_ snapshot: ImagesSnapshot) async -> ImagesLook? {
        let (rgba, width, height) = (snapshot.rgba, snapshot.width, snapshot.height)
        return await Task.detached(priority: .userInitiated) { render(rgba: rgba, width: width, height: height) }.value
    }

    static func render(rgba: Data, width: Int, height: Int) -> ImagesLook? {
        guard let image = ImagesRaster.cgImage(bytes: rgba, width: width, height: height) else { return nil }
        let scale = min(1, Double(maxEdge) / Double(max(width, height)))
        let w = max(1, Int((Double(width) * scale).rounded())), h = max(1, Int((Double(height) * scale).rounded()))
        let frame = CGRect(x: 0, y: 0, width: w, height: h)
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = context.data else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: frame)
        let measured = measure(UnsafeRawBufferPointer(start: data, count: w * h * 4))
        // JPEG has no transparency: white behind it, as paper.
        context.setBlendMode(.destinationOver)
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(frame)
        let out = NSMutableData()
        guard let flat = context.makeImage(),
              let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, flat, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return ImagesLook(jpeg: out as Data, measurements: measured.mapValues { .number(Double($0)) })
    }

    /// Brightness, contrast (the 5th to the 95th percentile), saturation, clipping, the average color, warmth and tint of
    /// RGBA pixels.
    static func measure(_ pixels: UnsafeRawBufferPointer) -> [String: Int] {
        let total = pixels.count / 4
        guard total > 0 else { return [:] }
        var histogram = [Int](repeating: 0, count: 256)
        var count = 0, light = 0, red = 0, green = 0, blue = 0
        var saturation = 0.0
        for index in 0..<total {
            let at = index * 4
            guard pixels[at + 3] >= opaque else { continue }
            let r = Int(pixels[at]), g = Int(pixels[at + 1]), b = Int(pixels[at + 2])
            let level = (2126 * r + 7152 * g + 722 * b) / 10_000
            histogram[level] += 1
            count += 1
            light += level
            red += r
            green += g
            blue += b
            let top = max(r, g, b)
            if top > 0 { saturation += Double((top - min(r, g, b)) * 100) / Double(top) }
        }
        var out = ["transparent": rounded(Double((total - count) * 100) / Double(total))]
        guard count > 0 else { return out }
        func percentile(_ share: Int) -> Int {
            let need = max(1, (count * share + 99) / 100)
            var seen = 0
            for level in 0..<256 {
                seen += histogram[level]
                if seen >= need { return level }
            }
            return 255
        }
        let n = Double(count), r = Double(red) / n, g = Double(green) / n, b = Double(blue) / n
        out["brightness"] = rounded(Double(light) / n * 100 / 255)
        out["contrast"] = rounded(Double((percentile(95) - percentile(5)) * 100) / 255)
        out["saturation"] = rounded(saturation / n)
        out["black"] = rounded(Double(histogram[0..<5].reduce(0, +) * 100) / n)
        out["white"] = rounded(Double(histogram[251...].reduce(0, +) * 100) / n)
        out["red"] = rounded(r)
        out["green"] = rounded(g)
        out["blue"] = rounded(b)
        out["warmth"] = rounded(r - b)
        out["tint"] = rounded(g - (r + b) / 2)
        return out
    }

    /// Halves round up, below zero too, as Kotlin's roundToInt.
    private static func rounded(_ value: Double) -> Int { Int((value + 0.5).rounded(.down)) }
}
