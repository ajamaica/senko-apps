package com.usesenko.app.decks.office

import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoOpacity
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoSpace

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.outlined.FormatBold
import androidx.compose.material.icons.outlined.FormatItalic
import androidx.compose.material.icons.outlined.FormatStrikethrough
import androidx.compose.material.icons.outlined.FormatUnderlined
import androidx.compose.material.icons.outlined.KeyboardHide
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.LayoutDirection
import com.usesenko.app.R
import com.usesenko.app.office.editor.hand
import com.usesenko.app.ui.direction.numberedListGlyph

/**
 * The bar's buttons (tag suffix, the format the editor saves with, label) and its pure rules. iOS twin:
 * SlidesKeyboardBar.Item and DeckNativeText.textFormat / DeckTextEditor.paragraphs.
 */
object SlidesKeyboardBarItems {
    val ITEMS: List<Triple<String, String, Int>> = listOf(
        Triple("bold", "format.bold", R.string.office_bold),
        Triple("italic", "format.italic", R.string.office_italic),
        Triple("underline", "format.underline", R.string.office_underline),
        Triple("strike", "format.strikethrough", R.string.office_strike),
        Triple("bullets", "format.bullets", R.string.office_bullets),
        Triple("numbering", "format.numbering", R.string.office_numbering),
    )

    fun isOn(tag: String, format: SlideSelectionFormat): Boolean = when (tag) {
        "bold" -> format.bold
        "italic" -> format.italic
        "underline" -> format.underline
        "strike" -> format.strike
        "bullets" -> format.bullets
        "numbering" -> format.numbering
        else -> false
    }

    /**
     * The explicit On/Off a button (or Ctrl+B/I/U) sends: the opposite of what the bar shows, as the ribbon sends it. The
     * engine's plain toggle follows the range's first character, so a half-bold range starting bold (shown Off) would
     * otherwise turn all Off.
     */
    fun turnsOn(command: String, shown: SlideSelectionFormat): Boolean =
        !(ITEMS.firstOrNull { it.second == command }?.let { isOn(it.first, shown) } ?: false)

    enum class Style { BOLD, ITALIC, UNDERLINE, STRIKE }

    /** One styled stretch of the text view's text, [start] to [end] (exclusive). */
    data class Span(val style: Style, val start: Int, val end: Int)

    /** Bold, italic, underline and strikethrough as the text view shows them at its selection. */
    data class Local(val bold: Boolean, val italic: Boolean, val underline: Boolean, val strike: Boolean)

    /**
     * B/I/U/S at the selection [start]+[length] of a text [textLength] long, read from the view's own [spans] (no engine
     * call). At a caret, the character before it (the first character at the start). Over a range, a format is On only
     * when every character has it, so a mixed range is Off, as PowerPoint shows it. Empty text: null (the engine's state).
     */
    fun local(textLength: Int, spans: List<Span>, start: Int, length: Int): Local? {
        if (textLength <= 0) return null
        val from = start.coerceIn(0, textLength)
        val to = (start + length).coerceIn(from, textLength)
        val (a, b) = if (to > from) from to to else (if (from > 0) from - 1 else 0).let { it to it + 1 }
        fun covered(style: Style): Boolean {
            var reached = a
            for (span in spans.filter { it.style == style && it.end > it.start }.sortedBy { it.start }) {
                if (span.start > reached) break
                reached = maxOf(reached, span.end)
                if (reached >= b) return true
            }
            return reached >= b
        }
        return Local(covered(Style.BOLD), covered(Style.ITALIC), covered(Style.UNDERLINE), covered(Style.STRIKE))
    }

    /** The formats a tap at a caret keeps for the text typed there next (the paragraph formats save at once). */
    val TYPING_COMMANDS: Set<String> = setOf("format.bold", "format.italic", "format.underline", "format.strikethrough")

