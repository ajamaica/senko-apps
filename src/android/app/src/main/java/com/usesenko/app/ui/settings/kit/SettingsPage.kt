package com.usesenko.app.ui.settings.kit

import com.usesenko.app.ui.components.SenkoReveal
import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.ui.semantics.contentDescription
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.components.rememberSenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.i18n.uppercaseForDisplay
import com.usesenko.app.ui.direction.inAppDirection
import com.usesenko.app.ui.settings.settingsContentWidth
import com.usesenko.app.ui.direction.startAlignedLeft

/*
 * Senko settings kit: the page, group and row primitives every settings
 * screen is built from. The visual language is the Settings root's: paper
 * background, rounded cards on `surfaceContainer`, 60dp rows with a 22dp ink
 * icon, sentence-case labels and small uppercase group headers.
 *
 *   SettingsPage(title = …, onBack = onBack) {
 *       SettingsGroup(header = …, footer = …) {
 *           NavigationRow(title = …, icon = …, onClick = …)
 *           SwitchRow(title = …, checked = on, onCheckedChange = { on = it })
 *       }
 *   }
 *
 * Rules the kit enforces so screens don't have to:
 * - Colours are theme tokens only: ink for icons, ember (`primary`) for primary actions,
 *   `onSurfaceVariant` for supporting text, `error` for destructive rows.
 * - Text uses MaterialTheme typography, which already follows Senko's in-app
 *   text size (Settings → Appearance) and the system font scale.
 * - Content is width-capped with [settingsContentWidth] for tablets and the
 *   open Fold.
 * - A group draws the dividers between its children itself. Rows never take a
 *   `showDivider` flag; see [settingsDividerInset] and [noSettingsDivider] for
 *   custom children.
 */

/** Shared measurements. Rows, dividers and headers line up on these. */
object SettingsMetrics {
    /** Minimum height of every settings row. */
    val RowMinHeight: Dp = SenkoControl.settingsRowHeight
    /** Horizontal padding inside a row. */
    val RowHorizontalPadding: Dp = 16.dp
    /** Vertical padding inside a row. */
    val RowVerticalPadding: Dp = 10.dp
    /** Frame reserved for a leading icon, so labels align with or without art. */
    val IconFrame: Dp = 30.dp
    /** Drawn size of a leading icon (within the 20–24dp Senko range). */
    val IconSize: Dp = 22.dp
    /** Gap between the icon frame and the label. */
    val IconGap: Dp = 10.dp
    /** Where a row's label starts when it has a leading icon. */
    val LabelInsetWithIcon: Dp = RowHorizontalPadding + IconFrame + IconGap
    /** Horizontal gutter between the screen edge and a group card. */
    val PageGutter: Dp = 16.dp
    /** Space above each group. */
    val GroupSpacing: Dp = 20.dp
    /** Corner radius of a group card. */
    val CardCorner: Dp = SenkoRadius.settingsGroup
}

// ─── Page ──────────────────────────────────────────────────────────────────────

