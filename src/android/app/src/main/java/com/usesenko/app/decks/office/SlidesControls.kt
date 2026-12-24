package com.usesenko.app.decks.office

import com.usesenko.app.ui.theme.SenkoBorder

import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.Tune
import com.usesenko.app.office.editor.FONT_FIELD_MAX
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.ui.components.SenkoMenuField
import com.usesenko.app.ui.components.SenkoToolButton
import com.usesenko.app.ui.components.SenkoToolRow
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoElevation
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.foundation.focusable
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.semantics.paneTitle
import android.graphics.Typeface
import androidx.annotation.StringRes
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.material.icons.outlined.FileOpen
import androidx.compose.material.icons.outlined.EmojiSymbols
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.ZoomIn
import androidx.compose.material.icons.outlined.TouchApp
import androidx.compose.material.icons.outlined.ViewCarousel
import androidx.compose.material.icons.outlined.Lightbulb
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.Difference
import androidx.compose.material.icons.outlined.BorderInner
import androidx.compose.material.icons.outlined.TextRotationNone
import androidx.compose.material.icons.outlined.FilterFrames
import androidx.compose.material.icons.outlined.InvertColors
import androidx.compose.material.icons.outlined.FilterVintage
import androidx.compose.material.icons.outlined.Deblur
import androidx.compose.material.icons.outlined.Colorize
import androidx.compose.material.icons.outlined.Compress
import androidx.compose.material.icons.outlined.BorderAll
import androidx.compose.material.icons.outlined.VerticalAlignCenter
import androidx.compose.material.icons.outlined.Padding
import com.usesenko.app.ui.components.SenkoSearchField
import androidx.compose.material.icons.automirrored.outlined.AlignHorizontalLeft
import androidx.compose.material.icons.automirrored.outlined.CallMerge
import androidx.compose.material.icons.automirrored.outlined.CallSplit
import androidx.compose.material.icons.automirrored.outlined.FormatIndentDecrease
import androidx.compose.material.icons.automirrored.outlined.FormatIndentIncrease
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.automirrored.outlined.List
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.automirrored.outlined.Notes
import androidx.compose.material.icons.automirrored.outlined.Reply
import androidx.compose.material.icons.automirrored.outlined.RotateLeft
import androidx.compose.material.icons.automirrored.outlined.RotateRight
import androidx.compose.material.icons.automirrored.outlined.ShortText
import androidx.compose.material.icons.automirrored.outlined.SpeakerNotes
import androidx.compose.material.icons.automirrored.outlined.ViewList
import androidx.compose.material.icons.automirrored.outlined.ViewQuilt
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.Accessibility
import androidx.compose.material.icons.outlined.AccountTree
import androidx.compose.material.icons.outlined.AddBox
import androidx.compose.material.icons.outlined.AddComment
import androidx.compose.material.icons.outlined.Animation
import androidx.compose.material.icons.outlined.Apps
import androidx.compose.material.icons.outlined.ArrowDownward
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.AspectRatio
import androidx.compose.material.icons.outlined.Autorenew
import androidx.compose.material.icons.outlined.AvTimer
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.BlurOn
import androidx.compose.material.icons.outlined.BorderColor
import androidx.compose.material.icons.outlined.Brush
import androidx.compose.material.icons.outlined.Category
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Checklist
import androidx.compose.material.icons.outlined.Collections
import androidx.compose.material.icons.outlined.ColorLens
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentCut
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.Contrast
import androidx.compose.material.icons.outlined.LibraryAdd
import androidx.compose.material.icons.outlined.MotionPhotosOn
import androidx.compose.material.icons.outlined.Crop
import androidx.compose.material.icons.outlined.CropFree
import androidx.compose.material.icons.outlined.CropSquare
import androidx.compose.material.icons.outlined.Dashboard
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.DeleteSweep
import androidx.compose.material.icons.outlined.DoneAll
import androidx.compose.material.icons.outlined.East
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.EditNote
import androidx.compose.material.icons.outlined.Event
import androidx.compose.material.icons.outlined.Flip
import androidx.compose.material.icons.outlined.FlipToBack
import androidx.compose.material.icons.outlined.FlipToFront
import androidx.compose.material.icons.outlined.FontDownload
import androidx.compose.material.icons.outlined.FormatAlignCenter
import androidx.compose.material.icons.outlined.FormatAlignJustify
import androidx.compose.material.icons.outlined.FormatAlignLeft
import androidx.compose.material.icons.outlined.FormatAlignRight
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatClear
import androidx.compose.material.icons.outlined.FormatColorFill
import androidx.compose.material.icons.outlined.FormatColorText
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatLineSpacing
import androidx.compose.material.icons.outlined.FormatPaint
import androidx.compose.material.icons.outlined.FormatSize
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material.icons.outlined.Forum
import androidx.compose.material.icons.outlined.Functions
import androidx.compose.material.icons.outlined.Grid4x4
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.HorizontalDistribute
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Numbers
import androidx.compose.material.icons.outlined.OpenWith
import androidx.compose.material.icons.outlined.Palette
import androidx.compose.material.icons.outlined.PieChart
import androidx.compose.material.icons.outlined.PlayCircle
import androidx.compose.material.icons.outlined.RemoveCircleOutline
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.SkipPrevious
import androidx.compose.material.icons.outlined.Slideshow
import androidx.compose.material.icons.outlined.Spellcheck
import androidx.compose.material.icons.outlined.Straighten
import androidx.compose.material.icons.outlined.Style
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.TableView
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material.icons.outlined.TextDecrease
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material.icons.outlined.TextFormat
import androidx.compose.material.icons.outlined.TextIncrease
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.UnfoldMore
import androidx.compose.material.icons.outlined.VerticalAlignBottom
import androidx.compose.material.icons.outlined.VerticalAlignTop
import androidx.compose.material.icons.outlined.ViewHeadline
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material.icons.outlined.Wallpaper
import androidx.compose.material.icons.outlined.West
import androidx.compose.material.icons.outlined.Workspaces
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Matrix
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.LayoutModifier
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import androidx.compose.material3.Surface
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.decks.DeckAlertDialog
import com.usesenko.app.decks.DeckMediaControls
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.DeckPlacement
import com.usesenko.app.decks.DeckReview
import com.usesenko.app.decks.SlidesPopupTags
import com.usesenko.app.decks.office.SlideRibbon.Tool
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.OfficeFormatChoices
import com.usesenko.app.office.editor.OfficeFormatPalette
import com.usesenko.app.office.editor.SizeField
import com.usesenko.app.office.editor.TablePicker
import com.usesenko.app.office.editor.hand
import com.usesenko.app.ui.direction.numberedListGlyph
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.math.BigDecimal
import java.text.NumberFormat
import kotlin.math.min
import kotlin.math.roundToInt
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuCheck

/** The Slides chrome follows the in-app theme (spec §3.4) with Sheets' tokens: the body of `sheetsFormatPalette()`. */
@Composable
fun slidesFormatPalette(): OfficeFormatPalette {
    val c = MaterialTheme.colorScheme
    return OfficeFormatPalette(
        ink = c.onSurface,
        field = c.surfaceContainerHighest,
        secondary = c.onSurfaceVariant,
        accent = c.primary,
        rule = c.outlineVariant,
        surface = c.surfaceContainerLow,
        outline = c.onSurfaceVariant,
    )
}

/** What a Slides control asks its screen to do besides a command (the screen presents these). iOS twin: SlidesRouter. */
data class SlidesRouter(
    /** Open the typed form of one catalog control (DeckControlForm). */
    val form: (JSONObject) -> Unit,
    /** Open More Tools on a catalog group. */
    val moreTools: (String) -> Unit,
    /** Run a file importer for a native id (`insert.picture`, `picture.change`, `shape.fill`, `media.relink` + media id, …). */
    val importer: (String, Long?) -> Unit,
    /** Open the review dialog on a query (`comment.list`, `review.spelling`, `review.accessibility`). */
    val review: (String) -> Unit,
    /** Close the + grid / Aa sheet after an insert on a phone. */
    val dismiss: () -> Unit,
    /**
     * Start the text or table editor: [begin] runs once whatever sheet is in its way has gone (the Aa sheet and the
     * + grid close first, one presentation at a time). The ribbon and the side panel run it at once.
     */
    val edit: (begin: () -> Unit) -> Unit = { it() },
    /** Open one of the ribbon's own sheets: Find and Replace, Reuse Slides, Photo Album or Compare (their pickers first). */
    val sheet: (SlidesSheet) -> Unit = {},
)

val LocalSlidesRouter = staticCompositionLocalOf { SlidesRouter({}, {}, { _, _ -> }, {}, {}) }

// Words

/** The Slides chrome's own words (the catalog's command, group and field names come from [SlideCatalogWords]). iOS twin: SlidesWords. */
object SlidesWords {
    @StringRes fun tab(tab: SlideRibbon.Tab): Int = when (tab) {
        SlideRibbon.Tab.HOME -> R.string.office_format_home
        SlideRibbon.Tab.INSERT -> R.string.office_format_insert
        SlideRibbon.Tab.DESIGN -> R.string.deck_ribbon_tab_design
        SlideRibbon.Tab.ANIMATE -> R.string.deck_ribbon_tab_animate
        SlideRibbon.Tab.SLIDE_SHOW -> R.string.deck_slide_show
        SlideRibbon.Tab.REVIEW -> R.string.deck_ribbon_tab_review
        SlideRibbon.Tab.VIEW -> R.string.deck_view
        SlideRibbon.Tab.SHAPE -> R.string.deck_ribbon_tab_shape
        SlideRibbon.Tab.PICTURE -> R.string.deck_ribbon_tab_picture
        SlideRibbon.Tab.TABLE -> R.string.office_table
        SlideRibbon.Tab.CHART -> R.string.deck_ribbon_tab_chart
    }

    @StringRes fun phoneTab(tab: SlidesFormatTab): Int = when (tab) {
        SlidesFormatTab.TEXT -> R.string.deck_format_tab_text
        SlidesFormatTab.SHAPE -> R.string.deck_ribbon_tab_shape
        SlidesFormatTab.ARRANGE -> R.string.deck_tool_arrange
        SlidesFormatTab.TABLE -> R.string.office_table
        SlidesFormatTab.PICTURE -> R.string.deck_ribbon_tab_picture
        SlidesFormatTab.CHART -> R.string.deck_ribbon_tab_chart
        SlidesFormatTab.SLIDE -> R.string.deck_format_tab_slide
        SlidesFormatTab.DESIGN -> R.string.deck_ribbon_tab_design
        SlidesFormatTab.ANIMATE -> R.string.deck_ribbon_tab_animate
    }

    @StringRes fun arrange(id: String): Int = when (id) {
        "front" -> R.string.deck_arrange_front
        "forward" -> R.string.deck_arrange_forward
        "backward" -> R.string.deck_arrange_backward
        "back" -> R.string.deck_arrange_back
        "group" -> R.string.deck_arrange_group
        "ungroup" -> R.string.deck_arrange_ungroup
        "regroup" -> R.string.deck_arrange_regroup
        "rotateleft" -> R.string.deck_arrange_rotateleft
        "rotateright" -> R.string.deck_arrange_rotateright
        "fliph" -> R.string.deck_arrange_fliph
        "flipv" -> R.string.deck_arrange_flipv
        "align" -> R.string.deck_arrange_align
        "distribute" -> R.string.deck_arrange_distribute
        else -> R.string.deck_tool_arrange
    }

