package com.usesenko.app.decks

import com.usesenko.app.ui.components.SenkoNavigationBar
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.MoreHoriz
import com.usesenko.app.office.editor.MENU_MIN_WIDTH
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoCloseButton
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoSpinner
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

import android.graphics.Typeface
import android.text.*
import android.text.style.*
import android.view.inputmethod.BaseInputConnection
import android.widget.EditText
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.usesenko.app.R
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.decks.office.SlidesKeyboardBarItems
import com.usesenko.app.decks.office.rememberSlideCatalogWords
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.withLock
import org.json.JSONObject
import com.usesenko.app.ui.components.SenkoMenuItem

/** How long a save in the text editor's flush waits for a busy model before the sequence counts as failed. */
private const val SAVE_WAIT_MS = 20_000L

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DeckTextEditor(model: DeckModel) {
    val words = rememberSlideCatalogWords()
    var previousDraft by remember { mutableStateOf(model.textDraft.optString("text")) }
    var lastSubmitted by remember { mutableStateOf("") }
    // The draft revision the last send went out from: only a newer answer is that send's (an earlier send's answer can land
    // after a later send went out, and must not put its older text in the view).
    var lastSubmittedBase by remember { mutableLongStateOf(-1L) }
    var text by remember { mutableStateOf(model.textDraft.optString("text")) }
    var start by remember { mutableIntStateOf(0) }; var length by remember { mutableIntStateOf(0) }
    var composing by remember { mutableStateOf(false) }; var finishing by remember { mutableStateOf(false) }
    // The view's formats pending at the caret, as of its last publish (the view keeps them as plain view state).
    var pendingTyping by remember { mutableStateOf<SlidesKeyboardBarItems.Typing?>(null) }
    var choosing by remember { mutableStateOf(false) }
    var pendingControl by remember { mutableStateOf<JSONObject?>(null) }; var openedControl by remember { mutableStateOf<JSONObject?>(null) }
    // Which engine selection an answer may put in the view: only the latest send's answer, while the caret is where it was sent.
    val selections = remember { SlidesKeyboardBarItems.EngineSelection() }
    // Bumped when the editor takes the engine's selection, so the text view applies it.
    var selectionRequest by remember { mutableIntStateOf(0) }
    // Bumped when a failed save sequence needs the view rebuilt from the engine's runs.
    var rebuild by remember { mutableIntStateOf(0) }
    // B/I/U/S as the text view shows them at its selection (no engine call); null for empty text.
    var local by remember { mutableStateOf<SlidesKeyboardBarItems.Local?>(null) }
    // A format's save is going out: a second tap, or Ctrl+B, in the same turn is ignored (one save per tap).
    var formatting by remember { mutableStateOf(false) }
    // Done, Close or a More control is flushing before it goes on.
    var leaving by remember { mutableStateOf(false) }
    var field by remember { mutableStateOf<DeckEditText?>(null) }
    val scope = rememberCoroutineScope()
    // One save sequence at a time: typing, the formats pending at the caret, a format, the paragraph sync, Done, Close and
    // More all save through [flush] under this lock, so none races another or sends the text without its pending formats.
    val saving = remember { kotlinx.coroutines.sync.Mutex() }
    /**
     * Saves [body] (the editor's text unless a flush saves the snapshot its format range belongs to) with [selection] and
     * [format]; records what was sent (the draft it was based on and the selection) only when the save really went out.
     */
    fun send(format: String? = null, on: Boolean? = null, selection: Pair<Int,Int> = start to length, body: String = text): Boolean {
        val base = model.textDraft.optLong("revision")
        if(!model.saveText(body,selection.first,selection.second,format,on)) return false
        lastSubmitted = body; lastSubmittedBase = base; selections.sent(base,selection)
        return true
    }
    suspend fun idle() = snapshotFlow { model.busy }.first { !it }
    /** Waits (bounded) for the model, sends, and waits for the answer: true when the save went out and the engine took it. */
    suspend fun save(format: String? = null, on: Boolean? = null, selection: Pair<Int,Int> = start to length, body: String = text): Boolean {
        if(kotlinx.coroutines.withTimeoutOrNull(SAVE_WAIT_MS) { idle() } == null) return false
        val before = model.textDraft.optLong("revision")
        if(!send(format,on,selection,body)) return false
        if(kotlinx.coroutines.withTimeoutOrNull(SAVE_WAIT_MS) { idle() } == null) return false
        return model.error == null && model.textDraft.optLong("revision") > before
    }
    /**
     * A save sequence for [typing] (typed in [body]) failed: the pending formats go. Where the view still shows [body], they
     * come off the typed characters; the rest of the view keeps its styling, and it is rebuilt from the engine's runs once the
     * engine has the view's text, so it never shows formats the engine lacks yet never drops styling the engine has.
     */
    fun failed(typing: SlidesKeyboardBarItems.Typing, body: String): Boolean {
        field?.let { view -> view.typing = null; if(view.text.toString() == body) view.drop(typing); view.publish() }
        rebuild++
        return false
    }
    /**
     * The one flush (Task 13 ruling). With formats pending at the caret ([pending], else the view's own) over typed text: the
     * text and the first format over the typed range in one save, each other format in one more save, then the selection
     * back to the caret (no format: no undo step). So a word typed with N pending formats is N undo steps; the engine has no
     * batch call. The format saves send the text the range was taken from ([snapshot] for a range handed over earlier, else
     * the text when the flush starts), so the format lands on the characters typed under it; edits made since go in the last
     * save, with the caret. With none pending: the text, when the engine lacks it, or with [selection] the caret, when the
     * engine has another. A failure (an error, or the model busy past [SAVE_WAIT_MS]) drops the pending formats ([failed]).
     * Call it holding [saving].
     */
    suspend fun flushLocked(pending: SlidesKeyboardBarItems.Typing? = null, snapshot: String? = null, selection: Boolean = false): Boolean {
        val typing = (pending ?: field?.typing)?.takeIf { it.typed && it.styles.isNotEmpty() }
        if(typing == null) {
            val current = model.textDraft.optJSONArray("nativeSelection")?.let { it.optInt(0) to it.optInt(1) }
            if(text == model.textDraft.optString("text") && (!selection || current == start to length)) return true
            return save()
        }
        val body = if(pending != null) snapshot ?: text else text
        val region = typing.anchor to typing.end - typing.anchor
        for((command,on) in typing.styles) if(!save(command,on,region,body)) return failed(typing,body)
        if(!save()) return failed(typing,body)
        // The view's own pending formats keep going for what is typed next at the same caret (from where this flush ended).
        if(pending == null) field?.let { view -> view.typing = view.typing?.let { SlidesKeyboardBarItems.Typing(typing.end,maxOf(it.end,typing.end),it.styles) }; view.publish() }
        return true
    }
    suspend fun flush(pending: SlidesKeyboardBarItems.Typing? = null, snapshot: String? = null, selection: Boolean = false) =
        kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { saving.withLock { flushLocked(pending,snapshot,selection) } }

    LaunchedEffect(model.textDraft.optLong("revision")) {
        if(SlidesKeyboardBarItems.adoptsDraft(text,lastSubmitted,lastSubmittedBase,previousDraft,model.textDraft.optLong("revision")))
            text = model.textDraft.optString("text")
        previousDraft = model.textDraft.optString("text")
        val selection = model.textDraft.optJSONArray("nativeSelection")
        // The engine answers with the selection its save was sent with: taken only for the latest send's answer while the
        // caret is still there; a caret moved since keeps its place. With nothing in flight, a newer selection is taken.
        if(selection != null) selections.take(model.textDraft.optLong("revision"),selection.optInt(0) to selection.optInt(1),start to length)?.let { (a,b) ->
            start = a; length = b; selectionRequest++
        }
    }
    // Typing saves after a pause, through the flush (with the formats pending at the caret). A busy model is waited for, not
    // skipped; when a sequence fails (its pending formats then dropped), the text alone is saved once the model frees.
    // Formats pending over typed text still need their saves when the engine already has the text (a flush that ended
    // while more was typed under the pending formats sends the text, not those formats).
    // Keyed on the view's pending formats too, so a pending-over-typed state that arises with no text change (a flush that
    // ended with more typed under its formats) still gets its pause.
    LaunchedEffect(text,composing,pendingTyping) {
        fun saved() = SlidesKeyboardBarItems.typingSaved(text,model.textDraft.optString("text"),field?.typing)
        if(composing || saved()) return@LaunchedEffect
        kotlinx.coroutines.delay(800)
        if(composing || saved()) return@LaunchedEffect
        scope.launch { if(!flush()) { idle(); flush() } }
    }
    // Bullets and Numbering are not in the view's text: when the caret crosses into another paragraph, the engine gets the
    // selection (a save with the same text: no undo step), so format.state has that paragraph's lists. It goes through the
    // flush, which waits for a busy model; nothing is sent when the engine already has the text and this selection.
    LaunchedEffect(SlidesKeyboardBarItems.paragraphs(text,start,length),composing) {
        if(composing) return@LaunchedEffect
        kotlinx.coroutines.delay(300)
        idle()
        if(composing || !model.textEditing) return@LaunchedEffect
        scope.launch { flush(selection = true) }
    }
    LaunchedEffect(model.busy,finishing,pendingControl) {
        if(!model.busy && model.error == null) {
            if(finishing) { model.command("text.exit"); model.textEditing = false }
            if(pendingControl != null) { openedControl = pendingControl; pendingControl = null }
        }
    }
    val shown = SlidesKeyboardBarItems.shown(model.selectionFormat,local)
    // The bar's buttons and Ctrl+B/I/U: explicit On/Off, the opposite of what the view shows now (a mixed range, shown Off,
    // turns all On), one save at a time, not while busy or composing. At a caret, B/I/U/S wait for the text typed there next;
    // text already typed under earlier pending formats is flushed with exactly those. A save's `formatting` lasts until the
    // view has taken in its answer, so a fast second tap reads the new state.
    val format: (String) -> Unit = { id ->
        val view = field
        if(!formatting && !model.busy && !composing) {
            val on = SlidesKeyboardBarItems.turnsOn(id,SlidesKeyboardBarItems.shown(model.selectionFormat,view?.styles() ?: local))
            if(length == 0 && id in SlidesKeyboardBarItems.TYPING_COMMANDS && view != null) {
                val typed = view.typing?.takeIf { it.typed && it.end == start && it.styles.isNotEmpty() }
                if(typed != null) {
                    view.typing = SlidesKeyboardBarItems.Typing(typed.end,typed.end,typed.styles).with(id,on); view.publish()
                    val snapshot = view.text.toString()
                    scope.launch { flush(typed,snapshot) }
                } else view.pend(id,on,start)
            } else {
                formatting = true
                scope.launch {
                    val sent = kotlinx.coroutines.withContext(kotlinx.coroutines.NonCancellable) { saving.withLock { flushLocked() && save(id,on) } }
                    if(sent) { var frames = 0; while(field?.version != model.textDraft.optLong("revision") && frames++ < 120) withFrameNanos { } }
                    formatting = false
                }
            }
        }
    }
    val saveFailed = androidx.compose.ui.res.stringResource(com.usesenko.app.R.string.deck_error_lead)
    /**
     * Flushes, then runs [then] (Done, Close, a More control) once everything typed is saved. One at a time: taps while it
     * runs are ignored, and the editor shows Saving… meanwhile. A failed flush shows the error and stays, except when
     * [leave] (Close, back): the text alone is tried once more, and the editor closes either way, never trapping the user.
     */
    fun flushThen(leave: Boolean = false, then: () -> Unit) {
        if(leaving || composing) return
        leaving = true
        scope.launch {
            try {
                var flushed = flush()
                if(!flushed && leave) flushed = flush()
                if(flushed) then()
                else {
                    if(model.error == null) model.error = saveFailed
                    if(leave) { model.command("text.exit"); model.textEditing = false }
                }
            } finally { leaving = false }
        }
    }
    val close = { flushThen(leave = true) { finishing = true } }

    DeckDialog(onDismissRequest = close,properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize()) {
            // style: exception (System alerts, menus and lists: the text editor's own bar, not the presentation's)
            Scaffold(topBar = { SenkoNavigationBar(title = { Text(stringResource(R.string.deck_text_title)) },navigationIcon = {
                SenkoCloseButton(close,Modifier.padding(start = SenkoSpace.s4),enabled = !model.busy && !composing && !leaving,description = stringResource(R.string.office_close))
            },actions = {
                SenkoActionButton(stringResource(R.string.office_done),Icons.Outlined.Check,{ flushThen { finishing = true } },SenkoActionKind.Primary,SenkoActionSize.Compact,
                    enabled = !model.busy && !composing && !leaving,modifier = Modifier.padding(end = SenkoSpace.s8))
            }) }) { padding ->
                Column(Modifier.fillMaxSize().padding(padding).imePadding()) {
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = SenkoSpace.s12)) {
                        Box {
                            SenkoActionButton(stringResource(R.string.office_more),Icons.Outlined.MoreHoriz,{ choosing = true },SenkoActionKind.Secondary,SenkoActionSize.Compact,
                                enabled = !model.busy && !composing)
                            SenkoMenu(choosing,{ choosing = false },SlidesPopupTags,minWidth = MENU_MIN_WIDTH) { model.catalog.optJSONArray("controls").objects().filter { it.optString("group") == "Text" }.forEach { control ->
                                SenkoMenuItem(
                                    words.word(control.optString("label")),
                                    onClick = { choosing = false; flushThen { pendingControl = control } },
                                )
                            } }
                        }
                    }
                    NativeDeckText(text,model.textDraft,start,length,selectionRequest,rebuild,Modifier.weight(1f).fillMaxWidth().padding(SenkoSpace.s12),onView = { field = it }) { value,a,b,marked,styles ->
                        text = value; start = a; length = b; composing = marked; local = styles; pendingTyping = field?.typing
                    }
                    model.error?.let { Text(slidesMessage(it),Modifier.padding(SenkoSpace.s12),color = MaterialTheme.colorScheme.error,style = SenkoType.body) }
                    // Done, Close or More waiting for its flush (it may wait on a busy model).
                    if(leaving) Row(Modifier.padding(horizontal = SenkoSpace.s12).testTag("slides.textedit.saving"),verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                        SenkoSpinner(SenkoControl.Spinner.small)
                        Text(androidx.compose.ui.res.stringResource(com.usesenko.app.R.string.deck_saving),style = MaterialTheme.typography.bodySmall)
                    }
                    Text(stringResource(R.string.deck_text_hint),Modifier.padding(SenkoSpace.s12),style = MaterialTheme.typography.bodySmall)
                    // The keyboard bar sits on the keyboard (this column has imePadding); none with a hardware keyboard (ruling 13).
                    val hardwareKeyboard = com.usesenko.app.office.editor.rememberHardwareKeyboard()
                    if(!hardwareKeyboard) {
                        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                        com.usesenko.app.decks.office.SlidesKeyboardBar(shown,enabled = !model.busy && !composing && !formatting,onFormat = format,onHide = {
                            field?.let { view ->
                                (view.context.getSystemService(android.content.Context.INPUT_METHOD_SERVICE) as android.view.inputmethod.InputMethodManager)
                                    .hideSoftInputFromWindow(view.windowToken,0)
                            }
                        })
                    }
                    SideEffect { field?.onFormat = format; field?.onLeave = { typing,snapshot -> scope.launch { flush(typing,snapshot) } } }
                }
            }
        }
    }
    openedControl?.let { control -> DeckControlForm(model,control) { openedControl = null; model.refreshText() } }
}
// Hosted in a plain ComponentActivity (no AppCompat theme), so AppCompatEditText would add nothing.
@android.annotation.SuppressLint("AppCompatCustomView")
private class DeckEditText(context: android.content.Context): EditText(context) {
    var selectionChanged: (() -> Unit)? = null
    /** The keyboard bar's save-with-format, for Ctrl+B / Ctrl+I / Ctrl+U typed here. */
    var onFormat: ((String) -> Unit)? = null
    var updating = false
    var version = -1L
    /** The runs (as JSON) the text was built from; null while it shows text the runs don't match. */
    var runs: String? = null
    /** The editor's last selection request this view applied. */
    var selectionRequest = 0
    /** The editor's last rebuild request (after a failed save sequence) this view applied. */
    var rebuildRequest = 0
    /** Hands the text, selection, composing state and styles to the editor. */
    var publish: () -> Unit = {}
    /** B/I/U/S chosen at the caret for the text typed there next (iOS: typingAttributes); null when none are pending. */
    var typing: SlidesKeyboardBarItems.Typing? = null
    /** An edit is running (between the text watcher's before and after): its own caret moves don't end [typing]. */
    private var editing = false
    /** The range the running edit typed into [typing], styled once the edit is done. */
    private var typed: IntRange? = null
    /** Pending formats over typed text that the running edit ended, handed to [onLeave] once the edit is done. */
    private var left: SlidesKeyboardBarItems.Typing? = null
    /**
     * Pending formats over typed text are ending (the caret moved away, or an edit elsewhere): the editor flushes them, so
     * the engine gets the formats the view already shows.
     */
    var onLeave: ((SlidesKeyboardBarItems.Typing,String) -> Unit)? = null
    init {
        addTextChangedListener(object: TextWatcher {
            override fun beforeTextChanged(s: CharSequence?,start: Int,count: Int,after: Int) { editing = true }
            override fun onTextChanged(s: CharSequence?,start: Int,before: Int,count: Int) {
                if(updating) return
                val current = typing
                val grown = current?.edited(start,before,count)
                typed = if(grown != null && count > 0) start until start + count else null
                // An edit elsewhere ends the pending formats; what was typed under them (where the edit left it) is flushed.
                if(current != null && grown == null && current.typed && current.styles.isNotEmpty()) left = current.shifted(start,before,count)
                typing = grown
            }
            override fun afterTextChanged(s: Editable?) {
                editing = false
                val range = typed; typed = null
                val pending = typing
                if(s != null && range != null && pending != null) style(s,range.first,range.last + 1,pending.styles)
                left?.let { left = null; onLeave?.invoke(it,getText().toString()) }
                changed()
            }
        })
    }
    /** The selection or text changed: a caret moved away from the typed end flushes and ends the pending formats; then publish. */
    fun changed() {
        if(updating) return
        if(!editing) typing?.let {
            if(selectionStart != selectionEnd || selectionStart != it.end) {
                typing = null
                if(it.typed && it.styles.isNotEmpty()) onLeave?.invoke(it,getText().toString())
            }
        }
        publish()
    }
    /** The pending formats that turned On come off the characters typed under [typing] (their save sequence failed). */
    fun drop(typing: SlidesKeyboardBarItems.Typing) {
        val content = text ?: return
        val a = typing.anchor.coerceIn(0,content.length); val b = typing.end.coerceIn(a,content.length)
        if(b > a) style(content,a,b,typing.styles.filterValues { it }.mapValues { false })
    }
    /** A tap at the [caret] (or Ctrl+B/I/U): [command] turns [on] for the text typed there next. */
    fun pend(command: String, on: Boolean, caret: Int) {
        typing = (typing?.takeIf { it.end == caret } ?: SlidesKeyboardBarItems.Typing(caret,caret,emptyMap())).with(command,on)
        publish()
    }
    override fun onSelectionChanged(selStart: Int, selEnd: Int) { super.onSelectionChanged(selStart,selEnd); if(!updating) selectionChanged?.invoke() }
    override fun onKeyShortcut(keyCode: Int, event: android.view.KeyEvent): Boolean {
        val format = when (keyCode) {
            android.view.KeyEvent.KEYCODE_B -> "format.bold"
            android.view.KeyEvent.KEYCODE_I -> "format.italic"
            android.view.KeyEvent.KEYCODE_U -> "format.underline"
            else -> null
        }
        if (format != null && event.isCtrlPressed && !event.isShiftPressed && !event.isAltPressed && onFormat != null) {
            // A held key's repeats are swallowed: one press, one format.
            if (event.repeatCount == 0) onFormat?.invoke(format)
            return true
        }
        return super.onKeyShortcut(keyCode, event)
    }
    /** B/I/U/S at the selection, from this view's own spans (the IME's composing spans aside) and the pending [typing]. */
    fun styles(): SlidesKeyboardBarItems.Local? {
        val a = minOf(selectionStart,selectionEnd).coerceAtLeast(0); val b = maxOf(selectionStart,selectionEnd).coerceAtLeast(a)
        return SlidesKeyboardBarItems.typing(spanStyles(),typing,a,b - a)
    }
    private fun spanStyles(): SlidesKeyboardBarItems.Local? {
        val content = text ?: return null
        val spans = content.getSpans(0,content.length,CharacterStyle::class.java).filter { content.getSpanFlags(it) and Spanned.SPAN_COMPOSING == 0 }.flatMap { span ->
            val a = content.getSpanStart(span); val b = content.getSpanEnd(span)
            when (span) {
                is StyleSpan -> listOfNotNull(
                    SlidesKeyboardBarItems.Span(SlidesKeyboardBarItems.Style.BOLD,a,b).takeIf { span.style and Typeface.BOLD != 0 },
                    SlidesKeyboardBarItems.Span(SlidesKeyboardBarItems.Style.ITALIC,a,b).takeIf { span.style and Typeface.ITALIC != 0 })
                is UnderlineSpan -> listOf(SlidesKeyboardBarItems.Span(SlidesKeyboardBarItems.Style.UNDERLINE,a,b))
                is StrikethroughSpan -> listOf(SlidesKeyboardBarItems.Span(SlidesKeyboardBarItems.Style.STRIKE,a,b))
                else -> emptyList()
            }
        }
        val a = minOf(selectionStart,selectionEnd).coerceAtLeast(0); val b = maxOf(selectionStart,selectionEnd).coerceAtLeast(a)
        return SlidesKeyboardBarItems.local(content.length,spans,a,b - a)
    }
    /** Gives [a, b) each pending format: On adds its span, Off cuts the range out of the spans that have it. */
    private fun style(text: Editable, a: Int, b: Int, styles: Map<String,Boolean>) {
        for((command,on) in styles) {
            val bit = when(command) { "format.bold" -> Typeface.BOLD; "format.italic" -> Typeface.ITALIC; else -> 0 }
            fun has(span: Any) = when(command) {
                "format.underline" -> span is UnderlineSpan
                "format.strikethrough" -> span is StrikethroughSpan
                else -> span is StyleSpan && span.style and bit != 0
            }
            fun copy(span: Any): Any = when(span) { is StyleSpan -> StyleSpan(span.style); is UnderlineSpan -> UnderlineSpan(); else -> StrikethroughSpan() }
            text.getSpans(a,b,CharacterStyle::class.java).filter { has(it) && text.getSpanFlags(it) and Spanned.SPAN_COMPOSING == 0 && text.getSpanStart(it) < b && text.getSpanEnd(it) > a }.forEach { span ->
                val s = text.getSpanStart(span); val e = text.getSpanEnd(span); val flags = text.getSpanFlags(span)
                text.removeSpan(span)
                if(s < a) text.setSpan(copy(span),s,a,flags)
                if(e > b) text.setSpan(copy(span),b,e,flags)
                // Bold-italic keeps its other half over the cut.
                if(span is StyleSpan && span.style and bit.inv() != 0) text.setSpan(StyleSpan(span.style and bit.inv()),maxOf(s,a),minOf(e,b),flags)
            }
            if(!on) continue
            // One span per run of typing: text typed at a span's (inclusive) end is already in it; otherwise a matching span
            // ending where the typing starts is stretched rather than a new span added per character.
            val spans = text.getSpans(a,b,CharacterStyle::class.java).filter { has(it) && text.getSpanFlags(it) and Spanned.SPAN_COMPOSING == 0 }
            if(spans.any { text.getSpanStart(it) <= a && text.getSpanEnd(it) >= b }) continue
            val same = text.getSpans(maxOf(0,a - 1),a,CharacterStyle::class.java).firstOrNull {
                has(it) && text.getSpanFlags(it) and Spanned.SPAN_COMPOSING == 0 && text.getSpanEnd(it) == a && (it !is StyleSpan || it.style == bit)
            }
            if(same != null) { val s = text.getSpanStart(same); val flags = text.getSpanFlags(same); text.removeSpan(same); text.setSpan(same,s,b,flags) }
            else text.setSpan(when(command) { "format.underline" -> UnderlineSpan(); "format.strikethrough" -> StrikethroughSpan(); else -> StyleSpan(bit) },a,b,Spanned.SPAN_EXCLUSIVE_INCLUSIVE)
        }
    }
}
@Composable
private fun NativeDeckText(text: String, draft: JSONObject, start: Int, length: Int, selectionRequest: Int, rebuild: Int, modifier: Modifier, onView: (DeckEditText) -> Unit, change: (String,Int,Int,Boolean,SlidesKeyboardBarItems.Local?) -> Unit) {
    val callback by rememberUpdatedState(change)
    AndroidView(modifier = modifier.testTag("slides.keyboard.field"),factory = { context ->
        DeckEditText(context).apply {
            id = com.usesenko.app.R.id.deck_slide_text
            contentDescription = context.getString(R.string.deck_text_field)
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_MULTI_LINE or android.text.InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
            gravity = android.view.Gravity.TOP or android.view.Gravity.START
            setTextSize(18f)
            publish = { if(!updating) { val a = selectionStart.coerceAtLeast(0); val b = selectionEnd.coerceAtLeast(a); callback(getText().toString(),a,b-a,BaseInputConnection.getComposingSpanStart(getText()) >= 0,styles()) } }
            selectionChanged = { changed() }
        }.also(onView)
    },update = { view ->
        if(BaseInputConnection.getComposingSpanStart(view.text) < 0) {
            val revision = draft.optLong("revision")
            val runs = draft.optJSONArray("runs")?.toString().orEmpty()
            var changed = false
            fun select() {
                val a = start.coerceIn(0,view.length()); val b = (start + length).coerceIn(a,view.length())
                if(view.selectionStart != a || view.selectionEnd != b) { view.setSelection(a,b); changed = true }
            }
            view.updating = true
            // A new revision with the same text and runs (a paragraph sync, a save of what the view shows) leaves the view
            // alone: no rebuild, so the selection, its handles and the typing state stay.
            val textDiffers = view.text.toString() != text
            // A failed save sequence asks for the engine's runs whatever the revision, once the engine has the view's text
            // (until then the view keeps its own styling; the request waits).
            val forced = view.rebuildRequest != rebuild
            if(textDiffers || forced || (view.version != revision && view.runs != runs)) {
                // The text first, then the spans: they grow with text typed at their end (inclusive), so appending the next
                // run after setting one would stretch it over that run too.
                val all = draft.optJSONArray("runs").objects()
                val rich = SpannableStringBuilder(all.joinToString("") { it.optString("text") })
                var offset = 0
                all.forEach { run ->
                    val first = offset; offset += run.optString("text").length; val last = offset
                    if(last > first) {
                        val style = (if(run.optBoolean("bold")) Typeface.BOLD else 0) or (if(run.optBoolean("italic")) Typeface.ITALIC else 0)
                        rich.setSpan(StyleSpan(style),first,last,Spanned.SPAN_EXCLUSIVE_INCLUSIVE)
                        run.optString("family").takeIf { it.isNotEmpty() }?.let { rich.setSpan(TypefaceSpan(it),first,last,Spanned.SPAN_EXCLUSIVE_INCLUSIVE) }
                        rich.setSpan(AbsoluteSizeSpan(run.optDouble("size",18.0).toInt().coerceIn(1,400),true),first,last,Spanned.SPAN_EXCLUSIVE_INCLUSIVE)
                        if(run.optString("underline") !in listOf("","null","none")) rich.setSpan(UnderlineSpan(),first,last,Spanned.SPAN_EXCLUSIVE_INCLUSIVE)
                        if(run.optString("strike") !in listOf("","null","none")) rich.setSpan(StrikethroughSpan(),first,last,Spanned.SPAN_EXCLUSIVE_INCLUSIVE)
                    }
                }
                // Runs for older text (typing went on since) leave the view as it is; a later revision rebuilds it.
                // Other text (the engine's, not typed here) ends formats pending at the caret.
                if(textDiffers) view.typing = null
                if(rich.toString() == text) { view.setText(rich); view.runs = runs; view.rebuildRequest = rebuild; changed = true; select() }
                else if(textDiffers) { view.setText(text); view.runs = null; changed = true; select() }
            }
            view.version = revision
            if(view.selectionRequest != selectionRequest) { view.selectionRequest = selectionRequest; select() }
            view.updating = false
            // The editor hears about the rebuilt styles and selection after this pass.
            if(changed) view.post { view.publish() }
        }
    })
}
