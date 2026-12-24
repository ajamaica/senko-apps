package com.usesenko.app.decks.office

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.outlined.AddPhotoAlternate
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Deselect
import androidx.compose.material.icons.outlined.DoneAll
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.LibraryAdd
import androidx.compose.material.icons.outlined.PhotoLibrary
import androidx.compose.material.icons.outlined.SelectAll
import androidx.compose.material.icons.outlined.TaskAlt
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.decks.DeckChoice
import com.usesenko.app.decks.DeckDialog
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.DeckSwitch
import com.usesenko.app.decks.SlidesErrorBanner
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.hand
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCheckbox
import com.usesenko.app.ui.components.SenkoFootnote
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import org.json.JSONObject

/** A window this wide shows a sheet as a panel at its end, the slide beside it; a narrower one gives it the whole window. */
private val SHEET_WIDE = 600.dp
private val SHEET_PANEL = 440.dp

/**
 * The frame of the ribbon's own sheets (Find and Replace, Reuse Slides, Photo Album, Compare), as More Tools has it:
 * the title, the working spinner and Done, then the editor's error (its own banner is under this window), then
 * [content]. Tags `<tag>`, `<tag>.done`, `<tag>.error`.
 */
// style: exception (Style composition: composes the hinge-safe Style dialog window, its title row and Done action; draws no control look of its own)
@OptIn(ExperimentalComposeUiApi::class)
@Composable
private fun SlidesSheetFrame(model: DeckModel, title: String, tag: String, onDismiss: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val palette = slidesFormatPalette()
    DeckDialog(onDismissRequest = onDismiss) {
        CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink) {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val wide = maxWidth >= SHEET_WIDE
                Surface(
                    (if (wide) Modifier.align(Alignment.CenterEnd).padding(SenkoSpace.s16).width(SHEET_PANEL).fillMaxHeight() else Modifier.fillMaxSize())
                        .semantics { testTagsAsResourceId = true }.testTag(tag),
                    shape = if (wide) RoundedCornerShape(SenkoRadius.lg) else RectangleShape,
                    color = palette.surface, contentColor = palette.ink,
                ) {
                    Column(Modifier.fillMaxSize()) {
                        Row(Modifier.fillMaxWidth().padding(start = SenkoSpace.s16, end = SenkoSpace.s8, top = SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                            Text(title, Modifier.weight(1f).semantics { heading() }, style = MaterialTheme.typography.titleMedium, color = palette.ink)
                            if (model.busy) {
                                val editing = stringResource(R.string.office_state_editing)
                                SenkoSpinner(SenkoControl.Spinner.regular, palette.accent, Modifier.semantics { contentDescription = editing }.testTag("$tag.busy"))
                            }
                            SenkoActionButton(stringResource(R.string.office_done), Icons.Outlined.Check, onDismiss, SenkoActionKind.Primary, SenkoActionSize.Compact,
                                modifier = Modifier.testTag("$tag.done"))
                        }
                        model.error?.let { shown -> SlidesErrorBanner(shown, tag = "$tag.error") { model.error = null } }
                        content()
                    }
                }
            }
        }
    }
}

/** A sheet's line of secondary text (a count, a note). */
@Composable
private fun SheetNote(text: String, tag: String) {
    Text(text, Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8).testTag(tag), color = LocalOfficeFormatPalette.current.secondary, style = SenkoType.footnote)
}

/**
 * Find and Replace: the text to find and its replacement, Match case and Whole words, then the matches (`ui.find`,
 * asked again a moment after the text, a toggle or the presentation changes). A row goes to its slide and becomes the
 * current one; Replace takes the current match (the first when none is), Replace All every match. iOS twin:
 * SlidesFindSheet.
 */
