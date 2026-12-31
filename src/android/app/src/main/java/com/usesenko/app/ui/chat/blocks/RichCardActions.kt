package com.usesenko.app.ui.chat.blocks

import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withLink
import com.usesenko.app.ui.chat.LocalMarkdownUrlClickHandler
import com.usesenko.app.ui.chat.LocalRichBlockActionHandler
import com.usesenko.app.ui.chat.LocalRichBlockHistoryCheck
import com.usesenko.app.ui.chat.LocalShardId
import com.usesenko.app.R
import org.json.JSONObject

/**
 * Per-card helper for rich block actions: "Enable actions" for cards in history messages, progress,
 * and the last failure as readable text. Contract: src/shared/blocks/README.md ("Card helpers").
 * Plain class (handler injected) so the rules are JVM-testable; cards get one via [rememberRichCardActions].
 */
class RichCardActions(
    private val language: String,
    private val messageId: String?,
    private val handler: (suspend (RichBlockActionRequest) -> RichBlockActionResult)?,
    isHistory: Boolean,
) {
    /** True when the card's message was loaded from history and the user hasn't enabled actions. */
    var needsEnable by mutableStateOf(isHistory)
        private set

    /** True while at least one action from this card is in flight. */
    var busy by mutableStateOf(false)
        private set

    /** Text of the last failed action; null after a success. */
    var lastError by mutableStateOf<String?>(null)
        private set

    private var userEnabled = false
    private var inFlight = 0

    /** The user tapped "Enable actions": later requests carry `userEnabledActions = true`. */
    fun enable() {
        userEnabled = true
        needsEnable = false
    }

    suspend fun send(text: String): Boolean = perform(RichBlockAction.SendPrompt(text)) == RichBlockActionResult.Sent

    /** (exitCode, output) on exit 0; null on rejection or non-zero exit (with [lastError] set). */
    suspend fun run(command: String, args: List<String>): Pair<Int, String>? {
        val result = perform(RichBlockAction.RunCommand(command, args)) as? RichBlockActionResult.CommandOutput ?: return null
        if (result.exitCode != 0) {
            lastError = errorText(result.output, result.exitCode)
            return null
        }
        return result.exitCode to result.output
    }

    suspend fun open(url: String): Boolean = perform(RichBlockAction.OpenUrl(url)) == RichBlockActionResult.Opened

    suspend fun openInBrowser(url: String): Boolean = perform(RichBlockAction.OpenInBrowser(url)) == RichBlockActionResult.Opened

    /** null when the action was rejected or could not be sent (then [lastError] is set). */
    private suspend fun perform(action: RichBlockAction): RichBlockActionResult? {
        val h = handler
        val id = messageId
        if (h == null || id == null) {
            lastError = OPEN_CHAT
            return null
        }
        inFlight++
        busy = true
        val result = try {
            h(RichBlockActionRequest(id, language, action, userEnabled))
        } finally {
            inFlight--
            busy = inFlight > 0
        }
        if (result is RichBlockActionResult.Rejected) {
            // A card composed before the history check knew can still learn it from the performer.
            if (!userEnabled && result.reason == RichBlockActionPerformer.ENABLE_ACTIONS_REJECTION) needsEnable = true
            lastError = errorText(result.reason, 1)
            return null
        }
        lastError = null
        return result
    }

    companion object {
        const val OPEN_CHAT = "Open the chat to use this card."
        const val MAX_ERROR_LENGTH = 300

        /**
         * Readable failure text: `error.message` (iOS-style envelope), `message` (Android raw JSON),
         * `error` (string), else the first non-blank line; capped at [MAX_ERROR_LENGTH] code points.
         */
        fun errorText(output: String, exitCode: Int): String {
            val trimmed = output.trim()
            val obj = if (trimmed.startsWith("{")) runCatching { JSONObject(trimmed) }.getOrNull() else null
            val fromJson = obj?.let { o ->
                o.optJSONObject("error")?.optString("message")?.trim()?.takeIf { it.isNotEmpty() }
                    ?: o.optString("message").trim().takeIf { it.isNotEmpty() }
                    ?: (o.opt("error") as? String)?.trim()?.takeIf { it.isNotEmpty() }
            }
            val text = fromJson
                ?: trimmed.lineSequence().map { it.trim() }.firstOrNull { it.isNotEmpty() }
                ?: "Command failed (exit $exitCode)"
            return if (text.codePointCount(0, text.length) <= MAX_ERROR_LENGTH) text
            else text.substring(0, text.offsetByCodePoints(0, MAX_ERROR_LENGTH - 1)) + "…"
        }
    }
}

