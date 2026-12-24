package com.usesenko.app.decks.office

import androidx.compose.material.icons.outlined.Check
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.result.PickVisualMediaRequest
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.decks.DeckControlForm
import com.usesenko.app.decks.DeckDialog
import com.usesenko.app.decks.DeckModel
import com.usesenko.app.decks.SlidesErrorBanner
import com.usesenko.app.office.editor.LocalOfficeFormatPalette
import com.usesenko.app.office.editor.hand
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * More Tools (spec §4.4): every catalog command in Office sections, searchable, opened on the asking tab's [group].
 * An entry with fields opens [DeckControlForm]; one without runs with its preset params, and a run that fails shows
 * the editor's banner here once (the editor's own is under this window). Rows and headers show the catalog-name table's
 * words in the app language ([rememberSlideCatalogWords]); a header's key stays its English group. iOS twin:
 * SlidesMoreTools.swift.
 */
@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun SlidesMoreTools(model: DeckModel, group: String, onDismiss: () -> Unit) {
    val palette = slidesFormatPalette()
    var search by rememberSaveable { mutableStateOf("") }
    var opened by remember { mutableStateOf<JSONObject?>(null) }
    /** The failure of a run this screen started (null when it was skipped, is running or succeeded). */
    var failure by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val catalog = model.catalog
    val words = rememberSlideCatalogWords()
    val sections = remember(catalog, search, words) { SlideMoreTools.sections(catalog, search, words) }
    val state = rememberLazyListState()
    // Scroll to the asking group's header once, when the catalog is first there (a late catalog included), from the
    // sections as they are then (a restored search included). If that search hides the group there is no jump, and a
    // later search that reveals it doesn't jump either; after that first chance the list keeps its own (saved) position.
    var scrolled by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(sections) {
        val (jump, done) = SlideMoreTools.firstJump(scrolled, catalog != null) { SlideMoreTools.headerIndex(sections, group) }
        jump?.let { state.scrollToItem(it) }
        scrolled = done
    }

    fun open(entry: SlideMoreTools.Entry) {
        val control = SlideMoreTools.control(entry, catalog) ?: return
        if (SlideMoreTools.needsForm(control)) { opened = control; return }
        val params = control.optJSONObject("params")?.let { JSONObject(it.toString()) } ?: JSONObject()
        if (!SlidesOneShot.start({ model.busy }) { failure = null; model.command(entry.command, params) }) return
        scope.launch {
            snapshotFlow { model.busy }.first { !it }
            failure = model.error
        }
    }

    DeckDialog(onDismissRequest = onDismiss) {
        CompositionLocalProvider(LocalOfficeFormatPalette provides palette, LocalContentColor provides palette.ink) {
            Surface(
                Modifier.fillMaxSize().semantics { testTagsAsResourceId = true }.testTag("slides.moretools"),
                color = palette.surface, contentColor = palette.ink,
            ) {
                Column(Modifier.fillMaxSize()) {
                    Row(Modifier.fillMaxWidth().padding(start = SenkoSpace.s16, end = SenkoSpace.s8, top = SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                        Text(
                            stringResource(R.string.deck_tool_moretools), Modifier.weight(1f).semantics { heading() },
                            style = MaterialTheme.typography.titleMedium, color = palette.ink,
                        )
                        if (model.busy) {
                            val editing = stringResource(R.string.office_state_editing)
                            SenkoSpinner(SenkoControl.Spinner.regular, palette.accent,
                                Modifier.semantics { contentDescription = editing }.testTag("slides.moretools.busy"))
                        }
                        SenkoActionButton(stringResource(R.string.office_done), Icons.Outlined.Check, onDismiss, SenkoActionKind.Primary, SenkoActionSize.Compact,
                            modifier = Modifier.testTag("slides.moretools.done"))
                    }
                    SenkoSearchField(search, { search = it }, stringResource(R.string.deck_moretools_find),
                        Modifier.padding(horizontal = SenkoSpace.s16, vertical = SenkoSpace.s4), testTag = "slides.moretools.search")
                    failure?.let { shown ->
                        // Dismiss clears the model's error only while it is still this screen's failure.
                        SlidesErrorBanner(shown, tag = "slides.moretools.error") { model.error = SlidesOneShot.errorAfterDismiss(model.error, shown); failure = null }
                    }
                    LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = state) {
                        sections.forEach { (name, entries) ->
                            item(key = "group:$name") {
                                Text(
                                    words.word(name), Modifier.fillMaxWidth().padding(start = 32.dp, end = 16.dp, top = 16.dp, bottom = 6.dp).semantics { heading() },
                                    style = MaterialTheme.typography.labelMedium, color = palette.secondary,
                                )
                            }
                            itemsIndexed(entries, key = { _, entry -> entry.index }) { position, entry ->
                                MoreToolsRow(model, entry, first = position == 0, last = position == entries.lastIndex) { open(entry) }
                            }
                        }
                    }
                }
            }
        }
    }
    opened?.let { control -> DeckControlForm(model, control) { opened = null } }
}

