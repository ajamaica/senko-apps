import Foundation

/// The editor's layout rules, the same on both platforms in points and dp
/// (plan rulings 6, 7 and 9; SPEC.md "Accessibility" 3). Pinned by
/// layout/cases.json. Android mirror: office/core/OfficeLayout.kt.
enum OfficeLayout {
    /// The tool panel is beside the content when the window is at least this wide.
    static let sidePanelMinWidth = 700.0
    static let sidePanelWidth = 320.0
    /// A window under this height is short (a phone on its side): Slides has its thumbnails beside the slide then.
    static let compactMaxSpace = 420.0
    static let listMaxWidth = 720.0
    static let pageInset = 20.0
    static let pageMinWidth = 320.0
    /// OfficeChrome.scale (Android OfficeLayout.PAGE_SCALE): Word's points drawn on a phone.
    static let pageScale = 1.35
    static let resizeMinWidth = 24.0

    // SPEC "Wide layout, ribbon, shortcuts and pointer" 1, 3 and 4 (plan rulings 1–4).
    /// The room kept beside the sheet on each side when choosing the zoom.
    static let pageGutter = 24.0
    /// The sheet's top, below the canvas's top.
    static let sheetTopGap = 24.0
    /// The first line, below the sheet's top, in Word points (× pageScale × zoom).
    static let sheetTopMargin = 36.0
    /// Below this zoom the window keeps the phone layout.
    static let minPageZoom = 0.75
    /// Android's wide rule (iOS uses its size classes).
    static let wideMinWidth = 600.0, wideMinHeight = 480.0

    enum Mode: String { case phone, page }

    /// The page geometry in twips (SPEC "Wide layout, ribbon, shortcuts and pointer" 2).
    /// `left` includes the gutter, so `width − left − right` is the section width.
    struct Page: Equatable {
        var width: Int
        var left: Int
        var right: Int
    }

    /// A Letter page with 1 in margins (the templates'): the page the editor's page view lays out.
    static let letterPage = Page(width: 12240, left: 1440, right: 1440)
    /// 6.5 in, the text width of `letterPage`, in twips.
    static let defaultTextWidth = 9360

    /// Where the page view draws the sheet and the text: window x and content y, points or dp.
    struct PageFrame: Equatable {
        var zoom: Double
        var sheetX: Double
        var sheetWidth: Double
        var textLeft: Double
        var textRight: Double
        var textTop: Double
    }

    struct Input: Equatable {
        /// The editor window's full width, points or dp.
        var width: Double
        /// The body's text width in twips (`defaultTextWidth` in the editor).
        var textWidthTwips: Int
        var formatOpen: Bool
        /// A wide window: both size classes regular; Android `isWideWindow`.
        var wideClass = false
        /// The page the page view draws.
        var page = OfficeLayout.letterPage
        var hardwareKeyboard = false
    }

    struct Chrome: Equatable {
        /// The page view's width, its 20-point side insets included.
        var pageColumnWidth: Double
        var mode: Mode = .phone
        /// The page view's geometry; nil in the phone layout.
        var page: PageFrame? = nil
        /// The page's keyboard bar (`OfficeShellRules.showsKeyboardBar`); hidden in the page view while a hardware keyboard is
        /// attached.
        var showsKeyboardBar: Bool
    }

    static func chrome(_ input: Input) -> Chrome {
        let sidePanel = input.width >= sidePanelMinWidth
        let available = input.width - (sidePanel && input.formatOpen ? sidePanelWidth : 0)
        func showsKeyboardBar(hasAppTools: Bool) -> Bool {
            OfficeShellRules.showsKeyboardBar(isEditingText: true, softwareKeyboardUp: !input.hardwareKeyboard, dropped: [],
                                              hasAppTools: hasAppTools)
        }
        // In the phone layout the formatting buttons are nowhere else on screen while typing.
        var chrome = Chrome(pageColumnWidth: pageColumnWidth(available: available, textWidthTwips: input.textWidthTwips),
                            showsKeyboardBar: showsKeyboardBar(hasAppTools: true))
        let zoom = zoom(width: input.width, page: input.page)
        guard input.wideClass && zoom >= minPageZoom else { return chrome }
        // The page view: no tool panel, the page spans the window.
        chrome.mode = .page
        chrome.page = pageFrame(width: input.width, page: input.page, zoom: zoom)
        chrome.pageColumnWidth = input.width
        // The ribbon has them here.
        chrome.showsKeyboardBar = showsKeyboardBar(hasAppTools: false)
        return chrome
    }

    /// SPEC "Wide layout…" 3: min(1, (width − 48) / (W / 20 × 1.35)), rounded down to 0.01 after adding 1e-9.
    static func zoom(width: Double, page: Page) -> Double {
        let natural = Double(page.width) / 20 * pageScale
        let fit = min(1, (width - 2 * pageGutter) / natural)
        return ((fit + 1e-9) * 100).rounded(.down) / 100
    }

    /// SPEC "Wide layout…" 4: the sheet centered in the window, the text at the page's margins.
    static func pageFrame(width: Double, page: Page, zoom: Double) -> PageFrame {
        let scale = pageScale * zoom
        let sheetWidth = Double(page.width) / 20 * scale
        let sheetX = (width - sheetWidth) / 2
        return PageFrame(
            zoom: zoom, sheetX: sheetX, sheetWidth: sheetWidth,
            textLeft: sheetX + Double(page.left) / 20 * scale,
            textRight: sheetX + sheetWidth - Double(page.right) / 20 * scale,
            textTop: sheetTopGap + sheetTopMargin * scale)
    }

    /// SPEC "Wide layout…" 1, Android's rule: at least 600 wide and 480 tall. iOS passes its size classes instead.
    static func isWideWindow(width: Double, height: Double) -> Bool {
        width >= wideMinWidth && height >= wideMinHeight
    }

    /// max(pageMinWidth, twips / 20 × pageScale + 2 × pageInset), then at most `available`.
    static func pageColumnWidth(available: Double, textWidthTwips: Int) -> Double {
        min(available, max(pageMinWidth, Double(textWidthTwips) / 20 * pageScale + 2 * pageInset))
    }

    /// SPEC "Accessibility" 3: min(column, max(24, drawn × (larger ? 1.1 : 0.9))).
    static func resizeStep(drawn: Double, larger: Bool, column: Double) -> Double {
        min(column, max(resizeMinWidth, drawn * (larger ? 1.1 : 0.9)))
    }
}
