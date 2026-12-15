import Foundation
import CoreGraphics

// Host tests use text/tool fixtures. UIKit image conversion is covered by the
// native target, not this shim: data cannot be decoded into a host UIImage.
public class UIImage {
    public var size: CGSize { .zero }
    public var cgImage: CGImage? { nil }
    public var scale: CGFloat { 1 }
    public init() {}
    public init?(data: Data) { return nil }
    public func jpegData(compressionQuality: CGFloat) -> Data? { nil }
    public func draw(in rect: CGRect) {}
}
public class UIGraphicsImageRendererFormat {
    public var scale: CGFloat = 1
    public init() {}
}
public class UIGraphicsImageRendererContext {}
public class UIGraphicsImageRenderer {
    public init(size: CGSize, format: UIGraphicsImageRendererFormat) {}
    public func image(actions: (UIGraphicsImageRendererContext) -> Void) -> UIImage { UIImage() }
}