/**
 * More Tools' one-shot run report (iOS review lessons c, d), kept apart from the composable so it is unit-tested:
 * a failure is reported only for a run this screen started, and Dismiss clears the model's error only while it is
 * still the failure this screen shows (a newer error from elsewhere stays).
 */
internal object SlidesOneShot {
    /** Runs [run] unless [busy] (the model would drop it); true when it ran, so its end is worth watching. */
    fun start(busy: () -> Boolean, run: () -> Unit): Boolean {
        if (busy()) return false
        run()
        return true
    }

    /** The model's error after Dismiss on a banner that shows [shown]. */
    fun errorAfterDismiss(modelError: String?, shown: String): String? = if (modelError == shown) null else modelError
}

/**
 * The editor's one presenter (iOS twin: SlidesRouting at the screen root): provides [LocalSlidesRouter] to [content]
 * (the ribbon, the side panel, the top bar's ⋯ › More Tools…, and through [handOffFirst] the Aa sheet and the + grid)
 * and owns what it asks for: a control's typed form, More Tools, the review dialog and the file picker. One
 * presentation at a time: a new request replaces whatever this host showed. The Aa sheet and the + grid hide and clear
 * their open flag first ([handOffFirst]), so a request from either reaches this host only once it has gone.
 */
@Composable
fun SlidesRouterHost(model: DeckModel, content: @Composable () -> Unit) {
    var form by remember { mutableStateOf<JSONObject?>(null) }
    var moreTools by rememberSaveable { mutableStateOf<String?>(null) }
    var review by rememberSaveable { mutableStateOf<String?>(null) }
    // The picker's request, saved so a result that arrives after the activity was recreated still has its target.
    var mediaId by rememberSaveable { mutableStateOf("") }
    var mediaTarget by rememberSaveable { mutableStateOf<Long?>(null) }
    var mediaRevision by rememberSaveable { mutableLongStateOf(0L) }
    var sheet by rememberSaveable { mutableStateOf<SlidesSheet?>(null) }
    /** A comparison's file was picked: its sheet opens once the import has landed. */
    var comparing by rememberSaveable { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null || mediaId.isEmpty()) return@rememberLauncherForActivityResult
        // Reuse Slides reads the file and lists its slides first; every other pick is imported as it is.
        if (mediaId == SlidePresentationFiles.REUSE) { model.loadReuse(uri); sheet = SlidesSheet.REUSE; return@rememberLauncherForActivityResult }
        if (mediaId == SlidePresentationFiles.COMPARE && !model.busy) comparing = true
        model.importMedia(uri, mediaId, mediaTarget, mediaRevision)
    }
    val photos = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(SlideAlbum.MAX_PHOTOS)) { uris ->
        if (uris.isNotEmpty()) { model.addAlbumPhotos(uris); sheet = SlidesSheet.ALBUM }
    }
    LaunchedEffect(comparing) {
        if (!comparing) return@LaunchedEffect
        snapshotFlow { model.busy }.first { !it }
        comparing = false
        if (model.error == null) sheet = SlidesSheet.COMPARE
    }
    fun pickPhotos() = photos.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
    fun pick(id: String, media: Long?) {
        mediaId = id; mediaTarget = media; mediaRevision = model.state.optLong("revision")
        picker.launch(SlidePresentationFiles.types(id))
    }
    val router = remember(model, picker, photos) {
        fun only() { form = null; moreTools = null; review = null; sheet = null }
        SlidesRouter(
            form = { only(); form = it },
            moreTools = { only(); moreTools = it },
            importer = { id, media -> only(); pick(id, media) },
            review = { only(); review = it },
            dismiss = {},
            sheet = { asked ->
                only()
                when (asked) {
                    SlidesSheet.FIND -> sheet = asked
                    SlidesSheet.REUSE -> pick(SlidePresentationFiles.REUSE, null)
                    SlidesSheet.ALBUM -> { model.clearAlbum(); pickPhotos() }
                    // A review already open shows at once; otherwise the file to compare with is picked first.
                    SlidesSheet.COMPARE -> scope.launch { if (model.revisions().isNotEmpty()) sheet = asked else pick(SlidePresentationFiles.COMPARE, null) }
                }
            },
        )
    }
    CompositionLocalProvider(LocalSlidesRouter provides router) { content() }
    form?.let { control -> DeckControlForm(model, control) { form = null } }
    moreTools?.let { group -> SlidesMoreTools(model, group) { moreTools = null } }
    review?.let { kind -> SlidesReviewDialog(model, kind) { review = null } }
    when (sheet) {
        SlidesSheet.FIND -> SlidesFindSheet(model) { sheet = null }
        SlidesSheet.REUSE -> SlidesReuseSheet(model) { sheet = null; model.closeReuse() }
        SlidesSheet.ALBUM -> SlidesAlbumSheet(model, { pickPhotos() }) { sheet = null; model.clearAlbum() }
        SlidesSheet.COMPARE -> SlidesCompareSheet(model, { sheet = null; pick(SlidePresentationFiles.COMPARE, null) }) { sheet = null }
        else -> {}
    }
}

