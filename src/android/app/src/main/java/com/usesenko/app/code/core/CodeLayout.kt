package com.usesenko.app.code.core

import kotlin.math.floor

/**
 * The workspace's modes (Files, Code, Git, Run), in the tool strip's order. SENKO is no mode: Senko's panel is
 * `CodeWorkspaceModel.senkoOpen`, and the entry is what earlier builds saved and what a chat-list row asks for. On wide
 * windows Files is the pane beside the stage, not a mode: the stage shows Code, Git or Run, and Code for FILES.
 */
enum class CodePhoneTab { FILES, CODE, SENKO, GIT, RUN }

/** How the workspace arranges itself: one mode at a time over the tool strip, or the mode column, then Files | the stage | Senko. */
enum class CodeLayoutMode { PHONE, WIDE }

/** A rectangle in dp, in the window's coordinates. */
data class CodeRect(val left: Float, val top: Float, val right: Float, val bottom: Float) {
    val width: Float get() = right - left
    val height: Float get() = bottom - top
}

/**
 * A fold across the workspace's window (androidx.window's FoldingFeature, from [rememberImagesFolds][com.usesenko.app.images.ui.rememberImagesFolds]),
 * in dp. A flexible display's fold has no width.
 */
data class CodeFold(val rect: CodeRect, val vertical: Boolean, val halfOpened: Boolean, val separating: Boolean = false) {
    /** A fold the panes keep off: vertical, and half open (book) or splitting the display. */
    val isBook: Boolean get() = vertical && (halfOpened || separating)
    /** A half-open horizontal fold: the workspace keeps the phone layout. */
    val isTabletop: Boolean get() = !vertical && halfOpened
}

/** The widths of the wide panes. [senko] 0: no Senko column; it doesn't fit, or [CodeLayout.studioColumns] has it closed. */
data class CodeColumns(
    val files: Float,
    val editor: Float,
    val senko: Float,
    /** Between Files and the editor, and between the editor and Senko: a divider (1) or a fold. */
    val filesGap: Float = CodeLayout.DIVIDER,
    val senkoGap: Float = CodeLayout.DIVIDER,
    /** Whether each divider drags; never one at a fold. */
    val filesDrags: Boolean = true,
    val senkoDrags: Boolean = true,
) {
    val senkoInMiddle: Boolean get() = senko == 0f
}

/**
 * The workspace's layout rule, a pure function of its window, so a fold, an unfold or a rotation never changes what is
 * open (that lives in the workspace model). Pinned by src/shared/code/ui/layout-cases.json, which iOS's twin
 * (Code/Core/CodeLayout.swift) reads too.
 */
object CodeLayout {
    const val WIDE_MIN_SIDE = 600f
    /** Accessibility text sizes keep the phone layout below this width. */
    const val ACCESSIBILITY_WIDE_MIN_WIDTH = 900f
    const val FILES_DEFAULT = 260f
    const val FILES_MIN = 200f
    const val FILES_MAX = 360f
    /** Files hidden in [columns]: the strip with Show files. The studio shell has none ([studioColumns]). */
    const val RAIL = 56f
    const val SENKO_MIN = 320f
    const val EDITOR_MIN = 360f
    const val DIVIDER = 1f
    /** A divider's touch target, centred on its line. */
    const val DIVIDER_TARGET = 48f
    const val TOP_BAR = 56f
    const val TAB_BAR = 72f
    /** Font scale from which the text counts as an accessibility size (AX1 and up). */
    const val ACCESSIBILITY_FONT_SCALE = 1.8f

    /**
     * Wide when both sides of the window are at least [WIDE_MIN_SIDE] dp (tablets, an unfolded foldable), except below
     * [ACCESSIBILITY_WIDE_MIN_WIDTH] with an accessibility text size; a tabletop fold keeps the phone layout.
     */
    fun mode(width: Float, height: Float, accessibility: Boolean, fold: CodeFold? = null): CodeLayoutMode {
        if (fold?.isTabletop == true) return CodeLayoutMode.PHONE
        if (minOf(width, height) < WIDE_MIN_SIDE) return CodeLayoutMode.PHONE
        if (accessibility && width < ACCESSIBILITY_WIDE_MIN_WIDTH) return CodeLayoutMode.PHONE
        return CodeLayoutMode.WIDE
    }

