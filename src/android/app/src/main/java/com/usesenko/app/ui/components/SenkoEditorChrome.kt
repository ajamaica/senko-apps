package com.usesenko.app.ui.components

import androidx.compose.material.icons.outlined.Slideshow
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.GridOn
import androidx.compose.ui.platform.LocalDensity
import androidx.annotation.StringRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ArrowDropDown
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerIcon
import androidx.compose.ui.input.pointer.pointerHoverIcon
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CollectionInfo
import androidx.compose.ui.semantics.CollectionItemInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.collectionInfo
import androidx.compose.ui.semantics.collectionItemInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoBorder
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

/**
 * Senko Style 1.0 editor chrome: the bars, headers, tabs and tools the document editors (Docs, Sheets, Slides) share.
 * The editors keep their own document content (page, grid, slides); everything around it is drawn here.
 */
object SenkoEditorMetrics {
    /** A format tool's square (the ribbon's fit tables count on it). */
    val tool = 44.dp
    /** A menu field's and a tool row's least height in a panel row. */
    val fieldHeight = 44.dp
    /** A full-width tool row in a format sheet. */
    val toolRowHeight = 52.dp
    /** A stacked tool button's label line height (micro, two lines at most). */
    val stackedLineHeight = 13.sp
}

/** The hand over every clickable editor control (a pointer or a trackpad). */
private fun Modifier.hand(): Modifier = pointerHoverIcon(PointerIcon.Hand)

/**
 * Editor header: the bar across the top of a document editor. [leading] (the close button) sits at the start, then
 * the [actions] at the end, 4 dp from the edges; the bar draws no fill of its own (the editor gives it its bar colour).
 */
@Composable
fun SenkoEditorHeader(
    leading: @Composable () -> Unit,
    modifier: Modifier = Modifier,
    actions: @Composable RowScope.() -> Unit,
) {
    Row(modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s4), verticalAlignment = Alignment.CenterVertically) {
        leading()
        Spacer(Modifier.weight(1f))
        actions()
    }
}

/** An editor's app: its name and glyph, and what its shell calls the open file (its menu and the menu's last section). */
enum class SenkoEditorApp(
    @StringRes val label: Int,
    val icon: ImageVector,
    @StringRes val menuNoun: Int = R.string.office_document,
    @StringRes val menuLabel: Int = R.string.shell_document_menu,
) {
    Docs(R.string.document_app_docs, Icons.Outlined.Description),
    Sheets(R.string.document_app_sheets, Icons.Outlined.GridOn),
    Slides(R.string.document_app_slides, Icons.Outlined.Slideshow),
}

/** Shared by rename buttons and read-only document headings. */
@Composable
fun SenkoDocumentHeading(
    title: String,
    app: SenkoEditorApp,
    modifier: Modifier = Modifier,
    state: String = "",
    stateIsError: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    val large = LocalDensity.current.fontScale >= 1.3f
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Text(title, color = colors.onSurface, style = if (large) SenkoType.title else SenkoType.headline,
            textAlign = TextAlign.Center, maxLines = if (large) 2 else 1, overflow = TextOverflow.Ellipsis)
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            Icon(app.icon, null, Modifier.size(SenkoIconSize.small), tint = colors.primary)
            Text(stringResource(app.label), style = SenkoType.caption, color = colors.onSurfaceVariant)
            if (!large && state.isNotBlank()) Text(state, style = SenkoType.caption,
                color = if (stateIsError) colors.error else colors.onSurfaceVariant)
        }
        if (large && state.isNotBlank()) Text(state, style = SenkoType.footnote, textAlign = TextAlign.Center,
            color = if (stateIsError) colors.error else colors.onSurfaceVariant)
    }
}

/** The document name, app and save state form one rename target. */
@Composable
fun SenkoEditorTitle(
    title: String,
    state: String,
    stateIsError: Boolean,
    clickLabel: String,
    tag: String,
    modifier: Modifier = Modifier,
    app: SenkoEditorApp = SenkoEditorApp.Docs,
    compact: Boolean = false,
    onClick: () -> Unit,
) {
    SenkoDocumentHeading(title, app,
        modifier.fillMaxWidth().heightIn(min = SenkoControl.hitArea).clickable(onClickLabel = clickLabel, onClick = onClick)
            .padding(horizontal = if (compact) SenkoSpace.s4 else SenkoSpace.s20, vertical = SenkoSpace.s4).testTag(tag),
        state, stateIsError)
}

