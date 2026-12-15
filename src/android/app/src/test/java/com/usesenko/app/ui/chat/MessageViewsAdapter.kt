package com.usesenko.app.ui.chat

import com.usesenko.app.ui.chat.messages.AssistantMessagePlan
import com.usesenko.app.ui.chat.messages.AssistantRow
import com.usesenko.app.ui.chat.messages.BrowserPages
import com.usesenko.app.ui.chat.messages.FileGlyph
import com.usesenko.app.ui.chat.messages.InfoDivider
import com.usesenko.app.ui.chat.messages.MessageIcons
import com.usesenko.app.ui.chat.messages.MessageMenus
import com.usesenko.app.ui.chat.messages.ResumeBannerText
import com.usesenko.app.ui.chat.messages.SwipeHintLook
import com.usesenko.app.ui.chat.messages.ThinkingRules
import com.usesenko.app.ui.chat.messages.ToolArgs
import com.usesenko.app.ui.chat.messages.ToolClipboardText
import com.usesenko.app.ui.chat.messages.ToolOutputReveal
import com.usesenko.app.ui.chat.messages.ToolPillModel
import com.usesenko.app.ui.chat.messages.ToolSheetAction
import com.usesenko.app.ui.chat.messages.ToolSheetBody
import com.usesenko.app.ui.chat.messages.ToolSheetPager
import com.usesenko.app.ui.chat.messages.ToolSizes
import com.usesenko.app.ui.chat.messages.ToolStatusLook
import com.usesenko.app.ui.chat.messages.UserAttachments
import com.usesenko.app.ui.chat.messages.UserBubbleRules

/**
 * NEW-code adapter for [MessageViewsCharacterisationTest]: the characterisation API on top of the
 * slice C2 pure types (ui/chat/messages). The OLD-code twin (scratch only) answers the same calls
 * from the pre-rewrite functions and from the decision expressions lifted verbatim out of the old
 * composables. Answers are plain strings / numbers / icon names so both sides compare equal.
 */
internal object MessageViewsAdapter {

    // ── tool status ──
    fun pillTint(s: ToolBlockStatus?): String = ToolStatusLook.pillTint(s).name.lowercase()
    fun pillErrorGlyph(s: ToolBlockStatus?): Boolean = ToolStatusLook.pillUsesErrorGlyph(s)
    fun pillStateLabel(s: ToolBlockStatus?): Int? = ToolStatusLook.pillStateLabel(s)
    fun pillLive(s: ToolBlockStatus?): Boolean = ToolStatusLook.isLive(s)
    fun sheetGlyph(s: ToolBlockStatus?): String = MessageIcons.sheetStatus(ToolStatusLook.sheetStatus(s).glyph).name
    fun sheetTint(s: ToolBlockStatus?): String = ToolStatusLook.sheetStatus(s).tint.name.lowercase()
    fun sheetLabel(s: ToolBlockStatus?): Int = ToolStatusLook.sheetStatus(s).label

    // ── tool pill ──
    fun pillTitle(b: AssistantBlock): String = ToolPillModel.of(b, false, false, false).title
    fun pillDuration(b: AssistantBlock): String? = ToolPillModel.of(b, false, false, false).duration
    fun pillShowsStop(b: AssistantBlock, hasStop: Boolean): Boolean = ToolPillModel.of(b, hasStop, false, false).showsStop
    fun pillLongPress(hasRerun: Boolean, hasCopy: Boolean): Boolean =
        ToolPillModel.of(AssistantBlock("x", "tool_use"), false, hasRerun, hasCopy).longPressOpensMenu
    /** Menu entries as "label|icon|destructive". */
    fun pillMenu(hasRerun: Boolean, hasCopy: Boolean): List<String> =
        ToolPillModel.of(AssistantBlock("x", "tool_use"), false, hasRerun, hasCopy).menu.map(::entry)
    private fun entry(item: com.usesenko.app.ui.chat.messages.MessageMenuItem): String =
        "${MessageIcons.menuLabel(item)}|${MessageIcons.menuIcon(item).name}|${MessageIcons.menuIsDestructive(item)}"
    fun menuWidth(screenDp: Int): Int = MessageMenus.widthDp(screenDp)
    fun clipboard(b: AssistantBlock): String = formatToolDetailsForClipboard(b)
    fun clipboardDirect(b: AssistantBlock): String = ToolClipboardText.of(b)

