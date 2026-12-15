import UIKit

/// An attachment that can produce its inline view. The chat text view hosts every
/// attachment through this protocol, so a new attachment type only has to conform —
/// it cannot be silently left without a view.
protocol AttachmentViewProviding: NSTextAttachment {
    @MainActor func makeView(width: CGFloat) -> UIView
}

extension CodeBlockAttachment: AttachmentViewProviding {}
extension TableAttachment: AttachmentViewProviding {}
extension ThematicBreakAttachment: AttachmentViewProviding {}
extension MathAttachment: AttachmentViewProviding {}
extension ImageAttachment: AttachmentViewProviding {}
extension VideoAttachment: AttachmentViewProviding {}
extension AudioAttachment: AttachmentViewProviding {}
extension HostedCardAttachment: AttachmentViewProviding {}
