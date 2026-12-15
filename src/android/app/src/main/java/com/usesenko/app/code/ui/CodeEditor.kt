package com.usesenko.app.code.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.focusable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.gestures.rememberScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import kotlinx.coroutines.flow.collectLatest
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalTextToolbar
import androidx.compose.ui.platform.TextToolbar
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.semantics.textSelectionRange
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeEditorCommand
import com.usesenko.app.code.core.CodeLineCache
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.core.CodeSyntaxPalette
import com.usesenko.app.ui.terminal.JetBrainsMonoFontFamily
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import androidx.compose.ui.input.pointer.PointerEventType
import androidx.compose.ui.input.pointer.PointerType

/**
 * The code editor: the visible lines of [state]'s buffer drawn on a [Canvas] (one [AnnotatedString] per line from the
 * engine's spans and the syntax palette, laid out by a [TextMeasurer] and kept per line until it changes), a sticky
 * gutter, the current line, selections and carets. Typing reaches it through [CodeTextInputElement] (IME) and goes to
 * [onCommand]; a tap places the caret, a double tap or long press selects a word, and the selection's handles and the
 * system [TextToolbar] (Cut, Copy, Paste, Select all) work as in a text field. iOS twin: Code/UI/CodeTextView.swift.
 */
@Composable
fun CodeEditor(state: CodeEditorState, onCommand: (CodeEditorCommand) -> Unit, modifier: Modifier = Modifier) {
    val context = LocalContext.current
    val density = LocalDensity.current
    val palette = remember(context) { CodeSyntaxPalette.shared(context) }
    val dark = MaterialTheme.colorScheme.background.luminance() < 0.5f
    val ember = MaterialTheme.colorScheme.primary
    val measurer = rememberTextMeasurer(cacheSize = 0)
    val numbers = rememberTextMeasurer(cacheSize = 128)
    // The size on screen: 14 at the font scale, times the saved pinch zoom, kept within 12..28 (CodeEditorFont).
    val savedZoom = remember(context) { CodeEditorFont.savedZoom(context) }
    val zoom = state.fontZoom.takeUnless { it.isNaN() } ?: savedZoom
    val fontSize = CodeEditorFont.size(density.fontScale, zoom)
    // Code is laid out left to right whatever the interface direction or the line's first letter (an Arabic comment
    // first on a line, or a line of only brackets in an Arabic interface).
    val style = remember(fontSize, density) {
        TextStyle(fontFamily = JetBrainsMonoFontFamily, fontSize = with(density) { fontSize.dp.toSp() }, textDirection = TextDirection.Ltr,
            textAlign = TextAlign.Left)
    }
    val gutterStyle = remember(style) { style.copy(fontSize = with(density) { (fontSize * 12f / 14f).dp.toSp() }) }
    // One localized phrase ("… line too long"), set off from the cut text by two spaces.
    val marker = "  " + stringResource(R.string.code_editor_line_too_long)
    val lineHeight = with(density) { (fontSize * 1.5f).dp.toPx() }
    val charWidth = remember(measurer, style) { measurer.measure("0", style).size.width.toFloat() }
    val gutterPad = with(density) { 10.dp.toPx() }
    val gap = with(density) { 12.dp.toPx() }
    val caretWidth = with(density) { 2.dp.toPx() }
    val handleRadius = with(density) { 7.dp.toPx() }
    SideEffect {
        val restyle = state.measurer !== measurer || state.dark != dark || state.palette !== palette || state.style != style
        state.ember = ember
        // A new size keeps the first visible line where it was; the composition stays (drawn larger, still not sent).
        if (state.lineHeight > 0f && state.lineHeight != lineHeight) state.scrollY = state.scrollY / state.lineHeight * lineHeight
        state.fontSize = fontSize
        if (state.fontZoom.isNaN()) state.fontZoom = savedZoom
        state.measurer = measurer
        state.style = style
        state.palette = palette
        state.dark = dark
        state.lineHeight = lineHeight
        state.charWidth = charWidth
        state.longLineMarker = marker
        if (restyle) state.layouts.clear()
    }
    val toolbar = LocalTextToolbar.current
    // Typing closes the menu; highlights of lines after an edit can change, so what is visible is fetched again once
    // typing pauses. A new buffer is no edit: nothing is fetched again after a tab opens or switches.
    // Watched outside composition, so an edit doesn't recompose the editor.
    LaunchedEffect(state) {
        snapshotFlow { state.editVersion }.collectLatest { edits ->
            if (edits == 0) return@collectLatest
            toolbar.hide()
            delay(150)
            state.refreshVisibleStyles()
        }
    }
    // After each frame: the pages around the screen are read, and lines the engine's parse hasn't reached yet are asked
    // for again, one parse slice a frame, until styled (a large file's first parse never holds up a keystroke).
    // Watched outside composition: a scroll or a redraw restarts it without recomposing the editor.
    LaunchedEffect(state) {
        snapshotFlow { state.version to state.visibleLines }.collectLatest {
            while (true) {
                withFrameNanos { }
                val cache = state.cache ?: return@collectLatest
                val lines = state.visibleLines
                cache.prefetch(lines)
                if (!cache.hasUnstyled(lines)) return@collectLatest
                if (cache.refresh(lines, CodeLineCache.PUMP_BUDGET_MS, dropOthers = false)) { state.redraw(); return@collectLatest }
            }
        }
    }
    val focus = remember { FocusRequester() }
    SideEffect { state.requestFocus = { runCatching { focus.requestFocus() } } }
    // Edit on a Senko card, from another tab: the editor takes the keyboard once it is on screen.
    LaunchedEffect(state) {
        snapshotFlow { state.version }.collect {
            if (!state.focusWhenShown) return@collect
            state.focusWhenShown = false
            withFrameNanos { }
            runCatching { focus.requestFocus() }
            state.showKeyboard()
        }
    }
    var coordinates by remember { mutableStateOf<LayoutCoordinates?>(null) }
    val vertical = rememberScrollableState { delta -> -state.scrollByY(-delta) }
    val horizontal = rememberScrollableState { delta -> -state.scrollByX(-delta) }
    val actions = remember(state, context, toolbar) { CodeEditorActions(state, context, toolbar) }
    SideEffect {
        actions.onCommand = onCommand
        actions.coordinates = { coordinates }
        state.actions = actions
    }
    val previousLine = stringResource(R.string.code_editor_previous_line)
    val nextLine = stringResource(R.string.code_editor_next_line)

    Canvas(
        modifier
            .fillMaxSize()
            .onSizeChanged { state.viewport = it }
            .onGloballyPositioned { coordinates = it }
            .clipToBounds()
            .testTag("code.editor.text")
            // TalkBack: the file's name, the caret's line as the text (with the caret in it), and Previous line / Next
            // line to move by line. The IME and braille keyboards read the document through the input connection's
            // extracted text (CodeInputConnection.getExtractedText).
            .semantics {
                // Read here, not in the composable: a keystroke updates the semantics, it doesn't recompose the editor.
                state.version
                val current = state.currentLineText()
                contentDescription = state.label
                text = AnnotatedString(current)
                textSelectionRange = TextRange(state.selections.first().head.col.coerceIn(0, current.length))
                customActions = listOf(CustomAccessibilityAction(previousLine) { state.moveLine(forward = false) },
                    CustomAccessibilityAction(nextLine) { state.moveLine(forward = true) })
            }
            .then(CodeTextInputElement(state, onCommand))
            .focusRequester(focus)
            .focusable()
            .scrollable(vertical, Orientation.Vertical)
            .scrollable(horizontal, Orientation.Horizontal)
            .pointerInput(state) {
                // Two fingers pinch the font size (12 to 28), saved on this device when they lift; they don't scroll.
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false)
                    var start = Float.NaN
                    var scale = 1f
                    do {
                        val event = awaitPointerEvent()
                        if (event.changes.count { it.pressed } >= 2) {
                            if (start.isNaN()) start = state.fontSize
                            scale *= event.calculateZoom()
                            state.fontZoom = CodeEditorFont.zoom(start * scale, density.fontScale)
                            event.changes.forEach { it.consume() }
                        }
                    } while (event.changes.any { it.pressed })
                    if (!start.isNaN()) CodeEditorFont.save(context, state.fontZoom)
                }
            }
            .pointerInput(state) {
                // A mouse or trackpad pointer resting 500 ms on the text shows the Info card there; moving on closes it.
                coroutineScope {
                    var rest: kotlinx.coroutines.Job? = null
                    var last: com.usesenko.app.code.core.CodePos? = null
                    awaitPointerEventScope {
                        while (true) {
                            val event = awaitPointerEvent()
                            val change = event.changes.firstOrNull() ?: continue
                            if (change.type != PointerType.Mouse) continue
                            when (event.type) {
                                PointerEventType.Move -> if (!change.pressed) {
                                    val pos = state.positionAt(change.position)
                                    if (pos == last) continue
                                    last = pos
                                    rest?.cancel()
                                    state.onPointerRest(pos, false)
                                    rest = launch {
                                        delay(500)
                                        state.onPointerRest(pos, true)
                                    }
                                }
                                PointerEventType.Exit, PointerEventType.Press -> {
                                    last = null
                                    rest?.cancel()
                                    state.onPointerRest(null, false)
                                }
                                else -> Unit
                            }
                        }
                    }
                }
            }
            .pointerInput(state) {
                detectTapGestures(
                    onTap = { point ->
                        focus.requestFocus()
                        state.showKeyboard()
                        toolbar.hide()
                        actions.commitComposing()
                        state.select(listOf(CodeSel.caret(state.positionAt(point))))
                    },
                    onDoubleTap = { point ->
                        focus.requestFocus()
                        actions.commitComposing()
                        state.selectWord(state.positionAt(point))
                        actions.showMenu()
                    },
                    onLongPress = { point ->
                        focus.requestFocus()
                        actions.commitComposing()
                        state.selectWord(state.positionAt(point))
                        actions.showMenu()
                    },
                )
            }
            .pointerInput(state) {
                // A selection handle follows the finger; the menu comes back when it is let go.
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false)
                    val reach = handleRadius * 3
                    val handle = state.handles.indexOfFirst { (it - down.position).getDistance() <= reach }
                    if (handle < 0) return@awaitEachGesture
                    down.consume()
                    toolbar.hide()
                    drag(down.id) { change ->
                        change.consume()
                        val pos = state.positionAt(change.position - Offset(0f, lineHeight))
                        val sel = state.selections.first()
                        val other = if (handle == 0) sel.end else sel.start
                        state.select(listOf(CodeSel(other, pos)))
                    }
                    actions.showMenu()
                }
            },
    ) {
        drawEditor(state, numbers, gutterStyle, gutterPad, gap, caretWidth, handleRadius)
    }
}
