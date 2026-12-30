import CoreGraphics
import UIKit

/// How the workspace arranges itself: one mode at a time over the tool strip, or on wide the mode column, then Files | the
/// stage | Senko.
enum CodeLayoutMode: String, Sendable, Equatable {
    case phone, wide
}

/// A fold across the workspace's window (Android's FoldingFeature; on iOS derived from the hinge posture, `fold(posture:size:)`).
struct CodeFold: Equatable, Sendable {
    /// In the window's coordinates; a flexible display's fold has no width.
    var rect: CGRect
    var vertical: Bool
    var halfOpened: Bool
    /// The fold splits the display (two screens, or a full occlusion).
    var separating = false

    /// A fold the panes keep off: vertical, and half open (book) or splitting the display.
    var isBook: Bool { vertical && (halfOpened || separating) }
    /// A half-open horizontal fold: the workspace keeps the phone layout.
    var isTabletop: Bool { !vertical && halfOpened }
}

/// The widths of the wide panes. `senko` 0: the Senko column doesn't fit and Senko's panel fills the stage.
struct CodeColumns: Equatable, Sendable {
    var files: CGFloat
    var editor: CGFloat
    var senko: CGFloat
    /// Between Files and the editor, and between the editor and Senko: a divider (1) or a fold.
    var filesGap: CGFloat = CodeLayout.divider
    var senkoGap: CGFloat = CodeLayout.divider
    /// Whether each divider drags; never one at a fold.
    var filesDrags = true
    var senkoDrags = true

    var senkoInMiddle: Bool { senko == 0 }
}

/// The workspace's layout rule, a pure function of its window so a fold, an unfold, a rotation or the Duo's brief
/// background layout never changes what is open (that lives in `CodeWorkspaceModel`). Pinned by
/// src/shared/code/ui/layout-cases.json, which Android's twin (code/core/CodeLayout.kt) reads too.
enum CodeLayout {
    static let wideMinSide: CGFloat = 600
    /// Accessibility text sizes keep the phone layout below this width.
    static let accessibilityWideMinWidth: CGFloat = 900
    static let filesDefault: CGFloat = 260
    static let filesMin: CGFloat = 200
    static let filesMax: CGFloat = 360
    /// Files hidden in `columns`: the strip with Show files. The studio shell has none (`studioColumns`).
    static let rail: CGFloat = 56
    /// The studio shell's tool column, with the modes and Files.
    static let modeColumn: CGFloat = StudioShellMetrics.column
    static let senkoMin: CGFloat = 320
    static let editorMin: CGFloat = 360
    static let divider: CGFloat = 1
    /// A divider's touch target, centred on its line.
    static let dividerTarget: CGFloat = 44
    static let topBar: CGFloat = 56
    static let tabBar: CGFloat = 72

    /// Wide when the window is expanded (`WindowMetrics.isExpanded`: an iPad window at least `wideMinSide` wide, a phone
    /// window with both sides at least that, the unfolded Duo), except below `accessibilityWideMinWidth` with an
    /// accessibility text size.
    static func mode(width: CGFloat, height: CGFloat, idiom: UIUserInterfaceIdiom, accessibility: Bool) -> CodeLayoutMode {
        let expanded = WindowMetrics.isExpanded(windowSize: CGSize(width: width, height: height), idiom: idiom)
            && width >= wideMinSide
        guard expanded else { return .phone }
        if accessibility, width < accessibilityWideMinWidth { return .phone }
        return .wide
    }

    /// As above; a tabletop fold keeps the phone layout.
    static func mode(width: CGFloat, height: CGFloat, idiom: UIUserInterfaceIdiom, accessibility: Bool,
                     fold: CodeFold?) -> CodeLayoutMode {
        if let debug = debugWide { return debug }
        if fold?.isTabletop == true { return .phone }
        return mode(width: width, height: height, idiom: idiom, accessibility: accessibility)
    }

    /// The wide panes for a window `width` wide, with a strip in Files' place while it is hidden: Android's. `files` and
    /// `senko` are the dragged widths (nil: the defaults). When the editor would be under `editorMin`, Files gives way to
    /// `filesMin`, then Senko to `senkoMin`; only then does the Senko column go (Senko is in the middle) and Files takes
    /// its width back.
    static func columns(width: CGFloat, filesOpen: Bool, files: CGFloat? = nil, senko: CGFloat? = nil,
                        fold: CodeFold? = nil) -> CodeColumns {
        columns(width: width, filesOpen: filesOpen, files: files, senko: senko, fold: fold, strip: rail)
    }

