package com.usesenko.app.ui.editor.panel

import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.vectorResource
import com.usesenko.app.ui.components.SenkoActionButton
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.lifecycleScope
import com.usesenko.app.R
import com.usesenko.app.SenkoApp
import com.usesenko.app.data.model.AgentContentPart
import com.usesenko.app.data.model.AgentToolDefinition
import com.usesenko.app.data.model.AgentToolParam
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMResponse
import com.usesenko.app.data.model.LLMStreamChunk
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.ui.chat.ChatViewModel
import com.usesenko.app.ui.chat.sendMessage
import com.usesenko.app.ui.direction.startsOnRight
import com.usesenko.app.ui.editor.host.ChatEditorHost
import com.usesenko.app.ui.editor.host.DocumentRef
import com.usesenko.app.ui.editor.host.EditorContextNote
import com.usesenko.app.ui.editor.host.EditorHostToolResult
import com.usesenko.app.ui.editor.host.EditorMessageOutcome
import com.usesenko.app.ui.theme.ChatColors
import com.usesenko.app.ui.theme.SenkoTheme
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import org.json.JSONObject

/**
 * The Ask Senko chat panel over a fake eight-line document, for trying the panel before a real editor hosts it (iOS twin:
 * EditorChatPlayground.swift). Debug builds only.
 *
 *     adb shell am start -n com.usesenko.app/com.usesenko.app.ui.editor.panel.EditorChatPlaygroundActivity \
 *         --ez scripted true        answer with PlaygroundScriptedProvider (no network, no account)
 *         --ez demo true            pin "Line 3" and send two scripted prompts: a question, then an edit
 *         --es detent half          the sheet's detent at start, and again after the demo (collapsed|half|full)
 *         --es theme dark           light|dark; without it the system's
 *         --es placement fill       the panel fills the window (Code's Senko tab), with a debug empty state
 *
 * A demo launch uses a new document id each time, so every run starts from an empty chat.
 */
class EditorChatPlaygroundActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val scripted = intent.getBooleanExtra(EXTRA_SCRIPTED, false)
        val demo = intent.getBooleanExtra(EXTRA_DEMO, false)
        val detent = when (intent.getStringExtra(EXTRA_DETENT)) {
            "collapsed" -> EditorChatDetent.COLLAPSED
            "half" -> EditorChatDetent.HALF
            "full" -> EditorChatDetent.FULL
            else -> null
        }
        val dark = when (intent.getStringExtra(EXTRA_THEME)) {
            "dark" -> true
            "light" -> false
            else -> null
        }
        val fill = intent.getStringExtra(EXTRA_PLACEMENT) == "fill"
        val app = application as SenkoApp
        // The manifest keeps the activity through rotations, size, theme, font scale and locale changes.
        val model = PlaygroundModel(scripted, demo)
        setContent {
            SenkoTheme(darkTheme = dark ?: androidx.compose.foundation.isSystemInDarkTheme()) {
                var repos by remember { mutableStateOf<Pair<ChatRepository, ProviderRepository>?>(null) }
                LaunchedEffect(Unit) {
                    // A cold launch opens the chat store in the background first.
                    while (app.chatRepositoryOrNull == null || app.providerRepositoryOrNull == null) delay(100)
                    repos = requireNotNull(app.chatRepositoryOrNull) to requireNotNull(app.providerRepositoryOrNull)
                }
                repos?.let { (chats, providers) ->
                    PlaygroundScreen(model, app, chats, providers, detent, fill)
                } ?: Box(Modifier.fillMaxSize().background(ChatColors.background))
            }
        }
        if (demo && savedInstanceState == null) {
            val about = getString(R.string.editor_chat_about)
            lifecycleScope.launch { model.runDemo(about) }
        }
    }

    companion object {
        const val EXTRA_SCRIPTED = "scripted"
        const val EXTRA_DEMO = "demo"
        const val EXTRA_DETENT = "detent"
        const val EXTRA_THEME = "theme"
        const val EXTRA_PLACEMENT = "placement"
    }
}

