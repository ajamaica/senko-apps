package com.usesenko.app.decks

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.HelpOutline
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.Redo
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.R
import com.usesenko.app.decks.office.SlideRibbon
import com.usesenko.app.decks.office.SlidesIcons
import com.usesenko.app.decks.office.SlidesWords
import com.usesenko.app.office.editor.hand
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoEditorMetrics
import com.usesenko.app.ui.components.SenkoEditorTitle
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoMark
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuDivider
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import androidx.compose.ui.text.TextStyle
import org.json.JSONObject
import com.usesenko.app.ui.editor.panel.AskSenkoWorkingRing
import com.usesenko.app.ui.editor.panel.askSenkoWorking
import com.usesenko.app.ui.editor.panel.askSenkoWorkingState
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenuTrailing
import androidx.compose.ui.draw.alpha
import com.usesenko.app.ui.components.SenkoMenuTone

/** The theme's error colour, for the failed save state and the Delete row: readable on dark surfaces too (iOS: adaptive `.red`). */
private val Danger @Composable get() = MaterialTheme.colorScheme.error

/** Popup menus are their own windows, so the root's testTagsAsResourceId does not reach them: opt each one in (spec §6 ids). */
internal val SlidesPopupTags = Modifier.semantics { testTagsAsResourceId = true }

private val ShareFormats = listOf(
    "potx" to R.string.deck_share_potx, "ppsx" to R.string.deck_share_ppsx, "deckcraft" to R.string.deck_share_deckcraft,
    "jpeg" to R.string.deck_share_jpeg, "outline" to R.string.deck_text_outline,
)