/**
 * An app shell's title, one button that opens the shell's menu: the [title] in `headline` with a small chevron, then the
 * [detail] and save [state] in `caption` (`error` for a failed save), leading, at least 48 tall. The name is cut first,
 * in the middle; the state stays whole. TalkBack hears "Document menu" as what a tap does. iOS twin: SenkoEditorTitle `.bar`.
 */
@Composable
fun SenkoEditorTitleButton(
    app: SenkoEditorApp,
    title: String,
    state: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    stateIsError: Boolean = false,
    detail: String? = null,
) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier.heightIn(min = SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.sm))
            .clickable(onClickLabel = stringResource(app.menuLabel), role = Role.Button, onClick = onClick).hand()
            .padding(horizontal = SenkoSpace.s4),
        verticalArrangement = Arrangement.Center,
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            Text(title, Modifier.weight(1f, fill = false), color = colors.onSurface, style = SenkoType.headline, maxLines = 1,
                overflow = TextOverflow.MiddleEllipsis)
            Icon(Icons.Outlined.KeyboardArrowDown, null, Modifier.size(SenkoIconSize.inline), tint = colors.onSurfaceVariant)
        }
        if (detail != null || state.isNotBlank()) Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6)) {
            if (detail != null) Text(detail, Modifier.weight(1f, fill = false), color = colors.onSurfaceVariant, style = SenkoType.caption,
                maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            if (state.isNotBlank()) Text(state, color = if (stateIsError) colors.error else colors.onSurfaceVariant, style = SenkoType.caption,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/**
 * Keyboard bar: the format tools above the keyboard. [tools] scroll sideways in their own row (tagged [toolsTag]) when
 * a narrow phone can't show them all; [trailing] (Ask Senko) stays put at the end. 12 dp sides, 6 dp top and bottom.
 */
@Composable
fun SenkoKeyboardBar(
    toolsTag: String,
    modifier: Modifier = Modifier,
    trailing: @Composable () -> Unit = {},
    tools: @Composable RowScope.() -> Unit,
) {
    Row(
        modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s12, vertical = SenkoSpace.s6),
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState()).testTag(toolsTag), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
            tools()
        }
        trailing()
    }
}

/**
 * A format tool: a 44 dp tile in a 44 dp slot; its touch target is the 48 dp minimum, centred over the slot,
 * with an ink glyph (24 dp). [on] true fills it ember at `opacity.toneFill` with an
 * ember glyph; null is a one-shot action with no on/off state. [filled] draws the `raised` square when off (the
 * format sheet); false leaves it clear (the keyboard bar). TalkBack hears [contentDescription] and On or Off;
 * [selectedTrait] adds the selected state. Disabled dims to `opacity.disabled`.
 */
@Composable
fun SenkoToolButton(
    icon: ImageVector,
    contentDescription: String,
    on: Boolean?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    filled: Boolean = true,
    enabled: Boolean = true,
    selectedTrait: Boolean = false,
) {
    val colors = MaterialTheme.colorScheme
    val active = on == true
    val state = stringResource(if (active) R.string.office_toggle_on else R.string.office_toggle_off)
    val fill = when { active -> colors.primary.copy(alpha = SenkoOpacity.toneFill); filled -> colors.surfaceContainerHigh; else -> Color.Transparent }
    Box(
        // A 44 tile in a 44 slot (the ribbon's fit tables and width tests count on it): the button's node is 44 wide.
        // Its touch target is the 48 minimum, centred over the slot: Compose extends a pointer target smaller than 48
        // (minimumTouchTargetSize), as for the Material icon button the tool was before. A layout minimum here would
        // make the node itself 48.
        modifier.size(SenkoEditorMetrics.tool).clip(RoundedCornerShape(SenkoRadius.md)).background(fill)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick).hand()
            .semantics {
                this.contentDescription = contentDescription
                if (on != null) stateDescription = state
                if (on != null && selectedTrait) selected = active
            },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, Modifier.size(SenkoIconSize.large).alpha(if (enabled) 1f else SenkoOpacity.disabled),
            tint = if (active) colors.primary else colors.onSurface)
    }
}

