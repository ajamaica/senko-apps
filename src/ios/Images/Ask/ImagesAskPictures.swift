import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Where `senko_picture` gets its pictures (plan 2026-10-19 P4 Task 4): the managed `senko-image` model, or a fake in tests.
/// `generate` makes a new picture (`/images/generations`); `edit` makes one from a reference (`/images/edits`, which has
/// no mask: the device masks the result). Android twin: images/ask/ImagesAskPictures.kt.
protocol ImagesPictureGenerator: Sendable {
    /// PNG, JPEG or WebP bytes showing `prompt`. Cancelling the calling task cancels the request.
    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data
    /// PNG, JPEG or WebP bytes: `reference` (a PNG at `size`) changed as `prompt` asks.
    @MainActor
    func edit(prompt: String, reference: Data, size: String, quality: String) async throws -> Data
}

/// The managed `senko-image` path, as ManagedSlidesImageGenerator: the Senko account's image entry (the same pick),
/// LLMProviderFactory.makeManagedProvider and OpenAIProvider.generateImage / editImage, which go through
/// SenkoManagedMedia.request with its consent, account and billing rules. One call per picture: nothing here retries, so
/// a picture is never asked for (or billed) twice.
struct ManagedImagesPictureGenerator: ImagesPictureGenerator {
    /// The managed image model's entry; nil without a Senko account image model.
    var entry: @MainActor @Sendable () -> ModelEntry? = { ManagedSlidesImageGenerator.managedEntry() }
    /// The requests themselves (tests replace them; they never run in tests).
    var generateRequest: @MainActor @Sendable (_ model: LLMModel, _ prompt: String, _ size: String, _ quality: String) async throws -> LLMResponse = {
        model, prompt, size, quality in
        try await LLMProviderFactory.makeManagedProvider(model: model).generateImage(prompt: prompt, n: 1, size: size, quality: quality)
    }
    var editRequest: @MainActor @Sendable (_ model: LLMModel, _ prompt: String, _ reference: Data, _ size: String, _ quality: String) async throws -> LLMResponse = {
        model, prompt, reference, size, quality in
        try await LLMProviderFactory.makeManagedProvider(model: model).editImage(
            prompt: prompt, images: [LLMMessage.ImageAttachment(mimeType: "image/png", data: reference)], n: 1, size: size, quality: quality)
    }

    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data {
        guard let entry = entry() else { throw SlidesAskImageError.unavailable }
        return try Self.picture(try await Self.mapped { try await generateRequest(entry.model, prompt, size, quality) })
    }

    @MainActor
    func edit(prompt: String, reference: Data, size: String, quality: String) async throws -> Data {
        guard let entry = entry() else { throw SlidesAskImageError.unavailable }
        return try Self.picture(try await Self.mapped { try await editRequest(entry.model, prompt, reference, size, quality) })
    }

    /// A build without Senko access (SenkoManagedMedia.request: no base URL) has no picture to offer.
    @MainActor
    private static func mapped(_ request: () async throws -> LLMResponse) async throws -> LLMResponse {
        do { return try await request() } catch SenkoAccountError.unavailable { throw SlidesAskImageError.unavailable }
    }

    private static func picture(_ response: LLMResponse) throws -> Data {
        guard let picture = response.mediaAttachments.first(where: { $0.type == .image }), !picture.data.isEmpty else {
            throw SlidesAskImageError.empty
        }
        return picture.data
    }
}

// MARK: - Fill raster work

/// The pixel work of a selection fill (spec §4.6: no server mask): the reference cut from the composite, and the
/// returned picture cut back to the selection's rect. Pure functions off the main actor.
enum ImagesAskRaster {
    /// The largest reference the managed edit takes (8 MB).
    static let referenceBytes = 8 * 1024 * 1024
    /// A picture or composite that couldn't be decoded or drawn (the text is said to the model, in imageFailed).
    static var unreadable: Error { PhotoCraftSession.BridgeError(code: 1, message: "the picture couldn't be read") } // l10n-ok: said to the model

    /// `"1536x1024"` → (1536, 1024); nil for anything else.
    static func dimensions(_ size: String) -> (Int, Int)? {
        let parts = size.split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else { return nil }
        return (parts[0], parts[1])
    }

