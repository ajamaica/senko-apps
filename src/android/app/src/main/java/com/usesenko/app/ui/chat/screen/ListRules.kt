package com.usesenko.app.ui.chat.screen

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.StreamingDelta

/** The message list's rows: the extras around them, dimming, and the actions each row offers. */
internal object ChatRows {

    const val COMPACT_PROGRESS_KEY = "__compact_progress__"
    const val RESUME_BANNER_KEY = "__resume_banner__"
    const val LOAD_OLDER_KEY = "__load_older_messages__"
    const val DIMMED_ALPHA = 0.4f
    /** Rows this long log a hang-diagnostics line pair around their first composition. */
    const val HANG_DIAG_CHARS = 50_000

    /**
     * Resume sits under the last reply while a loop was interrupted, unless a stream runs, an error
     * shows, or the last reply failed (its inline Retry already covers the turn).
     */
    fun resumeBannerShown(canResume: Boolean, streaming: Boolean, error: String?, messages: List<ChatMessage>): Boolean {
        if (!canResume || streaming || error != null) return false
        val lastReplyError = messages.lastOrNull { it.role == "assistant" }?.error
        return lastReplyError.isNullOrBlank()
    }

    /** The message a row belongs to, without the flattener's `#n` de-duplication suffix. */
    private fun ownerId(item: FlatChatItem): String? = when (item) {
        is FlatChatItem.UserBubble -> item.message.id
        is FlatChatItem.AssistantHeader -> item.messageId
        is FlatChatItem.AssistantText -> item.messageId
        is FlatChatItem.AssistantMarkdownBlock -> item.messageId
        is FlatChatItem.AssistantThinking -> item.messageId
        is FlatChatItem.AssistantToolUse -> item.messageId
        is FlatChatItem.AssistantError -> item.messageId
        is FlatChatItem.AssistantLegacyContent -> item.messageId
        // System notices and the typing indicator never dim.
        is FlatChatItem.AssistantInfo, is FlatChatItem.AssistantTyping -> null
    }?.substringBefore('#')

    /** Ids of messages folded into a compact summary (shown, dimmed, out of the model's context). */
    fun compactedIds(messages: List<ChatMessage>): Set<String> {
        val latest = HashMap<String, Boolean>()
        for (m in messages) latest[m.id] = m.isCompactedHistory
        return latest.filterValues { it }.keys
    }

    fun alpha(item: FlatChatItem, compacted: Set<String>): Float =
        if (ownerId(item)?.let { it in compacted } == true) DIMMED_ALPHA else 1f

    /** Characters a row counts for the hang-diagnostics threshold ([HANG_DIAG_CHARS]). */
    fun hangDiagLength(item: FlatChatItem): Int = when (item) {
        is FlatChatItem.UserBubble -> item.message.content.length
        is FlatChatItem.AssistantText -> item.messageMarkdown.length
        else -> 0
    }

    enum class UserAction { COPY, RETRY, DELETE_FROM_HERE, EDIT, WITHDRAW }

    /** Rewriting history under a live loop corrupts it, so mutating actions wait for the stream. */
    fun userActions(streaming: Boolean, queued: Boolean): Set<UserAction> = buildSet {
        add(UserAction.COPY)
        if (!streaming) {
            add(UserAction.RETRY)
            add(UserAction.DELETE_FROM_HERE)
            if (!queued) add(UserAction.EDIT)
        }
        if (queued) add(UserAction.WITHDRAW)
    }

    enum class ToolAction { RETRY, STOP, RERUN, COPY_DETAILS }

    fun toolActions(isLastCancelled: Boolean, streaming: Boolean, canResume: Boolean): Set<ToolAction> = buildSet {
        if (isLastCancelled && !streaming && !canResume) add(ToolAction.RETRY)
        add(ToolAction.STOP)
        if (!streaming) add(ToolAction.RERUN)
        add(ToolAction.COPY_DETAILS)
    }

    /** Only the compaction divider can be reverted. */
    fun infoRevertible(toolName: String): Boolean = toolName == "compact"

    /**
     * A reasoning row shows under the level captured when its reply began (restored rows have none
     * and use the chat's), and streams while it is the reply's last block of any kind.
     */
    fun thinkingShown(messageLevel: ThinkingLevel?, chatLevel: ThinkingLevel): Boolean = (messageLevel ?: chatLevel).isEnabled

    fun thinkingStreams(isLastBlockOverall: Boolean, messageIsStreaming: Boolean): Boolean = isLastBlockOverall && messageIsStreaming

    /** Voice mode reads out the session error, else the last reply's. */
    fun voiceError(error: String?, messages: List<ChatMessage>): String? =
        error ?: messages.lastOrNull { it.role == "assistant" }?.error
}

/** One still image of the markdown gallery. */
internal data class GalleryImage(val messageId: String, val source: String, val title: String)

/**
 * Tapping an inline markdown image opens a pager over every still image the loaded replies show,
 * oldest first, starting at the tapped one (iOS AIChatView.handleMarkdownImageTap).
 */
internal object MarkdownGallery {

    private val IMAGE = Regex("!\\[([^\\]]*)\\]\\(([^)\\s]+)\\)")
    private val NOT_STILL = setOf("mp4", "mov", "avi", "mkv", "webm", "mp3", "wav", "aac", "flac", "ogg", "m4a")

    fun images(messages: List<ChatMessage>): List<GalleryImage> = messages
        .filter { it.role == "assistant" && it.content.isNotEmpty() }
        .flatMap { m -> IMAGE.findAll(m.content).mapNotNull { image(m.id, it) }.toList() }