    /// The panes in the studio shell, which give way as in `columns`. `width` is what is left beside the mode column, and
    /// `fold` is measured from there. Files hidden takes nothing, and has no divider. With Senko's column put away
    /// (`senkoOpen` false; `senko` is 0) Files gives way to the editor alone. After a book fold with Files hidden there is
    /// only Senko's page, so its width is there with or without Senko.
    static func studioColumns(width: CGFloat, filesOpen: Bool, files: CGFloat? = nil, senko: CGFloat? = nil,
                              fold: CodeFold? = nil, senkoOpen: Bool = true) -> CodeColumns {
        var columns = Self.columns(width: width, filesOpen: filesOpen, files: files, senko: senko, fold: fold, strip: 0)
        guard !senkoOpen, columns.senko > 0 else { return columns }
        let atFold = !columns.senkoDrags
        guard !atFold else { return columns }
        if columns.filesDrags {
            columns.files = min(clamp(files ?? filesDefault, filesMin, filesMax), max(filesMin, width - columns.filesGap - editorMin))
        }
        columns.senko = 0
        columns.senkoDrags = false
        columns.editor = width - columns.files - columns.filesGap
        return columns
    }

    private static func columns(width: CGFloat, filesOpen: Bool, files: CGFloat?, senko: CGFloat?, fold: CodeFold?,
                                strip: CGFloat) -> CodeColumns {
        let filesGap = filesOpen || strip > 0 ? divider : 0
        let savedFiles = clamp(files ?? filesDefault, filesMin, filesMax)
        let senkoWidth = clamp(senko ?? max(senkoMin, (width / 3).rounded(.down)), senkoMin, max(senkoMin, (width / 2).rounded(.down)))
        if let fold, fold.isBook, fold.rect.minX > 0, fold.rect.maxX < width {
            let gap = max(fold.rect.width, 1)
            if filesOpen {
                let after = width - fold.rect.minX - gap
                var editor = after - senkoWidth - divider
                var senko = senkoWidth
                if editor < editorMin { senko = 0; editor = after }
                return CodeColumns(files: fold.rect.minX, editor: editor, senko: senko, filesGap: gap, filesDrags: false)
            }
            return CodeColumns(files: strip, editor: fold.rect.minX - strip - filesGap, senko: width - fold.rect.minX - gap,
                               filesGap: filesGap, senkoGap: gap, filesDrags: false, senkoDrags: false)
        }
        let start = filesOpen ? savedFiles : strip
        var filesWidth = start
        var senkoWidthNow = senkoWidth
        var editor = width - filesWidth - senkoWidthNow - filesGap - divider
        func giveWay(_ gaps: CGFloat) {
            guard editor < editorMin, filesOpen else { return }
            filesWidth = max(filesMin, filesWidth - (editorMin - editor))
            editor = width - filesWidth - senkoWidthNow - gaps
        }
        giveWay(filesGap + divider)
        // Then Senko gives way, down to its minimum.
        if editor < editorMin {
            senkoWidthNow = max(senkoMin, senkoWidthNow - (editorMin - editor))
            editor = width - filesWidth - senkoWidthNow - filesGap - divider
        }
        if editor < editorMin {
            senkoWidthNow = 0
            filesWidth = start
            editor = width - filesWidth - filesGap
            giveWay(filesGap)
        }
        return CodeColumns(files: filesWidth, editor: editor, senko: senkoWidthNow, filesGap: filesGap, filesDrags: filesOpen,
                           senkoDrags: senkoWidthNow > 0)
    }

    /// A keyboard frame this tall or shorter is the bar iOS docks at the bottom with a hardware keyboard (or a minimized
    /// keyboard on an expanded window): no software keyboard. Such a bar is reported as a full-width keyboard frame, so
    /// SwiftUI's own keyboard avoidance would hold an empty band across the bottom of the whole workspace.
    static let softwareKeyboardMin: CGFloat = 120

    /// Whether `frame` is a software keyboard docked at the bottom of `screen` (both in screen coordinates). One that ends
    /// above that takes no room: it is undocked, or from before a fold changed the screen. The window's own bottom doesn't
    /// tell: an iPad's can be below the screen's (Stage Manager).
    static func isSoftwareKeyboard(_ frame: CGRect, screen: CGRect) -> Bool {
        frame.height > softwareKeyboardMin && frame.minY < screen.maxY - 1 && frame.maxY >= screen.maxY - 1
    }

    /// How far the workspace's content keeps up from its bottom for the keyboard: the software keyboard's overlap with
    /// `container` (both in window coordinates), 0 with no keyboard, a keyboard below the window (hidden or hiding) or
    /// only the hardware keyboard's bar. The workspace ignores SwiftUI's keyboard safe area and pads by this instead, so
    /// a bar, a stale frame or a layout change never leaves the panes short of the window's bottom.
    static func keyboardInset(keyboard: CGRect?, container: CGRect) -> CGFloat {
        guard let keyboard, keyboard.height > softwareKeyboardMin, container.height > 0,
              keyboard.minY < container.maxY, keyboard.maxY > container.minY else { return 0 }
        return min(container.height, container.maxY - keyboard.minY)
    }

    /// The phone layout's width: the whole window, or the side before a book fold.
    static func phoneWidth(width: CGFloat, fold: CodeFold?) -> CGFloat {
        guard let fold, fold.isBook, fold.rect.minX > 0, fold.rect.maxX < width else { return width }
        return fold.rect.minX
    }

