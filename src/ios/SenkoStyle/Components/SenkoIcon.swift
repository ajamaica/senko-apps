import SwiftUI

extension Image {
    /// A glyph at a fixed `SenkoIconSize` token (12, 16, 18, 24, 32, 48; the Duo rail 20), drawn at exactly that point
    /// size. Glyphs do not grow with Dynamic Type; the text beside them does. A wide symbol keeps its own width.
    func senkoIcon(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        font(.system(size: size, weight: weight))
    }
}