/**
 * Page scaffold for a settings screen: top app bar with a back arrow, the paper
 * background, a width-capped content column and keyboard-aware padding.
 *
 * @param title Sentence-case page title.
 * @param onBack Shows a back arrow when non-null. Pass null for edit screens
 *   that use an explicit Cancel action in [navigationIcon] instead.
 * @param actions Top-bar actions. Icon-only actions need a `contentDescription`.
 * @param navigationIcon Replaces the back arrow, e.g. a Cancel text button.
 * @param centerTitle Centre the title, for modal-style edit screens.
 * @param floatingActionButton Optional FAB. Floating chrome is the only place
 *   for elevation in settings.
 * @param scrollable When false the column does not scroll, so the caller can
 *   host a `LazyColumn` (give it `Modifier.weight(1f)`).
 * @param bottomSpacing Breathing room after the last group on scrolling pages.
 * @param notes The page's passing notes ("Saved"), drawn at the bottom of the page and handed to its content (and any
 *   dialog it opens) as [LocalSettingsNotes]. Pass your own when something created before the page shows notes.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsPage(
    title: String,
    onBack: (() -> Unit)?,
    modifier: Modifier = Modifier,
    actions: @Composable RowScope.() -> Unit = {},
    navigationIcon: (@Composable () -> Unit)? = null,
    centerTitle: Boolean = true,
    floatingActionButton: @Composable () -> Unit = {},
    scrollable: Boolean = true,
    bottomSpacing: Dp = 24.dp,
    notes: SenkoPassingNoteState = rememberSenkoPassingNoteState(),
    content: @Composable ColumnScope.() -> Unit,
) {
    val titleSlot: @Composable () -> Unit = {
        Text(title, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
    val navigationSlot: @Composable () -> Unit = {
        when {
            navigationIcon != null -> navigationIcon()
            onBack != null -> SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.common_back), onBack)
        }
    }
    CompositionLocalProvider(LocalSettingsNotes provides notes) {
    Scaffold(
        modifier = modifier,
        topBar = {
            if (centerTitle) {
                SenkoNavigationBar(
                    title = { Text(title) }, navigationIcon = navigationSlot,
                    actions = { Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), content = actions) },
                )
            } else {
                TopAppBar(
                    title = titleSlot,
                    navigationIcon = { Box(Modifier.padding(start = SenkoSpace.s12, end = SenkoSpace.s8)) { navigationSlot() } },
                    actions = { Row(Modifier.padding(end = SenkoSpace.s12), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8), content = actions) },
                    colors = TopAppBarDefaults.topAppBarColors(containerColor = MaterialTheme.colorScheme.background),
                )
            }
        },
        floatingActionButton = floatingActionButton,
        containerColor = MaterialTheme.colorScheme.background,
    ) { padding ->
        // imePadding shrinks the column while the keyboard is up, so a focused
        // text field can be brought into view above it (adjustResize +
        // edge-to-edge otherwise leaves the column full height behind the IME).
        Box(
            modifier = Modifier.fillMaxSize().padding(padding).imePadding(),
            contentAlignment = Alignment.TopCenter,
        ) {
            Column(
                modifier = Modifier
                    .settingsContentWidth()
                    .fillMaxSize()
                    .then(if (scrollable) Modifier.verticalScroll(rememberScrollState()) else Modifier),
            ) {
                content()
                if (scrollable && bottomSpacing > 0.dp) Spacer(Modifier.height(bottomSpacing))
            }
            SenkoPassingNoteHost(notes, Modifier.align(Alignment.BottomCenter).padding(bottom = SenkoSpace.s24))
        }
    }
    }
}

/**
 * The passing notes of the [SettingsPage] (or a sheet that provides its own) around the caller; reading it outside one throws. A note that confirms an action on the
 * page ("Saved", "Copied") goes here, not to a system toast.
 */
val LocalSettingsNotes = staticCompositionLocalOf<SenkoPassingNoteState> {
    error("LocalSettingsNotes read outside a SettingsPage or a sheet that provides its own notes")
}

/**
 * Introductory or explanatory text placed directly on the page (outside any
 * card), aligned with group headers.
 */