/**
 * A stacked tool: its glyph (18 dp) over a short `micro` label of at most two lines, hyphenated within the button's
 * width (a ribbon's table commands). TalkBack hears [contentDescription]. [tint] colours glyph and label (`error`
 * for a delete); [alignTop] keeps the glyphs of a row in line when one label takes two lines. [selected] makes it a
 * tool that stays chosen (Photos' tool strip): chosen, it fills ember at `opacity.toneFill` with an ember glyph and
 * label, and TalkBack hears it selected; null (the default) is a one-shot command. A tool that stays chosen clips to
 * radius `md` (12, the old Photos tile), a command to `sm`. [singleLine] keeps the label on one line, for a bar that
 * scrolls sideways rather than squeeze its tools (Photos' phone strip at the largest text size). [sidePadding] is the
 * tile's side room (2 by default; Photos' strip 8, so neighbouring labels keep a gap). [fitLabel] shrinks a one-line
 * label to the tile before it cuts (the tool dock). [onLongClick] is what holding it does (the dock's Play).
 */
@Composable
fun SenkoStackedToolButton(
    icon: ImageVector,
    label: String,
    contentDescription: String,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    tint: Color = Color.Unspecified,
    alignTop: Boolean = false,
    selected: Boolean? = null,
    singleLine: Boolean = false,
    sidePadding: Dp = SenkoSpace.s2,
    fitLabel: Boolean = false,
    onLongClick: (() -> Unit)? = null,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    val chosen = selected == true
    val ink = if (chosen) colors.primary else if (tint == Color.Unspecified) colors.onSurface else tint
    Column(
        modifier.clip(RoundedCornerShape(if (selected != null) SenkoRadius.md else SenkoRadius.sm))
            .background(if (chosen) colors.primary.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
            .then(if (onLongClick == null) Modifier.clickable(enabled = enabled, onClick = onClick)
                else Modifier.combinedClickable(enabled = enabled, onLongClick = onLongClick, onClick = onClick)).hand()
            .semantics(mergeDescendants = true) {
                this.contentDescription = contentDescription; role = Role.Button
                if (selected != null) this.selected = chosen
            }
            .heightIn(min = SenkoControl.hitArea).then(if (alignTop) Modifier.fillMaxHeight() else Modifier)
            .padding(horizontal = sidePadding, vertical = if (alignTop) SenkoSpace.s6 else SenkoSpace.s4)
            .alpha(if (enabled) 1f else SenkoOpacity.disabled),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = if (alignTop) Arrangement.Top else Arrangement.Center,
    ) {
        Icon(icon, null, tint = ink, modifier = Modifier.size(SenkoIconSize.control))
        if (fitLabel) SenkoFitText(label, SenkoType.micro.copy(lineHeight = SenkoEditorMetrics.stackedLineHeight), ink)
        else Text(label, color = ink, style = SenkoType.micro.copy(lineHeight = SenkoEditorMetrics.stackedLineHeight, hyphens = Hyphens.Auto),
            maxLines = if (singleLine) 1 else 2, softWrap = !singleLine, textAlign = TextAlign.Center)
    }
}

/**
 * A tool row of a format sheet: an ember glyph and an ink label on a `raised` tile (radius `md`), the sheet's full
 * width and 52 dp tall, or (in a ribbon, [compact]) as wide as glyph and label and 48 dp tall. [minHeight] overrides
 * the height (a 44 dp field row). [selected] makes it a radio choice for TalkBack (a style in a gallery) and
 * [highlight] fills it ember at `opacity.toneFill`; [trailing] sits at the end (a check); [onClickLabel] is TalkBack's
 * "double tap to …" (the label again for an action, as Clear Formatting). [content] replaces the
 * label (a style's name in its own look).
 */
@Composable
fun SenkoToolRow(
    icon: ImageVector?,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    compact: Boolean = false,
    minHeight: Dp = if (compact) SenkoControl.hitArea else SenkoEditorMetrics.toolRowHeight,
    selected: Boolean? = null,
    highlight: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
    onClickLabel: String? = null,
    content: (@Composable RowScope.() -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    Row(
        (if (compact) modifier.heightIn(min = minHeight) else modifier.fillMaxWidth().heightIn(min = minHeight))
            .clip(RoundedCornerShape(SenkoRadius.md))
            .background(if (highlight) colors.primary.copy(alpha = SenkoOpacity.toneFill) else colors.surfaceContainerHigh)
            .clickable(enabled = enabled, onClickLabel = onClickLabel, onClick = onClick).hand()
            .padding(horizontal = if (compact) SenkoSpace.s10 else SenkoSpace.s14)
            .semantics { if (selected != null) { this.selected = selected; role = Role.RadioButton } else role = Role.Button }
            .alpha(if (enabled) 1f else SenkoOpacity.disabled),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(if (compact) SenkoSpace.s8 else SenkoSpace.s12),
    ) {
        if (icon != null) Icon(icon, null, tint = colors.primary)
        // Material bodyLarge (the role the row's label had before 1.0, its letter spacing included), so the rows keep their widths.
        if (content != null) content() else Text(label, color = colors.onSurface, style = MaterialTheme.typography.bodyLarge, maxLines = 2)
        if (trailing != null) trailing()
    }
}

/**
 * A menu field: its value on a `raised` box (radius `md`, at least 44 dp) with a ▾, opening a menu. [fitText]: as wide
 * as its text (a ribbon, which measures its items unbounded), up to [maxWidth] where the text ends in "…" and the ▾
 * keeps its room; otherwise the text takes the room left and ends in "…". Disabled dims to `opacity.disabled`.
 */
@Composable
fun SenkoMenuField(
    text: String,
    modifier: Modifier,
    fitText: Boolean = false,
    maxWidth: Dp? = null,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val colors = MaterialTheme.colorScheme
    // The value is Material bodyLarge, the role the field had before 1.0: its letter spacing is part of the width a
    // ribbon's fit tables measure (Sheets' font field grows with the text size).
    Row(
        modifier.clip(RoundedCornerShape(SenkoRadius.md)).background(colors.surfaceContainerHigh).clickable(enabled = enabled, onClick = onClick).hand()
            .heightIn(min = SenkoEditorMetrics.fieldHeight).padding(start = SenkoSpace.s12, end = SenkoSpace.s6)
            .alpha(if (enabled) 1f else SenkoOpacity.disabled),
        horizontalArrangement = if (fitText) Arrangement.SpaceBetween else Arrangement.Start,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (fitText) {
            // Capped: the padding (12 + 6) and the ▾ (24) come off [maxWidth].
            Text(text, color = colors.onSurface, style = MaterialTheme.typography.bodyLarge, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                modifier = if (maxWidth != null) Modifier.widthIn(max = maxWidth - SenkoSpace.s18 - SenkoIconSize.large) else Modifier)
        } else {
            Text(text, color = colors.onSurface, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        }
        Icon(Icons.Outlined.ArrowDropDown, null, Modifier.size(SenkoIconSize.large), tint = colors.onSurfaceVariant)
    }
}

/**
 * Panel tabs: a 48 dp capsule outlined in Material `outline`, its segments sharing the width by their labels' lengths, so a long
 * label ("Formatvorlagen") is not cut beside a short one ("Start"). The selected segment fills ember at
 * `opacity.toneFill` with an ember label in Material `labelLarge` (the tabs' role before 1.0). [tabs] are (label, tag); the row is tagged [groupTag] and is one group of
 * tabs for TalkBack ("Tab, 1 of 3").
 */
@Composable
fun SenkoPanelTabs(
    selected: Int,
    onSelect: (Int) -> Unit,
    tabs: List<Pair<String, String>>,
    groupTag: String,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    val outline = colors.outline
    Row(
        modifier.testTag(groupTag).height(SenkoControl.hitArea).clip(CircleShape).border(SenkoBorder.regular, outline, CircleShape)
            // Not selectableGroup: it numbers the tabs by where they show, and gets them wrong when the row scrolls.
            .semantics { collectionInfo = CollectionInfo(rowCount = 1, columnCount = tabs.size) },
    ) {
        tabs.forEachIndexed { index, (label, tag) ->
            if (index > 0) Box(Modifier.width(SenkoBorder.regular).fillMaxHeight().background(outline))
            val on = selected == index
            Box(
                Modifier.weight(label.length + 4f).fillMaxHeight()
                    .background(if (on) colors.primary.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
                    .selectable(selected = on, role = Role.Tab, onClick = { onSelect(index) }).hand()
                    .semantics { collectionItemInfo = CollectionItemInfo(0, 1, index, 1) }
                    .padding(horizontal = SenkoSpace.s6).testTag(tag),
                contentAlignment = Alignment.Center,
            ) {
                Text(label, maxLines = 1, softWrap = false, overflow = TextOverflow.Ellipsis,
                    color = if (on) colors.primary else colors.onSurface, style = MaterialTheme.typography.labelLarge)
            }
        }
    }
}

/**
 * Panel header: a format sheet's or panel's [SenkoPanelTabs] with its [actions] (Ask, Undo, Redo, Close). At least
 * [oneRowWidth] wide they share one row, 8 dp apart; narrower, the actions take a row of their own at the end above
 * full-width tabs, so the labels are never cut to "H…".
 */
@Composable
fun SenkoPanelHeader(
    selected: Int,
    onSelect: (Int) -> Unit,
    tabs: List<Pair<String, String>>,
    groupTag: String,
    oneRowWidth: Dp,
    modifier: Modifier = Modifier,
    actions: @Composable RowScope.() -> Unit,
) {
    BoxWithConstraints(modifier.fillMaxWidth()) {
        if (maxWidth >= oneRowWidth) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                SenkoPanelTabs(selected, onSelect, tabs, groupTag, Modifier.weight(1f))
                Spacer(Modifier.width(SenkoSpace.s8))
                actions()
            }
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End, verticalAlignment = Alignment.CenterVertically) { actions() }
                SenkoPanelTabs(selected, onSelect, tabs, groupTag, Modifier.fillMaxWidth())
            }
        }
    }
}