    // ── tool sheet ──
    fun shellCommand(b: AssistantBlock): String =
        extractShellCommand(try { org.json.JSONObject(b.toolArgs) } catch (_: Exception) { org.json.JSONObject() }, b)
    fun partial(key: String, json: String): String? = extractPartialJsonString(key, json)
    /** "iconName|contentDescription" of the sheet's action button. */
    fun actionKind(toolName: String): String =
        ToolSheetAction.kind(toolName).let { "${MessageIcons.sheetAction(it).name}|${MessageIcons.sheetActionLabel(it)}" }
    fun actionUrl(b: AssistantBlock, all: List<AssistantBlock>): String = BrowserPages.actionUrl(b, all, ToolArgs(b.toolArgs))
    fun tap(b: AssistantBlock, all: List<AssistantBlock>): String = when (val t = ToolSheetAction.tap(b, all, ToolArgs(b.toolArgs))) {
        is ToolSheetAction.Tap.OpenTerminal -> "terminal:${t.command}"
        is ToolSheetAction.Tap.OpenBrowser -> "browser:${t.url}"
        is ToolSheetAction.Tap.Copy -> "copy:${t.text}"
        ToolSheetAction.Tap.Nothing -> "none"
    }
    fun pageUrl(b: AssistantBlock, all: List<AssistantBlock>): String =
        (ToolSheetBody.of(b, all, ToolArgs(b.toolArgs), false) as ToolSheetBody.Browser).pageUrl
    fun browserAction(b: AssistantBlock): String =
        (ToolSheetBody.of(b, listOf(b), ToolArgs(b.toolArgs), false) as ToolSheetBody.Browser).action
    fun screenshotPaths(b: AssistantBlock, all: List<AssistantBlock>): List<String> = BrowserPages.screenshotPaths(b, all)

    /** "path|fileName|old|new|size|detail|footer" for a file_edit sheet; size "STREAMING" while live. */
    fun fileEdit(b: AssistantBlock, live: Boolean): String {
        val e = ToolSheetBody.of(b, listOf(b), ToolArgs(b.toolArgs), live) as ToolSheetBody.FileEdit
        val size = if (live) "STREAMING" else ToolSizes.diff(e.byteCount)
        val title = e.fileName.ifEmpty { "(file)" }
        return listOf(e.path, title, e.removed, e.added, size, e.resultDetail, e.showsFooter(live)).joinToString("|")
    }
    fun diffLines(b: AssistantBlock): List<String> {
        val e = ToolSheetBody.of(b, listOf(b), ToolArgs(b.toolArgs), false) as ToolSheetBody.FileEdit
        return com.usesenko.app.ui.chat.messages.DiffLines.of(e.removed, e.added).map { it.text }
    }

    /** "title|icon|body|trailing" for file_read / file_write / memory_* sheets ("KW:" marks the keyword prefix). */
    fun editor(b: AssistantBlock): String {
        val e = ToolSheetBody.of(b, listOf(b), ToolArgs(b.toolArgs), false) as ToolSheetBody.Editor
        val icon = MessageIcons.editor(e.glyph).name
        val body = (e.keywords?.let { "KW:$it\n\n" } ?: "") + e.body
        return listOf(e.title, icon, body, e.trailing).joinToString("|")
    }
    fun sheetBodyKind(toolName: String): String =
        ToolSheetBody.of(AssistantBlock("x", "tool_use", toolName = toolName), emptyList(), ToolArgs(""), false)::class.simpleName!!
    fun editorSize(text: String): String? = ToolSizes.editor(text)
    fun startIndex(requested: Int, count: Int): Int = ToolSheetPager.startIndex(requested, count)
    fun showsNav(count: Int, live: Boolean): Boolean = ToolSheetPager.showsNavigation(count, live)
    fun navEnabled(index: Int, count: Int): Pair<Boolean, Boolean> =
        ToolSheetPager.canGoBack(index) to ToolSheetPager.canGoForward(index, count)
    fun position(index: Int, count: Int): String = ToolSheetPager.position(index, count)
    fun bottomTrailing(b: AssistantBlock, live: Boolean): Pair<Boolean, Boolean> =
        ToolSheetPager.showsDuration(b, live) to ToolSheetPager.showsStartTime(b)