@Composable
fun SlidesFindSheet(model: DeckModel, onDismiss: () -> Unit) {
    val palette = slidesFormatPalette()
    var text by rememberSaveable { mutableStateOf("") }
    var with by rememberSaveable { mutableStateOf("") }
    var matchCase by rememberSaveable { mutableStateOf(false) }
    var wholeWords by rememberSaveable { mutableStateOf(false) }
    var matches by remember { mutableStateOf(emptyList<SlideFind.Match>()) }
    /** The matches shown are the answer for the text as it is now. */
    var answered by remember { mutableStateOf(false) }
    var current by rememberSaveable { mutableStateOf<String?>(null) }
    /** How many Replace All replaced, shown until the search changes. */
    var replaced by rememberSaveable { mutableStateOf<Int?>(null) }
    val revision = model.state.optLong("revision")
    val scope = rememberCoroutineScope()
    LaunchedEffect(text, matchCase, wholeWords, revision) {
        if (text.isEmpty()) { matches = emptyList(); answered = false; return@LaunchedEffect }
        delay(SlideFind.DEBOUNCE_MS)
        matches = try { SlideFind.matches(model.lookUp("ui.find", SlideFind.query(text, matchCase, wholeWords))) }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (_: Exception) { emptyList() }
        answered = true
    }
    val ready = answered && matches.isNotEmpty() && !model.busy

    SlidesSheetFrame(model, stringResource(R.string.office_find_and_replace), "slides.find", onDismiss) {
        Column(Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s4), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoSearchField(text, { text = it; replaced = null }, stringResource(R.string.office_find), testTag = "slides.find.text")
            SenkoSearchField(with, { with = it }, stringResource(R.string.office_replace_placeholder), testTag = "slides.find.with", icon = Icons.Outlined.FindReplace)
            Box(Modifier.testTag("slides.find.matchcase")) { DeckSwitch(stringResource(R.string.deck_find_match_case), matchCase) { matchCase = it; replaced = null } }
            Box(Modifier.testTag("slides.find.wholewords")) { DeckSwitch(stringResource(R.string.deck_find_whole_words), wholeWords) { wholeWords = it; replaced = null } }
        }
        val done = replaced
        when {
            done != null -> SheetNote(stringResource(R.string.deck_find_replaced, done), "slides.find.count")
            !answered -> {}
            matches.isEmpty() -> SheetNote(stringResource(R.string.deck_find_none), "slides.find.count")
            else -> SheetNote(pluralStringResource(R.plurals.office_find_total, matches.size, matches.size), "slides.find.count")
        }
        val target = SlideFind.target(matches, current)
        LazyColumn(Modifier.weight(1f).fillMaxWidth().testTag("slides.find.results")) {
            items(matches, key = { it.place }) { match ->
                val isCurrent = match.place == current
                val line = SlideFind.line(match)
                val where = if (match.notes) stringResource(R.string.deck_find_slide_notes, match.number) else stringResource(R.string.deck_show_slide, match.number)
                Column(
                    Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s8).clip(RoundedCornerShape(SenkoRadius.md))
                        .background(if (isCurrent) palette.accent.copy(alpha = SenkoOpacity.toneFill) else androidx.compose.ui.graphics.Color.Transparent)
                        .clickable(role = Role.Button) { current = match.place; model.command("slide.go", JSONObject().put("index", match.slide)) }.hand()
                        .semantics(mergeDescendants = true) { selected = isCurrent }
                        .testTag("slides.find.row").padding(horizontal = SenkoSpace.s8, vertical = SenkoSpace.s8),
                ) {
                    Text(where, color = palette.secondary, style = SenkoType.footnote)
                    // One string in reading order with the match marked: it lays out right in either direction.
                    Text(
                        buildAnnotatedString {
                            append(line.text)
                            addStyle(SpanStyle(color = palette.accent, fontWeight = FontWeight.SemiBold), line.start, line.end)
                        },
                        color = palette.ink, style = SenkoType.body, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(SenkoSpace.s16), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
            SenkoActionButton(stringResource(R.string.office_replace), Icons.Outlined.FindReplace, {
                target?.let { replaced = null; model.command("text.replace", SlideFind.replace(text, with, matchCase, wholeWords, it), revision) }
            }, SenkoActionKind.Secondary, enabled = ready, fillWidth = true, modifier = Modifier.weight(1f).testTag("slides.find.replace"))
            SenkoActionButton(stringResource(R.string.office_replace_all), Icons.Outlined.DoneAll, {
                // The command's own count does not come back through the edit path: the matches it replaces are these.
                val count = matches.size
                if (!model.busy && count > 0) {
                    model.command("text.replace", SlideFind.replace(text, with, matchCase, wholeWords, null), revision)
                    scope.launch {
                        snapshotFlow { model.busy }.first { !it }
                        if (model.error == null) replaced = count
                    }
                }
            }, SenkoActionKind.Primary, enabled = ready, fillWidth = true, modifier = Modifier.weight(1f).testTag("slides.find.replaceall"))
        }
    }
}

/**
 * Reuse Slides: the picked presentation's slides as a checklist, Keep source formatting, and Insert Slides, which
 * imports the ticked ones after the current slide (`slide.reuse`) and closes. iOS twin: SlidesReuseSheet.
 */
@Composable
fun SlidesReuseSheet(model: DeckModel, onDismiss: () -> Unit) {
    val palette = slidesFormatPalette()
    val reuse = model.reuse
    var keep by rememberSaveable { mutableStateOf(false) }
    var ticked by rememberSaveable { mutableStateOf(setOf<Int>()) }
    SlidesSheetFrame(model, stringResource(R.string.deck_tool_reuseslides), "slides.reuse", onDismiss) {
        when {
            model.reuseLoading -> Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                SenkoSpinner(SenkoControl.Spinner.regular, palette.accent, Modifier.testTag("slides.reuse.loading"))
            }
            model.reuseTooLarge -> SheetNote(stringResource(R.string.deck_reuse_too_large), "slides.reuse.toolarge")
            reuse != null -> {
                Column(Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s4), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                    Text(reuse.file.name, Modifier.testTag("slides.reuse.file"), color = palette.ink, style = SenkoType.emphasis(SenkoType.body), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Box(Modifier.testTag("slides.reuse.keep")) { DeckSwitch(stringResource(R.string.deck_reuse_keep_formatting), keep) { keep = it } }
                    Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                        SenkoActionButton(stringResource(R.string.deck_reuse_select_all), Icons.Outlined.SelectAll, { ticked = reuse.slides.map { it.index }.toSet() },
                            SenkoActionKind.Secondary, SenkoActionSize.Compact, modifier = Modifier.testTag("slides.reuse.all"))
                        SenkoActionButton(stringResource(R.string.deck_reuse_select_none), Icons.Outlined.Deselect, { ticked = emptySet() },
                            SenkoActionKind.Secondary, SenkoActionSize.Compact, modifier = Modifier.testTag("slides.reuse.none"))
                    }
                }
                if (reuse.slides.isEmpty()) SheetNote(stringResource(R.string.deck_gallery_empty), "slides.reuse.empty")
                LazyColumn(Modifier.weight(1f).fillMaxWidth().testTag("slides.reuse.slides")) {
                    items(reuse.slides, key = { it.index }) { slide ->
                        val on = slide.index in ticked
                        Row(
                            Modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea)
                                .toggleable(on, role = Role.Checkbox) { ticked = if (it) ticked + slide.index else ticked - slide.index }.hand()
                                .testTag("slides.reuse.slide${slide.index}").padding(horizontal = SenkoSpace.s8),
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
                        ) {
                            SenkoCheckbox(on, null)
                            Text(SlideReuse.row(slide), Modifier.weight(1f), color = palette.ink, style = SenkoType.body, maxLines = 2, overflow = TextOverflow.Ellipsis)
                            if (slide.hidden) Text(stringResource(R.string.deck_hidden), Modifier.padding(end = SenkoSpace.s8), color = palette.secondary, style = SenkoType.footnote)
                        }
                    }
                }
                Box(Modifier.padding(SenkoSpace.s16)) {
                    SenkoActionButton(stringResource(R.string.deck_reuse_insert), Icons.Outlined.LibraryAdd, {
                        model.importFile("slide.reuse", reuse.file, SlideReuse.params(ticked, keep), model.state.optLong("revision"))
                        onDismiss()
                    }, enabled = ticked.isNotEmpty() && !model.busy, fillWidth = true, modifier = Modifier.testTag("slides.reuse.insert"))
                }
            }
            else -> Box(Modifier.weight(1f))
        }
    }
}

