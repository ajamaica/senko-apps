package com.usesenko.app.ui.chat.screen

import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ToolBlockStatus
import com.usesenko.app.ui.chat.core.ToolInputJson
import com.usesenko.app.ui.chat.messages.ToolArgs
import org.json.JSONObject

/** Placement and sizing of the composer's slash and mention popups. */
internal object PickerGeometry {

    /** The slash popup floats 12 dp above the composer, the mention popup 6 dp (both in px here). */
    const val SLASH_GAP_PX = 12
    const val MENTION_GAP_PX = 6
    const val DEFAULT_BAND_DP = 240f
    const val MAX_BAND_DP = 280f
    const val VISIBLE_ROWS = 4

    /** Centred on the anchor, kept inside the window horizontally, never above the window's top. */
    fun place(anchorLeft: Int, anchorTop: Int, anchorRight: Int, windowWidth: Int, width: Int, height: Int, gap: Int): Pair<Int, Int> {
        val centred = (anchorLeft + anchorRight - width) / 2
        val x = centred.coerceIn(0, maxOf(windowWidth - width, 0))
        val y = maxOf(anchorTop - height - gap, 0)
        return x to y
    }

    /**
     * The band's height: 240 dp at the default font scale (byte-identical to the fixed band); above it,
     * four rows whose text grows with the scale (the dp padding and icon do not), capped at 280 dp so
     * the composer stays reachable. Text heights are given in dp already scaled.
     */
    fun bandHeightDp(fontScale: Float, titleDp: Float, subtitleDp: Float, verticalPaddingDp: Float, iconDp: Float): Float {
        if (fontScale <= 1f) return DEFAULT_BAND_DP
        val row = maxOf((titleDp + subtitleDp) * 1.2f, iconDp) + 2 * verticalPaddingDp
        return (row * VISIBLE_ROWS + 8f).coerceIn(DEFAULT_BAND_DP, MAX_BAND_DP)
    }

    /** A visible row of a lazy list for the scrollbar estimate. */
    data class Item(val index: Int, val offset: Int, val size: Int)

    /** The scrollbar thumb's top and height in px, or null when everything fits. */
    fun thumb(totalItems: Int, visible: List<Item>, viewportHeight: Float): Pair<Float, Float>? {
        if (totalItems == 0 || visible.isEmpty()) return null
        val first = visible.first()
        val allShown = visible.size >= totalItems && first.index == 0 && visible.last().index == totalItems - 1 && first.offset >= 0
        if (allShown) return null
        val mean = visible.sumOf { it.size }.toFloat() / visible.size
        val content = mean * totalItems
        if (content <= viewportHeight || mean <= 0f) return null
        val height = maxOf(viewportHeight * (viewportHeight / content), 24f)
        val travel = maxOf(viewportHeight - height, 0f)
        val scrolled = first.index * mean - first.offset
        val top = (scrolled / maxOf(content - viewportHeight, 1f) * travel).coerceIn(0f, travel)
        return top to height
    }
}

/** Colour roles the slash menu draws with. */
internal enum class SlashTint { PRIMARY_TEXT, SECONDARY_TEXT, ACCENT, ACCENT_DIM }

/** How a slash row reacts to a tap. */
internal sealed interface SlashTap {
    /** Fill the composer ([focus]: and bring the keyboard back, for Skill rows that take arguments). */
    data class Execute(val focus: Boolean) : SlashTap
    data class SetThinking(val level: ThinkingLevel) : SlashTap
    data object Inert : SlashTap
}

internal enum class SlashTrailing { NONE, MEMORY_ON, MEMORY_OFF, THINKING_PICKER }

internal data class SlashRowStyle(
    val dividerAbove: Boolean,
    val label: String,
    val title: SlashTint,
    val subtitle: SlashTint,
    val icon: SlashTint,
    val tap: SlashTap,
    val trailing: SlashTrailing,
)

internal object SlashRows {