@Composable
fun SettingsPageText(text: String, modifier: Modifier = Modifier) {
    Text(
        text = text,
        modifier = modifier
            .fillMaxWidth()
            .padding(start = HeaderInset, end = HeaderInset, top = 16.dp),
        style = MaterialTheme.typography.bodyMedium.inAppDirection(),
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

// ─── Group ─────────────────────────────────────────────────────────────────────

/**
 * A titled card of related rows.
 *
 * Dividers are drawn between consecutive children automatically, inset to the
 * label of the row below (rows with an icon start at
 * [SettingsMetrics.LabelInsetWithIcon], others at the row padding). Children
 * that collapse to zero height (hidden rows, `AnimatedVisibility`) get none. Rows that a disclosure row opens go in
 * [SettingsReveal].
 *
 * @param header Optional small header above the card. Write it in sentence
 *   case; the kit upper-cases it for display in a locale-aware way.
 * @param footer Optional explanation under the card.
 */
@Composable
fun SettingsGroup(
    modifier: Modifier = Modifier,
    header: String? = null,
    footer: String? = null,
    framed: Boolean = true,
    content: @Composable () -> Unit,
) {
    Column(
        modifier = modifier
            .settingsContentWidth()
            .padding(top = SettingsMetrics.GroupSpacing),
    ) {
        if (!header.isNullOrEmpty()) {
            Text(
                text = header.uppercaseForDisplay(),
                modifier = Modifier
                    .padding(start = HeaderInset, end = HeaderInset, bottom = 8.dp)
                    // Upper case is for the eye; a screen reader gets the words as written.
                    .semantics { heading(); contentDescription = header },
                style = MaterialTheme.typography.labelSmall.inAppDirection(),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontWeight = FontWeight.Medium,
            )
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = SettingsMetrics.PageGutter)
                .then(if (framed) Modifier
                    .clip(RoundedCornerShape(SettingsMetrics.CardCorner))
                    .background(MaterialTheme.colorScheme.surfaceContainer)
                    .border(SenkoBorder.regular, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(SettingsMetrics.CardCorner))
                else Modifier),
        ) {
            DividedColumn(Modifier.fillMaxWidth(), content)
        }
        if (footer != null) {
            Text(
                text = footer,
                modifier = Modifier.padding(start = HeaderInset, end = HeaderInset, top = 8.dp),
                style = MaterialTheme.typography.bodySmall.inAppDirection(),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/**
 * Rows of a [SettingsGroup] that a disclosure row opens. They are revealed together and divided as the group
 * divides its own; [dividerStart] is where the line above the first of them starts, null for no line.
 */
@Composable
fun SettingsReveal(open: Boolean, dividerStart: Dp?, content: @Composable () -> Unit) {
    val divider = if (dividerStart == null) Modifier.noSettingsDivider() else Modifier.settingsDividerInset(dividerStart)
    SenkoReveal(open, divider) { DividedColumn(Modifier.fillMaxWidth(), content) }
}

/**
 * Sets where the divider above this child of a [SettingsGroup] starts. Kit rows
 * set it for you; use it on custom children, or on a kit row to override.
 */
fun Modifier.settingsDividerInset(start: Dp): Modifier = this.then(GroupChildData(start, explicit = true))

/** No divider above this child of a [SettingsGroup] (e.g. a continuation of the row above). */
fun Modifier.noSettingsDivider(): Modifier = this.then(GroupChildData(null, explicit = true))

/** The inset a kit row declares for itself; a caller's explicit choice wins. */
internal fun Modifier.defaultSettingsDividerInset(start: Dp): Modifier =
    this.then(GroupChildData(start, explicit = false))

private class GroupChildData(val dividerStart: Dp?, val explicit: Boolean) : ParentDataModifier {
    // Explicit beats default whatever order the modifiers are folded in.
    override fun Density.modifyParentData(parentData: Any?): Any {
        val other = parentData as? GroupChildData ?: return this
        return if (other.explicit && !explicit) other else this
    }
    override fun equals(other: Any?): Boolean =
        other is GroupChildData && other.dividerStart == dividerStart && other.explicit == explicit
    override fun hashCode(): Int = 31 * dividerStart.hashCode() + explicit.hashCode()
}

private data class DividerLine(val y: Int, val start: Int)

@Composable
private fun DividedColumn(modifier: Modifier, content: @Composable () -> Unit) {
    val color = settingsDividerColor()
    var lines by remember { mutableStateOf(emptyList<DividerLine>()) }
    Layout(
        content = content,
        modifier = modifier.drawWithContent {
            drawContent()
            val stroke = 0.5.dp.toPx().coerceAtLeast(1f)
            val end = SettingsMetrics.RowHorizontalPadding.toPx()
            for (line in lines) {
                val w = size.width - line.start - end
                if (w <= 0f) continue
                val x = startAlignedLeft(line.start.toFloat(), w, size.width, layoutDirection)
                drawRect(color, topLeft = Offset(x, line.y.toFloat()), size = Size(w, stroke))
            }
        },
    ) { measurables, constraints ->
        val childConstraints = constraints.copy(minHeight = 0, maxHeight = Constraints.Infinity)
        val placeables = measurables.map { it.measure(childConstraints) }
        val width = if (constraints.hasBoundedWidth) constraints.maxWidth else (placeables.maxOfOrNull { it.width } ?: 0)
        val defaultStart = SettingsMetrics.RowHorizontalPadding.roundToPx()
        val next = ArrayList<DividerLine>()
        var y = 0
        var seenVisible = false
        placeables.forEachIndexed { i, p ->
            if (p.height > 0) {
                if (seenVisible) {
                    val data = measurables[i].parentData as? GroupChildData
                    val start = if (data == null) defaultStart else data.dividerStart?.roundToPx()
                    if (start != null) next += DividerLine(y, start)
                }
                seenVisible = true
            }
            y += p.height
        }
        layout(width, y.coerceIn(constraints.minHeight, constraints.maxHeight)) {
            var top = 0
            placeables.forEach { p -> p.placeRelative(0, top); top += p.height }
            if (next != lines) lines = next
        }
    }
}

// ─── Blocks and states ─────────────────────────────────────────────────────────

/**
 * Padded container for non-row content inside a [SettingsGroup]: sliders,
 * pickers, paragraphs, buttons.
 */
@Composable
fun SettingsBlock(
    modifier: Modifier = Modifier,
    spacing: Dp = 8.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding, vertical = SettingsMetrics.RowVerticalPadding),
        verticalArrangement = Arrangement.spacedBy(spacing),
        content = content,
    )
}

/** Use outside a card to cap a custom element to the settings width with the page gutter. */
fun Modifier.settingsGutter(): Modifier = this
    .settingsContentWidth()
    .padding(horizontal = SettingsMetrics.PageGutter)

/**
 * A single inset divider for card rows that a [SettingsGroup] cannot divide
 * itself, such as the items of a lazy or drag-to-reorder list drawn as one
 * card. Matches the group's own dividers.
 *
 * @param start Where the line starts; the label inset of the row below.
 */
@Composable
fun SettingsListDivider(start: Dp = SettingsMetrics.LabelInsetWithIcon) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = start, end = SettingsMetrics.RowHorizontalPadding)
            .height(0.5.dp)
            .background(settingsDividerColor()),
    )
}

/** Side inset of text that sits on the page itself: group headers, footers and page text. */
private val HeaderInset: Dp = 20.dp

@Composable
private fun settingsDividerColor() = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.6f)