/**
 * The top bar for Slides. Phones (the editors' shared shell, iOS twin): ✕ · Undo · Redo · Ask Senko · Share · ⋯, with
 * Format, Insert, Design, Animate and Play in the bottom tool bar (DeckScreen). Wide: Done, Undo, Redo when it fits, Ask
 * Senko, Play and Share from 480 dp, then ⋯; the ribbon has the rest.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SlidesTopBar(
    model: DeckModel, chrome: SlidesLayout.Chrome, onDone: () -> Unit, onRename: () -> Unit, onInfo: () -> Unit, onDelete: () -> Unit,
    onMoreTools: () -> Unit = {},
    onReview: (String) -> Unit = {},
) {
    val colors = MaterialTheme.colorScheme
    var playMenu by remember { mutableStateOf(false) }
    var shareMenu by remember { mutableStateOf(false) }
    var sharePage by remember { mutableStateOf(0) }
    var moreMenu by remember { mutableStateOf(false) }
    /** ⋯'s page: 0 the menu, 1 View, 2 Share (when Share is not in the bar), 3 Share's More Formats. */
    var morePage by remember { mutableStateOf(0) }
    val current = model.state.optJSONObject("document")?.optJSONObject("selection")?.optInt("slide") ?: 0
    // Phones (the editors' shared shell): Done · Undo · Redo · Ask · Share · ⋯, with Format, Insert, Design, Animate and
    // Play in the bottom tool bar ([SlidesToolBar]). Wide: as before, Play and Share from 480 dp.
    val shareInBar = chrome.playInBar || !chrome.wide
    val redoInBar = chrome.redoInBar || !chrome.wide
    val playInBar = chrome.playInBar && chrome.wide
    // The Style editor header's row (SenkoEditorHeader), with the name between Done and the tools where the title row is hidden.
    Row(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
        // Done stays usable while Ask Senko holds the deck: back() stops Ask, waits for its squash, then closes (plan ruling 4).
        val canClose = !model.busy || model.askHolding
        // Phones: ✕, as Docs and Sheets (the editors' shared shell); wide windows keep the checkmark labelled "Done".
        if (chrome.wide) SenkoCircleButton(Icons.Outlined.Check, stringResource(R.string.office_done), onDone, Modifier.hand().testTag("slides.editor.done"),
            enabled = canClose, tone = com.usesenko.app.ui.components.SenkoCircleTone.Ember)
        else com.usesenko.app.ui.components.SenkoCloseButton(onDone, Modifier.hand().testTag("slides.editor.done"), enabled = canClose,
            description = stringResource(R.string.office_done))
        // Where the title row is hidden (phone landscape) the name and save state live in the bar, so rename stays one tap away.
        if (chrome.showsTitleRow) Spacer(Modifier.weight(1f))
        else SlidesTitleBlock(model, onRename, compact = true, modifier = Modifier.weight(1f).padding(horizontal = SenkoSpace.s8))
        SenkoIconButton(Icons.AutoMirrored.Outlined.Undo, stringResource(R.string.office_undo), { model.command("edit.undo") }, selected = null,
            enabled = model.enabled("edit.undo"), modifier = Modifier.hand().testTag("slides.editor.undo"))
        if (redoInBar) {
            SenkoIconButton(Icons.AutoMirrored.Outlined.Redo, stringResource(R.string.office_redo), { model.command("edit.redo") }, selected = null,
                enabled = model.enabled("edit.redo"), modifier = Modifier.hand().testTag("slides.editor.redo"))
        }
        // Ask Senko (spec §4): the Senko mark, never a sparkle, before Play and Share (Ask plan ruling 13). The mark grows
        // with the text, capped, inside the 48 dp target.
        val mark = (SenkoIconSize.control * LocalDensity.current.fontScale).coerceAtMost(SenkoIconSize.display)
        // The panel minimized while Senko works: a ring turns around the mark.
        val askWorking = askSenkoWorking(model.askPanel)
        SenkoIconButton(
            stringResource(R.string.deck_ask), { model.openAsk(withSelection = false) }, selected = null,
            modifier = Modifier.hand().semantics { selected = model.askOpen }.askSenkoWorkingState(askWorking).testTag("slides.ask"),
        ) {
            AskSenkoWorkingRing(askWorking, ringSize = (mark + SenkoSpace.s16).coerceAtMost(SenkoEditorMetrics.tool), color = colors.primary) {
                SenkoMark(mark, colors.primary)
            }
        }
        if (playInBar) Box {
            // Spec §3.1: a tap plays from the current slide; a long press offers Play from Start. The Style icon button's
            // look (an ink glyph in a 48 target, dimmed when off) with a long press, which SenkoIconButton has not.
            val playLabel = stringResource(R.string.deck_play)
            Box(
                Modifier.size(SenkoControl.hitArea).clip(CircleShape).hand()
                    .combinedClickable(
                        enabled = !model.busy, onLongClickLabel = stringResource(R.string.deck_play_start), onLongClick = { playMenu = true },
                        onClick = { model.show("start", from = current) },
                    )
                    .semantics { role = Role.Button; contentDescription = playLabel }.testTag("slides.editor.play")
                    .alpha(if (model.busy) SenkoOpacity.disabled else 1f),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Filled.PlayArrow, null, Modifier.size(SenkoIconSize.control), tint = colors.onSurface) }
            SenkoMenu(playMenu, { playMenu = false }, SlidesPopupTags, minWidth = MENU_MIN_WIDTH, alignEnd = true) {
                Item(Icons.Outlined.PlayArrow, R.string.deck_play_current, "slides.editor.play.current") { playMenu = false; model.show("start", from = current) }
                Item(Icons.Outlined.SkipPrevious, R.string.deck_play_start, "slides.editor.play.start") { playMenu = false; model.show("start") }
            }
        }
        if (shareInBar) Box {
            SenkoIconButton(Icons.Outlined.Share, stringResource(R.string.office_share), { sharePage = 0; shareMenu = true }, selected = null,
                enabled = !model.busy, modifier = Modifier.hand().testTag("slides.editor.share"))
            SenkoMenu(shareMenu, { shareMenu = false; sharePage = 0 }, SlidesPopupTags, minWidth = MENU_MIN_WIDTH, alignEnd = true) {
                ShareItems(model, sharePage, { sharePage = it }) { shareMenu = false; sharePage = 0 }
            }
        }
        Box {
            // Disabled while the model is busy: Rename, Delete and the view changes all start model tasks.
            SenkoIconButton(Icons.Outlined.MoreHoriz, stringResource(R.string.office_more), { morePage = 0; moreMenu = true }, selected = null,
                enabled = !model.busy, modifier = Modifier.hand().testTag("slides.editor.more"))
            val closeMore = { moreMenu = false; morePage = 0 }
            SenkoMenu(moreMenu, closeMore, SlidesPopupTags, minWidth = MENU_MIN_WIDTH, alignEnd = true) {
                when (morePage) {
                    0 -> {
                        if (!playInBar) {
                            // Phones: Play is in the bottom tool bar; from the current slide or the start, it leads ⋯ too.
                            Item(Icons.Outlined.PlayArrow, R.string.deck_play_current, "slides.editor.play") { closeMore(); model.show("start", from = current) }
                            Item(Icons.Outlined.SkipPrevious, R.string.deck_play_start, "slides.editor.play.start") { closeMore(); model.show("start") }
                            SenkoMenuDivider()
                        }
                        // Phones in portrait: the bar's room goes to Done and Ask Senko, so Share is a page of ⋯.
                        if (!shareInBar) Item(Icons.Outlined.Share, R.string.office_share, "slides.editor.share", submenu = true) { morePage = 2 }
                        if (!redoInBar) Item(Icons.AutoMirrored.Outlined.Redo, R.string.office_redo, "slides.editor.redo", enabled = model.enabled("edit.redo")) { closeMore(); model.command("edit.redo") }
                        Item(Icons.Outlined.Edit, R.string.office_rename, "slides.editor.rename") { closeMore(); onRename() }
                        Item(Icons.Outlined.Info, R.string.deck_info, "slides.editor.info") { closeMore(); onInfo() }
                        // Preferences and About are not view options: they sit here, below Presentation Info.
                        Item(Icons.Outlined.Tune, R.string.deck_prefs_title, "slides.editor.preferences") { closeMore(); model.loadPreferences() }
                        Item(Icons.AutoMirrored.Outlined.HelpOutline, R.string.deck_about, "slides.editor.about") { closeMore(); model.showingAbout = true }
                        // Every catalog command, opened on the open ribbon or Aa tab's group (spec §4.4).
                        Item(Icons.Outlined.Apps, R.string.deck_moretools_menu, "slides.editor.moretools") { closeMore(); onMoreTools() }
                        if (!chrome.wide) {
                            // Phones have no ribbon: its View and Slide Show tabs stay here.
                            SenkoMenuDivider()
                            // The view modes and display toggles replace the menu's content in place: a nested popup anchors to the window's edge.
                            Item(Icons.Outlined.Visibility, R.string.deck_view, "slides.editor.view", submenu = true) { morePage = 1 }
                            SenkoMenuDivider()
                            MenuHeader(R.string.deck_slide_show)
                            Item(Icons.Outlined.Timer, R.string.deck_rehearse, "slides.editor.rehearse") { closeMore(); model.show("start", params = JSONObject().put("rehearse", true)) }
                            model.state.optJSONObject("document")?.optJSONArray("customShows").objects().forEach { show ->
                                val name = show.optString("name")
                                Item(Icons.Outlined.Slideshow, name, "slides.editor.customshow") { closeMore(); model.show("start", params = JSONObject().put("customShow", name)) }
                            }
                            // …and its Review tab: comments, spelling and accessibility (SlideRibbon.PHONE_MENU; iOS: the Review submenu).
                            SenkoMenuDivider()
                            MenuHeader(R.string.deck_ribbon_tab_review)
                            SlideRibbon.PHONE_MENU.forEach { tool ->
                                Item(SlidesIcons.tool(tool), SlidesWords.name(tool), "slides.editor.${tool.tag}") { closeMore(); onReview(tool.native[0]) }
                            }
                        }
                        SenkoMenuDivider()
                        Item(Icons.Outlined.Delete, R.string.office_delete, "slides.editor.delete", destructive = true) { closeMore(); onDelete() }
                    }
                    1 -> {
                        Item(Icons.AutoMirrored.Outlined.ArrowBack, R.string.deck_view, "slides.editor.view.back") { morePage = 0 }
                        SenkoMenuDivider()
                        DeckViewMenuItems(model) { closeMore() }
                    }
                    else -> {
                        if (morePage == 2) {
                            Item(Icons.AutoMirrored.Outlined.ArrowBack, R.string.office_share, "slides.editor.share.up") { morePage = 0 }
                            SenkoMenuDivider()
                        }
                        ShareItems(model, morePage - 2, { morePage = it + 2 }) { closeMore() }
                    }
                }
            }
        }
    }
}