    /**
     * Built-in rows first, installed Skills after a divider. The /thinking row toggles reasoning
     * (accent while on) and is inert for a model without reasoning; /memory shows its state.
     */
    fun style(
        id: String,
        title: String,
        isSkill: Boolean,
        previousIsSkill: Boolean?,
        thinkingOn: Boolean,
        thinkingSupported: Boolean,
        memoryOn: Boolean,
    ): SlashRowStyle {
        val thinking = id == "thinking"
        val active = thinking && thinkingOn && thinkingSupported
        val tap = when {
            !thinking -> SlashTap.Execute(focus = isSkill)
            !thinkingSupported -> SlashTap.Inert
            else -> SlashTap.SetThinking(if (thinkingOn) ThinkingLevel.OFF else ThinkingLevel.MEDIUM)
        }
        val trailing = when {
            id == "memory" -> if (memoryOn) SlashTrailing.MEMORY_ON else SlashTrailing.MEMORY_OFF
            thinking && thinkingSupported -> SlashTrailing.THINKING_PICKER
            else -> SlashTrailing.NONE
        }
        return SlashRowStyle(
            dividerAbove = isSkill && previousIsSkill == false,
            label = "/" + title.lowercase(),
            title = if (active) SlashTint.ACCENT else SlashTint.PRIMARY_TEXT,
            subtitle = if (active) SlashTint.ACCENT_DIM else SlashTint.SECONDARY_TEXT,
            icon = if (active) SlashTint.ACCENT else SlashTint.PRIMARY_TEXT,
            tap = tap,
            trailing = trailing,
        )
    }

    /** The mention row to keep in view while arrowing, if the selection is on a row. */
    fun mentionScrollTarget(selected: Int, count: Int): Int? = selected.takeIf { it in 0 until count }
}

/** The floating tool bar: which tool it shows and how. */
internal object ToolBar {

    const val BAR_DP = 38f
    const val THUMB_WIDTH_DP = 100f
    const val THUMB_HEIGHT_DP = 65f
    const val THUMB_INSET_DP = 10f

    fun isActive(status: ToolBlockStatus?): Boolean =
        status == ToolBlockStatus.RUNNING || status == ToolBlockStatus.STREAMING || status == ToolBlockStatus.PENDING

    /** When a tool is added the bar jumps to the newest one, unless the shown one still runs. */
    fun pageAfterGrowth(statuses: List<ToolBlockStatus?>, current: Int): Int =
        if (isActive(statuses.getOrNull(current))) current else maxOf(statuses.lastIndex, 0)

    enum class Glyph { SPINNER, DONE, FAILED, CANCELLED, OTHER }

    fun glyph(status: ToolBlockStatus?): Glyph = when (status) {
        ToolBlockStatus.RUNNING, ToolBlockStatus.STREAMING, ToolBlockStatus.PENDING -> Glyph.SPINNER
        ToolBlockStatus.SUCCESS -> Glyph.DONE
        ToolBlockStatus.FAILED, ToolBlockStatus.TIMEOUT -> Glyph.FAILED
        ToolBlockStatus.CANCELLED -> Glyph.CANCELLED
        null -> Glyph.OTHER
    }

    fun title(block: AssistantBlock): String = block.toolTitle.ifEmpty { block.toolName }

    /** The page after an arrow tap. Two taps in one frame must not leave the list. */
    fun step(current: Int, delta: Int, count: Int): Int = (current + delta).coerceIn(0, maxOf(count - 1, 0))

    data class Pages(val canGoBack: Boolean, val label: String, val canGoForward: Boolean)

    fun pages(current: Int, count: Int): Pages? =
        if (count <= 1) null else Pages(current > 0, "${current + 1}/$count", current < count - 1)

    fun startPaddingDp(previewEnabled: Boolean): Float = if (previewEnabled) THUMB_WIDTH_DP + THUMB_INSET_DP + 8f else 12f

    /** Room for the part of the thumbnail that rises above the bar. */
    fun topPaddingDp(previewEnabled: Boolean): Float = if (previewEnabled) THUMB_HEIGHT_DP - BAR_DP else 0f

    /** A browser step without its own screenshot shows the latest earlier browser screenshot. */
    fun borrowedScreenshot(blocks: List<AssistantBlock>, shown: AssistantBlock): String? {
        if (shown.toolName != "browser_use" || shown.imageFilePath != null) return null
        val at = blocks.indexOfFirst { it.id == shown.id }
        if (at <= 0) return null
        return blocks.subList(0, at).lastOrNull { it.toolName == "browser_use" && it.imageFilePath != null }?.imageFilePath
    }
}

/** The text a tool thumbnail previews. */
internal object ToolThumbnailText {

    const val TAIL_LINES = 12
    const val DIFF_LINES = 5

    fun tail(text: String): String = text.lines().takeLast(TAIL_LINES).joinToString("\n")

    /** The last five removed lines then the last five added lines. */
    fun diff(removed: String, added: String): List<Pair<Boolean, String>> {
        fun side(text: String, isAdd: Boolean, mark: String) =
            if (text.isEmpty()) emptyList() else text.lines().takeLast(DIFF_LINES).map { isAdd to "$mark $it" }
        return side(removed, false, "-") + side(added, true, "+")
    }

    /** The file name of [path], or null when it has none (the caller labels by tool). */
    fun fileName(path: String): String? = path.substringAfterLast('/').ifEmpty { null }

