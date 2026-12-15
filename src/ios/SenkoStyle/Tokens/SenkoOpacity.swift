import Foundation

/// Senko Style 1.0 opacities (`opacity` in `src/shared/style/tokens.json`).
enum SenkoOpacity {
    /// A disabled control or row.
    static let disabled: Double = 0.4
    /// A pressed filled control.
    static let pressed: Double = 0.85
    /// A badge's tone fill behind its tone-coloured text.
    static let toneFill: Double = 0.15
    /// The ember tint behind a banner.
    static let bannerTint: Double = 0.08
}