/** Splits markdown links (senko/http/https only) out of an inline error so they can be tappable. */
object CardErrorText {
    data class Segment(val text: String, val url: String? = null)

    private val LINK = Regex("""\[([^\]\n]+)]\(((?:senko|https?)://[^)\s]+)\)""")

    fun segments(text: String): List<Segment> {
        val out = mutableListOf<Segment>()
        var cursor = 0
        for (m in LINK.findAll(text)) {
            if (m.range.first > cursor) out += Segment(text.substring(cursor, m.range.first))
            out += Segment(m.groupValues[1], m.groupValues[2])
            cursor = m.range.last + 1
        }
        if (cursor < text.length) out += Segment(text.substring(cursor))
        return out
    }
}

/** One helper per card instance, keyed by language and message. Enable state lives in memory only. */
@Composable
fun rememberRichCardActions(language: String): RichCardActions {
    val messageId = LocalShardId.current?.messageId
    val handler = LocalRichBlockActionHandler.current
    val isHistory = LocalRichBlockHistoryCheck.current
    return remember(language, messageId, handler) {
        RichCardActions(language, messageId, handler, messageId != null && isHistory(messageId))
    }
}

private val PERMISSION_DENIED_REJECTION = Regex(
    """^Permission denied: the user has not allowed '(.+)'\. To change permissions: \[Open Permissions]\(senko://settings/permissions\)$""",
)
private val COMMAND_FAILED = Regex("""^Command failed \(exit (-?\d+)\)$""")

/**
 * The performer / [RichCardActions] keep their English reasons (shared contract + unit tests), so the
 * known ones are translated here at display time. Anything else (e.g. handler output) is shown as-is.
 */
@Composable
private fun localizedCardError(text: String): String = when (text) {
    "This card belongs to another chat." -> stringResource(R.string.chat_card_error_other_chat)
    "Nothing to send." -> stringResource(R.string.chat_card_error_nothing_to_send)
    "Can't send from this card right now." -> stringResource(R.string.chat_card_error_busy)
    RichCardActions.OPEN_CHAT -> stringResource(R.string.chat_card_error_open_chat)
    "This card can't run that command." -> stringResource(R.string.chat_card_error_command_not_allowed)
    RichBlockActionPerformer.ENABLE_ACTIONS_REJECTION -> stringResource(R.string.chat_card_error_enable_actions)
    else -> PERMISSION_DENIED_REJECTION.matchEntire(text)?.let {
        stringResource(R.string.chat_card_error_permission_denied, it.groupValues[1])
    } ?: COMMAND_FAILED.matchEntire(text)?.let {
        stringResource(R.string.chat_card_error_command_failed, it.groupValues[1].toInt())
    } ?: text
}

/** Small inline error under a card's controls; markdown links (e.g. Open Permissions) are tappable. */
@Composable
fun CardErrorLine(text: String?) {
    if (text.isNullOrBlank()) return
    val shown = localizedCardError(text)
    val onLink = LocalMarkdownUrlClickHandler.current
    val color = MaterialTheme.colorScheme.error
    val annotated = remember(shown, onLink) {
        buildAnnotatedString {
            for (seg in CardErrorText.segments(shown)) {
                val url = seg.url
                if (url == null || onLink == null) {
                    append(seg.text)
                } else {
                    withLink(
                        LinkAnnotation.Clickable(
                            tag = url,
                            styles = TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline)),
                            linkInteractionListener = { onLink(url) },
                        ),
                    ) { append(seg.text) }
                }
            }
        }
    }
    Text(
        annotated,
        color = color,
        style = MaterialTheme.typography.labelSmall,
        maxLines = 2,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
    )
}