    /**
     * Whether the editor puts the engine's draft text in the view for an answer at [revision]: the view still shows what it
     * last sent and this is that send's answer (newer than the draft it went out from, [lastSubmittedBase]), or the view
     * still shows the previous draft. An earlier send's answer that lands after a later send went out is not adopted, so
     * the view never goes back to older text (Task 14).
     */
    fun adoptsDraft(text: String, lastSubmitted: String, lastSubmittedBase: Long, previousDraft: String, revision: Long): Boolean =
        (text == lastSubmitted && revision > lastSubmittedBase) || text == previousDraft

    /** The typing pause has nothing to save: the engine has the [text] and no formats are pending over typed text. */
    fun typingSaved(text: String, draft: String, typing: Typing?): Boolean =
        text == draft && typing?.let { it.typed && it.styles.isNotEmpty() } != true

    /**
     * Formats chosen at a caret for the text typed there next, like iOS typingAttributes: [anchor] is where the caret was,
     * [end] the end of what has been typed since, [styles] each command's On/Off.
     */
    data class Typing(val anchor: Int, val end: Int, val styles: Map<String, Boolean>) {
        val typed: Boolean get() = end > anchor
        fun with(command: String, on: Boolean): Typing = copy(styles = styles + (command to on))
        /**
         * After an edit that replaced [before] characters at [start] with [count] (typing, an IME's composing text, a
         * backspace): the typing grown or shrunk by it, or null when the edit was elsewhere, which ends the pending formats.
         */
        fun edited(start: Int, before: Int, count: Int): Typing? =
            if (start >= anchor && start + before == end) copy(end = start + count) else null
        /**
         * The typed text where an edit outside it (not [edited]) left it: moved by an edit before it, unchanged by one after
         * it, null when the edit cut into it.
         */
        fun shifted(start: Int, before: Int, count: Int): Typing? = when {
            start + before <= anchor -> copy(anchor = anchor + count - before, end = end + count - before)
            start >= end -> this
            else -> null
        }
    }

    /** [local] with the pending [typing] formats while the caret ([start], [length]) sits at the end of what was typed. */
    fun typing(local: Local?, typing: Typing?, start: Int, length: Int): Local? {
        if (typing == null || length != 0 || start != typing.end) return local
        val base = local ?: Local(bold = false, italic = false, underline = false, strike = false)
        return Local(
            typing.styles["format.bold"] ?: base.bold, typing.styles["format.italic"] ?: base.italic,
            typing.styles["format.underline"] ?: base.underline, typing.styles["format.strikethrough"] ?: base.strike,
        )
    }

    /**
     * Which engine selection the text editor takes from a save's answer (Task 13 review M1). The engine answers with the
     * selection that save was sent with. It is taken only when the answer is newer than the draft the latest send was based
     * on and the caret still sits where that send left it; otherwise the caret the user has moved since wins (no snap-back).
     * Once that answer is consumed nothing is in flight, so a newer engine selection (one the editor didn't send) is taken.
     */
    class EngineSelection {
        private var base = -1L
        private var sent: Pair<Int, Int>? = null

        /** A save went out from the draft at [revision] with [selection]. */
        fun sent(revision: Long, selection: Pair<Int, Int>) { base = revision; sent = selection }

        /** The selection to put in the view for the answer at [revision], or null to keep the view's [caret]. */
        fun take(revision: Long, engine: Pair<Int, Int>, caret: Pair<Int, Int>): Pair<Int, Int>? {
            if (revision <= base) return null
            val awaited = sent
            base = revision; sent = null
            return if (awaited != null && caret != awaited) null else engine
        }
    }

    /** What the bar shows: B/I/U/S from the text view ([local]) over the engine's [format], whose Bullets and Numbering stay. */
    fun shown(format: SlideSelectionFormat, local: Local?): SlideSelectionFormat =
        local?.let { format.copy(bold = it.bold, italic = it.italic, underline = it.underline, strike = it.strike) } ?: format