    private fun image(messageId: String, match: MatchResult): GalleryImage? {
        val (alt, source) = match.destructured
        if (source.isEmpty()) return null
        val path = source.substringBefore('?').substringBefore('#')
        if (path.substringAfterLast('.', "").lowercase() in NOT_STILL) return null
        val title = alt.ifEmpty { path.substringAfterLast('/').ifEmpty { source } }
        return GalleryImage(messageId, source, title)
    }

    /** Where the pager opens: the tapped message's image, else the first with that source, else 0. */
    fun startIndex(images: List<GalleryImage>, tappedMessageId: String, tappedUrl: String): Int {
        val exact = images.indexOfFirst { it.messageId == tappedMessageId && it.source == tappedUrl }
        if (exact >= 0) return exact
        return images.indexOfFirst { it.source == tappedUrl }.coerceAtLeast(0)
    }
}

/** Where a tapped sandbox file opens. */
internal enum class SandboxOpen { DOCS, SHEETS, GALLERY, VIDEO, HTML_PREVIEW, FILE_PREVIEW }

internal object ChatLinks {

    /** A .docx in Documents opens in Senko Docs, a sheet in Sheets; anything else by its type. */
    fun sandboxOpen(isDocument: Boolean, isSheet: Boolean, isImage: Boolean, isVideo: Boolean, isHtml: Boolean): SandboxOpen = when {
        isDocument -> SandboxOpen.DOCS
        isSheet -> SandboxOpen.SHEETS
        isImage -> SandboxOpen.GALLERY
        isVideo -> SandboxOpen.VIDEO
        isHtml -> SandboxOpen.HTML_PREVIEW
        else -> SandboxOpen.FILE_PREVIEW
    }

    /** A pinned HTML shortcut opens only on its own chat, at its path under /var/senko. */
    fun pinnedHtmlPath(pendingSessionId: String, sessionId: String, resourcePath: String): String? =
        if (pendingSessionId == sessionId) "/var/senko$resourcePath" else null
}

/**
 * The off-main flatten: rows for messages before the first live one are built once per message
 * list and reused on every streaming tick; only the live suffix is rebuilt.
 */
internal object FlattenPlan {

    const val SAMPLE_MS = 80L
    const val PREWARM_ROWS = 16
    const val PREWARM_CHARS = 96_000
    const val SLOW_BUILD_MS = 50L
    const val HIGH_ROW_COUNT = 3_000

    /** Index of the first message with a live overlay; the whole list when nothing streams. */
    fun frozenEnd(messages: List<ChatMessage>, stream: Map<String, StreamingDelta>): Int {
        if (stream.isEmpty()) return messages.size
        val live = messages.indexOfFirst { it.id in stream }
        return if (live < 0) messages.size else live
    }

    /** The newest markdown fragments to parse ahead of the first frame, within the row and char budgets. */
    fun prewarm(rows: List<FlatChatItem>): List<String> {
        val picked = ArrayList<String>()
        var chars = 0
        for (row in rows.asReversed()) {
            if (picked.size >= PREWARM_ROWS || chars >= PREWARM_CHARS) break
            val raw = (row as? FlatChatItem.AssistantMarkdownBlock)?.rawText ?: continue
            picked += raw
            chars += raw.length
        }
        return picked
    }

    enum class PerfStep(val label: String) {
        FIRST_BUILD("buildFlatChatItems.firstBuild"),
        SLOW_BUILD("buildFlatChatItems.slow"),
        HIGH_ROW_COUNT("buildFlatChatItems.highRowCount"),
    }

    /** The perf steps a full (non-streaming) build logs after it ran. */
    fun perfSteps(wasEmpty: Boolean, streamEmpty: Boolean, buildMs: Long, rowCount: Int): List<PerfStep> {
        if (!streamEmpty || (!wasEmpty && buildMs < SLOW_BUILD_MS)) return emptyList()
        val first = if (wasEmpty) PerfStep.FIRST_BUILD else PerfStep.SLOW_BUILD
        return if (rowCount > HIGH_ROW_COUNT) listOf(first, PerfStep.HIGH_ROW_COUNT) else listOf(first)
    }
}

/** Small screen-level gates. */
internal object ChatScreenGates {

    const val DRAFT_PREFIX = "__new__"
    const val AUTO_FOCUS_DELAY_MS = 300L
    const val HEALTHY_TICK_MS = 10_000L
    const val DOCK_MIN_WIDTH_DP = 700f

    fun isDraft(sessionId: String): Boolean = sessionId.startsWith(DRAFT_PREFIX)

    private val focusedDrafts = java.util.Collections.synchronizedSet(HashSet<String>())

    /**
     * A draft takes the keyboard once per process. A theme, font or size change recreates the screen
     * but keeps the process, so it doesn't reopen a closed keyboard. Recorded only once focus is taken,
     * so an attempt cancelled by a recreation is tried again.
     */
    fun wantsDraftFocus(sessionId: String): Boolean = isDraft(sessionId) && sessionId !in focusedDrafts

    fun noteDraftFocused(sessionId: String) {
        focusedDrafts += sessionId
    }

    fun docksToolPanel(maxWidthDp: Float): Boolean = maxWidthDp >= DOCK_MIN_WIDTH_DP

    fun toolPanelWidthDp(maxWidthDp: Float): Float = minOf(maxWidthDp * 0.44f, 520f)

    /** The open tool sheet closes once its block is gone (retry, clear chat). */
    fun toolDetailGone(selectedId: String?, blockIds: List<String>): Boolean = selectedId != null && selectedId !in blockIds

    /** Agent permission requests skip the system dialog when any permission is already granted. */
    fun alreadyGranted(permissions: List<String>, isGranted: (String) -> Boolean): Boolean = permissions.any(isGranted)
}