/** The fake document: eight numbered lines of a launch plan, and the shorter line the scripted model offers for each. */
object PlaygroundDocument {
    const val TITLE = "Launch plan"
    val lines = listOf(
        "Launch plan for the Senko spring release",
        "Owner: the product team, with design and support",
        "The public launch is planned for the first week of March, once the beta has closed and everyone involved has reviewed the store listing.",
        "The beta opens to 500 testers on February 10",
        "Store screenshots ship in all 23 languages",
        "Support gets the new FAQ a week before launch",
        "The press note goes out on launch morning",
        "A retro follows two weeks after launch",
    )
    val rewrites = listOf(
        "Senko spring release: launch plan",
        "Owner: product, with design and support",
        "Public launch: first week of March, after the beta and a listing review.",
        "Beta: 500 testers from February 10",
        "Screenshots in 23 languages",
        "Support FAQ: one week before launch",
        "Press note: launch morning",
        "Retro: two weeks after launch",
    )
}

/**
 * The playground's editor: the document's lines, the selected line, and the panel state it drives. Its one tool,
 * `senko_playground` `set_line {index, text}`, replaces a line (1-based) while `senkoEditing` shows, and offers Undo.
 */
class PlaygroundEditorHost(override val documentRef: DocumentRef, private val editDelayMs: Long = 700) : ChatEditorHost {
    private val _lines = MutableStateFlow(PlaygroundDocument.lines)
    val lines: StateFlow<List<String>> = _lines

    private val _selected = MutableStateFlow(3)

    /** 1-based. */
    val selected: StateFlow<Int> = _selected

    /** The line Senko last replaced and its text before, for Undo. */
    private var undoLine: Pair<Int, String>? = null

    val state = EditorPanelState()

    init {
        state.onRemoveChip = { state.chip.value = null }
        state.onUndo = { undo() }
        select(3)
    }

    /** A tap on a line. */
    fun select(line: Int) {
        _selected.value = line
        state.contextLine.value = "Line $line of ${_lines.value.size}"
    }

    /** A long-press on a line: it becomes the chip the next message is about. */
    fun pin(line: Int) {
        select(line)
        state.chip.value = EditorPanelChip("Line $line")
    }

    private fun undo() {
        val (index, text) = undoLine ?: return
        _lines.value = _lines.value.toMutableList().also { it[index - 1] = text }
        undoLine = null
        state.undo.value = EditorPanelUndo.None
    }

    // ChatEditorHost

    override val tools = listOf(
        AgentToolDefinition(
            name = TOOL_NAME,
            description = "Edits the playground document. action set_line replaces line `index` (1-based) with `text`.",
            parameters = mapOf(
                "action" to AgentToolParam("string", "What to do.", listOf("set_line")),
                "index" to AgentToolParam("integer", "The line, 1 to ${PlaygroundDocument.lines.size}."),
                "text" to AgentToolParam("string", "The line's new text."),
            ),
            required = listOf("action", "index", "text"),
            propertyOrdering = listOf("action", "index", "text"),
        ),
    )

    override val promptSection =
        "You are editing the playground document \"${documentRef.name}\", ${PlaygroundDocument.lines.size} numbered lines, with the $TOOL_NAME tool."

    override suspend fun contextNote(): String {
        val body = _lines.value.withIndex().joinToString("\n") { "${it.index + 1}. ${it.value}" }
        return "The user is on line ${_selected.value} of ${_lines.value.size}.\n$body"
    }

    override suspend fun handle(name: String, argumentsJson: String): EditorHostToolResult {
        val args = runCatching { JSONObject(argumentsJson) }.getOrNull()
        // The engine may pass the integer as a string ("3").
        val index = args?.opt("index")?.toString()?.toDoubleOrNull()?.toInt()
        val text = args?.optString("text", "").orEmpty()
        if (name != TOOL_NAME || args?.optString("action") != "set_line" || index == null || index !in 1.._lines.value.size || text.isEmpty()) {
            return EditorHostToolResult("Use action set_line with index 1–${_lines.value.size} and text.", false)
        }
        state.senkoEditing.value = true
        if (editDelayMs > 0) delay(editDelayMs)
        undoLine = index to _lines.value[index - 1]
        _lines.value = _lines.value.toMutableList().also { it[index - 1] = text }
        state.undo.value = EditorPanelUndo.Available
        return EditorHostToolResult("Line $index now reads: $text", true)
    }