/** Share's menu: PowerPoint, PDF, Images, More Formats (page 1, in place), Export Options; [close] dismisses it. */
@Composable
private fun ShareItems(model: DeckModel, page: Int, onPage: (Int) -> Unit, close: () -> Unit) {
    if (page == 0) {
        Item(Icons.Outlined.Slideshow, R.string.deck_share_powerpoint, "slides.editor.share.pptx") { close(); model.export("pptx") }
        Item(Icons.Outlined.PictureAsPdf, R.string.deck_share_pdf, "slides.editor.share.pdf") { close(); model.export("pdf") }
        Item(Icons.Outlined.Image, R.string.deck_share_images, "slides.editor.share.png") { close(); model.export("png") }
        Item(Icons.Outlined.FileCopy, R.string.deck_share_more_formats, "slides.editor.share.more", submenu = true) { onPage(1) }
        SenkoMenuDivider()
        Item(Icons.Outlined.Print, R.string.deck_export_options, "slides.editor.share.options") { close(); model.exportOptions = true }
    } else {
        Item(Icons.AutoMirrored.Outlined.ArrowBack, R.string.deck_share_more_formats, "slides.editor.share.back") { onPage(0) }
        SenkoMenuDivider()
        ShareFormats.forEach { (format, label) ->
            Item(Icons.Outlined.Description, label, "slides.editor.share.$format") { close(); model.export(format) }
        }
    }
}