/**
 * Find bar: [leading] (a replace toggle), a [SenkoSearchField] taking the room left with the [count] ("2 of 5",
 * `footnote`, `secondary`) inside it at its end, previous and next as [SenkoIconButton]s (enabled with [canStep]), then [trailing] (Done or Close).
 * [below] is a second row (replace). The field is tagged [fieldTag]; [onSearch] answers the keyboard's Search key, and
 * [fieldModifier] goes on the editable field (a focus requester, hardware keys).
 */
@Composable
fun SenkoFindBar(
    query: String,
    onQuery: (String) -> Unit,
    placeholder: String,
    fieldTag: String,
    count: String?,
    canStep: Boolean,
    previousLabel: String,
    nextLabel: String,
    onPrevious: () -> Unit,
    onNext: () -> Unit,
    modifier: Modifier = Modifier,
    onSearch: () -> Unit = onNext,
    fieldModifier: Modifier = Modifier,
    countTag: String? = null,
    previousTag: String? = null,
    nextTag: String? = null,
    leading: (@Composable () -> Unit)? = null,
    below: (@Composable () -> Unit)? = null,
    trailing: @Composable () -> Unit,
) {
    Column(modifier.fillMaxWidth().padding(SenkoSpace.s4)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (leading != null) leading()
            // The count sits inside the field at its end, so the query keeps the room on a phone.
            SenkoSearchField(query, onQuery, placeholder, Modifier.weight(1f), testTag = fieldTag,
                keyboardActions = KeyboardActions(onSearch = { onSearch() }), fieldModifier = fieldModifier,
                trailing = if (count == null) null else ({
                    Text(count, color = MaterialTheme.colorScheme.onSurfaceVariant, style = SenkoType.footnote, maxLines = 1,
                        modifier = Modifier.padding(start = SenkoSpace.s8, end = SenkoSpace.s12).then(if (countTag != null) Modifier.testTag(countTag) else Modifier))
                }))
            SenkoIconButton(Icons.Outlined.KeyboardArrowUp, previousLabel, onPrevious, selected = null, enabled = canStep,
                modifier = (if (previousTag != null) Modifier.testTag(previousTag) else Modifier).hand())
            SenkoIconButton(Icons.Outlined.KeyboardArrowDown, nextLabel, onNext, selected = null, enabled = canStep,
                modifier = (if (nextTag != null) Modifier.testTag(nextTag) else Modifier).hand())
            trailing()
        }
        if (below != null) below()
    }
}