    override fun beginMessage() {
        // Only the latest Senko message offers Undo.
        undoLine = null
        state.undo.value = EditorPanelUndo.None
    }

    override fun endMessage(outcome: EditorMessageOutcome) {
        state.senkoEditing.value = false
    }

    companion object {
        const val TOOL_NAME = "senko_playground"
    }
}

/**
 * A model with no network: a question gets a line of text, a request to rewrite / shorten / change / edit / fix a line
 * gets a `senko_playground` call with that line's rewrite, and the tool's result gets a closing line. The line comes from
 * "Line N" in the message (the chip's "About:" line) or the editor's note, else line 3.
 */
class PlaygroundScriptedProvider(private val chunkDelayMs: Long = 60) : LLMProvider {
    override val name = "Playground"
    override var model = LLMModel("playground-scripted", "Playground (scripted)", "Playground", contextWindow = 200_000, maxOutputTokens = 4096)

    override suspend fun sendMessageClamped(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
    ) = LLMResponse("Playground", "end_turn", null)

    override fun streamMessageClamped(
        messages: List<LLMMessage>, systemPrompt: String?, maxTokens: Int, temperature: Double?,
        imageParts: List<LLMMessage.ImagePart>, tools: List<AgentToolDefinition>, thinkingLevel: ThinkingLevel,
    ): Flow<LLMStreamChunk> = flow {
        for (chunk in plan(messages)) {
            emit(chunk)
            if (chunkDelayMs > 0 && chunk is LLMStreamChunk.Text) delay(chunkDelayMs)
        }
    }

    companion object {
        private val EDIT_WORDS = listOf("rewrite", "shorter", "shorten", "change", "edit", "fix")
        private val LINE = Regex("\\bline (\\d+)", RegexOption.IGNORE_CASE)

        /** The chunks answering [messages]. */
        fun plan(messages: List<LLMMessage>): List<LLMStreamChunk> {
            // The newest user turn that isn't the editor's note-only message.
            val turn = messages.lastOrNull { it.role == LLMMessage.Role.USER && !EditorContextNote.isNoteOnly(it) }
            if (turn != null && turn.contentParts.any { it is AgentContentPart.ToolResult }) {
                val input = messages.asReversed().firstNotNullOfOrNull { message ->
                    message.contentParts.firstNotNullOfOrNull { part ->
                        (part as? AgentContentPart.ToolUse)?.takeIf { it.name == PlaygroundEditorHost.TOOL_NAME }?.input
                    }
                }
                val line = input?.opt("index")?.toString()?.toDoubleOrNull()?.toInt() ?: 3
                return text("Done. Line $line is shorter now; ", "Undo puts it back.") + LLMStreamChunk.Finished("end_turn")
            }
            val all = turn?.let(::allText).orEmpty()
            // What the user typed: the text before the editor's note.
            val typed = all.substringBefore("\n\n${EditorContextNote.OPEN}")
            val line = lineNumber(typed) ?: lineNumber(all) ?: 3
            val lower = typed.lowercase()
            if (EDIT_WORDS.any { it in lower }) {
                val rewrite = PlaygroundDocument.rewrites[line - 1]
                val args = JSONObject().put("action", "set_line").put("index", line).put("text", rewrite)
                val id = "playground-${UUID.randomUUID().toString().take(8)}"
                return text("I'll tighten line $line.") + listOf(
                    LLMStreamChunk.ToolUseStart(id, PlaygroundEditorHost.TOOL_NAME),
                    LLMStreamChunk.ToolInputDelta(id, args.toString()),
                    LLMStreamChunk.ToolCallComplete(id, PlaygroundEditorHost.TOOL_NAME, args),
                    LLMStreamChunk.Finished("tool_use"),
                )
            }
            return text(
                "Line $line sets out ", "when and how this part of the launch happens. ",
                "Ask me to rewrite it and I'll change it in the document.",
            ) + LLMStreamChunk.Finished("end_turn")
        }

        private fun text(vararg pieces: String): List<LLMStreamChunk> = pieces.map { LLMStreamChunk.Text(it) }

        private fun allText(message: LLMMessage): String {
            val parts = message.contentParts.filterIsInstance<AgentContentPart.Text>().map { it.text }
            return if (parts.isEmpty()) message.content else parts.joinToString("\n")
        }

        /** The first "line N" (any case) with N in 1…8. */
        private fun lineNumber(text: String): Int? = LINE.findAll(text)
            .mapNotNull { it.groupValues[1].toIntOrNull() }
            .firstOrNull { it in 1..PlaygroundDocument.lines.size }
    }
}

