package com.usesenko.app.ui.settings

import com.usesenko.app.ui.components.SenkoIconButton
import android.content.Context
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace

/** The notices bundled with the app, as the licenses screen reads them. */
private const val LICENSES_ASSET = "licenses/senko-core-licenses.txt"

/**
 * Settings › About › Open-source licenses (R5): the bundled notices of Senko's Rust core (GridCraft and its patches,
 * WordCraft, DeckCraft, FilmCraft, PhotoCraft and every crate they link), readable and searchable. The file is
 * read once, off the main thread, into blocks ([LicenseText]); only the blocks on screen are laid out. Search marks
 * every match and steps through the blocks that hold one. iOS mirror: LicensesView.swift.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalComposeUiApi::class)
@Composable
fun LicensesScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    var blocks by remember { mutableStateOf<List<LicenseText.Block>?>(null) }
    var failed by remember { mutableStateOf(false) }
    var query by rememberSaveable { mutableStateOf("") }
    var matches by remember { mutableStateOf<List<Int>>(emptyList()) }
    var at by rememberSaveable { mutableIntStateOf(0) }
    val list = rememberLazyListState()

    LaunchedEffect(Unit) {
        val parsed = withContext(Dispatchers.IO) { runCatching { LicenseText.parse(readNotices(context)) }.getOrNull() }
        if (parsed == null) failed = true else blocks = parsed
    }
    // A short pause while typing, then the search runs off the main thread (the file is about 1 MB).
    LaunchedEffect(query, blocks) {
        val all = blocks ?: return@LaunchedEffect
        delay(SEARCH_DELAY_MS)
        val found = withContext(Dispatchers.Default) { LicenseText.matches(all, query) }
        matches = found
        at = 0
        found.firstOrNull()?.let { list.scrollToItem(it) }
    }
    fun step(by: Int) {
        if (matches.isEmpty()) return
        at = (at + by + matches.size) % matches.size
    }
    LaunchedEffect(at, matches) { matches.getOrNull(at)?.let { list.animateScrollToItem(it) } }

    Scaffold(
        modifier = Modifier.semantics { testTagsAsResourceId = true }.testTag("licenses.screen"),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.licenses_title)) },
                navigationIcon = {
                    SenkoIconButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.common_back), onBack, selected = null)
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.background),
            )
        },
        containerColor = MaterialTheme.colorScheme.background,
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            SearchRow(
                query = query,
                onQuery = { query = it },
                count = if (query.isBlank() || blocks == null) null else matches.size,
                at = at,
                onStep = ::step,
                modifier = Modifier.settingsContentWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            )
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            val shown = blocks
            when {
                failed -> Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                    Text(stringResource(R.string.licenses_unreadable), style = MaterialTheme.typography.bodyLarge)
                }
                shown == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { SenkoSpinner() }
                else -> {
                    val current = matches.getOrNull(at)
                    val accent = MaterialTheme.colorScheme.primary
                    LazyColumn(
                        state = list,
                        modifier = Modifier.settingsContentWidth().fillMaxSize().testTag("licenses.list"),
                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        itemsIndexed(shown) { index, block ->
                            val isCurrent = index == current
                            val text = marked(block.text, query, accent, strong = isCurrent)
                            // The current match's block is outlined too, so it stands out from the others in dark mode.
                            val mark = if (isCurrent) Modifier.border(SenkoBorder.strong, accent, RoundedCornerShape(SenkoRadius.sm)).padding(SenkoSpace.s6).testTag("licenses.current") else Modifier
                            if (block.heading) {
                                Text(
                                    text,
                                    style = MaterialTheme.typography.titleSmall,
                                    fontWeight = FontWeight.SemiBold,
                                    color = MaterialTheme.colorScheme.onSurface,
                                    modifier = Modifier.fillMaxWidth().padding(top = 12.dp).then(mark).semantics { heading() },
                                )
                            } else {
                                Text(
                                    text,
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.fillMaxWidth().then(mark),
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SearchRow(query: String, onQuery: (String) -> Unit, count: Int?, at: Int, onStep: (Int) -> Unit, modifier: Modifier) {
    Column(modifier) {
        // A labelled field, not only a placeholder, so it is named while it holds text (R5c review M7); the search
        // field component has no label, a clear button or a search action, so this is the labelled SenkoField.
        SenkoField(
            label = stringResource(R.string.licenses_search),
            value = query,
            onValueChange = onQuery,
            trailing = if (query.isNotEmpty()) {
                { SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.licenses_clear), onClick = { onQuery("") }, selected = null) }
            } else null,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { onStep(1) }),
            testTag = "licenses.search",
            modifier = Modifier.fillMaxWidth(),
        )
        if (count != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    if (count == 0) stringResource(R.string.licenses_no_matches) else pluralStringResource(R.plurals.licenses_match_count, count, at + 1, count),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite }.testTag("licenses.count"),
                )
                SenkoIconButton(Icons.Outlined.KeyboardArrowUp, stringResource(R.string.licenses_previous), onClick = { onStep(-1) }, selected = null, enabled = count > 0, modifier = Modifier.testTag("licenses.previous"))
                SenkoIconButton(Icons.Outlined.KeyboardArrowDown, stringResource(R.string.licenses_next), onClick = { onStep(1) }, selected = null, enabled = count > 0, modifier = Modifier.testTag("licenses.next"))
            }
        }
    }
}

/** [text] with every match of [query] marked; the current block's ([strong]) more strongly. */
private fun marked(text: String, query: String, accent: androidx.compose.ui.graphics.Color, strong: Boolean): AnnotatedString {
    val ranges = LicenseText.ranges(text, query)
    if (ranges.isEmpty()) return AnnotatedString(text)
    return buildAnnotatedString {
        append(text)
        // The current block's matches: a stronger fill and an underline, readable in light and dark.
        val style = if (strong) SpanStyle(background = accent.copy(alpha = 0.45f), fontWeight = FontWeight.Bold, textDecoration = TextDecoration.Underline)
        else SpanStyle(background = accent.copy(alpha = 0.18f), fontWeight = FontWeight.SemiBold)
        for (r in ranges) addStyle(style, r.first, r.last + 1)
    }
}

private fun readNotices(context: Context): String = context.assets.open(LICENSES_ASSET).use { it.readBytes().toString(Charsets.UTF_8) }

/** How long typing pauses before the search runs. */
private const val SEARCH_DELAY_MS = 200L
