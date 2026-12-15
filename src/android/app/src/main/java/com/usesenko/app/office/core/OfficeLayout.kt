package com.usesenko.app.office.core

/**
 * The editor's layout rules, the same on both platforms in points and dp (plan rulings 6, 7
 * and 9; SPEC.md "Accessibility" 3). Pinned by layout/cases.json. iOS mirror:
 * Office/Core/OfficeLayout.swift.
 */
object OfficeLayout {
    /** Format is a side panel when the window is at least this wide. */
    const val SIDE_PANEL_MIN_WIDTH = 700.0
    const val SIDE_PANEL_WIDTH = 320.0

    /** The bars are compact when the room above the keyboard is under this. */
    const val COMPACT_MAX_SPACE = 420.0
    const val LIST_MAX_WIDTH = 720.0
    const val PAGE_INSET = 20.0
    const val PAGE_MIN_WIDTH = 320.0

    /** OfficeLooks.SCALE (iOS OfficeChrome.scale): Word's points drawn on a phone. */
    const val PAGE_SCALE = 1.35
    const val RESIZE_MIN_WIDTH = 24.0

    // SPEC "Wide layout, ribbon, shortcuts and pointer" 1, 3 and 4 (plan rulings 1–4).
    /** The room kept beside the sheet on each side when choosing the zoom. */
    const val PAGE_GUTTER = 24.0

    /** The sheet's top, below the canvas's top. */
    const val SHEET_TOP_GAP = 24.0

    /** The first line, below the sheet's top, in Word points (× PAGE_SCALE × zoom). */
    const val SHEET_TOP_MARGIN = 36.0

    /** Below this zoom the window keeps the phone layout. */
    const val MIN_PAGE_ZOOM = 0.75

    /** Android's wide rule (iOS uses its size classes). */
    const val WIDE_MIN_WIDTH = 600.0
    const val WIDE_MIN_HEIGHT = 480.0

    enum class Mode(val value: String) { PHONE("phone"), PAGE("page") }

    /** Where the page view draws the sheet and the text: window x and content y, points or dp. */
    data class PageFrame(
        val zoom: Double,
        val sheetX: Double,
        val sheetWidth: Double,
        val textLeft: Double,
        val textRight: Double,
        val textTop: Double,
    )

    data class Input(
        /** The editor window's full width, points or dp. */
        val width: Double,
        /** The editor window's full height. */
        val height: Double,
        /** The system keyboard's height over the window, without the app's own bars; 0 when hidden. */
        val keyboard: Double,
        /** The body's text width in twips ([DEFAULT_TEXT_WIDTH] in the editor). */
        val textWidthTwips: Int,
        val editingCell: Boolean,
        val formatOpen: Boolean,
        val saveError: Boolean,
        /** A wide window: [isWideWindow] (iOS: size classes both regular). */
        val wideClass: Boolean = false,
        /** The page the page view draws. */
        val page: Page = LETTER_PAGE,
        val hardwareKeyboard: Boolean = false,
    )

    /**
     * The page geometry in twips (SPEC "Wide layout, ribbon, shortcuts and pointer" 2). [left] includes the gutter,
     * so `width − left − right` is the section width.
     */
    data class Page(val width: Long, val left: Long, val right: Long)

    /** A Letter page with 1 in margins (the templates'): the page the editor's page view lays out. */
    val LETTER_PAGE = Page(12240, 1440, 1440)

    /** 6.5 in, the text width of [LETTER_PAGE], in twips. */
    const val DEFAULT_TEXT_WIDTH = 9360

    enum class CellBar(val value: String) { NONE("none"), TOOLBAR("toolbar"), MENU("menu") }