/** The playground's long-lived parts. */
class PlaygroundModel(val scripted: Boolean, demo: Boolean) {
    val host = PlaygroundEditorHost(
        DocumentRef("playground", if (demo) "demo-${UUID.randomUUID().toString().take(8)}" else "playground", PlaygroundDocument.TITLE),
    )
    val session = EditorChatSession(host.documentRef, host)

    /** The scripted model on the chat's ViewModel only: the provider config, the default group and sync stay as they are. */
    fun prepare(vm: ChatViewModel) {
        if (!scripted) return
        if (vm.providerOverride == null) vm.providerOverride = { PlaygroundScriptedProvider() }
        // No title request to a model that isn't there.
        vm.titleGenerationAttempts = vm.TITLE_MAX_ATTEMPTS
    }

    /** Pins line 3 and sends a question, then an edit, each after the last run ended. */
    suspend fun runDemo(aboutFormat: String) {
        val vm = waitForChat() ?: return
        prepare(vm)
        host.pin(3)
        for (prompt in listOf("What does this line say?", "Rewrite it shorter")) {
            val replies = vm.uiMessages.value.count { it.role == "assistant" }
            vm.sendMessage(EditorChatSend.outgoingText(prompt, host.state.chip.value, aboutFormat))
            for (i in 0 until 300) {
                if (!vm.isStreaming.value && vm.uiMessages.value.count { it.role == "assistant" } > replies) break
                delay(100)
            }
            delay(300)
        }
        demoDone.value += 1
    }

    /** Bumped when the demo ends, to show the panel again at the launch detent (the demo's edit collapsed it). */
    val demoDone = MutableStateFlow(0)

    private suspend fun waitForChat(): ChatViewModel? {
        // A cold first launch can take a while to open the chat store.
        repeat(600) {
            val vm = session.vm.value
            if (session.isOpen.value && vm != null) return vm
            delay(100)
        }
        return null
    }
}