/**
 * Photo Album: how many photos were chosen (Add Photos picks more), the picture layout, the frame shape (not with
 * Fit to slide), captions and black and white, and Create Album, which adds the album's slides to this presentation
 * (`insert.photoAlbum`) and closes. iOS twin: SlidesAlbumSheet.
 */
@Composable
fun SlidesAlbumSheet(model: DeckModel, onAdd: () -> Unit, onDismiss: () -> Unit) {
    val palette = slidesFormatPalette()
    var layout by rememberSaveable { mutableStateOf(SlideAlbum.Layout.FIT) }
    var frame by rememberSaveable { mutableStateOf(SlideAlbum.Frame.RECT) }
    var captions by rememberSaveable { mutableStateOf(false) }
    var grayscale by rememberSaveable { mutableStateOf(false) }
    val count = model.albumPhotos.size
    val layouts = listOf(
        SlideAlbum.Layout.FIT to R.string.deck_album_layout_fit, SlideAlbum.Layout.ONE to R.string.deck_album_layout_1,
        SlideAlbum.Layout.TWO to R.string.deck_album_layout_2, SlideAlbum.Layout.FOUR to R.string.deck_album_layout_4,
        SlideAlbum.Layout.ONE_TITLE to R.string.deck_album_layout_1title, SlideAlbum.Layout.TWO_TITLE to R.string.deck_album_layout_2title,
        SlideAlbum.Layout.FOUR_TITLE to R.string.deck_album_layout_4title,
    ).map { (value, name) -> stringResource(name) to value.token }
    val frames = listOf(
        SlideAlbum.Frame.NONE to R.string.deck_album_frame_none, SlideAlbum.Frame.RECT to R.string.deck_shape_rect,
        SlideAlbum.Frame.ROUNDED to R.string.deck_shape_round, SlideAlbum.Frame.SIMPLE to R.string.deck_album_frame_simple,
    ).map { (value, name) -> stringResource(name) to value.token }
    SlidesSheetFrame(model, stringResource(R.string.deck_tool_photoalbum), "slides.album", onDismiss) {
        Column(
            Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8),
            verticalArrangement = Arrangement.spacedBy(SenkoSpace.s12),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                Text(stringResource(R.string.deck_album_photos, count), Modifier.weight(1f).testTag("slides.album.count"), color = palette.ink, style = SenkoType.body)
                SenkoActionButton(stringResource(R.string.deck_album_add), Icons.Outlined.AddPhotoAlternate, onAdd, SenkoActionKind.Secondary, SenkoActionSize.Compact,
                    enabled = count < SlideAlbum.MAX_PHOTOS, modifier = Modifier.testTag("slides.album.add"))
            }
            Box(Modifier.testTag("slides.album.layout")) {
                DeckChoice(stringResource(R.string.deck_album_layout), layout.token, layouts) { token -> SlideAlbum.Layout.entries.firstOrNull { it.token == token }?.let { layout = it } }
            }
            if (SlideAlbum.offersFrame(layout)) Box(Modifier.testTag("slides.album.frame")) {
                DeckChoice(stringResource(R.string.deck_album_frame), frame.token, frames) { token -> SlideAlbum.Frame.entries.firstOrNull { it.token == token }?.let { frame = it } }
            }
            Box(Modifier.testTag("slides.album.captions")) { DeckSwitch(stringResource(R.string.deck_album_captions), captions) { captions = it } }
            Box(Modifier.testTag("slides.album.grayscale")) { DeckSwitch(stringResource(R.string.deck_album_grayscale), grayscale) { grayscale = it } }
            if (model.albumLeftOut) SenkoFootnote(stringResource(R.string.deck_album_left_out), Modifier.testTag("slides.album.leftout"))
            SenkoFootnote(stringResource(R.string.deck_album_note))
        }
        Box(Modifier.padding(SenkoSpace.s16)) {
            SenkoActionButton(stringResource(R.string.deck_album_create), Icons.Outlined.PhotoLibrary, {
                model.photoAlbum(model.albumPhotos, layout, frame, captions, grayscale)
                onDismiss()
            }, enabled = count > 0 && !model.busy, fillWidth = true, modifier = Modifier.testTag("slides.album.create"))
        }
    }
}