    /**
     * A gallery section heading: the animation classes are ours; null shows the section as the tile has it (the engine's
     * shape and transition categories, already in the app language through [SlideGallery.tiles]' words).
     */
    @StringRes fun section(raw: String): Int? = when (raw) {
        "entrance" -> R.string.deck_section_entrance
        "emphasis" -> R.string.deck_section_emphasis
        "exit" -> R.string.deck_section_exit
        "motionPath" -> R.string.deck_section_motionpath
        else -> null
    }

    /** `name` is what TalkBack reads; `short` is what a 72-wide button shows. */
    private fun pair(tool: Tool): Pair<Int, Int> = when (tool) {
        Tool.FONT -> R.string.office_font to R.string.office_font
        Tool.SIZE -> R.string.deck_tool_size to R.string.deck_tool_size_short
        Tool.GROW -> R.string.office_size_larger to R.string.deck_tool_grow_short
        Tool.SHRINK -> R.string.office_size_smaller to R.string.deck_tool_shrink_short
        Tool.BOLD -> R.string.office_bold to R.string.office_bold
        Tool.ITALIC -> R.string.office_italic to R.string.office_italic
        Tool.UNDERLINE -> R.string.office_underline to R.string.office_underline
        Tool.STRIKE -> R.string.office_strike to R.string.office_strike
        Tool.COLOR -> R.string.office_font_color to R.string.deck_tool_color_short
        Tool.HIGHLIGHT -> R.string.deck_tool_highlight to R.string.office_highlight
        Tool.CLEAR_FORMAT -> R.string.office_clear_formatting to R.string.deck_tool_clearformat_short
        Tool.BULLETS -> R.string.office_bullets to R.string.office_bullets
        Tool.NUMBERING -> R.string.office_numbering to R.string.office_numbering
        Tool.OUTDENT -> R.string.deck_tool_outdent to R.string.deck_tool_outdent_short
        Tool.INDENT -> R.string.deck_tool_indent to R.string.deck_tool_indent_short
        Tool.ALIGN_LEFT -> R.string.office_align_left to R.string.deck_tool_alignleft_short
        Tool.ALIGN_CENTER -> R.string.office_align_center to R.string.office_align_center
        Tool.ALIGN_RIGHT -> R.string.office_align_right to R.string.deck_tool_alignright_short
        Tool.JUSTIFY -> R.string.office_align_justify to R.string.office_align_justify
        Tool.LINE_SPACING -> R.string.deck_tool_linespacing to R.string.deck_tool_linespacing_short
        Tool.CUT -> R.string.deck_tool_cut to R.string.deck_tool_cut
        Tool.COPY -> R.string.deck_tool_copy to R.string.deck_tool_copy
        Tool.PASTE -> R.string.deck_tool_paste to R.string.deck_tool_paste
        Tool.PAINTER -> R.string.deck_tool_painter to R.string.deck_tool_painter_short
        Tool.NEW_SLIDE -> R.string.deck_new_slide_menu to R.string.deck_new_slide_menu
        Tool.LAYOUT -> R.string.deck_tool_layout to R.string.deck_tool_layout
        Tool.DUPLICATE_SLIDE -> R.string.deck_duplicate_slide_menu to R.string.deck_tool_duplicateslide_short
        Tool.DELETE_SLIDE -> R.string.deck_delete_slide_menu to R.string.deck_tool_deleteslide_short
        Tool.HIDE_SLIDE -> R.string.deck_hide_slide_menu to R.string.deck_tool_hideslide_short
        Tool.ARRANGE -> R.string.deck_tool_arrange to R.string.deck_tool_arrange
        Tool.MORE_TOOLS -> R.string.deck_tool_moretools to R.string.deck_tool_moretools_short
        Tool.TEXT_BOX -> R.string.deck_tool_textbox to R.string.deck_tool_textbox
        Tool.SHAPE -> R.string.deck_tool_shape to R.string.deck_tool_shape
        Tool.PICTURE -> R.string.deck_tool_picture to R.string.deck_tool_picture
        Tool.TABLE -> R.string.office_table to R.string.office_table
        Tool.CHART -> R.string.deck_tool_chart to R.string.deck_tool_chart
        Tool.SMART_ART -> R.string.deck_tool_smartart to R.string.deck_tool_smartart
        Tool.WORD_ART -> R.string.deck_tool_wordart to R.string.deck_tool_wordart
        Tool.MEDIA -> R.string.deck_tool_media to R.string.deck_tool_media_short
        Tool.LINK -> R.string.deck_tool_link to R.string.deck_tool_link
        Tool.SYMBOL -> R.string.deck_tool_symbol to R.string.deck_tool_symbol
        Tool.DATE_TIME -> R.string.deck_tool_datetime to R.string.deck_tool_datetime
        Tool.SLIDE_NUMBER -> R.string.deck_tool_slidenumber to R.string.deck_tool_slidenumber_short
        Tool.THEME -> R.string.deck_tool_theme to R.string.deck_tool_theme
        Tool.COLORS -> R.string.deck_tool_colors to R.string.deck_tool_colors_short
        Tool.FONTS -> R.string.deck_tool_fonts to R.string.deck_tool_fonts_short
        Tool.BACKGROUND -> R.string.deck_tool_background to R.string.deck_tool_background_short
        Tool.SLIDE_SIZE -> R.string.deck_tool_slidesize to R.string.deck_tool_slidesize
        Tool.HEADER_FOOTER -> R.string.deck_tool_headerfooter to R.string.deck_tool_headerfooter
        Tool.SLIDE_MASTER -> R.string.deck_tool_slidemaster to R.string.deck_tool_slidemaster
        Tool.TRANSITION -> R.string.deck_tool_transition to R.string.deck_tool_transition
        Tool.TRANSITION_OPTIONS -> R.string.deck_tool_transitionoptions to R.string.deck_tool_transitionoptions_short
        Tool.TRANSITION_TIMING -> R.string.deck_tool_transitiontiming to R.string.deck_tool_transitiontiming_short
        Tool.APPLY_ALL -> R.string.deck_tool_applyall to R.string.deck_tool_applyall
        Tool.ANIMATION -> R.string.deck_tool_animation to R.string.deck_tool_animation
        Tool.ANIMATION_OPTIONS -> R.string.deck_tool_animationoptions to R.string.deck_tool_animationoptions_short
        Tool.ANIMATION_TIMING -> R.string.deck_tool_animationtiming to R.string.deck_tool_animationtiming_short
        Tool.ANIMATION_PAINTER -> R.string.deck_tool_animationpainter to R.string.deck_tool_animationpainter_short
        Tool.ANIMATION_ORDER -> R.string.deck_tool_animationorder to R.string.deck_tool_animationorder_short
        Tool.PLAY_START -> R.string.deck_play_start to R.string.deck_tool_playstart_short
        Tool.PLAY_CURRENT -> R.string.deck_play_current to R.string.deck_tool_playcurrent_short
        Tool.REHEARSE -> R.string.deck_rehearse to R.string.deck_tool_rehearse_short
        Tool.CUSTOM_SHOWS -> R.string.deck_tool_customshows to R.string.deck_tool_customshows_short
        Tool.SETUP_SHOW -> R.string.deck_tool_setupshow to R.string.deck_tool_setupshow_short
        Tool.NEW_COMMENT -> R.string.deck_tool_newcomment to R.string.deck_tool_newcomment_short
        Tool.SHOW_COMMENTS -> R.string.deck_tool_showcomments to R.string.deck_tool_showcomments_short
        Tool.REPLY -> R.string.deck_tool_reply to R.string.deck_tool_reply
        Tool.RESOLVE -> R.string.deck_tool_resolve to R.string.deck_tool_resolve_short
        Tool.DELETE_COMMENT -> R.string.deck_tool_deletecomment to R.string.deck_tool_deletecomment_short
        Tool.SPELLING -> R.string.deck_tool_spelling to R.string.deck_tool_spelling_short
        Tool.ACCESSIBILITY -> R.string.deck_tool_accessibility to R.string.deck_tool_accessibility_short
        Tool.NORMAL -> R.string.deck_tool_normal to R.string.deck_tool_normal
        Tool.OUTLINE -> R.string.deck_tool_outline to R.string.deck_tool_outline
        Tool.SORTER -> R.string.deck_tool_sorter to R.string.deck_tool_sorter_short
        Tool.NOTES_PAGE -> R.string.deck_tool_notespage to R.string.deck_tool_notespage
        Tool.READING -> R.string.deck_tool_reading to R.string.deck_tool_reading_short
        Tool.RULER -> R.string.deck_tool_ruler to R.string.deck_tool_ruler
        Tool.GRIDLINES -> R.string.deck_tool_gridlines to R.string.deck_tool_gridlines
        Tool.GUIDES -> R.string.deck_tool_guides to R.string.deck_tool_guides
        Tool.NOTES -> R.string.deck_tool_notes to R.string.deck_tool_notes
        Tool.GRAYSCALE -> R.string.deck_tool_grayscale to R.string.deck_tool_grayscale
        Tool.OBJECTS -> R.string.deck_tool_objects to R.string.deck_tool_objects
        Tool.EDIT_TEXT -> R.string.deck_tool_edittext to R.string.deck_tool_edittext
        Tool.FILL -> R.string.deck_tool_fill to R.string.deck_tool_fill_short
        Tool.LINE -> R.string.deck_tool_line to R.string.deck_tool_line_short
        Tool.EFFECTS -> R.string.deck_tool_effects to R.string.deck_tool_effects_short
        Tool.QUICK_STYLE -> R.string.deck_tool_quickstyle to R.string.deck_tool_quickstyle_short
        Tool.POSITION -> R.string.deck_tool_position to R.string.deck_tool_position_short
        Tool.ALT_TEXT -> R.string.office_picture_alt_text to R.string.deck_tool_alttext_short
        Tool.CROP -> R.string.deck_tool_crop to R.string.deck_tool_crop
        Tool.CORRECTIONS -> R.string.deck_tool_corrections to R.string.deck_tool_corrections_short
        Tool.RESET_PICTURE -> R.string.deck_tool_resetpicture to R.string.deck_tool_resetpicture_short
        Tool.REPLACE_PICTURE -> R.string.deck_tool_replacepicture to R.string.deck_tool_replacepicture_short
        Tool.PLAYBACK -> R.string.deck_tool_playback to R.string.deck_tool_playback_short
        Tool.EDIT_CELLS -> R.string.deck_tool_editcells to R.string.deck_tool_editcells
        Tool.INSERT_ABOVE -> R.string.deck_tool_insertabove to R.string.deck_tool_insertabove_short
        Tool.INSERT_BELOW -> R.string.deck_tool_insertbelow to R.string.deck_tool_insertbelow_short
        Tool.INSERT_LEFT -> R.string.deck_tool_insertleft to R.string.deck_tool_insertleft_short
        Tool.INSERT_RIGHT -> R.string.deck_tool_insertright to R.string.deck_tool_insertright_short
        Tool.DELETE_ROWS -> R.string.deck_tool_deleterows to R.string.deck_tool_deleterows
        Tool.DELETE_COLUMNS -> R.string.deck_tool_deletecolumns to R.string.deck_tool_deletecolumns
        Tool.MERGE -> R.string.deck_tool_merge to R.string.deck_tool_merge_short
        Tool.SPLIT -> R.string.deck_tool_split to R.string.deck_tool_split_short
        Tool.TABLE_STYLE -> R.string.deck_tool_tablestyle to R.string.deck_tool_tablestyle_short
        Tool.SHADING -> R.string.deck_tool_shading to R.string.deck_tool_shading
        Tool.TABLE_OPTIONS -> R.string.deck_tool_tableoptions to R.string.deck_tool_tableoptions_short
        Tool.DISTRIBUTE_ROWS -> R.string.deck_tool_distributerows to R.string.deck_tool_distributerows_short
        Tool.DISTRIBUTE_COLUMNS -> R.string.deck_tool_distributecolumns to R.string.deck_tool_distributecolumns_short
        Tool.CHART_TYPE -> R.string.deck_tool_charttype to R.string.deck_tool_charttype_short
        Tool.CHART_DATA -> R.string.deck_tool_chartdata to R.string.deck_tool_chartdata_short
        Tool.CHART_OPTIONS -> R.string.deck_tool_chartoptions to R.string.deck_tool_chartoptions_short
        Tool.FIND -> R.string.office_find_and_replace to R.string.office_find
        Tool.REUSE_SLIDES -> R.string.deck_tool_reuseslides to R.string.deck_tool_reuseslides
        Tool.ICONS -> R.string.deck_tool_icons to R.string.deck_tool_icons
        Tool.PHOTO_ALBUM -> R.string.deck_tool_photoalbum to R.string.deck_tool_photoalbum
        Tool.ZOOM -> R.string.deck_canvas_zoom to R.string.deck_canvas_zoom
        Tool.ACTION -> R.string.deck_tool_action to R.string.deck_tool_action_short
        Tool.VARIANTS -> R.string.deck_tool_variants to R.string.deck_tool_variants
        Tool.THEME_EFFECTS -> R.string.deck_tool_themeeffects to R.string.deck_tool_effects_short
        Tool.DESIGN_IDEAS -> R.string.deck_tool_designideas to R.string.deck_tool_designideas
        Tool.BROWSE_THEME -> R.string.deck_tool_browsetheme to R.string.deck_tool_browsetheme_short
        Tool.TRANSITION_SOUND -> R.string.deck_tool_transitionsound to R.string.deck_tool_transitionsound_short
        Tool.PREVIOUS_COMMENT -> R.string.deck_tool_previouscomment to R.string.deck_tool_previouscomment_short
        Tool.NEXT_COMMENT -> R.string.deck_tool_nextcomment to R.string.deck_tool_nextcomment_short
        Tool.COMPARE -> R.string.deck_tool_compare to R.string.deck_tool_compare
        Tool.GUIDELINES -> R.string.deck_tool_guidelines to R.string.deck_tool_guidelines
        Tool.TEXT_TRANSFORM -> R.string.deck_tool_texttransform to R.string.deck_tool_texttransform_short
        Tool.DIAGRAM -> R.string.deck_tool_diagram to R.string.deck_tool_smartart
        Tool.PICTURE_STYLE -> R.string.deck_tool_picturestyle to R.string.deck_tool_picturestyle_short
        Tool.RECOLOR -> R.string.deck_tool_recolor to R.string.deck_tool_recolor
        Tool.ARTISTIC -> R.string.deck_tool_artistic to R.string.deck_tool_artistic_short
        Tool.REMOVE_BACKGROUND -> R.string.deck_tool_removebackground to R.string.deck_tool_removebackground
        Tool.TRANSPARENT_COLOR -> R.string.deck_tool_transparentcolor to R.string.deck_tool_transparentcolor_short
        Tool.COMPRESS -> R.string.deck_tool_compress to R.string.deck_tool_compress_short
        Tool.BORDERS -> R.string.deck_tool_borders to R.string.deck_tool_borders
        Tool.CELL_ALIGN -> R.string.deck_tool_cellalign to R.string.deck_tool_cellalign_short
        Tool.CELL_MARGINS -> R.string.deck_tool_cellmargins to R.string.deck_tool_cellmargins_short
    }
    @StringRes fun name(tool: Tool): Int = pair(tool).first
    @StringRes fun short(tool: Tool): Int = pair(tool).second
}

