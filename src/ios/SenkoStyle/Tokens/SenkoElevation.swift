import CoreGraphics

/// Senko Style 1.0 elevation as a shadow radius, paired with `SenkoColor.shadow`.
enum SenkoElevation {
    static let raised: CGFloat = 3
    static let dialog: CGFloat = 6
    static let popup: CGFloat = 8
    static let menu: CGFloat = 12
    /// The menu's shadow is black at this alpha rather than `SenkoColor.shadow`.
    static let menuShadowAlpha: CGFloat = 0.35
}