/**
 * A ribbon control that opens a menu: its glyph (18 dp) and a ▾, at least 48 dp square (radius `md`). TalkBack reads
 * [contentDescription] as a drop-down list with [stateDescription] (expanded or collapsed, and On). [on] fills it ember
 * at `opacity.toneFill` with an ember glyph (one of its toggles is on). Disabled dims to `opacity.disabled`.
 */
@Composable
fun SenkoMenuToolButton(
    icon: ImageVector,
    contentDescription: String,
    stateDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    on: Boolean = false,
    enabled: Boolean = true,
) {
    val colors = MaterialTheme.colorScheme
    val active = on && enabled
    Row(
        modifier.heightIn(min = SenkoControl.hitArea).widthIn(min = SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md))
            .background(if (active) colors.primary.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
            .clickable(enabled = enabled, onClick = onClick).hand()
            .semantics(mergeDescendants = true) {
                this.contentDescription = contentDescription; role = Role.DropdownList; this.stateDescription = stateDescription
            }
            .padding(horizontal = SenkoSpace.s6).alpha(if (enabled) 1f else SenkoOpacity.disabled),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) {
        Icon(icon, null, tint = if (active) colors.primary else colors.onSurface, modifier = Modifier.size(SenkoIconSize.control))
        Icon(Icons.Outlined.ArrowDropDown, null, tint = if (active) colors.primary else colors.onSurfaceVariant, modifier = Modifier.size(SenkoIconSize.inline))
    }
}