// Icons

/** Material icons for the tools (iOS twin: SlidesSymbols). */
object SlidesIcons {
    /** [direction]: the app's, for the one glyph Material draws separately for RTL (numbered list). */
    fun tool(tool: Tool, direction: LayoutDirection = LayoutDirection.Ltr): ImageVector = when (tool) {
        Tool.FONT -> Icons.Outlined.FontDownload
        Tool.SIZE -> Icons.Outlined.FormatSize
        Tool.GROW -> Icons.Outlined.TextIncrease
        Tool.SHRINK -> Icons.Outlined.TextDecrease
        Tool.BOLD -> Icons.Outlined.FormatBold
        Tool.ITALIC -> Icons.Outlined.FormatItalic
        Tool.UNDERLINE -> Icons.Outlined.FormatUnderlined
        Tool.STRIKE -> Icons.Outlined.FormatStrikethrough
        Tool.COLOR -> Icons.Outlined.FormatColorText
        Tool.HIGHLIGHT -> Icons.Outlined.BorderColor
        Tool.CLEAR_FORMAT -> Icons.Outlined.FormatClear
        Tool.BULLETS -> Icons.AutoMirrored.Outlined.FormatListBulleted
        Tool.NUMBERING -> numberedListGlyph(direction)
        Tool.OUTDENT -> Icons.AutoMirrored.Outlined.FormatIndentDecrease
        Tool.INDENT -> Icons.AutoMirrored.Outlined.FormatIndentIncrease
        // direction: absolute ("Align left" is the text's physical alignment; slides and titles keep their own direction)
        Tool.ALIGN_LEFT -> Icons.Outlined.FormatAlignLeft
        Tool.ALIGN_CENTER -> Icons.Outlined.FormatAlignCenter
        Tool.ALIGN_RIGHT -> Icons.Outlined.FormatAlignRight
        Tool.JUSTIFY -> Icons.Outlined.FormatAlignJustify
        Tool.LINE_SPACING -> Icons.Outlined.FormatLineSpacing
        Tool.CUT -> Icons.Outlined.ContentCut
        Tool.COPY -> Icons.Outlined.ContentCopy
        Tool.PASTE -> Icons.Outlined.ContentPaste
        Tool.PAINTER -> Icons.Outlined.FormatPaint
        Tool.NEW_SLIDE -> Icons.Outlined.AddBox
        Tool.LAYOUT -> Icons.Outlined.Dashboard
        Tool.DUPLICATE_SLIDE -> Icons.Outlined.LibraryAdd
        Tool.DELETE_SLIDE -> Icons.Outlined.Delete
        Tool.HIDE_SLIDE -> Icons.Outlined.VisibilityOff
        Tool.ARRANGE -> Icons.Outlined.Layers
        Tool.MORE_TOOLS -> Icons.Outlined.Apps
        Tool.TEXT_BOX -> Icons.Outlined.TextFields
        Tool.SHAPE -> Icons.Outlined.Category
        Tool.PICTURE -> Icons.Outlined.Image
        Tool.TABLE -> Icons.Outlined.TableChart
        Tool.CHART -> Icons.Outlined.BarChart
        Tool.SMART_ART -> Icons.Outlined.AccountTree
        Tool.WORD_ART -> Icons.Outlined.TextFormat
        Tool.MEDIA -> Icons.Outlined.PlayCircle
        Tool.LINK -> Icons.Outlined.Link
        Tool.SYMBOL -> Icons.Outlined.Functions
        Tool.DATE_TIME -> Icons.Outlined.Event
        Tool.SLIDE_NUMBER -> Icons.Outlined.Numbers
        Tool.THEME -> Icons.Outlined.Palette
        Tool.COLORS -> Icons.Outlined.ColorLens
        Tool.FONTS -> Icons.Outlined.FontDownload
        Tool.BACKGROUND -> Icons.Outlined.Wallpaper
        Tool.SLIDE_SIZE -> Icons.Outlined.AspectRatio
        Tool.HEADER_FOOTER -> Icons.Outlined.ViewHeadline
        Tool.SLIDE_MASTER -> Icons.AutoMirrored.Outlined.ViewQuilt
        Tool.TRANSITION -> Icons.Outlined.Animation
        Tool.TRANSITION_OPTIONS -> Icons.Outlined.Tune
        Tool.TRANSITION_TIMING -> Icons.Outlined.Timer
        Tool.APPLY_ALL -> Icons.Outlined.DoneAll
        Tool.ANIMATION -> Icons.Outlined.MotionPhotosOn
        Tool.ANIMATION_OPTIONS -> Icons.Outlined.Tune
        Tool.ANIMATION_TIMING -> Icons.Outlined.Timer
        Tool.ANIMATION_PAINTER -> Icons.Outlined.Brush
        Tool.ANIMATION_ORDER -> Icons.Outlined.SwapVert
        Tool.PLAY_START -> Icons.Outlined.SkipPrevious
        Tool.PLAY_CURRENT -> Icons.Filled.PlayArrow
        Tool.REHEARSE -> Icons.Outlined.AvTimer
        Tool.CUSTOM_SHOWS -> Icons.AutoMirrored.Outlined.List
        Tool.SETUP_SHOW -> Icons.Outlined.Settings
        Tool.NEW_COMMENT -> Icons.Outlined.AddComment
        Tool.SHOW_COMMENTS -> Icons.Outlined.Forum
        Tool.REPLY -> Icons.AutoMirrored.Outlined.Reply
        Tool.RESOLVE -> Icons.Outlined.TaskAlt
        Tool.DELETE_COMMENT -> Icons.Outlined.Delete
        Tool.SPELLING -> Icons.Outlined.Spellcheck
        Tool.ACCESSIBILITY -> Icons.Outlined.Accessibility
        Tool.NORMAL -> Icons.Outlined.Slideshow
        Tool.OUTLINE -> Icons.AutoMirrored.Outlined.ViewList
        Tool.SORTER -> Icons.Outlined.GridView
        Tool.NOTES_PAGE -> Icons.AutoMirrored.Outlined.Notes
        Tool.READING -> Icons.AutoMirrored.Outlined.MenuBook
        Tool.RULER -> Icons.Outlined.Straighten
        Tool.GRIDLINES -> Icons.Outlined.Grid4x4
        Tool.GUIDES -> Icons.Outlined.CropFree
        Tool.NOTES -> Icons.AutoMirrored.Outlined.SpeakerNotes
        Tool.GRAYSCALE -> Icons.Outlined.Contrast
        Tool.OBJECTS -> Icons.AutoMirrored.Outlined.List
        Tool.EDIT_TEXT -> Icons.Outlined.Edit
        Tool.FILL -> Icons.Outlined.FormatColorFill
        Tool.LINE -> Icons.Outlined.BorderColor
        Tool.EFFECTS -> Icons.Outlined.BlurOn
        Tool.QUICK_STYLE -> Icons.Outlined.Style
        Tool.POSITION -> Icons.Outlined.OpenWith
        Tool.ALT_TEXT -> Icons.AutoMirrored.Outlined.ShortText
        Tool.CROP -> Icons.Outlined.Crop
        Tool.CORRECTIONS -> Icons.Outlined.Tune
        Tool.RESET_PICTURE -> Icons.Outlined.RestartAlt
        Tool.REPLACE_PICTURE -> Icons.Outlined.Collections
        Tool.PLAYBACK -> Icons.Outlined.PlayCircle
        Tool.EDIT_CELLS -> Icons.Outlined.EditNote
        Tool.INSERT_ABOVE -> Icons.Outlined.VerticalAlignTop
        Tool.INSERT_BELOW -> Icons.Outlined.VerticalAlignBottom
        Tool.INSERT_LEFT -> Icons.Outlined.West
        Tool.INSERT_RIGHT -> Icons.Outlined.East
        Tool.DELETE_ROWS -> Icons.Outlined.RemoveCircleOutline
        Tool.DELETE_COLUMNS -> Icons.Outlined.DeleteSweep
        Tool.MERGE -> Icons.AutoMirrored.Outlined.CallMerge
        Tool.SPLIT -> Icons.AutoMirrored.Outlined.CallSplit
        Tool.TABLE_STYLE -> Icons.Outlined.TableView
        Tool.SHADING -> Icons.Outlined.FormatColorFill
        Tool.TABLE_OPTIONS -> Icons.Outlined.Checklist
        Tool.DISTRIBUTE_ROWS -> Icons.Outlined.UnfoldMore
        Tool.DISTRIBUTE_COLUMNS -> Icons.Outlined.SwapHoriz
        Tool.CHART_TYPE -> Icons.Outlined.PieChart
        Tool.CHART_DATA -> Icons.Outlined.TableChart
        Tool.CHART_OPTIONS -> Icons.Outlined.Checklist
        Tool.FIND -> Icons.Outlined.FindReplace
        Tool.REUSE_SLIDES -> Icons.Outlined.FileOpen
        Tool.ICONS -> Icons.Outlined.EmojiSymbols
        Tool.PHOTO_ALBUM -> Icons.Outlined.PhotoLibrary
        Tool.ZOOM -> Icons.Outlined.ZoomIn
        Tool.ACTION -> Icons.Outlined.TouchApp
        Tool.VARIANTS -> Icons.Outlined.ViewCarousel
        Tool.THEME_EFFECTS -> Icons.Outlined.BlurOn
        Tool.DESIGN_IDEAS -> Icons.Outlined.Lightbulb
        Tool.BROWSE_THEME -> Icons.Outlined.FolderOpen
        Tool.TRANSITION_SOUND -> Icons.Outlined.MusicNote
        Tool.PREVIOUS_COMMENT -> Icons.Outlined.ArrowUpward
        Tool.NEXT_COMMENT -> Icons.Outlined.ArrowDownward
        Tool.COMPARE -> Icons.Outlined.Difference
        Tool.GUIDELINES -> Icons.Outlined.BorderInner
        Tool.TEXT_TRANSFORM -> Icons.Outlined.TextRotationNone
        Tool.DIAGRAM -> Icons.Outlined.AccountTree
        Tool.PICTURE_STYLE -> Icons.Outlined.FilterFrames
        Tool.RECOLOR -> Icons.Outlined.InvertColors
        Tool.ARTISTIC -> Icons.Outlined.FilterVintage
        Tool.REMOVE_BACKGROUND -> Icons.Outlined.Deblur
        Tool.TRANSPARENT_COLOR -> Icons.Outlined.Colorize
        Tool.COMPRESS -> Icons.Outlined.Compress
        Tool.BORDERS -> Icons.Outlined.BorderAll
        Tool.CELL_ALIGN -> Icons.Outlined.VerticalAlignCenter
        Tool.CELL_MARGINS -> Icons.Outlined.Padding
    }