    /**
     * The paragraphs the selection starts and ends in (their indexes): typing within one paragraph keeps the value and
     * crossing into another changes it. Counts LF, CR and U+2029, as iOS does.
     */
    fun paragraphs(text: String, start: Int, length: Int): List<Int> {
        fun index(offset: Int): Int {
            val end = offset.coerceIn(0, text.length)
            var count = 0
            for (i in 0 until end) if (text[i] == '\n' || text[i] == '\r' || text[i] == '\u2029') count++
            return count
        }
        return listOf(index(start), index(start + length))
    }
}

/**
 * The keyboard bar while editing slide text (spec §4.3; ruling 13): B · I · U · S · Bullets · Numbering, then Hide Keyboard,
 * above the software keyboard. It is Docs' bar without Draft. Each toggle is a switch to TalkBack (On/Off) and asks the editor to
 * save with its format; [format] is what the bar shows (SlidesKeyboardBarItems.shown). The editor leaves it out while a
 * hardware keyboard is attached. Glyphs are fixed dp at every font scale (names in content descriptions and tooltips),
 * so the seven 48 dp buttons fit a 360 dp phone. `surface` fill, no glass. Style 1.0: the format tool's tile (radius `md`, ember at
 * `opacity.toneFill` when on, a 24 dp glyph) at the bar's own 48 dp switches, which SenkoToolButton (a 44 slot, a button
 * with On/Off) does not have. iOS twin: SlidesKeyboardBar.swift.
 */
@Composable
internal fun SlidesKeyboardBar(format: SlideSelectionFormat, enabled: Boolean, onFormat: (String) -> Unit, onHide: () -> Unit) {
    val on = stringResource(R.string.office_toggle_on)
    val off = stringResource(R.string.office_toggle_off)
    val ink = MaterialTheme.colorScheme.onSurface
    Row(
        Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surface).padding(horizontal = SenkoSpace.s4),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(Modifier.weight(1f).horizontalScroll(rememberScrollState())) {
            SlidesKeyboardBarItems.ITEMS.forEach { (tag, command, label) ->
                val selected = SlidesKeyboardBarItems.isOn(tag, format)
                val name = stringResource(label)
                val tint = when { !enabled -> ink.copy(alpha = SenkoOpacity.disabled); selected -> MaterialTheme.colorScheme.primary; else -> ink }
                SlidesTip(name) { tip ->
                    Box(
                        Modifier.size(SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md)).then(tip)
                            .background(if (selected) MaterialTheme.colorScheme.primary.copy(alpha = SenkoOpacity.toneFill) else Color.Transparent)
                            .toggleable(value = selected, enabled = enabled, role = Role.Switch) { onFormat(command) }.hand()
                            .semantics { contentDescription = name; stateDescription = if (selected) on else off }
                            .testTag("slides.keyboard.$tag"),
                        contentAlignment = Alignment.Center,
                    ) { Icon(icon(tag, LocalLayoutDirection.current), null, Modifier.size(SenkoIconSize.large), tint = tint) }
                }
            }
        }
        val hide = stringResource(R.string.deck_hide_keyboard)
        SlidesTip(hide) { tip ->
            Box(
                Modifier.size(SenkoControl.hitArea).clip(RoundedCornerShape(SenkoRadius.md)).then(tip).clickable(role = Role.Button, onClick = onHide).hand()
                    .semantics { contentDescription = hide }.testTag("slides.keyboard.hide"),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Outlined.KeyboardHide, null, Modifier.size(SenkoIconSize.large), tint = ink) }
        }
    }
}

private fun icon(tag: String, direction: LayoutDirection): ImageVector = when (tag) {
    "bold" -> Icons.Outlined.FormatBold
    "italic" -> Icons.Outlined.FormatItalic
    "underline" -> Icons.Outlined.FormatUnderlined
    "strike" -> Icons.Outlined.FormatStrikethrough
    "bullets" -> Icons.AutoMirrored.Outlined.FormatListBulleted
    else -> numberedListGlyph(direction)
}