/** One catalog entry: label and chevron on the field colour, 48 dp; a disabled one says why (`disabled_reason`). */
@Composable
private fun MoreToolsRow(model: DeckModel, entry: SlideMoreTools.Entry, first: Boolean, last: Boolean, onClick: () -> Unit) {
    val palette = LocalOfficeFormatPalette.current
    // Disabled (drawn and announced so) while the model is busy, as on iOS: a tap then is never silently dropped.
    // (`model.enabled` also checks busy; the explicit term keeps this row's rule independent of it.)
    val enabled = !model.busy && model.enabled(entry.command)
    val reason = remember(model.commands, entry.command) { SlideDisabledReasons.of(entry.command, model.commands) }
    val shownReason = slidesDisabledReason(reason)
    val shape = RoundedCornerShape(
        topStart = if (first) 12.dp else 0.dp, topEnd = if (first) 12.dp else 0.dp,
        bottomStart = if (last) 12.dp else 0.dp, bottomEnd = if (last) 12.dp else 0.dp,
    )
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp).clip(shape).background(palette.field)
            .heightIn(min = 48.dp)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick).hand()
            // The row says its own name: a row the list's edge cuts may leave its text out of view, and TalkBack then had no word for it.
            .semantics { contentDescription = entry.label; if (!enabled && shownReason.isNotEmpty()) stateDescription = shownReason }
            .testTag(entry.testTag)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Column(Modifier.weight(1f)) {
            Text(entry.label, color = if (enabled) palette.ink else palette.secondary, style = MaterialTheme.typography.bodyLarge)
            // Why it is off, under its name (not while a task runs: everything is off then, for no reason of its own).
            if (!model.busy && !model.enabled(entry.command) && shownReason.isNotEmpty()) {
                Text(shownReason, Modifier.testTag("${entry.testTag}.reason"), color = palette.secondary, style = MaterialTheme.typography.bodySmall)
            }
        }
        Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, tint = palette.secondary)
    }
}