    fun arrange(id: String): ImageVector = when (id) {
        "front" -> Icons.Outlined.FlipToFront
        "forward" -> Icons.Outlined.ArrowUpward
        "backward" -> Icons.Outlined.ArrowDownward
        "back" -> Icons.Outlined.FlipToBack
        "group" -> Icons.Outlined.Workspaces
        // No WorkspacesOutline in the icon set.
        "ungroup" -> Icons.Outlined.Dashboard
        "regroup" -> Icons.Outlined.Autorenew
        "rotateleft" -> Icons.AutoMirrored.Outlined.RotateLeft
        "rotateright" -> Icons.AutoMirrored.Outlined.RotateRight
        "fliph" -> Icons.Outlined.Flip
        "flipv" -> Icons.Outlined.SwapVert
        "align" -> Icons.AutoMirrored.Outlined.AlignHorizontalLeft
        "distribute" -> Icons.Outlined.HorizontalDistribute
        else -> Icons.Outlined.Layers
    }
}

// The tool view

/** Where a tool is drawn: the wide ribbon, a row of the Aa sheet / side panel, or a tile of the + grid. */
enum class SlidesToolStyle { RIBBON, SHEET, GRID }

/** `RRGGBB` as a colour, or null. */
private fun slidesColor(hex: String?): Color? {
    val value = hex?.takeIf { it.length == 6 }?.toLongOrNull(16) ?: return null
    // style: exception (Document and canvas content: a document colour from its hex)
    return Color(0xFF000000 or value)
}

/** The one catalog lookup: the first control whose [key] (`id` or `label`) is [value]. */
private fun catalogControl(catalog: JSONObject, key: String, value: String): JSONObject? {
    val controls = catalog.optJSONArray("controls") ?: return null
    return (0 until controls.length()).firstNotNullOfOrNull { i -> controls.optJSONObject(i)?.takeIf { it.opt(key) as? String == value } }
}

/**
 * A catalog control: its form when it has fields, else a direct run with its preset params. With [scope] and [ran]
 * (the + grid's close), [ran] follows the hand-off to a form at once, but a direct run only once it ran and succeeded:
 * a run dropped while busy or one that failed leaves the grid open (runThen).
 */
private fun openControl(
    model: DeckModel, router: SlidesRouter, control: JSONObject, scope: kotlinx.coroutines.CoroutineScope? = null, ran: (() -> Unit)? = null,
) {
    if (SlideMoreTools.needsForm(control)) { router.form(control); ran?.invoke(); return }
    val id = control.opt("id") as? String ?: return
    val params = control.optJSONObject("params")?.let { JSONObject(it.toString()) } ?: JSONObject()
    if (scope == null || ran == null) model.command(id, params) else runThen(model, scope, { model.command(id, params) }, ran)
}

/** "1", "1.15", "1.5": a line spacing's tag, in POSIX form (the menu shows it in the user's locale). */
private fun spacingText(lines: Double): String = BigDecimal.valueOf(lines).stripTrailingZeros().toPlainString()

private val LINE_SPACINGS = listOf(1.0, 1.15, 1.5, 2.0, 2.5, 3.0)

/**
 * One Slides control, drawn by its [SlideRibbon.Action] at its declared width in the ribbon ([SlidesToolStyle.RIBBON]),
 * as a wide row in the Aa sheet ([SlidesToolStyle.SHEET]; the caller's Row weights it) or as a tile in the + grid
 * ([SlidesToolStyle.GRID]). Tags are `<owner>.<tool>`. iOS twin: SlidesToolView.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SlidesToolView(
    model: DeckModel, tool: Tool, style: SlidesToolStyle = SlidesToolStyle.RIBBON, owner: String = "slides.ribbon", moreGroup: String = "Text",
) {
    val tag = "$owner.${tool.tag}"
    val router = LocalSlidesRouter.current
    val format = model.selectionFormat
    val enabled = SlideRibbon.enabled(tool, model.busy) { model.enabled(it) }
    val catalog = model.catalog
    val scope = rememberCoroutineScope()
    fun control(command: String) = catalogControl(catalog, "id", command)
    /** Run [command]; in the + grid, close it once the command succeeded (a form, importer or More Tools closes it at once). */
    fun run(command: String, params: JSONObject = JSONObject()) {
        runThen(model, scope, { model.command(command, params) }) { if (style == SlidesToolStyle.GRID) router.dismiss() }
    }
    fun handOff() { if (style == SlidesToolStyle.GRID) router.dismiss() }

    when (tool.action) {
        SlideRibbon.Action.FIELD -> if (tool == Tool.FONT) FontField(model, tag, style, enabled) else {
            // No Default (it set 18 pt, not the theme's size) and "—" with no size, as on iOS (final review M4).
            SizeField(
                format.size?.roundToInt(), { size -> size?.let { model.command("format.size", JSONObject().put("size", it)) } },
                if (style == SlidesToolStyle.RIBBON) Modifier.widthIn(min = SlideRibbon.SIZE_FIELD.dp) else Modifier.fillMaxWidth(),
                fitText = style == SlidesToolStyle.RIBBON, tag = tag, enabled = enabled, showDefault = false, empty = "—",
            )
        }
        SlideRibbon.Action.RUN -> {
            val isOn = SlideRibbon.isOn(tool, format)
            ToolFace(tool, style, tag, enabled, toggle = isOn) { run(tool.commands[0], JSONObject(SlideRibbon.params(tool, format))) }
        }
        SlideRibbon.Action.SWATCH -> SwatchTool(model, tool, tool.swatch!!, style, tag, enabled, if (tool.swatch == SlideSwatches.Kind.FILL) format.fill else null)
        SlideRibbon.Action.GALLERY -> GalleryTool(model, tool, tool.gallery!!, style, tag, enabled)
        SlideRibbon.Action.FIND, SlideRibbon.Action.REUSE, SlideRibbon.Action.ALBUM, SlideRibbon.Action.COMPARE ->
            ToolFace(tool, style, tag, enabled) { SlideRibbon.sheet(tool.action)?.let { router.sheet(it) }; handOff() }
        SlideRibbon.Action.MENU -> MenuTool(model, tool, style, tag, enabled)
        SlideRibbon.Action.ENTRIES -> MenuButton(tool, style, tag, enabled) { close -> EntryItems(model, tool.commands, tag, close, scope) { handOff() } }
        SlideRibbon.Action.FORM -> {
            val form = control(tool.commands[0])
            ToolFace(tool, style, tag, enabled && form != null) { form?.let { openControl(model, router, it, scope) { handOff() } } }
        }
        SlideRibbon.Action.INSERT_TEXT -> {
            val text = stringResource(R.string.deck_text_box_default)
            ToolFace(tool, style, tag, enabled) { runThen(model, scope, { model.insertTextBox(text) }) { router.dismiss() } }
        }
        SlideRibbon.Action.PICKER -> PickerTool(model, tool, style, tag, enabled)
        SlideRibbon.Action.IMPORTER -> if (tool == Tool.MEDIA) {
            MenuButton(tool, style, tag, enabled) { close ->
                SlidesMenuItem(stringResource(R.string.deck_audio_menu), "$tag.audio") { close(); router.importer("insert.audio", null); handOff() }
                SlidesMenuItem(stringResource(R.string.deck_video_menu), "$tag.video") { close(); router.importer("insert.video", null); handOff() }
            }
        } else {
            ToolFace(tool, style, tag, enabled) { router.importer(tool.native[0], null); handOff() }
        }
        SlideRibbon.Action.POPOVER -> PlaybackTool(model, tool, style, tag)
        SlideRibbon.Action.REVIEW -> ToolFace(tool, style, tag, enabled) { router.review(tool.native[0]) }
        SlideRibbon.Action.SHOW -> ToolFace(tool, style, tag, enabled) {
            when (tool) {
                Tool.PLAY_CURRENT -> model.show("start", from = model.state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0)
                Tool.REHEARSE -> model.show("start", params = JSONObject().put("rehearse", true))
                else -> model.show("start")
            }
        }
        SlideRibbon.Action.VIEW -> {
            val mode = when (tool) {
                Tool.NORMAL -> "Normal"; Tool.OUTLINE -> "Outline"; Tool.SORTER -> "Sorter"; Tool.NOTES_PAGE -> "Notes page"; Tool.READING -> "Reading"
                else -> null
            }
            if (mode != null) {
                ToolFace(tool, style, tag, !model.busy, selected = model.viewMode == mode) { model.setView(mode) }
            } else {
                val on = when (tool) {
                    Tool.RULER -> model.ruler; Tool.GRIDLINES -> model.gridlines; Tool.GUIDES -> model.guides
                    Tool.NOTES -> model.showNotes; Tool.GRAYSCALE -> model.grayscale; else -> model.showObjects
                }
                ToolFace(tool, style, tag, true, toggle = on) {
                    when (tool) {
                        Tool.RULER -> model.ruler = !on; Tool.GRIDLINES -> model.gridlines = !on; Tool.GUIDES -> model.guides = !on
                        Tool.NOTES -> model.showNotes = !on; Tool.GRAYSCALE -> model.grayscale = !on; else -> model.showObjects = !on
                    }
                }
            }
        }
        SlideRibbon.Action.MORE_TOOLS -> ToolFace(tool, style, tag, true) { router.moreTools(moreGroup); handOff() }
        SlideRibbon.Action.EDIT -> {
            val can = if (tool == Tool.EDIT_CELLS) format.kind == SlideSelectionFormat.Kind.TABLE
                else format.kind == SlideSelectionFormat.Kind.TEXT || format.kind == SlideSelectionFormat.Kind.SHAPE
            ToolFace(tool, style, tag, can && !model.busy) { router.edit { if (tool == Tool.EDIT_CELLS) model.beginTable() else model.beginText() } }
        }
    }
}