    /// The reference for `plan`: the canvas crop `plan.rect` with `plan.pad` transparent pixels around it, scaled to
    /// `plan.size` (at most 1536 on its long side). `composite` is the image's PNG at canvas size.
    static func reference(composite: Data, plan: ImagesAsk.FillPlan) throws -> Data {
        guard let (width, height) = dimensions(plan.size),
              let source = CGImageSourceCreateWithData(composite as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw unreadable }
        let paddedWidth = Double(plan.rect[2] + plan.pad[0] + plan.pad[2]), paddedHeight = Double(plan.rect[3] + plan.pad[1] + plan.pad[3])
        let sx = Double(width) / paddedWidth, sy = Double(height) / paddedHeight
        // Canvas point (rect.x - pad.left, rect.y - pad.top) lands on the reference's top-left corner.
        let originX = Double(plan.rect[0] - plan.pad[0]), originY = Double(plan.rect[1] - plan.pad[1])
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw unreadable
        }
        context.interpolationQuality = .high
        // Core Graphics is y-up: the canvas's top edge goes to the context's top.
        let drawn = CGRect(x: -originX * sx, y: Double(height) - (Double(image.height) - originY) * sy,
                           width: Double(image.width) * sx, height: Double(image.height) * sy)
        context.clip(to: CGRect(x: Double(plan.pad[0]) * sx, y: Double(plan.pad[3]) * sy,
                                width: Double(plan.rect[2]) * sx, height: Double(plan.rect[3]) * sy))
        context.draw(image, in: drawn)
        guard let reference = context.makeImage() else { throw unreadable }
        // At most 1536×1024 RGBA: always well under the service's 8 MB as PNG (which keeps the transparent pad).
        return try encode(reference, type: .png)
    }

    /// The part of `picture` (made from a reference padded by `plan.pad`) that covers `plan.rect`, as a PNG at the
    /// picture's own resolution: the padding is cut off, and nothing is stretched.
    static func unpad(_ picture: Data, plan: ImagesAsk.FillPlan) throws -> Data {
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw unreadable }
        if plan.pad.allSatisfy({ $0 == 0 }) { return try encode(image, type: .png) }
        let paddedWidth = Double(plan.rect[2] + plan.pad[0] + plan.pad[2]), paddedHeight = Double(plan.rect[3] + plan.pad[1] + plan.pad[3])
        let sx = Double(image.width) / paddedWidth, sy = Double(image.height) / paddedHeight
        let crop = CGRect(x: (Double(plan.pad[0]) * sx).rounded(), y: (Double(plan.pad[1]) * sy).rounded(),
                          width: max(1, (Double(plan.rect[2]) * sx).rounded()), height: max(1, (Double(plan.rect[3]) * sy).rounded()))
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !crop.isEmpty, let cut = image.cropping(to: crop) else { throw unreadable }
        return try encode(cut, type: .png)
    }

    /// The file extension the engine's import reads `bytes` as: jpg, webp or png.
    static func fileExtension(_ bytes: Data) -> String {
        bytes.starts(with: [0xFF, 0xD8, 0xFF]) ? "jpg" : bytes.dropFirst(8).prefix(4).elementsEqual(Array("WEBP".utf8)) ? "webp" : "png"
    }

    /// Width and height of an encoded picture.
    static func size(_ bytes: Data) -> (Int, Int)? {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    private static func encode(_ image: CGImage, type: UTType) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { throw unreadable }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw unreadable }
        return data as Data
    }
}

#if DEBUG
/// What a ScriptedImagesPictureGenerator was asked for: `reference` is nil for a new picture.
@MainActor
final class ImagesPictureRequests: @unchecked Sendable {
    struct Request { let prompt: String; let size: String; let quality: String; let reference: Data? }
    private(set) var all: [Request] = []
    func append(_ request: Request) { all.append(request) }
}

/// A fake `senko_picture` for tests and `-imagesAskFake`: a solid ember PNG of the requested size after `delay`;
/// `failure` throws that message instead, and `consentDeclined` throws AIDataSharingError.permissionRequired.
struct ScriptedImagesPictureGenerator: ImagesPictureGenerator, @unchecked Sendable {
    var delay: Duration = .milliseconds(30)
    var failure: String?
    var consentDeclined = false
    var requests: ImagesPictureRequests?

    @MainActor
    func generate(prompt: String, size: String, quality: String) async throws -> Data {
        try await answer(.init(prompt: prompt, size: size, quality: quality, reference: nil))
    }

    @MainActor
    func edit(prompt: String, reference: Data, size: String, quality: String) async throws -> Data {
        try await answer(.init(prompt: prompt, size: size, quality: quality, reference: reference))
    }

    @MainActor
    private func answer(_ request: ImagesPictureRequests.Request) async throws -> Data {
        requests?.append(request)
        if consentDeclined { throw AIDataSharingError.permissionRequired }
        try await Task.sleep(for: delay)
        if let failure { throw PhotoCraftSession.BridgeError(code: 1, message: failure) }
        let (width, height) = ImagesAskRaster.dimensions(request.size) ?? (1024, 1024)
        return ScriptedSlidesImageGenerator.png(width: width, height: height)
    }

    /// The UI tests' and screenshots' picture.
    static let uiTest = ScriptedImagesPictureGenerator(delay: .milliseconds(400))
}
#endif
