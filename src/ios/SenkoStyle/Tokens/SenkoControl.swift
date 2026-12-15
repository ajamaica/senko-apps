import CoreGraphics

/// Senko Style 1.0 control metrics.
enum SenkoControl {
    enum Action {
        static let height: CGFloat = 48
        static let compactHeight: CGFloat = 40
        static let paddingHorizontal: CGFloat = 20
        /// Above and below a label that wraps, inside the capsule.
        static let paddingVertical: CGFloat = SenkoSpace.s8
        static let border: CGFloat = 1
    }
    enum Circle {
        static let diameter: CGFloat = 40
        static let glyph: CGFloat = 18
    }
    enum Field {
        static let height: CGFloat = 48
        static let radius: CGFloat = 12
        static let paddingHorizontal: CGFloat = 14
        static let borderWidth: CGFloat = 1
        static let borderWidthFocused: CGFloat = 2
        static let labelGap: CGFloat = 8
    }
    enum ModeControl {
        static let height: CGFloat = 58
        static let radius: CGFloat = 24
        static let pillRadius: CGFloat = 18
    }
    enum Slider {
        static let touchHeight: CGFloat = 48
        static let drawnTrack: CGFloat = 4
    }
    enum Spinner {
        static let regular: CGFloat = 20
        static let small: CGFloat = 16
        static let stroke: CGFloat = 2
    }
    static let hitArea: CGFloat = 48
    static let progressBarHeight: CGFloat = 4
    /// iOS value; Android's settings row is 60.
    static let settingsRowHeight: CGFloat = 48
}