/**
 * Starts a command with [start] and runs [then] once it ran and succeeded. While the model is busy the command would
 * be dropped (DeckModel.task), so nothing starts and [then] never runs: a tap is never reported as a success.
 */
private fun runThen(model: DeckModel, scope: kotlinx.coroutines.CoroutineScope, start: () -> Unit, then: () -> Unit) {
    if (model.busy) return
    start()
    scope.launch {
        snapshotFlow { model.busy }.first { !it }
        if (model.error == null) then()
    }
}

/**
 * The control as it is drawn, by declared width and style: a 44 dp format button ([toggle] non-null is an on/off
 * toggle), a 48 dp icon field (with ▾ when [chevron]), or the labelled button, row or tile. [selected] non-null is a
 * selectable choice (a view mode); [expanded] non-null is a menu's state.
 */
@Composable
private fun ToolFace(
    tool: Tool, style: SlidesToolStyle, tag: String, enabled: Boolean, toggle: Boolean? = null, selected: Boolean? = null,
    chevron: Boolean = false, expanded: Boolean? = null, onClick: () -> Unit,
) {
    val palette = LocalOfficeFormatPalette.current
    val icon = SlidesIcons.tool(tool, LocalLayoutDirection.current)
    val name = stringResource(SlidesWords.name(tool))
    val onText = stringResource(R.string.office_toggle_on)
    val offText = stringResource(R.string.office_toggle_off)
    val openText = stringResource(if (expanded == true) R.string.office_expanded else R.string.office_collapsed)
    val highlight = selected == true
    val state = Modifier.semantics {
        if (selected != null) { this.selected = selected; stateDescription = if (selected) onText else offText }
        if (expanded != null) stateDescription = openText
    }
    val dim = palette.secondary.copy(alpha = 0.5f)
    if (tool.width == SlideRibbon.BUTTON) {
        SenkoToolButton(icon, name, toggle, onClick, Modifier.testTag(tag), filled = style != SlidesToolStyle.RIBBON, enabled = enabled, selectedTrait = true)
        return
    }
    if (tool.width < SlideRibbon.LABELLED) {
        Row(
            Modifier.size(tool.width.dp, SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md))
                .background(if (highlight) palette.accent.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
                .clickable(enabled = enabled, onClick = onClick).hand()
                .semantics(mergeDescendants = true) { contentDescription = name; role = if (expanded != null) Role.DropdownList else Role.Button }
                .then(state).testTag(tag),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            Icon(icon, null, tint = if (enabled) palette.ink else dim, modifier = Modifier.size(SenkoIconSize.control))
            if (chevron) Icon(Icons.Outlined.ArrowDropDown, null, tint = palette.secondary, modifier = Modifier.size(SenkoIconSize.inline))
        }
        return
    }
    when (style) {
        SlidesToolStyle.RIBBON -> SlidesRibbonTile(
            icon, SlidesWords.short(tool), SlidesWords.name(tool), tag, enabled,
            Modifier.clip(RoundedCornerShape(SenkoRadius.sm))
                .background(if (highlight) palette.accent.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent).then(state),
            onClick = onClick,
        )
        // The Style tool row: its role (a drop-down list when it opens a menu) and state come first and stay.
        SlidesToolStyle.SHEET -> SenkoToolRow(
            icon, name, onClick,
            Modifier.semantics(mergeDescendants = true) { role = if (expanded != null) Role.DropdownList else Role.Button }.then(state).testTag(tag),
            enabled = enabled, minHeight = SenkoControl.hitArea, highlight = highlight,
            trailing = if (chevron) ({ Icon(Icons.Outlined.ArrowDropDown, null, tint = palette.secondary) }) else null,
        ) {
            Text(name, color = palette.ink, style = MaterialTheme.typography.bodyLarge, maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        }
        SlidesToolStyle.GRID -> Column(
            Modifier.fillMaxWidth().heightIn(min = 88.dp).clip(RoundedCornerShape(SenkoRadius.md)).background(palette.field)
                .clickable(enabled = enabled, onClick = onClick).hand()
                .semantics(mergeDescendants = true) { role = Role.Button }.then(state).testTag(tag).padding(SenkoSpace.s8),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6, Alignment.CenterVertically),
        ) {
            Icon(icon, null, tint = if (enabled) palette.accent else dim, modifier = Modifier.size(SenkoIconSize.large))
            Text(name, color = if (enabled) palette.ink else dim, style = SenkoType.footnote, maxLines = 2, textAlign = TextAlign.Center)
        }
    }
}

/** A tool that opens a menu: its face (▾ unless a labelled ribbon button) over a dropdown of [items]; `close` closes it. */
// style: exception (Style composition: composes the tool's face (SenkoToolButton, SenkoToolRow) and SenkoMenu; draws no control look of its own)
@Composable private fun MenuButton(
    tool: Tool, style: SlidesToolStyle, tag: String, enabled: Boolean, items: @Composable ColumnScope.(close: () -> Unit) -> Unit,
) {
    var open by remember { mutableStateOf(false) }
    Box {
        ToolFace(tool, style, tag, enabled, chevron = tool.width != SlideRibbon.LABELLED || style == SlidesToolStyle.SHEET, expanded = open) { open = true }
        SenkoMenu(open, { open = false }, modifier = SlidesPopupTags.testTag("$tag.menu"), minWidth = MENU_MIN_WIDTH) { items { open = false } }
    }
}

@Composable
private fun SlidesMenuItem(text: String, tag: String, enabled: Boolean = true, icon: ImageVector? = null, onClick: () -> Unit) =
    SenkoMenuItem(text, onClick, Modifier.hand().testTag(tag), icon = icon, enabled = enabled)

/** A menu item that runs [command] with [params], enabled by the command. */
@Composable
private fun CommandItem(model: DeckModel, @StringRes label: Int, command: String, tag: String, close: () -> Unit, params: JSONObject = JSONObject()) {
    SlidesMenuItem(stringResource(label), tag, model.enabled(command)) { close(); model.command(command, params) }
}

/**
 * Each catalog entry of [command] by its name in the app language: a form, or a run of its preset params. Tags `<tag>.<catalog index>`.
 * [ran] (the + grid's close) follows as in [openControl]; [scope] is the tool's, which outlives the closed menu.
 */
@Composable
private fun EntryItems(
    model: DeckModel, command: String, tag: String, close: () -> Unit, scope: kotlinx.coroutines.CoroutineScope? = null, ran: (() -> Unit)? = null,
) = EntryItems(model, listOf(command), tag, close, scope, ran)