/**
 * Compare: the differences with the picked file (`review.revisions`, asked again after every change), each with Accept
 * and Reject; Accept All, Reject All, Compare Another File and End Review, which ends the comparison and closes. A row
 * goes to its slide. With no changes left only End Review remains. iOS twin: SlidesCompareSheet.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SlidesCompareSheet(model: DeckModel, onAnother: () -> Unit, onDismiss: () -> Unit) {
    val palette = slidesFormatPalette()
    var changes by remember { mutableStateOf<List<SlideCompare.Change>?>(null) }
    val revision = model.state.optLong("revision")
    LaunchedEffect(revision) { changes = model.revisions() }
    val slides = model.state.optJSONObject("document")?.optJSONArray("slides")?.length() ?: 0
    val idle = !model.busy
    SlidesSheetFrame(model, stringResource(R.string.deck_tool_compare), "slides.compare", onDismiss) {
        val shown = changes
        if (shown != null && shown.isEmpty()) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) { SheetNote(stringResource(R.string.deck_compare_none), "slides.compare.none") }
        } else {
            FlowRow(Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s4), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                SenkoActionButton(stringResource(R.string.deck_compare_accept_all), Icons.Outlined.DoneAll, { model.command("review.accept", SlideCompare.all(), revision) },
                    SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = idle && shown != null, modifier = Modifier.testTag("slides.compare.acceptall"))
                SenkoActionButton(stringResource(R.string.deck_compare_reject_all), Icons.AutoMirrored.Outlined.Undo, { model.command("review.reject", SlideCompare.all(), revision) },
                    SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = idle && shown != null, modifier = Modifier.testTag("slides.compare.rejectall"))
                SenkoActionButton(stringResource(R.string.deck_compare_another), Icons.Outlined.FolderOpen, onAnother,
                    SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = idle, modifier = Modifier.testTag("slides.compare.another"))
            }
            LazyColumn(Modifier.weight(1f).fillMaxWidth().testTag("slides.compare.changes"), verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
                contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s8)) {
                items(shown.orEmpty(), key = { it.index }) { change ->
                    val kind = stringResource(when (change.kind) {
                        SlideCompare.Kind.INSERTED -> R.string.deck_compare_added
                        SlideCompare.Kind.DELETED -> R.string.deck_compare_removed
                        SlideCompare.Kind.CHANGED -> R.string.deck_compare_changed
                    })
                    Column(
                        Modifier.fillMaxWidth().clip(RoundedCornerShape(SenkoRadius.md)).background(palette.field)
                            // A slide only the other file has is not here to go to.
                            .clickable(enabled = change.slide in 0 until slides, role = Role.Button) { model.command("slide.go", JSONObject().put("index", change.slide)) }.hand()
                            .testTag("slides.compare.change${change.index}").padding(SenkoSpace.s12),
                        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4),
                    ) {
                        Text(stringResource(R.string.deck_show_slide, change.number), color = palette.ink, style = SenkoType.emphasis(SenkoType.body))
                        Text(kind, color = palette.ink, style = SenkoType.body)
                        for (detail in change.details) Text(detail, color = palette.secondary, style = SenkoType.footnote, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Row(Modifier.padding(top = SenkoSpace.s4), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                            SenkoActionButton(stringResource(R.string.deck_compare_accept), Icons.Outlined.Check, { model.command("review.accept", SlideCompare.one(change.index), revision) },
                                SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = idle, modifier = Modifier.testTag("slides.compare.accept${change.index}"))
                            SenkoActionButton(stringResource(R.string.deck_compare_reject), Icons.Outlined.Close, { model.command("review.reject", SlideCompare.one(change.index), revision) },
                                SenkoActionKind.Secondary, SenkoActionSize.Compact, enabled = idle, modifier = Modifier.testTag("slides.compare.reject${change.index}"))
                        }
                    }
                }
            }
        }
        Box(Modifier.padding(SenkoSpace.s16)) {
            SenkoActionButton(stringResource(R.string.deck_compare_end), Icons.Outlined.TaskAlt, { model.command("review.endCompare"); onDismiss() },
                enabled = idle, fillWidth = true, modifier = Modifier.testTag("slides.compare.end"))
        }
    }
}