    /** What a write is writing: its argument (complete or still streaming), else the tool output. */
    fun writtenText(argument: String, partialArgument: String?, output: String): String =
        argument.ifEmpty { partialArgument.orEmpty() }.ifEmpty { output }

    fun isFileTool(toolName: String): Boolean = toolName == "file_read" || toolName == "file_write"

    /** The live CPU / memory ribbon rides on a running shell command's thumbnail. */
    fun showsResourceRibbon(toolName: String, status: ToolBlockStatus?): Boolean = toolName == "shell_execute" && ToolBar.isActive(status)
}

/**
 * Tool input as a thumbnail reads it. While the model streams the input it is not valid JSON yet,
 * and a failed parse per tick is the costly part of a large write, so only finished input is
 * parsed. Until then every field is read from the raw text.
 */
internal class ThumbnailInput private constructor(val raw: String, private val parsed: JSONObject?) {

    /** The parsed object, for callers that take one; empty while the input streams. */
    val json: JSONObject get() = parsed ?: JSONObject()

    /** By value, as produceState compares its keys: another call can carry equal input in a new string. */
    fun isFor(input: String): Boolean = raw == input

    fun text(key: String): String =
        parsed?.optString(key, "").orEmpty().ifEmpty { ToolInputJson.partialString(key, raw).orEmpty() }

    companion object {
        fun parses(status: ToolBlockStatus?): Boolean = status != ToolBlockStatus.STREAMING

        fun unparsed(raw: String): ThumbnailInput = ThumbnailInput(raw, null)

        /** Blocking on long input: call it off the main thread. */
        fun parsed(raw: String): ThumbnailInput = ThumbnailInput(raw, ToolArgs.parse(raw))
    }
}

/** One capsule of the inline thinking-level picker. */
internal data class ThinkingCapsule(val level: ThinkingLevel, val highlighted: Boolean, val clamped: Boolean)

internal object ThinkingCapsules {

    /**
     * Each level the model offers. The chat's level is highlighted; when it is above what this model
     * reaches, the model's top level is highlighted as clamped instead (orange with an up arrow).
     */
    fun of(current: ThinkingLevel, available: List<ThinkingLevel>): List<ThinkingCapsule> {
        val top = available.lastOrNull { it != ThinkingLevel.OFF }
        val clamped = top != null && current.isEnabled && current.rank > top.rank
        return available.map { level ->
            val clampHere = clamped && level == top
            ThinkingCapsule(level, highlighted = level == current || clampHere, clamped = clampHere)
        }
    }

    /** Tapping the highlighted capsule turns thinking off; any other selects it. */
    fun tapped(capsule: ThinkingCapsule): ThinkingLevel = if (capsule.highlighted) ThinkingLevel.OFF else capsule.level
}

/** Colour roles of the composer's round buttons. */
internal enum class CircleTint {
    ICON_BG, ICON_BORDER, TRANSPARENT,
    /** The theme's primary, and at 15%. */
    PRIMARY, PRIMARY_WASH,
    /** The send colour, and at 12%. */
    SEND, SEND_WASH,
    ON_SURFACE_VARIANT, ON_SURFACE_VARIANT_DISABLED,
}

internal object CircleLooks {

    data class Mic(
        val background: CircleTint,
        val tint: CircleTint,
        val border: CircleTint,
        val keyboardGlyph: Boolean,
        val label: Label,
    ) {
        enum class Label { VOICE, STOP_RECORDING, KEYBOARD }
    }

    /** Recording washes the circle in the primary colour; in voice mode the slot switches back to the keyboard. */
    fun mic(recording: Boolean, enabled: Boolean, voiceActive: Boolean): Mic = Mic(
        background = if (recording) CircleTint.PRIMARY_WASH else CircleTint.ICON_BG,
        tint = when {
            recording -> CircleTint.PRIMARY
            !enabled -> CircleTint.ON_SURFACE_VARIANT_DISABLED
            else -> CircleTint.ON_SURFACE_VARIANT
        },
        border = if (recording) CircleTint.TRANSPARENT else CircleTint.ICON_BORDER,
        keyboardGlyph = voiceActive,
        label = when {
            voiceActive -> Mic.Label.KEYBOARD
            recording -> Mic.Label.STOP_RECORDING
            else -> Mic.Label.VOICE
        },
    )

    /** An on/off circle ([active] non-null) is washed and outlined in the send colour while on. */
    fun toggle(active: Boolean?): Pair<CircleTint, CircleTint> =
        if (active == true) CircleTint.SEND_WASH to CircleTint.SEND else CircleTint.ICON_BG to CircleTint.ICON_BORDER
}
