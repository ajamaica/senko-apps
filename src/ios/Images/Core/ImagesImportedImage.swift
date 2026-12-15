import Foundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import Darwin

/// Own the selected image's bytes before handing them to the editing engine.
struct ImagesImportedImage: Sendable {
    let bytes: Data
    let name: String
    private static let maximumBytes = 128 * 1024 * 1024

    static func loadPhoto(_ item: PhotosPickerItem) async throws -> Self {
        // Photos can vend image data without offering a file representation.
        guard let bytes = try await item.loadTransferable(type: Data.self) else {
            throw PhotoCraftSession.BridgeError(code:1, message:"This photo could not be read.")
        }
        return try decodePhoto(bytes)
    }

    static func decodePhoto(_ bytes: Data) throws -> Self {
        guard bytes.count <= maximumBytes else { throw tooLarge }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let identifier = CGImageSourceGetType(source) as String?,
              let extensionName = UTType(identifier)?.preferredFilenameExtension else {
            throw PhotoCraftSession.BridgeError(code:1, message:"This photo could not be decoded.")
        }
        return try decode(bytes, name:"Photo.\(extensionName)")
    }

    /// Only for URLs granted by the native file picker. Agent input and saved
    /// projects continue to use ImagesStore's strict, component-by-component IO.
    static func readPickedFile(_ url: URL) throws -> Self {
        guard url.isFileURL else { throw ImagesFailure.invalidPath }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Self, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { available in
            result = Result {
                // Providers may use aliased parent directories or hard links.
                // Read the granted file itself, never walk its sandbox parents.
                let input = open(available.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard input >= 0 else { throw ImagesFailure.storage(String(cString: strerror(errno))) }
                defer { Darwin.close(input) }
                var info = stat()
                guard fstat(input, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0 else {
                    throw ImagesFailure.invalidPath
                }
                guard info.st_size <= maximumBytes else { throw tooLarge }
                var bytes = Data(count: Int(info.st_size))
                try bytes.withUnsafeMutableBytes { buffer in
                    var position = 0
                    while position < buffer.count {
                        let count = Darwin.read(input, buffer.baseAddress!.advanced(by: position), buffer.count - position)
                        if count < 0 && errno == EINTR { continue }
                        guard count > 0 else { throw ImagesFailure.corrupt }
                        position += count
                    }
                }
                return try decode(bytes, name:url.lastPathComponent)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw ImagesFailure.invalidPath }
        return try result.get()
    }

    private static var tooLarge: PhotoCraftSession.BridgeError {
        .init(code:1, message:"This photo is too large to import.")
    }
    /// PhotoCraft's working budget (workspace.rs MAX_PIXELS / MAX_DIMENSION).
    static let maximumPixels = 24_000_000
    static let maximumDimension = 16_384
    /// Flat photo formats that can be resampled without losing layers or RAW data.
    private static let resamplableTypes: Set<String> = [UTType.jpeg.identifier, UTType.png.identifier,
        UTType.heic.identifier, UTType.heif.identifier, "org.webmproject.webp"]

    /// The long edge that fits `width`×`height` inside the working budget, or
    /// nil when the image already fits.
    static func fittedLongEdge(width: Int, height: Int) -> Int? {
        let longEdge = max(width, height)
        guard width * height > maximumPixels || longEdge > maximumDimension else { return nil }
        let scale = min(1, (Double(maximumPixels) / Double(width * height)).squareRoot(),
                        Double(maximumDimension) / Double(longEdge))
        // ImageIO rounds the short edge; one pixel of slack keeps the product in budget.
        return max(1, Int((Double(longEdge) * scale).rounded(.down)) - 1)
    }

    static func decode(_ bytes: Data, name: String) throws -> Self {
        guard bytes.count <= maximumBytes else { throw tooLarge }
        guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { return Self(bytes:bytes, name:name) }
        let heic = type.contains("heic") || type.contains("heif")
        guard heic || resamplableTypes.contains(type) else { return Self(bytes:bytes, name:name) }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else {
            throw PhotoCraftSession.BridgeError(code:1, message:"This photo could not be decoded.")
        }
        // Camera photos often sit just above the budget (e.g. 6048×4046), so
        // scale them down to fit instead of refusing them. HEIC is always
        // re-encoded because the engine has no HEIC decoder.
        let fitted = fittedLongEdge(width:width, height:height)
        guard heic || fitted != nil else { return Self(bytes:bytes, name:name) }
        let options: [CFString:Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true, kCGImageSourceThumbnailMaxPixelSize:fitted ?? max(width,height)]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw PhotoCraftSession.BridgeError(code:1, message:"This photo could not be decoded.")
        }
        // Keep JPEG photos as high-quality JPEG; PNG for everything else keeps alpha.
        let jpeg = type == UTType.jpeg.identifier
        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result, (jpeg ? UTType.jpeg : UTType.png).identifier as CFString, 1, nil) else {
            throw PhotoCraftSession.BridgeError(code:1, message:"This photo could not be imported.")
        }
        CGImageDestinationAddImage(destination, image, jpeg ? [kCGImageDestinationLossyCompressionQuality:0.95] as CFDictionary : nil)
        guard CGImageDestinationFinalize(destination), result.length <= maximumBytes else {
            throw PhotoCraftSession.BridgeError(code:1, message:"This photo is too large to import.")
        }
        return Self(bytes:result as Data, name:(name as NSString).deletingPathExtension + (jpeg ? ".jpg" : ".png"))
    }
}