    /// Where the controls go (window coordinates): the bars, the panes and the dividers' touch targets. Views place
    /// themselves from the same numbers; `CodeLayoutTests` checks none of these sits on a fold.
    static func controls(mode: CodeLayoutMode, columns: CodeColumns, width: CGFloat, height: CGFloat,
                         fold: CodeFold?) -> [CGRect] {
        switch mode {
        case .phone:
            let phone = phoneWidth(width: width, fold: fold)
            return [CGRect(x: 0, y: 0, width: phone, height: topBar),
                    CGRect(x: 0, y: height - tabBar, width: phone, height: tabBar)]
        case .wide:
            let editorX = columns.files + columns.filesGap
            let senkoX = editorX + columns.editor + (columns.senko > 0 ? columns.senkoGap : 0)
            var rects = topBarSegments(width: width, fold: fold).map { CGRect(x: $0.lowerBound, y: 0, width: $0.upperBound - $0.lowerBound, height: topBar) }
            let body = height - topBar
            rects.append(CGRect(x: 0, y: topBar, width: columns.files, height: body))
            rects.append(CGRect(x: editorX, y: topBar, width: columns.editor, height: body))
            if columns.senko > 0 { rects.append(CGRect(x: senkoX, y: topBar, width: columns.senko, height: body)) }
            if columns.filesDrags {
                rects.append(CGRect(x: columns.files + columns.filesGap / 2 - dividerTarget / 2, y: topBar, width: dividerTarget, height: body))
            }
            if columns.senko > 0, columns.senkoDrags {
                let line = editorX + columns.editor + columns.senkoGap / 2
                rects.append(CGRect(x: line - dividerTarget / 2, y: topBar, width: dividerTarget, height: body))
            }
            return rects
        }
    }

    /// The wide top bar: one segment, or one each side of a book fold (✕ and the title before it, the actions after).
    static func topBarSegments(width: CGFloat, fold: CodeFold?) -> [ClosedRange<CGFloat>] {
        guard let fold, fold.isBook, fold.rect.minX > 0, fold.rect.maxX < width else { return [0...width] }
        return [0...fold.rect.minX, (fold.rect.minX + max(fold.rect.width, 1))...width]
    }

    /// iOS reports a hinge posture but no fold geometry: a half-open hinge on an expanded window is a fold down the
    /// middle (portrait: vertical, a book) or across it (landscape: tabletop). nil otherwise.
    static func fold(posture: HingePosture, size: CGSize) -> CodeFold? {
        guard posture == .partiallyOpen, min(size.width, size.height) >= wideMinSide else { return nil }
        if size.width < size.height {
            let x = (size.width / 2).rounded(.down)
            return CodeFold(rect: CGRect(x: x, y: 0, width: 0, height: size.height), vertical: true, halfOpened: true)
        }
        let y = (size.height / 2).rounded(.down)
        return CodeFold(rect: CGRect(x: 0, y: y, width: size.width, height: 0), vertical: false, halfOpened: true)
    }

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(max(value, low), high) }

    /// Debug builds only: `-codeDebugLayout wide|phone` forces a layout, so a UI test can lay out the wide panes on the
    /// folded Duo simulator (which only DeviceHub can unfold).
    static var debugWide: CodeLayoutMode? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "codeDebugLayout").flatMap(CodeLayoutMode.init(rawValue:))
        #else
        nil
        #endif
    }
}

/// What a later phase's pane holds: Phase 2 shows an empty state (`CodePlaceholderPanes`); Phase 3 (Senko) and Phase 4
/// (Git, Run) add their models here.
enum CodePaneSlot: Equatable, Sendable {
    case placeholder
}

/// The window size the layout reads. Only a size delivered while the window's scene is active (`isActive`) applies at once: iPhone Duo lays a
/// backgrounded window out at its inner display's 951 × 669 for the switcher snapshot, and that must never switch the
/// workspace. A size that changed while the app was away (a real fold) applies on `settle`, a moment after the return,
/// when no newer size has come.
struct CodeWindowSizeGate: Equatable {
    private(set) var applied: CGSize = .zero
    private var latest: CGSize = .zero
    private var deliveredSinceActive = false

    /// A measured size; true when the layout should take it now.
    mutating func observe(_ size: CGSize, active: Bool) -> Bool {
        latest = size
        guard active else { return false }
        deliveredSinceActive = true
        guard size != applied else { return false }
        applied = size
        return true
    }

    /// Whether a scene in `state` counts as active for the layout: in the foreground and active only (an inactive
    /// scene, such as one behind the app switcher, holds its layout). No scene yet (nil) holds nothing back.
    static func isActive(_ state: UIScene.ActivationState?) -> Bool {
        guard let state else { return true }
        return state == .foregroundActive
    }

    /// The app is active again: sizes seen while away wait for `settle`.
    mutating func becameActive() { deliveredSinceActive = false }

    /// A moment after becoming active with no size delivered since: the last size seen, if it differs. True when it applied.
    mutating func settle() -> Bool {
        guard !deliveredSinceActive, latest != .zero, latest != applied else { return false }
        applied = latest
        return true
    }
}