    /**
     * The wide panes for a window [width] wide. [files] and [senko] are the dragged widths (null: the defaults). When the
     * editor would be under [EDITOR_MIN], Files gives way to [FILES_MIN], then Senko to [SENKO_MIN]; only then does the
     * Senko column go and Files takes its width back. [strip] is what hidden Files leaves of itself.
     */
    fun columns(width: Float, filesOpen: Boolean, files: Float? = null, senko: Float? = null, fold: CodeFold? = null, strip: Float = RAIL): CodeColumns {
        val filesGap = if (filesOpen || strip > 0) DIVIDER else 0f
        val savedFiles = (files ?: FILES_DEFAULT).coerceIn(FILES_MIN, FILES_MAX)
        val senkoWidth = (senko ?: maxOf(SENKO_MIN, floor(width / 3))).coerceIn(SENKO_MIN, maxOf(SENKO_MIN, floor(width / 2)))
        if (fold != null && fold.isBook && fold.rect.left > 0 && fold.rect.right < width) {
            val gap = maxOf(fold.rect.width, 1f)
            if (filesOpen) {
                val after = width - fold.rect.left - gap
                var editor = after - senkoWidth - DIVIDER
                var senkoNow = senkoWidth
                if (editor < EDITOR_MIN) { senkoNow = 0f; editor = after }
                return CodeColumns(fold.rect.left, editor, senkoNow, filesGap = gap, filesDrags = false)
            }
            return CodeColumns(strip, fold.rect.left - strip - filesGap, width - fold.rect.left - gap, filesGap = filesGap, senkoGap = gap,
                filesDrags = false, senkoDrags = false)
        }
        val start = if (filesOpen) savedFiles else strip
        var filesNow = start
        var senkoNow = senkoWidth
        var editor = width - filesNow - senkoNow - filesGap - DIVIDER
        fun giveWay(gaps: Float) {
            if (editor >= EDITOR_MIN || !filesOpen) return
            filesNow = maxOf(FILES_MIN, filesNow - (EDITOR_MIN - editor))
            editor = width - filesNow - senkoNow - gaps
        }
        giveWay(filesGap + DIVIDER)
        // Then Senko gives way, down to its minimum.
        if (editor < EDITOR_MIN) {
            senkoNow = maxOf(SENKO_MIN, senkoNow - (EDITOR_MIN - editor))
            editor = width - filesNow - senkoNow - filesGap - DIVIDER
        }
        if (editor < EDITOR_MIN) {
            senkoNow = 0f
            filesNow = start
            editor = width - filesNow - filesGap
            giveWay(filesGap)
        }
        return CodeColumns(filesNow, editor, senkoNow, filesGap = filesGap, filesDrags = filesOpen, senkoDrags = senkoNow > 0f)
    }

    /**
     * The wide panes in the studio shell, [width] wide beside its mode column: [columns] with nothing left of a hidden
     * Files, and with Senko closed no column for it (the stage takes the room). On a book fold with Files hidden the page
     * after the fold stays Senko's, blank while it is closed.
     */
    fun studioColumns(width: Float, filesOpen: Boolean, files: Float? = null, senko: Float? = null, fold: CodeFold? = null,
                      senkoOpen: Boolean = true): CodeColumns {
        val columns = columns(width, filesOpen, files, senko, fold, strip = 0f)
        if (senkoOpen || columns.senko == 0f || (!columns.senkoDrags)) return columns
        val filesNow = if (!columns.filesDrags) columns.files
        else (files ?: FILES_DEFAULT).coerceIn(FILES_MIN, FILES_MAX).coerceAtMost(maxOf(FILES_MIN, width - columns.filesGap - EDITOR_MIN))
        return columns.copy(files = filesNow, senko = 0f, senkoDrags = false, editor = width - filesNow - columns.filesGap)
    }

    /** The phone layout's width: the whole window, or the side before a book fold. */
    fun phoneWidth(width: Float, fold: CodeFold?): Float =
        if (fold != null && fold.isBook && fold.rect.left > 0 && fold.rect.right < width) fold.rect.left else width

    /**
     * Where the controls go (window dp): the bars, the panes and the dividers' touch targets. The screen places itself
     * from the same numbers; CodeLayoutTest checks none of these sits on a fold.
     */
    fun controls(mode: CodeLayoutMode, columns: CodeColumns, width: Float, height: Float, fold: CodeFold?): List<CodeRect> {
        if (mode == CodeLayoutMode.PHONE) {
            val phone = phoneWidth(width, fold)
            return listOf(CodeRect(0f, 0f, phone, TOP_BAR), CodeRect(0f, height - TAB_BAR, phone, height))
        }
        val editorX = columns.files + columns.filesGap
        val senkoX = editorX + columns.editor + if (columns.senko > 0) columns.senkoGap else 0f
        val rects = topBarSegments(width, fold).map { CodeRect(it.start, 0f, it.endInclusive, TOP_BAR) }.toMutableList()
        rects += CodeRect(0f, TOP_BAR, columns.files, height)
        rects += CodeRect(editorX, TOP_BAR, editorX + columns.editor, height)
        if (columns.senko > 0) rects += CodeRect(senkoX, TOP_BAR, senkoX + columns.senko, height)
        if (columns.filesDrags) {
            val line = columns.files + columns.filesGap / 2
            rects += CodeRect(line - DIVIDER_TARGET / 2, TOP_BAR, line + DIVIDER_TARGET / 2, height)
        }
        if (columns.senko > 0 && columns.senkoDrags) {
            val line = editorX + columns.editor + columns.senkoGap / 2
            rects += CodeRect(line - DIVIDER_TARGET / 2, TOP_BAR, line + DIVIDER_TARGET / 2, height)
        }
        return rects
    }

    /** The wide top bar: one segment, or one each side of a book fold (✕ and the title before it, the actions after). */
    fun topBarSegments(width: Float, fold: CodeFold?): List<ClosedFloatingPointRange<Float>> =
        if (fold != null && fold.isBook && fold.rect.left > 0 && fold.rect.right < width)
            listOf(0f..fold.rect.left, (fold.rect.left + maxOf(fold.rect.width, 1f))..width)
        else listOf(0f..width)

}

/**
 * What a later phase's pane holds: Phase 2 shows an empty state (CodePlaceholderPanes); Phase 3 (Senko) and Phase 4
 * (Git, Run) add their models here.
 */
enum class CodePaneSlot { PLACEHOLDER }