    // ── lazy reveal ──
    fun chunks(text: String): List<String> = ToolOutputReveal.of(text).chunks
    fun initialReveal(text: String): Int = ToolOutputReveal.of(text).initial
    fun shown(text: String, revealed: Int): String = ToolOutputReveal.of(text).shown(revealed)
    fun footer(text: String, revealed: Int): Triple<Boolean, Int, Int> = ToolOutputReveal.of(text).let {
        Triple(it.hasMore(revealed), it.moreLines(revealed), it.remainingLines(revealed))
    }
    fun grow(text: String, revealed: Int): Int = ToolOutputReveal.of(text).next(revealed)
    fun nearEnd(value: Int, max: Int): Boolean = ToolOutputReveal.nearEnd(value, max)

    // ── thinking ──
    fun thinkingLabel(n: Int): String = ThinkingRules.countLabel(n)
    fun thinkingOverCap(n: Int): Boolean = ThinkingRules.overHardCap(n)
    fun thinkingWindow(content: String): Pair<String, Boolean> = ThinkingRules.window(content).let { it.text to it.truncated }
    fun thinkingHint(content: String): Pair<Int, Int> = ThinkingRules.window(content).hintArgs(content.length)
    fun thinkingInitial(auto: Boolean, last: Boolean, streaming: Boolean): Boolean = ThinkingRules.opensExpanded(auto, last, streaming)
    fun thinkingCollapses(streaming: Boolean, touched: Boolean): Boolean = ThinkingRules.closesWhenIdle(streaming, touched)
    fun thinkingSpinner(streaming: Boolean, s: ToolBlockStatus?): Boolean = ThinkingRules.showsSpinner(streaming, s)
    fun thinkingAway(prev: Boolean, v: Int, max: Int, dragging: Boolean): Boolean = ThinkingRules.scrolledAway(prev, v, max, dragging)

    // ── assistant message (legacy whole-message renderer) ──
    fun assistantRows(m: ChatMessage): List<String> = AssistantMessagePlan.rows(m).map {
        when (it) {
            is AssistantRow.Thinking -> "thinking:${it.block.id}:${it.streaming}:${it.isLast}"
            is AssistantRow.Info -> "info:${it.block.id}"
            is AssistantRow.Text -> "text:${it.block.id}:${it.streaming}"
            is AssistantRow.Tool -> "tool:${it.block.id}"
            AssistantRow.Typing -> "typing"
            is AssistantRow.Legacy -> "legacy:${it.streaming}"
            is AssistantRow.Error -> "error:${it.message}"
        }
    }
    fun assistantToolCalls(m: ChatMessage): List<String> = AssistantMessagePlan.toolCalls(m).map { it.id }

    // ── user bubble ──
    fun userTopPadding(precededByUser: Boolean): Int = UserBubbleRules.topPaddingDp(precededByUser)
    fun userShowsAttachments(images: Int, names: Int): Boolean = UserBubbleRules.showsAttachments(images, names)
    fun userShowsText(content: String): Boolean = UserBubbleRules.showsText(content)
    fun userShowsWithdraw(queued: Boolean, hasWithdraw: Boolean): Boolean = UserBubbleRules.showsWithdraw(queued, hasWithdraw)
    fun userMenu(retry: Boolean, edit: Boolean, delete: Boolean): List<String> = UserBubbleRules.menu(retry, edit, delete).map(::entry)

    /** "images=[caption…] files=[name@uri…]" with Strings standing in for URIs. */
    fun attachments(images: List<String>, names: List<String>, fileUris: List<String>): String =
        UserAttachments.of(images, names, fileUris).let { a ->
            "images=${a.images.map { "${it.uri}:${it.caption}" }} files=${a.files.map { "${it.name}@${it.uri}" }}"
        }
    fun fileGlyph(name: String): String = MessageIcons.file(FileGlyph.of(name)).name

    // ── notices ──
    fun infoGlyph(kind: String): String = MessageIcons.notice(InfoDivider.glyph(kind)).name
    fun infoHasDetail(payload: String): Boolean = InfoDivider.hasDetail(payload)
    fun infoLayout(total: Int, label: Int, gap: Int): List<Int> =
        InfoDivider.layout(total, label, gap).let { listOf(it.labelMaxWidth, it.ruleWidth, it.labelX, it.secondRuleX) }
    fun resumeText(crashed: Boolean): Int = ResumeBannerText.message(crashed)
    fun swipe(progress: Float, arm: Float, enqueue: Boolean): List<Any>? =
        SwipeHintLook.of(progress, arm, enqueue)?.let { listOf(it.rootAlpha, it.capsuleAlpha, it.scale, it.label) }
}
