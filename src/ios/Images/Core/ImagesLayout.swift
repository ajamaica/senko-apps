import CoreGraphics
import Foundation

/// How the Photos editor arranges itself: the phone's canvas over a tool strip, the Photoshop-style wide layout (tool
/// column, canvas, Properties | History over Layers), or a half-open fold's canvas above the crease.
enum ImagesLayoutMode: String, Sendable, Equatable { case compact, wide, tabletop }

/// The arrangement rule, a pure function of the editor's area so a fold, unfold or rotation never changes what is
/// being edited. Pinned by src/shared/images/ui/layout-cases.json (Android's twin reads the same file).
enum ImagesLayout {
    static let wideMinWidth: CGFloat = 700
    static let wideMinHeight: CGFloat = 480
    /// A crease must leave this much above it (the canvas) and below it (the panel and tool strip); WindowMetrics'
    /// `tabletopCrease` applies the same thresholds.
    static let tabletopMinAbove: CGFloat = 160
    static let tabletopMinBelow: CGFloat = 140

    /// `crease`: the y of a half-open fold's crease from the area's top, nil when the device lies flat (or has none).
    /// `minWidth`: the wide threshold, overridable only by the UI tests' debug setting (`debugWideMinWidth`).
    static func mode(width: CGFloat, height: CGFloat, accessibility: Bool, crease: CGFloat?,
                     minWidth: CGFloat = wideMinWidth) -> ImagesLayoutMode {
        if let crease, crease >= tabletopMinAbove, height - crease >= tabletopMinBelow { return .tabletop }
        if !accessibility, width >= minWidth, height >= wideMinHeight { return .wide }
        return .compact
    }
}

extension ImagesLayout {
    /// Debug builds only: `-imagesDebugWideMinWidth <points>` raises the wide threshold so a UI test can turn an iPad
    /// between compact (portrait, narrower than it) and wide (landscape) — a real layout switch mid-edit.
    static var debugWideMinWidth: CGFloat {
        #if DEBUG
        let value = UserDefaults.standard.double(forKey: "imagesDebugWideMinWidth")
        return value > 0 ? CGFloat(value) : wideMinWidth
        #else
        return wideMinWidth
        #endif
    }
}

extension ImagesLayout {
    /// The crease across the editor's area (y from its top), from the hinge posture and where the area sits in its
    /// window: `WindowMetrics.tabletopCrease` (half-open, inner display in landscape). nil when there is none.
    /// Debug builds only: `-imagesDebugTabletopAnyWindow YES` with `-debug.hingePosture partiallyOpen` takes the
    /// window's midline on any display, so a UI test can lay out tabletop on the Duo simulator, which boots folded
    /// (only DeviceHub can unfold or turn its inner display).
    static func crease(posture: HingePosture, windowSize: CGSize, frameInWindow frame: CGRect) -> CGFloat? {
        if let crease = WindowMetrics.tabletopCrease(posture: posture, windowSize: windowSize, frameInWindow: frame) {
            return crease
        }
        #if DEBUG
        if posture == .partiallyOpen, frame.height > 0, UserDefaults.standard.bool(forKey: "imagesDebugTabletopAnyWindow") {
            return windowSize.height / 2 - frame.minY
        }
        #endif
        return nil
    }
}