/**
 * Ask Senko in an editor's chrome: the ember Senko mark (never sparkles). With a [label] it is a 48 dp capsule target
 * with the mark (18 dp) and the ink label beside it; without, a [SenkoIconButton] holding a 24 dp mark read as
 * [contentDescription]. [working] (the panel minimized while Senko works) turns a ring around the mark; [tint] is the
 * mark's colour (ember, or ink on a keyboard bar). Disabled dims to `opacity.disabled`. [promoted] (with a label) is
 * the media editors' header pill: an ember capsule at `opacity.toneFill` with the label in ember `labelLarge` medium, so
 * Senko's own action keeps its ember emphasis beside the ink header buttons.
 */
@Composable
fun SenkoAskButton(
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    label: String? = null,
    enabled: Boolean = true,
    working: Boolean = false,
    tint: Color = MaterialTheme.colorScheme.primary,
    promoted: Boolean = false,
) {
    val ember = MaterialTheme.colorScheme.primary
    if (label == null) {
        SenkoIconButton(contentDescription, onClick, selected = null, enabled = enabled, modifier = modifier.hand()) {
            com.usesenko.app.ui.editor.panel.AskSenkoWorkingRing(working, color = ember) { SenkoMark(SenkoIconSize.large, tint) }
        }
        return
    }
    Row(
        modifier.heightIn(min = SenkoControl.hitArea).clip(CircleShape)
            .then(if (promoted) Modifier.background(ember.copy(alpha = SenkoOpacity.toneFill)) else Modifier)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick).hand()
            .semantics(mergeDescendants = true) { this.contentDescription = contentDescription }
            .padding(horizontal = SenkoSpace.s12).alpha(if (enabled) 1f else SenkoOpacity.disabled),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
    ) {
        com.usesenko.app.ui.editor.panel.AskSenkoWorkingRing(working, ringSize = SenkoIconSize.control + SenkoSpace.s12, color = ember) {
            SenkoMark(SenkoIconSize.control, tint)
        }
        Text(label, color = if (promoted) ember else MaterialTheme.colorScheme.onSurface,
            style = if (promoted) MaterialTheme.typography.labelLarge.copy(fontWeight = FontWeight.Medium) else MaterialTheme.typography.labelLarge, maxLines = 1)
    }
}