/** [EntryItems] over the entries of every command in [commands], in catalog order; each is enabled by its own command. */
@Composable
private fun EntryItems(
    model: DeckModel, commands: List<String>, tag: String, close: () -> Unit, scope: kotlinx.coroutines.CoroutineScope? = null, ran: (() -> Unit)? = null,
) {
    val router = LocalSlidesRouter.current
    val words = rememberSlideCatalogWords()
    for (entry in SlideMoreTools.entriesFor(commands, model.catalog)) {
        val control = SlideMoreTools.control(entry, model.catalog) ?: continue
        SlidesMenuItem(SlideMoreTools.label(control, words), "$tag.${entry.index}", model.enabled(entry.command)) { close(); openControl(model, router, control, scope, ran) }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun MenuTool(model: DeckModel, tool: Tool, style: SlidesToolStyle, tag: String, enabled: Boolean) {
    val router = LocalSlidesRouter.current
    when (tool) {
        Tool.LINE_SPACING -> MenuButton(tool, style, tag, enabled) { close ->
            for (lines in LINE_SPACINGS) {
                SlidesMenuItem(NumberFormat.getInstance().format(lines), "$tag.${spacingText(lines)}") { close(); model.command("format.lineSpacing", JSONObject().put("lines", lines)) }
            }
            HorizontalDivider()
            EntryItems(model, "format.lineSpacing", tag, close)
        }
        Tool.PASTE -> MenuButton(tool, style, tag, enabled) { close ->
            CommandItem(model, R.string.deck_tool_paste, "edit.paste", "$tag.paste", close)
            CommandItem(model, R.string.deck_paste_match, "edit.pasteText", "$tag.match", close)
        }
        Tool.PAINTER -> MenuButton(tool, style, tag, enabled) { close ->
            CommandItem(model, R.string.deck_tool_painter, "format.painter", "$tag.copy", close)
            CommandItem(model, R.string.deck_paste_formatting, "format.painterApply", "$tag.apply", close)
        }
        Tool.ANIMATION_PAINTER -> MenuButton(tool, style, tag, enabled) { close ->
            CommandItem(model, R.string.deck_tool_animationpainter, "animation.painter", "$tag.copy", close)
            CommandItem(model, R.string.deck_apply_animation, "animation.painterApply", "$tag.apply", close)
        }
        Tool.ARRANGE -> if (style == SlidesToolStyle.SHEET) ArrangeGrid(model, tool, tag) else MenuButton(tool, style, tag, enabled) { close ->
            SlideRibbon.ARRANGE_ITEMS.forEachIndexed { index, (id, command) ->
                if (index in listOf(4, 7, 11)) HorizontalDivider()
                SlidesMenuItem(stringResource(SlidesWords.arrange(id)), "$tag.$id", model.enabled(command), SlidesIcons.arrange(id)) {
                    close(); runArrange(model, router, command)
                }
            }
        }
        Tool.BACKGROUND -> MenuButton(tool, style, tag, enabled) { close ->
            Text(stringResource(R.string.deck_tool_color_short), style = MaterialTheme.typography.labelMedium,
                color = LocalOfficeFormatPalette.current.secondary, modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp))
            SwatchItems(model, SlideSwatches.Kind.BACKGROUND, tag, close)
            SlidesMenuItem(stringResource(R.string.deck_picture_menu), "$tag.picture") { close(); router.importer("design.background", null) }
            HorizontalDivider()
            EntryItems(model, "design.background", tag, close)
            EntryItems(model, "design.hideBackgroundGraphics", tag, close)
        }
        Tool.SLIDE_MASTER -> MenuButton(tool, style, tag, enabled) { close ->
            CommandItem(model, R.string.deck_tool_slidemaster, "view.slideMaster", "$tag.open", close, JSONObject().put("master", 0))
            CommandItem(model, R.string.deck_close_master, "view.closeMaster", "$tag.close", close)
        }
        Tool.CUSTOM_SHOWS -> MenuButton(tool, style, tag, true) { close ->
            val shows = model.state.optJSONObject("document")?.optJSONArray("customShows")
            for (index in 0 until (shows?.length() ?: 0)) {
                val name = shows?.optJSONObject(index)?.opt("name") as? String ?: continue
                SlidesMenuItem(name, "$tag.show$index", !model.busy) { close(); model.show("start", params = JSONObject().put("customShow", name)) }
            }
            HorizontalDivider()
            EntryItems(model, "show.customShow", tag, close)
        }
        else -> {
            val form = catalogControl(model.catalog, "id", tool.commands[0])
            ToolFace(tool, style, tag, enabled && form != null) { form?.let { openControl(model, router, it) } }
        }
    }
}

/** An arrange item: its form when its catalog control has fields, else the command. */
private fun runArrange(model: DeckModel, router: SlidesRouter, command: String) {
    val control = catalogControl(model.catalog, "id", command)
    if (control != null) openControl(model, router, control) else model.command(command)
}

/** The Aa sheet's Arrange: the same items as 44 dp buttons in a wrapping row, Align… and Distribute… as wide rows. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ArrangeGrid(model: DeckModel, tool: Tool, tag: String) {
    val router = LocalSlidesRouter.current
    val palette = LocalOfficeFormatPalette.current
    val (wide, small) = SlideRibbon.ARRANGE_ITEMS.partition { it.first == "align" || it.first == "distribute" }
    Column(Modifier.fillMaxWidth().testTag(tag), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
        Text(stringResource(SlidesWords.name(tool)), color = palette.secondary, style = SenkoType.footnote)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            for ((id, command) in small) {
                SenkoToolButton(SlidesIcons.arrange(id), stringResource(SlidesWords.arrange(id)), null, { runArrange(model, router, command) },
                    Modifier.testTag("$tag.$id"), enabled = model.enabled(command))
            }
        }
        for ((id, command) in wide) {
            SenkoToolRow(SlidesIcons.arrange(id), stringResource(SlidesWords.arrange(id)), { runArrange(model, router, command) },
                Modifier.testTag("$tag.$id"), enabled = model.enabled(command), minHeight = SenkoControl.hitArea)
        }
    }
}

/** The font field: the catalog's fonts (Docs' list when the catalog has none), the current one first and ticked. */
// style: exception (Style composition: composes SenkoMenuField and SenkoMenu; draws no control look of its own)
@Composable private fun FontField(model: DeckModel, tag: String, style: SlidesToolStyle, enabled: Boolean) {
    var open by remember { mutableStateOf(false) }
    val current = model.selectionFormat.font
    val label = stringResource(R.string.office_font)
    val catalogFonts = model.catalog.optJSONObject("galleries")?.optJSONArray("fonts")
    val names = remember(catalogFonts, current) {
        val all = (0 until (catalogFonts?.length() ?: 0)).mapNotNull { i ->
            (catalogFonts?.opt(i) as? String ?: catalogFonts?.optJSONObject(i)?.opt("name") as? String)?.takeIf { it.isNotEmpty() }
        }.ifEmpty { OfficeFormatChoices.FONTS.filterNotNull() }
        val sorted = all.distinct().sortedWith(String.CASE_INSENSITIVE_ORDER)
        if (current == null) sorted else listOf(current) + sorted.filter { it != current }
    }
    val value = current ?: label
    val ribbon = style == SlidesToolStyle.RIBBON
    val description = if (current == null) label else stringResource(R.string.deck_field_value, label, current)
    val state = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
    Box(if (ribbon) Modifier else Modifier.fillMaxWidth()) {
        // 48 dp tall here (the shared field is 44 dp; Docs keeps its own), a dropdown with its expanded state.
        SenkoMenuField(
            value,
            (if (ribbon) Modifier.widthIn(min = SlideRibbon.FONT_FIELD.dp) else Modifier.fillMaxWidth()).heightIn(min = SenkoControl.hitArea)
                .semantics { contentDescription = description; role = Role.DropdownList; stateDescription = state }.testTag(tag),
            fitText = ribbon, maxWidth = if (ribbon && current != null) FONT_FIELD_MAX else null, enabled = enabled,
        ) { open = true }
        SenkoMenu(open, { open = false }, modifier = SlidesPopupTags.testTag("$tag.menu"), minWidth = MENU_MIN_WIDTH) {
            for (name in names) {
                SenkoMenuItem(
                    name,
                    onClick = { open = false; model.command("format.font", JSONObject().put("family", name)) },
                    modifier = Modifier.hand().testTag("$tag.$name"),
                    selected = name == current,
                    check = SenkoMenuCheck.Trailing,
                )
            }
        }
    }
}

/** The swatch choices of [kind] as menu items, each a colour dot and its name. */
@Composable
private fun SwatchItems(model: DeckModel, kind: SlideSwatches.Kind, tag: String, close: () -> Unit) {
    val palette = LocalOfficeFormatPalette.current
    for (choice in SlideSwatches.choices(kind)) {
        val color = slidesColor(choice.hex)
        SenkoMenuItem(
            stringResource(choice.name),
            onClick = { close(); model.command(SlideSwatches.command(kind), JSONObject(SlideSwatches.params(kind, choice.hex))) },
            modifier = Modifier.hand().testTag("$tag.${choice.hex ?: "none"}"),
            icon = Icons.Outlined.Block,
            preview = color?.let { swatch -> {
                // style: exception (Document and canvas content: the colour's swatch dot)
                Box(Modifier.size(20.dp).clip(CircleShape).background(swatch).border(1.dp, palette.rule, CircleShape))
            } },
        )
    }
}

/**
 * A colour tool: in the ribbon Docs' 56 dp swatch button whose menu lists the choices, then Picture… (fill and
 * background) and Custom…; in the Aa sheet the swatch grid under its name.
 */
@Composable
private fun SwatchTool(model: DeckModel, tool: Tool, kind: SlideSwatches.Kind, style: SlidesToolStyle, tag: String, enabled: Boolean, current: String?) {
    val palette = LocalOfficeFormatPalette.current
    val router = LocalSlidesRouter.current
    val name = stringResource(SlidesWords.name(tool))
    if (style != SlidesToolStyle.RIBBON) {
        Column(Modifier.fillMaxWidth().semantics { contentDescription = name }.testTag(tag), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
            Text(name, color = palette.secondary, style = SenkoType.footnote)
            SlidesSwatchGrid(model, kind, tag, current)
        }
        return
    }
    var open by remember { mutableStateOf(false) }
    val state = stringResource(if (open) R.string.office_expanded else R.string.office_collapsed)
    val custom = catalogControl(model.catalog, "label", SlideSwatches.customLabel(kind))
    Box {
        Column(
            Modifier.size(SlideRibbon.SWATCH.dp, SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md)).clickable(enabled = enabled) { open = true }.hand()
                .semantics(mergeDescendants = true) { contentDescription = name; role = Role.DropdownList; stateDescription = state }
                .testTag(tag),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(SlidesIcons.tool(tool, LocalLayoutDirection.current), null, tint = if (enabled) palette.ink else palette.secondary.copy(alpha = 0.5f), modifier = Modifier.size(SenkoIconSize.control))
                Icon(Icons.Outlined.ArrowDropDown, null, tint = palette.secondary, modifier = Modifier.size(SenkoIconSize.inline))
            }
            // The current colour under the icon (only a shape's fill is known, plan ruling 7).
            Box(Modifier.padding(top = 2.dp).size(24.dp, 4.dp).background(slidesColor(current) ?: palette.rule))
        }
        SenkoMenu(open, { open = false }, modifier = SlidesPopupTags.testTag("$tag.menu"), minWidth = MENU_MIN_WIDTH) {
            SwatchItems(model, kind, tag) { open = false }
            SenkoMenuDivider()
            if (kind == SlideSwatches.Kind.FILL || kind == SlideSwatches.Kind.BACKGROUND) {
                SlidesMenuItem(stringResource(R.string.deck_picture_menu), "$tag.picture") {
                    open = false; router.importer(if (kind == SlideSwatches.Kind.FILL) "shape.fill" else "design.background", null)
                }
            }
            SlidesMenuItem(stringResource(R.string.deck_color_custom), "$tag.custom", custom != null) {
                open = false; custom?.let { openControl(model, router, it) }
            }
        }
    }
}

/**
 * A gallery's panel: in the ribbon a menu-styled popup hung under its tool (S4 critique #3: the shared DropdownMenu, at
 * 420 × 480, was placed at the window's top-left over the tabs and the tool), above it when that has more room, kept 8 dp
 * inside the window; in RTL its end edge meets the tool's. [anchor] is the tool's top and bottom in its window (px); the
 * grid gets the height that fits ([galleryPopupHeight], from the window's visible frame, as the popup measures it). The
 * panel takes focus when it opens, so Tab and the D-pad move through the tiles; Esc, Back and a tap outside close it.
 * Elsewhere a bottom sheet, as [ToolPanel].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun GalleryPanel(open: Boolean, ribbon: Boolean, name: String, anchor: Pair<Float, Float>, onClose: () -> Unit, content: @Composable ColumnScope.(Dp) -> Unit) {
    if (!ribbon) {
        if (open) ModalBottomSheet(onClose, modifier = SlidesPopupTags) { content(480.dp) }
        return
    }
    if (!open) return
    val density = LocalDensity.current
    val view = LocalView.current
    val frame = remember(open) { android.graphics.Rect().also { view.getWindowVisibleDisplayFrame(it) } }
    val height = galleryPopupHeight(frame.height() / density.density, anchor.first / density.density, anchor.second / density.density).dp
    val gap = with(density) { 4.dp.roundToPx() }
    val margin = with(density) { 8.dp.roundToPx() }
    val provider = remember(density) { SlidesGalleryPosition(gap, margin) }
    val focus = remember { FocusRequester() }
    Popup(popupPositionProvider = provider, onDismissRequest = onClose, properties = PopupProperties(focusable = true)) {
        Surface(
            SlidesPopupTags.semantics { paneTitle = name }
                .onPreviewKeyEvent { event ->
                    if (event.key == Key.Escape && event.type == KeyEventType.KeyDown) { onClose(); true } else false
                }
                .focusRequester(focus).focusable(),
            shape = RoundedCornerShape(SenkoRadius.md),
            color = MaterialTheme.colorScheme.surfaceContainer, tonalElevation = SenkoElevation.raised, shadowElevation = SenkoElevation.raised,
        ) { Column(Modifier.padding(vertical = SenkoSpace.s8)) { content(height) } }
    }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** Where the ribbon's gallery popup goes: under its tool, or above when it doesn't fit below; inside the window by [margin] px; RTL end-aligned. */
internal class SlidesGalleryPosition(private val gap: Int, private val margin: Int) : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset {
        val below = anchorBounds.bottom + gap
        val y = if (below + popupContentSize.height <= windowSize.height - margin) below
            else (anchorBounds.top - gap - popupContentSize.height).coerceAtLeast(margin)
        val start = if (layoutDirection.startsOnRight) anchorBounds.right - popupContentSize.width else anchorBounds.left
        val x = start.coerceIn(margin, (windowSize.width - margin - popupContentSize.width).coerceAtLeast(margin))
        return IntOffset(x, y)
    }
}

