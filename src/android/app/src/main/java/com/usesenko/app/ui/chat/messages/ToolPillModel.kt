package com.usesenko.app.ui.chat.messages

import com.usesenko.app.ui.chat.AssistantBlock
import java.util.Locale

/** The entries of a long-press menu on a chat row, in display order. */
internal enum class MessageMenuItem { COPY, RETRY, EDIT, DELETE_FROM_HERE, RERUN_FROM_HERE, COPY_TOOL_DETAILS }

/** Shared sizing of the long-press menus on user bubbles and tool pills. */
internal object MessageMenus {
    /** The menus want 220 dp but never more than the screen is wide. */
    const val PREFERRED_WIDTH_DP = 220

    fun widthDp(screenWidthDp: Int): Int = minOf(PREFERRED_WIDTH_DP, screenWidthDp)

    /** Gap between the anchor and the menu, mirrored when it flips above. */
    const val OFFSET_Y_DP = 6
}

/**
 * Everything the tool pill in the chat list decides from its block and from
 * which callbacks the host passed (a null callback hides its action).
 */
internal data class ToolPillModel(
    val title: String,
    val isLive: Boolean,
    val tint: ToolStatusLook.Tint,
    val usesErrorGlyph: Boolean,
    val stateLabel: Int?,
    val duration: String?,
    val showsStop: Boolean,
    val menu: List<MessageMenuItem>,
) {
    /** Long-press only does something when the menu has an entry. */
    val longPressOpensMenu: Boolean get() = menu.isNotEmpty()

    companion object {
        fun of(
            block: AssistantBlock,
            canStop: Boolean,
            canRerun: Boolean,
            canCopyDetails: Boolean,
            locale: Locale = Locale.getDefault(Locale.Category.FORMAT),
        ): ToolPillModel {
            val live = ToolStatusLook.isLive(block.toolStatus)
            return ToolPillModel(
                title = block.toolTitle.ifEmpty { block.toolName },
                isLive = live,
                tint = ToolStatusLook.pillTint(block.toolStatus),
                usesErrorGlyph = ToolStatusLook.pillUsesErrorGlyph(block.toolStatus),
                stateLabel = ToolStatusLook.pillStateLabel(block.toolStatus),
                duration = if (live) null else pillDuration(block.durationMs, locale),
                showsStop = live && canStop,
                menu = buildList {
                    if (canRerun) add(MessageMenuItem.RERUN_FROM_HERE)
                    if (canCopyDetails) add(MessageMenuItem.COPY_TOOL_DETAILS)
                },
            )
        }

        /**
         * "0.4s" under ten seconds, "12s" from there (iOS format). Null when no
         * duration was recorded. The decimal separator follows [locale].
         */
        fun pillDuration(durationMs: Long, locale: Locale = Locale.getDefault(Locale.Category.FORMAT)): String? {
            if (durationMs <= 0) return null
            val seconds = durationMs / 1000.0
            val pattern = if (seconds < 10) "%.1fs" else "%.0fs"
            return String.format(locale, pattern, seconds)
        }
    }
}