/** The document, with the panel over it (phone), beside it (tablet) or beyond the hinge (open fold). */
@Composable
private fun PlaygroundScreen(
    model: PlaygroundModel, app: SenkoApp, chats: ChatRepository, providers: ProviderRepository, detent: EditorChatDetent?,
    fill: Boolean = false,
) {
    if (fill) {
        // The filled panel (Code's Senko tab): the whole window, no grabber, detents, size button or close.
        Box(Modifier.fillMaxSize().background(ChatColors.background).windowInsetsPadding(WindowInsets.safeDrawing)) {
            EditorChatPanel(
                session = model.session, state = model.host.state, idPrefix = "playground",
                chatRepository = chats, providerRepository = providers,
                memoryRepository = app.memoryRepository, skillRepository = app.skillRepositoryOrNull, mcpRepository = app.mcpRepository,
                onClose = {}, verticalHinge = null, placement = EditorChatPanelPlacement.Fill,
                emptyState = {
                    Box(Modifier.fillMaxSize().testTag("playground.empty"), contentAlignment = Alignment.Center) {
                        Text("Nothing here yet. Ask about the launch plan.", color = ChatColors.secondaryText, fontSize = 15.sp)
                    }
                },
            )
        }
        return
    }
    var open by remember { mutableStateOf(true) }
    val demoDone by model.demoDone.collectAsState()
    val panelKey = if (detent != null) demoDone else 0
    val vm by model.session.vm.collectAsState()
    LaunchedEffect(vm) { vm?.let(model::prepare) }

    val hinge = rememberVerticalHinge()
    val configuration = LocalConfiguration.current
    val density = LocalDensity.current
    val windowWidthPx = LocalView.current.rootView.width
    val rtl = LocalLayoutDirection.current.startsOnRight
    val placement = EditorChatPanelPlacement.resolve(
        configuration.screenWidthDp.toFloat(), configuration.screenHeightDp.toFloat(), hinge, windowWidthPx, rtl,
    )
    // The document keeps clear of a side panel, and stays on its side of a hinge.
    val endInset: Dp = when {
        !open -> 0.dp
        placement is EditorChatPanelPlacement.Side -> placement.widthDp.dp
        placement is EditorChatPanelPlacement.BeyondHinge && hinge != null ->
            with(density) { (if (rtl) hinge.last + 1 else windowWidthPx - hinge.first).toDp() }
        else -> 0.dp
    }

    Box(Modifier.fillMaxSize().background(ChatColors.background)) {
        PlaygroundDocumentView(model, open, onOpen = { open = true }, modifier = Modifier.padding(end = endInset))
        if (open) {
            key(panelKey) {
                EditorChatPanel(
                    session = model.session, state = model.host.state, idPrefix = "playground",
                    chatRepository = chats, providerRepository = providers,
                    memoryRepository = app.memoryRepository, skillRepository = app.skillRepositoryOrNull, mcpRepository = app.mcpRepository,
                    onClose = { open = false }, verticalHinge = hinge, initialDetent = detent ?: EditorChatDetent.HALF,
                )
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun PlaygroundDocumentView(model: PlaygroundModel, open: Boolean, onOpen: () -> Unit, modifier: Modifier) {
    val host = model.host
    val lines by host.lines.collectAsState()
    val selected by host.selected.collectAsState()
    val list = rememberLazyListState()
    // The line the chat is about stays above the sheet.
    LaunchedEffect(selected) { list.animateScrollToItem(selected - 1) }
    Column(modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
        Row(
            Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 12.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(PlaygroundDocument.TITLE, color = ChatColors.primaryText, fontSize = 22.sp, fontWeight = FontWeight.Medium)
                Text(
                    "Ask Senko playground · ${if (model.scripted) "scripted" else "live"} model",
                    color = ChatColors.secondaryText, fontSize = 13.sp,
                )
            }
            if (!open) {
                SenkoActionButton(stringResource(R.string.editor_ask), ImageVector.vectorResource(R.drawable.senko_mark), onOpen,
                    modifier = Modifier.testTag("playground.open"))
            }
        }
        LazyColumn(
            state = list,
            // Room to scroll the last line above a half sheet.
            contentPadding = PaddingValues(start = 12.dp, end = 12.dp, bottom = 480.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            itemsIndexed(lines) { index, line ->
                val number = index + 1
                val isSelected = selected == number
                Row(
                    Modifier
                        .fillMaxWidth()
                        .background(
                            if (isSelected) MaterialTheme.colorScheme.primary.copy(alpha = 0.10f) else androidx.compose.ui.graphics.Color.Transparent,
                            RoundedCornerShape(10.dp),
                        )
                        .combinedClickable(onClick = { host.select(number) }, onLongClick = { host.pin(number) })
                        .semantics {
                            this.selected = isSelected
                            customActions = listOf(CustomAccessibilityAction("Ask about this line") { host.pin(number); true })
                        }
                        .padding(horizontal = 8.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Text(
                        "$number", color = ChatColors.secondaryText, fontSize = 13.sp, fontWeight = FontWeight.Medium,
                        modifier = Modifier.widthIn(min = 20.dp).alignByBaseline(),
                    )
                    Text(line, color = ChatColors.primaryText, fontSize = 17.sp, modifier = Modifier.weight(1f).alignByBaseline())
                }
            }
        }
    }
}