/** A popup for a tool's panel: anchored under the tool in the ribbon, a bottom sheet in the Aa sheet and the + grid. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ToolPanel(open: Boolean, ribbon: Boolean, onClose: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    if (ribbon) {
        SenkoMenu(open, onClose, modifier = SlidesPopupTags, minWidth = MENU_MIN_WIDTH, content = content)
    } else if (open) {
        ModalBottomSheet(onClose, modifier = SlidesPopupTags) { content() }
    }
}

@Composable
private fun GalleryTool(model: DeckModel, tool: Tool, gallery: SlideGallery, style: SlidesToolStyle, tag: String, enabled: Boolean) {
    val router = LocalSlidesRouter.current
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    val ribbon = style == SlidesToolStyle.RIBBON
    // The tool's top and bottom in its window, in px: the ribbon's gallery hangs under it and takes the height that fits (S4 critique #3).
    var anchor by remember { mutableStateOf(0f to 0f) }
    val name = stringResource(SlidesWords.name(tool))
    Box(if (ribbon) Modifier.onGloballyPositioned { anchor = it.boundsInWindow().let { b -> b.top to b.bottom } } else Modifier) {
        ToolFace(tool, style, tag, enabled, expanded = open) { open = true }
        GalleryPanel(open, ribbon, name, anchor, { open = false }) { height ->
            val words = rememberSlideCatalogWords()
            // The icons are a query's answer, read when the gallery first opens; a search field narrows them.
            var search by rememberSaveable { mutableStateOf("") }
            val icons = gallery == SlideGallery.ICONS
            if (icons) {
                LaunchedEffect(Unit) { model.loadIcons() }
                SenkoSearchField(search, { search = it }, stringResource(R.string.deck_icons_search),
                    (if (ribbon) Modifier.width(420.dp) else Modifier.fillMaxWidth()).padding(horizontal = SenkoSpace.s12, vertical = SenkoSpace.s4), testTag = "$tag.search")
            }
            val tiles = if (icons) remember(model.icons, words, search) { SlideGallery.iconTiles(model.icons, words, search) }
                else SlideGallery.tiles(gallery, model.catalog, words)
            // The field takes its part of the room the popup has.
            SlidesGalleryGrid(tiles, tag, wide = ribbon,
                name = name, maxHeight = if (icons) (height - 64.dp).coerceAtLeast(160.dp) else height) { tile ->
                // A tile tapped while busy would be dropped: the gallery stays open for another tap.
                if (model.busy) return@SlidesGalleryGrid
                val params = JSONObject(tile.params)
                if (gallery == SlideGallery.SHAPES) params.put("rect", DeckPlacement.parameter(200.0, 120.0, model.state))
                open = false
                runThen(model, scope, { model.command(gallery.command, params) }) { router.dismiss() }
            }
        }
    }
}

@Composable
private fun PickerTool(model: DeckModel, tool: Tool, style: SlidesToolStyle, tag: String, enabled: Boolean) {
    val router = LocalSlidesRouter.current
    val palette = LocalOfficeFormatPalette.current
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    var rows by rememberSaveable { mutableStateOf(3) }
    var columns by rememberSaveable { mutableStateOf(3) }
    val ribbon = style == SlidesToolStyle.RIBBON
    Box {
        ToolFace(tool, style, tag, enabled, expanded = open) { open = true }
        ToolPanel(open, ribbon, { open = false }) {
            TablePicker(
                rows, columns, { rows = it }, { columns = it },
                if (ribbon) Modifier.width(320.dp).padding(horizontal = 8.dp) else Modifier.fillMaxWidth().padding(16.dp),
                tagPrefix = tag, background = palette.field, ink = palette.ink,
            ) {
                if (!model.busy) {
                    open = false
                    runThen(model, scope, { model.command("insert.table", JSONObject().put("rows", rows).put("cols", columns)) }) { router.dismiss() }
                }
            }
        }
    }
}

/**
 * Playback's data (final review I2): the slide's audio and video (the media controls), and the deck's linked media,
 * which is what Relink offers. `media.relink` looks its target up in `document.media` by that item's id (not the
 * shape's). iOS twin: SlidesPlayback.
 */
object SlidesPlayback {
    data class Relink(val media: Long, val name: String)

    /** The current slide has audio or video, or the deck has animated GIFs: Playback has something to control. */
    fun available(state: JSONObject): Boolean {
        val shapes = state.optJSONObject("slide")?.optJSONArray("shapes")
        val media = (0 until (shapes?.length() ?: 0)).any { (shapes?.optJSONObject(it)?.opt("kind") as? String) in listOf("audio", "video") }
        return media || (state.optJSONArray("gifs")?.length() ?: 0) > 0
    }

    /** One Relink row per linked media item of the deck, carrying the media item's id and named by its file. */
    fun relinkable(state: JSONObject): List<Relink> {
        val media = state.optJSONObject("document")?.optJSONArray("media") ?: return emptyList()
        return (0 until media.length()).mapNotNull { media.optJSONObject(it) }
            .filter { it.opt("linked") == true }
            .mapNotNull { item -> (item.opt("id") as? Number)?.toLong()?.let { Relink(it, item.opt("name") as? String ?: "") } }
    }
}

/** Picture › Playback: the media controls, Playback Options…, Poster Frame… and Relink ‹name› for each linked media item. */
@Composable
private fun PlaybackTool(model: DeckModel, tool: Tool, style: SlidesToolStyle, tag: String) {
    val router = LocalSlidesRouter.current
    var open by remember { mutableStateOf(false) }
    val linked = SlidesPlayback.relinkable(model.state)
    val available = SlidesPlayback.available(model.state)
    val options = catalogControl(model.catalog, "id", "media.options")
    val poster = catalogControl(model.catalog, "id", "media.posterFrame")
    val ribbon = style == SlidesToolStyle.RIBBON
    Box {
        ToolFace(tool, style, tag, available, expanded = open) { open = true }
        ToolPanel(open, ribbon, { open = false }) {
            Column(
                (if (ribbon) Modifier.width(340.dp) else Modifier.fillMaxWidth()).padding(SenkoSpace.s16).testTag("$tag.panel"),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
            ) {
                DeckMediaControls(model)
                SenkoActionButton(stringResource(R.string.deck_playback_options), Icons.Outlined.Tune, { open = false; options?.let { openControl(model, router, it) } },
                    SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = options != null, modifier = Modifier.testTag("$tag.options"))
                SenkoActionButton(stringResource(R.string.deck_poster_frame), Icons.Outlined.Image, { open = false; poster?.let { openControl(model, router, it) } },
                    SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = poster != null, modifier = Modifier.testTag("$tag.poster"))
                linked.forEachIndexed { index, item ->
                    SenkoActionButton(stringResource(R.string.deck_relink, item.name), Icons.Outlined.Link, { open = false; router.importer("media.relink", item.media) },
                        SenkoActionKind.Secondary, SenkoActionSize.Compact, modifier = Modifier.testTag("$tag.relink$index"))
                }
            }
        }
    }
}

// Galleries

/**
 * A gallery's tiles (spec §4.4): a labelled grid under section headings; a tile that can't be drawn is a labelled
 * placeholder; no tiles is "No items". Tiles are `<owner>.<key>`, the empty state `<owner>.empty`, the grid
 * `<owner>.gallery`. [wide]: the ribbon's popup (420 × at most 480 dp), else the sheet's full width. [name] labels the
 * grid ("Shapes"), so TalkBack gives a tile its gallery (spec §6; iOS: the grid's accessibilityLabel).
 */
