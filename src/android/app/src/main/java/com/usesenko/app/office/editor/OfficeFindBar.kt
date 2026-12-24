package com.usesenko.app.office.editor

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.layout.Box
import androidx.compose.material.icons.outlined.FilterList
import androidx.compose.material.icons.outlined.SpaceBar
import androidx.compose.material.icons.outlined.Star
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.testTagsAsResourceId
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoFindBar
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.DoneAll
import androidx.compose.material.icons.outlined.FindReplace
import androidx.compose.foundation.layout.Arrangement

private val Secondary: Color @Composable @ReadOnlyComposable get() = OfficeChrome.secondary

/**
 * Find and replace in the document (SPEC.md "Table editing" 8): a field,
 * "n of m", previous / next and Done, and behind the chevron a Replace field
 * with Replace and Replace All. Find ignores case and searches the page and
 * every table cell in document order; the model shows each match selected (a
 * match in a cell puts the live editor on that cell) and marks every match.
 * The field keeps the keyboard, so Return (the next match) and typing never
 * edit the document; Done hands the keyboard to the current match. Replace
 * changes the text through the model (one undo step each). iOS mirror:
 * OfficeFindBar in OfficeEditorView.swift.
 */
/** The replace row's least width for its field and both answers on one row. */
private val REPLACE_ONE_ROW = 480.dp

@OptIn(ExperimentalComposeUiApi::class)
@Composable
fun OfficeFindBar(model: OfficeEditorModel, focusRequest: Int = 0, onDone: () -> Unit) {
    var replacement by rememberSaveable { mutableStateOf("") }
    var replacing by rememberSaveable { mutableStateOf(false) }
    var choosing by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val query = model.findQuery
    val total = model.findTotal
    val current = model.findCurrent

    // On opening, and on each later request while it is open ([focusRequest] counts them): Ctrl+F refocuses the field.
    LaunchedEffect(focusRequest) { focus.requestFocus() }
    DisposableEffect(model) {
        model.showingFind = true
        onDispose { model.showingFind = false }
    }

    val enabled = total > 0
    SenkoFindBar(
        query, { model.findQuery = it.replace("\n", "") }, stringResource(R.string.office_find_placeholder), "office.find.field",
        count = if (query.isEmpty()) null else when {
            total == 0 -> stringResource(R.string.office_find_none)
            current == null -> pluralStringResource(R.plurals.office_find_total, total, total)
            else -> stringResource(R.string.office_find_count, current + 1, total)
        },
        canStep = enabled, previousLabel = stringResource(R.string.office_find_previous), nextLabel = stringResource(R.string.office_find_next),
        onPrevious = model::findPrevious, onNext = model::findNext,
        // Return steps to the next match; the field keeps the keyboard.
        onSearch = { model.findNext() }, fieldModifier = Modifier.focusRequester(focus),
        countTag = "office.find.count", previousTag = "office.find.previous", nextTag = "office.find.next",
        leading = {
            SenkoIconButton(if (replacing) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                stringResource(if (replacing) R.string.office_find_hide_replace else R.string.office_find_show_replace),
                { replacing = !replacing }, selected = null, modifier = Modifier.testTag("office.find.toggleReplace"))
            // Match Case, Whole Words and Wildcards: WordCraft's own search options.
            Box {
                val options = model.findOptions
                SenkoIconButton(Icons.Outlined.FilterList, stringResource(R.string.office_find_options), { choosing = true },
                    selected = if (options.isDefault) null else true, modifier = Modifier.testTag("office.find.options"))
                SenkoMenu(choosing, { choosing = false }, modifier = Modifier.semantics { testTagsAsResourceId = true }) {
                    SenkoMenuItem(stringResource(R.string.office_find_match_case), { model.changeFindOptions(options.copy(matchCase = !options.matchCase)) },
                        Modifier.testTag("office.find.matchCase"), icon = Icons.Outlined.TextFields, selected = options.matchCase)
                    SenkoMenuItem(stringResource(R.string.office_find_whole_words), { model.changeFindOptions(options.copy(wholeWord = !options.wholeWord)) },
                        Modifier.testTag("office.find.wholeWord"), icon = Icons.Outlined.SpaceBar, selected = options.wholeWord)
                    SenkoMenuItem(stringResource(R.string.office_find_wildcards), { model.changeFindOptions(options.copy(wildcards = !options.wildcards)) },
                        Modifier.testTag("office.find.wildcards"), icon = Icons.Outlined.Star, selected = options.wildcards)
                }
            }
        },
        below = if (!replacing) null else ({
            @Composable
            fun field(modifier: Modifier) = SenkoSearchField(replacement, { replacement = it.replace("\n", "") },
                stringResource(R.string.office_replace_placeholder), modifier, testTag = "office.find.replaceField", icon = Icons.Outlined.FindReplace,
                keyboardActions = KeyboardActions(onDone = { if (enabled) model.replaceCurrent(replacement) }), imeAction = ImeAction.Done)
            @Composable
            fun actions() {
                SenkoActionButton(stringResource(R.string.office_replace), Icons.Outlined.FindReplace, { model.replaceCurrent(replacement) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = enabled, singleLine = true,
                    modifier = Modifier.testTag("office.find.replace"))
                SenkoActionButton(stringResource(R.string.office_replace_all), Icons.Outlined.DoneAll, { model.replaceAll(replacement) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, enabled = enabled, singleLine = true,
                    modifier = Modifier.testTag("office.find.replaceAll"))
            }
            // Wide: the field and both answers on one row. A phone: the answers go on a row of their own under the field,
            // at its end, so the field keeps the width and the labels are never cut.
            BoxWithConstraints(Modifier.fillMaxWidth().padding(start = SenkoControl.hitArea, top = SenkoSpace.s4)) {
                if (maxWidth >= REPLACE_ONE_ROW) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                        field(Modifier.weight(1f))
                        actions()
                    }
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s4)) {
                        field(Modifier.fillMaxWidth())
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s4, Alignment.End),
                            verticalAlignment = Alignment.CenterVertically) { actions() }
                    }
                }
            }
        }),
    ) {
        SenkoActionButton(stringResource(R.string.office_done), Icons.Outlined.Check, { model.closeFind(); onDone() },
            kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact, singleLine = true, modifier = Modifier.testTag("office.find.done"))
    }
}