/** The deck's save state: Saved, Editing… while a task runs, or a red Not saved after a failed command (spec §3.2). */
@Composable
private fun SlidesSaveState(model: DeckModel, style: TextStyle, modifier: Modifier = Modifier) {
    val failed = model.saveFailed
    Text(
        stringResource(when { failed -> R.string.office_state_failed; model.busy -> R.string.office_state_editing; else -> R.string.deck_saved }),
        modifier, color = if (failed) Danger else MaterialTheme.colorScheme.onSurfaceVariant, style = style,
    )
}

/**
 * Title plus save state. Large text stacks them (name up to two lines) so the deck's name is not what gets cut;
 * [compact] is the top-bar form (phone landscape): the name over a caption.
 */
@Composable
private fun SlidesTitleBlock(model: DeckModel, onRename: () -> Unit, compact: Boolean, modifier: Modifier = Modifier) {
    val large = LocalDensity.current.fontScale >= 1.3f
    val rename = stringResource(R.string.office_rename)
    if (large || compact) {
        // The Style title's roles (SenkoEditorTitle), stacked so a large text's name keeps two lines; the bar's form is
        // `headline` over a `caption` state.
        val tapTarget = modifier.heightIn(min = SenkoControl.hitArea).clickable(onClickLabel = rename, onClick = onRename).hand().testTag("slides.editor.title")
        Column(tapTarget.padding(horizontal = if (compact) SenkoSpace.s4 else SenkoSpace.s20, vertical = SenkoSpace.s4), verticalArrangement = Arrangement.Center) {
            Text(model.title, color = MaterialTheme.colorScheme.onSurface, style = SenkoType.emphasis(if (compact) SenkoType.headline else SenkoType.title),
                maxLines = if (large) 2 else 1, overflow = TextOverflow.Ellipsis)
            SlidesSaveState(model, if (compact) SenkoType.caption else SenkoType.footnote)
        }
    } else {
        val failed = model.saveFailed
        val state = stringResource(when { failed -> R.string.office_state_failed; model.busy -> R.string.office_state_editing; else -> R.string.deck_saved })
        SenkoEditorTitle(model.title, state, failed, rename, "slides.editor.title", modifier.hand(), onRename)
    }
}

/** Docs' title row (spec §3.2): the deck's name and its save state; tap to rename. */
@Composable
fun SlidesTitleRow(model: DeckModel, onRename: () -> Unit) = SlidesTitleBlock(model, onRename, compact = false, modifier = Modifier.fillMaxWidth())

@Composable
private fun MenuHeader(label: Int) {
    Text(stringResource(label), Modifier.padding(horizontal = SenkoSpace.s12, vertical = SenkoSpace.s6), color = MaterialTheme.colorScheme.onSurfaceVariant,
        style = SenkoType.emphasis(SenkoType.caption))
}

/** The editor menu's row; [destructive] for Delete, [submenu] for a row that opens the menu's next page. */
@Composable
private fun Item(
    icon: ImageVector, label: Int, tag: String, enabled: Boolean = true, destructive: Boolean = false,
    submenu: Boolean = false, onClick: () -> Unit,
) = Item(icon, stringResource(label), tag, enabled, destructive, submenu, onClick)

/** The same row for a name of the deck's own (a custom show). */
@Composable
private fun Item(
    icon: ImageVector, label: String, tag: String, enabled: Boolean = true, destructive: Boolean = false,
    submenu: Boolean = false, onClick: () -> Unit,
) = SenkoMenuItem(label, onClick, Modifier.hand().testTag(tag), icon = icon, enabled = enabled, tone = if (destructive) SenkoMenuTone.Destructive else SenkoMenuTone.Default,
    trailing = if (submenu) SenkoMenuTrailing.Submenu else null)