@Composable
fun SlidesGalleryGrid(
    tiles: List<SlideGallery.Tile>, owner: String, wide: Boolean, name: String? = null, maxHeight: Dp = 480.dp,
    pick: (SlideGallery.Tile) -> Unit,
) {
    val palette = LocalOfficeFormatPalette.current
    // A lazy grid can't answer intrinsic measurements, which the ribbon's dropdown asks for: answer them with the frame.
    // Not wide, the grid fills a bottom sheet; should an intrinsic-width host ever hold it, it answers a phone-width 320.
    val frame = Modifier.then(FixedIntrinsics(if (wide) 420.dp else 320.dp, maxHeight))
        .then(if (wide) Modifier.width(420.dp).heightIn(max = maxHeight) else Modifier.fillMaxWidth()).testTag("$owner.gallery")
        .then(if (name != null) Modifier.semantics { contentDescription = name } else Modifier)
    if (tiles.isEmpty()) {
        Box(frame.heightIn(min = 88.dp), contentAlignment = Alignment.Center) {
            Text(stringResource(R.string.deck_gallery_empty), color = palette.secondary, modifier = Modifier.testTag("$owner.empty"))
        }
        return
    }
    // Tiles under their section headings, in order of first appearance; null is no heading.
    val sections = tiles.groupBy { it.section }.toList()
    LazyVerticalGrid(
        GridCells.Adaptive(88.dp), frame,
        contentPadding = androidx.compose.foundation.layout.PaddingValues(12.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        for ((section, sectionTiles) in sections) {
            if (section != null) {
                item(key = "section.$section", span = { GridItemSpan(maxLineSpan) }) {
                    val title = SlidesWords.section(section)?.let { stringResource(it) } ?: section
                    Text(title, color = palette.secondary, style = SenkoType.emphasis(SenkoType.footnote), modifier = Modifier.padding(top = SenkoSpace.s4))
                }
            }
            items(sectionTiles) { tile ->
                Column(
                    Modifier.heightIn(min = 96.dp).clip(RoundedCornerShape(SenkoRadius.md)).background(palette.field)
                        // The one in use (the deck's variant): the picker's selection ring, read as selected.
                        .then(if (tile.current) Modifier.border(SenkoBorder.strong, palette.accent, RoundedCornerShape(SenkoRadius.md)) else Modifier)
                        .clickable { pick(tile) }.hand()
                        .semantics(mergeDescendants = true) { contentDescription = tile.label; role = Role.Button; if (tile.current) selected = true }
                        .testTag("$owner.${tile.key}").padding(6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    TileArt(tile, Modifier.fillMaxWidth().height(52.dp))
                    Text(tile.label, color = palette.ink, style = SenkoType.caption, maxLines = 3, overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.Center)
                }
            }
        }
    }
}

/**
 * The ribbon gallery popup's grid height in dp (S4 critique #3): at most 480, and no more than the room below its tool in
 * the popup's [window] (or above it, where the panel flips when that is larger), less the 4 dp gap, the 8 dp margin and
 * the panel's 8 dp paddings. Never under 160, a row and a half of tiles.
 */
internal fun galleryPopupHeight(window: Float, anchorTop: Float, anchorBottom: Float): Float {
    if (window <= 0f) return 480f
    val chrome = 4f + 8f + 16f
    return maxOf(window - anchorBottom - chrome, anchorTop - chrome).coerceIn(160f, 480f)
}

/** Measures as usual but answers intrinsic queries with [width] × [height] instead of asking the (lazy) content. */
private class FixedIntrinsics(private val w: Dp, private val h: Dp) : LayoutModifier {
    override fun MeasureScope.measure(measurable: Measurable, constraints: Constraints): MeasureResult {
        val placeable = measurable.measure(constraints)
        return layout(placeable.width, placeable.height) { placeable.place(0, 0) }
    }
    override fun IntrinsicMeasureScope.minIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = w.roundToPx()
    override fun IntrinsicMeasureScope.maxIntrinsicWidth(measurable: IntrinsicMeasurable, height: Int) = w.roundToPx()
    override fun IntrinsicMeasureScope.minIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = h.roundToPx()
    override fun IntrinsicMeasureScope.maxIntrinsicHeight(measurable: IntrinsicMeasurable, width: Int) = h.roundToPx()
}

/** A platform face named [name], or null when none matches (the art then draws "Aa" in the default face). */
private fun platformFont(name: String?): FontFamily? {
    if (name.isNullOrEmpty()) return null
    val face = runCatching { Typeface.create(name, Typeface.NORMAL) }.getOrNull() ?: return null
    return if (face == Typeface.DEFAULT) null else FontFamily(face)
}

/** What a tile draws: the shape, the colour bar and "Aa", the layout's schematic, a category icon, or a dashed placeholder. */
@Composable
private fun TileArt(tile: SlideGallery.Tile, modifier: Modifier) {
    val palette = LocalOfficeFormatPalette.current
    Box(modifier, contentAlignment = Alignment.Center) {
        when {
            !tile.drawn -> {
                Canvas(Modifier.fillMaxSize().padding(4.dp)) {
                    drawRoundRect(palette.rule, cornerRadius = CornerRadius(6.dp.toPx()),
                        style = Stroke(1.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(8f, 6f))))
                }
                Icon(Icons.Outlined.CropSquare, null, tint = palette.secondary)
            }
            tile.sketch != null -> LayoutSketch(tile.sketch, palette.rule)
            tile.icon != null -> {
                val ink = palette.ink
                val icon = tile.icon
                Canvas(Modifier.size(36.dp)) {
                    val scale = size.minDimension / SlideIconPath.BOX
                    drawPath(icon.outline(scale), ink, style = Stroke(icon.stroke * scale, cap = StrokeCap.Round, join = StrokeJoin.Round))
                }
            }
            // style: exception (Document and canvas content: a theme variant's colour strip in its preview)
            tile.strip -> Row(Modifier.width(72.dp).height(28.dp).clip(RoundedCornerShape(SenkoRadius.xs)).border(1.dp, palette.rule, RoundedCornerShape(SenkoRadius.xs))) {
                for (hex in tile.colors.take(6)) {
                    Box(Modifier.weight(1f).fillMaxSize().background(slidesColor(SlideSwatches.normalized(hex)) ?: palette.rule))
                }
            }
            tile.colors.isNotEmpty() -> Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                FontSample(tile.font, 20)
                // style: exception (Document and canvas content: a theme's colour strip in its preview)
                Row(Modifier.width(72.dp).height(10.dp).clip(RoundedCornerShape(3.dp))) {
                    for (hex in tile.colors.take(6)) {
                        Box(Modifier.weight(1f).fillMaxSize().background(slidesColor(SlideSwatches.normalized(hex)) ?: palette.rule))
                    }
                }
            }
            tile.font != null -> FontSample(tile.font, 26)
            tile.key in SlideGallery.DRAWN_SHAPES -> {
                val fill = palette.accent.copy(alpha = 0.25f)
                val glyph = SLIDE_SHAPE_GLYPHS.getValue(tile.key)
                Canvas(Modifier.fillMaxSize().aspectRatio(1.4f)) {
                    val (fillPath, strokePath) = glyph.fitted(size)
                    drawPath(fillPath, fill)
                    drawPath(strokePath, palette.ink, style = Stroke(1.5.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
                }
            }
            else -> Icon(
                // An animation's section is its class; a transition's key is its effect (S4 critique #2: one glyph each).
                if (tile.section in SlideGallery.ANIMATION_CLASSES.values) SlidesGlyphs.animationClass(tile.section) else SlidesGlyphs.transition(tile.key),
                null, tint = palette.accent, modifier = Modifier.size(SenkoIconSize.large),
            )
        }
    }
}

/** The icon's outline as a platform path, its 24-unit box scaled by [scale]. */
private fun SlideIconPath.outline(scale: Float): Path = Path().apply {
    for (segment in segments) when (segment) {
        is SlideIconPath.Move -> moveTo(segment.x * scale, segment.y * scale)
        is SlideIconPath.Line -> lineTo(segment.x * scale, segment.y * scale)
        is SlideIconPath.Quad -> quadraticTo(segment.cx * scale, segment.cy * scale, segment.x * scale, segment.y * scale)
        is SlideIconPath.Cubic -> cubicTo(segment.c1x * scale, segment.c1y * scale, segment.c2x * scale, segment.c2y * scale, segment.x * scale, segment.y * scale)
        SlideIconPath.Close -> close()
    }
}

/** "Aa" in [font] when the platform has it; otherwise in the default face with the font's name under it. */
@Composable
private fun FontSample(font: String?, points: Int) {
    val palette = LocalOfficeFormatPalette.current
    val family = remember(font) { platformFont(font) }
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Text("Aa", color = palette.ink, fontSize = points.sp, fontFamily = family ?: FontFamily.Default, lineHeight = (points + 2).sp) // l10n-ok: the font sample glyph
        // style: exception (Document and canvas content: a font preview's name under its sample)
        if (family == null && font != null) Text(font, color = palette.secondary, fontSize = 9.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** A layout tile's schematic: a 16:9 slide with a title bar and one or two content boxes (fractions of the slide). */
@Composable
private fun LayoutSketch(sketch: SlideGallery.Sketch, color: Color) {
    val boxes: List<Rect> = when (sketch) {
        SlideGallery.Sketch.TITLE -> listOf(Rect(0.15f, 0.25f, 0.85f, 0.45f), Rect(0.25f, 0.55f, 0.75f, 0.67f))
        SlideGallery.Sketch.TITLE_CONTENT -> listOf(Rect(0.1f, 0.1f, 0.9f, 0.25f), Rect(0.1f, 0.35f, 0.9f, 0.85f))
        SlideGallery.Sketch.TWO_CONTENT -> listOf(Rect(0.1f, 0.1f, 0.9f, 0.25f), Rect(0.1f, 0.35f, 0.48f, 0.85f), Rect(0.52f, 0.35f, 0.9f, 0.85f))
        SlideGallery.Sketch.COMPARISON -> listOf(
            Rect(0.1f, 0.08f, 0.9f, 0.22f), Rect(0.1f, 0.3f, 0.48f, 0.4f), Rect(0.52f, 0.3f, 0.9f, 0.4f),
            Rect(0.1f, 0.45f, 0.48f, 0.85f), Rect(0.52f, 0.45f, 0.9f, 0.85f),
        )
        SlideGallery.Sketch.TITLE_ONLY -> listOf(Rect(0.1f, 0.1f, 0.9f, 0.25f))
        SlideGallery.Sketch.BLANK -> emptyList()
        SlideGallery.Sketch.SECTION -> listOf(Rect(0.1f, 0.4f, 0.9f, 0.58f))
        SlideGallery.Sketch.PICTURE -> listOf(Rect(0.1f, 0.1f, 0.5f, 0.3f), Rect(0.55f, 0.1f, 0.9f, 0.9f), Rect(0.1f, 0.4f, 0.5f, 0.8f))
        SlideGallery.Sketch.CAPTION -> listOf(Rect(0.1f, 0.1f, 0.45f, 0.3f), Rect(0.1f, 0.4f, 0.45f, 0.85f), Rect(0.5f, 0.1f, 0.9f, 0.85f))
    }
    Canvas(Modifier.fillMaxSize().aspectRatio(16f / 9f)) {
        val w = size.width
        val h = size.height
        drawRoundRect(color, cornerRadius = CornerRadius(3.dp.toPx()), style = Stroke(1.dp.toPx()))
        for (box in boxes) {
            drawRoundRect(color, Offset(box.left * w, box.top * h), Size(box.width * w, box.height * h), CornerRadius(1.5.dp.toPx()))
        }
    }
}

/**
 * A Shapes gallery preset's glyph (S4 critique #1): the engine's own outline of the preset (SlideShapeGlyphs.kt, generated by
 * scripts/office/slides_shape_glyphs). [box] is the outline's extent `[x, y, width, height]` in its own coordinates; [fill]
 * is the tinted part, [stroke] the outline, both SVG path data; [evenOdd] fills with holes. iOS twin: SlideShapeGlyph.
 */
class SlideShapeGlyph(val box: FloatArray, val fill: String, val stroke: String, val evenOdd: Boolean) {
    private val parsed by lazy { PathParser().parsePathString(fill).toPath() to PathParser().parsePathString(stroke).toPath() }

    /** The fill and stroke paths fitted (centred, aspect kept) into [size], 1 px in from the edge. */
    fun fitted(size: Size): Pair<Path, Path> {
        val (w, h) = (size.width - 2f) to (size.height - 2f)
        val scale = min(w / box[2].coerceAtLeast(1f), h / box[3].coerceAtLeast(1f))
        val matrix = Matrix().apply {
            translate(1f + w / 2f - (box[0] + box[2] / 2f) * scale, 1f + h / 2f - (box[1] + box[3] / 2f) * scale)
            scale(scale, scale)
        }
        val fillPath = Path().apply { addPath(parsed.first); transform(matrix); if (evenOdd) fillType = PathFillType.EvenOdd }
        val strokePath = Path().apply { addPath(parsed.second); transform(matrix) }
        return fillPath to strokePath
    }
}

// Swatches

/**
 * The Aa sheet's colour row: a wrapping grid of 48 dp swatches (radio buttons, the current one ringed), then Custom…,
 * which opens the typed colour form (never raw hex here). Tags `<owner>.<RRGGBB|none|custom>`. iOS twin: SlidesSwatchGrid.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SlidesSwatchGrid(model: DeckModel, kind: SlideSwatches.Kind, owner: String, current: String?) {
    val palette = LocalOfficeFormatPalette.current
    val router = LocalSlidesRouter.current
    val enabled = model.enabled(SlideSwatches.command(kind))
    val custom = catalogControl(model.catalog, "label", SlideSwatches.customLabel(kind))
    FlowRow(
        Modifier.then(if (enabled) Modifier else Modifier.alpha(SenkoOpacity.disabled)),
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
    ) {
        for (choice in SlideSwatches.choices(kind)) {
            val selected = choice.hex != null && choice.hex.equals(current, ignoreCase = true)
            val name = stringResource(choice.name)
            val color = slidesColor(choice.hex)
            Box(
                Modifier.size(48.dp).clip(CircleShape)
                    .selectable(selected = selected, enabled = enabled, role = Role.RadioButton) {
                        model.command(SlideSwatches.command(kind), JSONObject(SlideSwatches.params(kind, choice.hex)))
                    }
                    .hand().semantics { contentDescription = name }.testTag("$owner.${choice.hex ?: "none"}"),
                contentAlignment = Alignment.Center,
            ) {
                // The picker's selection ring (chrome): ember, the strong border.
                if (selected) Box(Modifier.size(42.dp).border(SenkoBorder.strong, palette.accent, CircleShape))
                // style: exception (Document and canvas content: a document colour's swatch with its hairline edge)
                Box(Modifier.size(32.dp).clip(CircleShape).background(color ?: palette.field).border(1.dp, palette.rule, CircleShape), contentAlignment = Alignment.Center) {
                    if (color == null) Icon(Icons.Outlined.Block, null, tint = palette.secondary, modifier = Modifier.size(SenkoIconSize.control))
                }
            }
        }
        SenkoActionButton(stringResource(R.string.deck_color_custom), Icons.Outlined.Palette, { custom?.let { openControl(model, router, it) } },
            SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = enabled && custom != null, modifier = Modifier.hand().testTag("$owner.custom"))
    }
}

// Review

/** The review dialog's results scroll inside this height. */
private val REVIEW_MAX_HEIGHT = 480.dp

/** Comments, spelling and accessibility results ([DeckReview]), opened by the Review tab's tools. iOS twin: SlidesReviewSheet. */
// style: exception (Style composition: composes the hinge-safe Style dialog and its Done action; draws no control look of its own)
@Composable fun SlidesReviewDialog(model: DeckModel, kind: String, onDismiss: () -> Unit) {
    // The query waits for a busy model (it used to be dropped, leaving the dialog empty; final review M6). One review per
    // opening: closing the dialog cancels a query still waiting and ends the review, so nothing it started publishes (N1).
    DisposableEffect(model, kind) {
        val job = model.review(kind)
        onDispose { job.cancel(); model.endReview() }
    }
    DeckAlertDialog(onDismiss, stringResource(R.string.deck_review_title), null,
        listOf(SenkoDialogAction(stringResource(R.string.office_done), Icons.Outlined.Check, SenkoActionKind.Primary, tag = "slides.review.done", onClick = onDismiss))) {
        Column(Modifier.fillMaxWidth().heightIn(max = REVIEW_MAX_HEIGHT).verticalScroll(rememberScrollState()).testTag("slides.review"),
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) { DeckReview(model) }
    }
}