    data class Chrome(
        /** The page view's width, its 20-point side insets included. */
        val pageColumnWidth: Double,
        /** How Format presents (whether or not it is open). */
        val formatAsSidePanel: Boolean,
        val showsTitleRow: Boolean,
        val cellBar: CellBar,
        val mode: Mode = Mode.PHONE,
        /** The page view's geometry; null in the phone layout. */
        val page: PageFrame? = null,
        /** The keyboard bar (with its cell toolbar or Table menu); hidden in the page view while a hardware keyboard is attached. */
        val showsKeyboardBar: Boolean = true,
    )

    fun chrome(input: Input): Chrome {
        val sidePanel = input.width >= SIDE_PANEL_MIN_WIDTH
        val available = input.width - if (sidePanel && input.formatOpen) SIDE_PANEL_WIDTH else 0.0
        val compact = input.height - input.keyboard < COMPACT_MAX_SPACE
        val cellBar = if (!input.editingCell) CellBar.NONE else if (compact) CellBar.MENU else CellBar.TOOLBAR
        val chrome = Chrome(
            pageColumnWidth = pageColumnWidth(available, input.textWidthTwips),
            formatAsSidePanel = sidePanel,
            showsTitleRow = !(compact && input.keyboard > 0) || input.saveError,
            cellBar = cellBar,
        )
        val zoom = zoom(input.width, input.page)
        if (!input.wideClass || zoom < MIN_PAGE_ZOOM) return chrome
        // The page view: no format sheet or side panel, the page spans the window.
        val keyboardBar = !input.hardwareKeyboard
        return chrome.copy(
            mode = Mode.PAGE,
            page = pageFrame(input.width, input.page, zoom),
            formatAsSidePanel = false,
            pageColumnWidth = input.width,
            showsKeyboardBar = keyboardBar,
            cellBar = if (keyboardBar) cellBar else CellBar.NONE,
        )
    }

    /** SPEC "Wide layout…" 3: min(1, (width − 48) / (W / 20 × 1.35)), rounded down to 0.01 after adding 1e-9. */
    fun zoom(width: Double, page: Page): Double {
        val natural = page.width.toDouble() / 20 * PAGE_SCALE
        val fit = minOf(1.0, (width - 2 * PAGE_GUTTER) / natural)
        return Math.floor((fit + 1e-9) * 100) / 100
    }

    /** SPEC "Wide layout…" 4: the sheet centered in the window, the text at the page's margins. */
    fun pageFrame(width: Double, page: Page, zoom: Double): PageFrame {
        val scale = PAGE_SCALE * zoom
        val sheetWidth = page.width.toDouble() / 20 * scale
        val sheetX = (width - sheetWidth) / 2
        return PageFrame(
            zoom = zoom, sheetX = sheetX, sheetWidth = sheetWidth,
            textLeft = sheetX + page.left.toDouble() / 20 * scale,
            textRight = sheetX + sheetWidth - page.right.toDouble() / 20 * scale,
            textTop = SHEET_TOP_GAP + SHEET_TOP_MARGIN * scale,
        )
    }

    /** SPEC "Wide layout…" 1, Android's rule: at least 600 dp wide and 480 dp tall. iOS passes its size classes instead. */
    fun isWideWindow(width: Double, height: Double): Boolean = width >= WIDE_MIN_WIDTH && height >= WIDE_MIN_HEIGHT

    /** max(PAGE_MIN_WIDTH, twips / 20 × PAGE_SCALE + 2 × PAGE_INSET), then at most [available]. */
    fun pageColumnWidth(available: Double, textWidthTwips: Int): Double =
        minOf(available, maxOf(PAGE_MIN_WIDTH, textWidthTwips.toDouble() / 20 * PAGE_SCALE + 2 * PAGE_INSET))

    /** SPEC "Accessibility" 3: min(column, max(24, drawn × (larger ? 1.1 : 0.9))). */
    fun resizeStep(drawn: Double, larger: Boolean, column: Double): Double =
        minOf(column, maxOf(RESIZE_MIN_WIDTH, drawn * if (larger) 1.1 else 0.9))
}
