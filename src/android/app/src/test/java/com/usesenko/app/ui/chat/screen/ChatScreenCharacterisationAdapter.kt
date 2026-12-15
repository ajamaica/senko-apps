package com.usesenko.app.ui.chat.screen

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.chat.AssistantBlock
import com.usesenko.app.ui.chat.ChatMessage
import com.usesenko.app.ui.chat.FlatChatItem
import com.usesenko.app.ui.chat.ScrollFollowKey
import com.usesenko.app.ui.chat.StreamingDelta
import com.usesenko.app.ui.chat.ToolBlockStatus
import kotlinx.coroutines.runBlocking

/**
 * NEW-TREE adapter: the characterisation tests' vocabulary mapped onto the rewritten chat screen's
 * pure types (ui/chat/screen). The old tree swaps in a copy that wraps the pre-rewrite inline code
 * verbatim, so both trees answer the same tests.
 */
internal object ChatScreenCharacterisationAdapter {

    const val TREE = "new"

    // ─── F17 send button ──────────────────────────────────────────────────
    fun sendState(text: String, attachments: Int, streaming: Boolean): String =
        ComposerSendRules.buttonState(text, attachments, streaming).name

    fun sendTag(text: String, attachments: Int, streaming: Boolean): String =
        ComposerSendRules.testTag(ComposerSendRules.buttonState(text, attachments, streaming))

    // ─── D1–D6 ────────────────────────────────────────────────────────────
    fun isNearBottom(firstIdx: Int, firstOff: Int, thresholdPx: Float) = ChatScrollRules.isNearBottom(firstIdx, firstOff, thresholdPx)
    fun contentOverflows(canFwd: Boolean, canBwd: Boolean, total: Int, visibleSizes: List<Int>, vpStart: Int, vpEnd: Int) =
        ChatScrollRules.overflows(canFwd, canBwd, total, visibleSizes, vpStart, vpEnd)
    fun avgItemSize(sizes: Collection<Int>) = ChatScrollRules.meanSize(sizes)
    fun awayAfterDragStop(near: Boolean) = ChatScrollRules.awayAfterDragStop(near)
    fun awayAfterNearBottomChange(near: Boolean, away: Boolean, now: Long, lastInterrupt: Long) =
        ChatScrollRules.awayOnReachingBottom(near, away, now, lastInterrupt)
    fun awayAfterImeChange(away: Boolean, near: Boolean) = ChatScrollRules.awayAfterImeChange(away, near)

    // ─── D9 ───────────────────────────────────────────────────────────────
    fun followKey(msgs: List<ChatMessage>, stream: Map<String, StreamingDelta>): ScrollFollowKey? = ChatScrollRules.followKey(msgs, stream)
    fun followAllowed(streaming: Boolean, away: Boolean, scrolling: Boolean, now: Long, lastInterrupt: Long) =
        ChatScrollRules.followAllowed(streaming, away, scrolling, now, lastInterrupt)
    fun followAction(firstIdx: Int, firstOff: Int, avg: Int): String = when (ChatScrollRules.followMove(firstIdx, firstOff, avg)) {
        ChatScrollRules.FollowMove.NONE -> "none"
        ChatScrollRules.FollowMove.SNAP -> "cold"
        ChatScrollRules.FollowMove.GLIDE -> "glide"
    }
    fun glideStep(firstIdx: Int, firstOff: Int, avgItem: Int) = ChatScrollRules.glideStep(firstIdx, firstOff, avgItem)

    // ─── D10–D15 ──────────────────────────────────────────────────────────
    fun streamEndFirstPin(away: Boolean, scrolling: Boolean, now: Long, lastInterrupt: Long) =
        ChatScrollRules.streamEndPinAllowed(away, scrolling, now, lastInterrupt)
    fun streamEndLatePin(away: Boolean, scrolling: Boolean, firstIdx: Int, now: Long, lastInterrupt: Long) =
        ChatScrollRules.lateRepinNeeded(away, scrolling, firstIdx, now, lastInterrupt)

    fun layoutDrift(away: Boolean, scrolling: Boolean, near: Boolean, bottomOffset: Int?, offsetAfterSnap: Int?): List<String> {
        if (!ChatScrollRules.bottomRowDrifted(away, scrolling, near, bottomOffset)) return emptyList()
        val out = mutableListOf("LAYOUT-DRIFT-SNAP")
        if (offsetAfterSnap != null && offsetAfterSnap < 0) out += "LAYOUT-DRIFT-CLIP(${offsetAfterSnap.toFloat()})"
        return out
    }

    fun settleAfterScrollEnd(inProgress: Boolean, away: Boolean, near: Boolean, streaming: Boolean): Pair<Boolean, Boolean> {
        if (inProgress) return false to away
        val r = ChatScrollRules.onScrollEnded(away, near, streaming)
        return r.repin to r.away
    }

    fun armOnLeavingBottom(near: Boolean, away: Boolean, streaming: Boolean, now: Long, lastStreamEnd: Long): Pair<String, Boolean> =
        when (val r = ChatScrollRules.onLeftBottom(near, away, streaming, now, lastStreamEnd)) {
            ChatScrollRules.LeftBottom.Armed -> "ARMED" to true
            is ChatScrollRules.LeftBottom.Suppressed -> "SUPPRESSED:${r.reason}" to away
            ChatScrollRules.LeftBottom.Unchanged -> "NONE" to away
        }

    fun trailingPin(newest: FlatChatItem?, lastKey: String?, away: Boolean, scrolling: Boolean, now: Long, lastInterrupt: Long, lastUserAppend: Long, streaming: Boolean) =
        ChatScrollRules.trailingPin(newest, lastKey, away, scrolling, now, lastInterrupt, lastUserAppend, streaming)

    fun reservePin(away: Boolean, near: Boolean, now: Long, lastUserAppend: Long) = ChatScrollRules.reservePin(away, near, now, lastUserAppend)

    // ─── D16 ──────────────────────────────────────────────────────────────
    fun floatingToolBlocks(msgs: List<ChatMessage>, stream: Map<String, StreamingDelta>): List<String> = FloatingTools.blocks(msgs, stream).map { it.id }
    fun hasFloatingTools(messages: List<ChatMessage>, streamingById: Map<String, StreamingDelta>, isStreaming: Boolean) =
        FloatingTools.present(messages, streamingById, isStreaming)
    fun bottomReserveDp(hasFloatingTools: Boolean) = FloatingTools.bottomReserveDp(hasFloatingTools)
    fun toolBarShown(isStreaming: Boolean, toolBlocks: Int) = FloatingTools.barShown(isStreaming, toolBlocks)

    // ─── D23 ──────────────────────────────────────────────────────────────
    fun upButtonShown(hasMessages: Boolean, near: Boolean) = ScrollButtons.upShown(hasMessages, near)
    fun downButtonShown(away: Boolean, overflows: Boolean, hasMessages: Boolean) = ScrollButtons.downShown(away, overflows, hasMessages)
    fun buttonBottomDp(hasToolBlocks: Boolean, up: Boolean) = ScrollButtons.bottomDp(hasToolBlocks, up)
    fun buttonEndDp(paneWidthDp: Float) = ScrollButtons.endDp(paneWidthDp)

    // ─── D22 ──────────────────────────────────────────────────────────────
    fun upTarget(messages: List<ChatMessage>, visible: List<Row>, vpStart: Int, vpEnd: Int, lastJumpedUserId: String?): String? =
        when (val t = UpButton.target(messages, visible.map { ListRow(it.index, it.key, it.offset, it.size) }, vpStart, vpEnd, lastJumpedUserId)) {
            UpTarget.None -> null
            UpTarget.OldestRow -> "__oldest__"
            is UpTarget.Turn -> t.userMessageId
        }

    fun seek(total: Int, visibleNow: IntRange, target: Int, windowAt: (Int) -> IntRange): Pair<List<Int>, Boolean> {
        val probes = mutableListOf<Int>()
        var window = visibleNow
        val found = runBlocking {
            UpButton.seek(
                totalItems = total,
                targetIndexNow = target.takeIf { it in visibleNow },
                scrollTo = { p -> probes += p; window = windowAt(p) },
                targetIndex = { target.takeIf { it in window } },
                highestVisibleIndex = { if (window.isEmpty()) null else window.last },
            )
        }
        return probes to (found != null)
    }

    fun landingOffset(rowSize: Int, viewportHeight: Int, beforeContentPadding: Int) =
        UpButton.topAlignedOffset(rowSize, viewportHeight, beforeContentPadding)

    // ─── D17–D19 ──────────────────────────────────────────────────────────
    private fun chrome(rec: Recorder) = object : ComposerChrome {
        override fun dismissSlashMenu() = rec.add("setInputText(dismissSlashMenu)")
        override fun dismissMentionMenu() = rec.add("dismissMentionMenu")
        override fun setAttachMenu(open: Boolean) = rec.add("showAttachMenu=$open")
        override fun setChatMenu(open: Boolean) = rec.add("showChatMenu=$open")
        override fun hideKeyboard() = rec.add("hideKeyboard")
        override fun clearFocus() = rec.add("clearFocus")
    }

    fun releaseComposer(hardwareKeyboard: Boolean, rec: Recorder) = ComposerChromeRules.releaseAfterSend(hardwareKeyboard, chrome(rec))

    private fun sendFx(hardwareKeyboard: Boolean, rec: Recorder) = object : ComposerSendEffects {
        override fun runAsSlashCommand(text: String): Boolean { rec.add("tryExecuteInputAsSlashCommand($text)"); return rec.slashResult }
        override fun stampSendTime() = rec.add("lastSendTimeMs=${rec.nowMs}")
        override fun endSlashSession() = rec.add("endSlashSessionForSend")
        override fun clearInput() = rec.add("setInputText()")
        override fun releaseComposer() = releaseComposer(hardwareKeyboard, rec)
        override fun sendMessage(text: String) = rec.add("sendMessage($text)")
        override fun noteInputMode() = rec.add("noteSendForInputModePref")
        override fun followNewTurn(source: String) {
            rec.add("userScrolledAway=false")
            rec.add("scroll($source/initial)")
            rec.add("delay(${ChatScrollRules.SECOND_PIN_DELAY_MS})")
            rec.add("scroll($source/settle)")
        }
    }

    fun performSendOrEnqueue(rawText: String, hardwareKeyboard: Boolean, rec: Recorder) = ComposerSend.sendOrEnqueue(rawText, sendFx(hardwareKeyboard, rec))

    fun performEnterSend(inputText: String, attachments: Int, hardwareKeyboard: Boolean, rec: Recorder): Boolean =
        ComposerSend.returnSend(inputText, attachments, sendFx(hardwareKeyboard, rec))

    fun noteSendForInputModePref(voiceUsed: Boolean, rec: Recorder) = InputModeNote.onSend(voiceUsed, object : InputModeEffects {
        override fun saveMode(voice: Boolean) = rec.add("saveInputMode(voice=$voice)")
        override fun resetVoiceUsed() = rec.add("voiceUsedSinceClear=false")
        override fun mineVocabulary() = rec.add("mineVocabulary")
    })

    fun hardwareKeyboard(keyboardQwerty: Boolean, hardKeyboardHiddenNo: Boolean): Boolean = ComposerChromeRules.hasHardwareKeyboard(
        keyboard = if (keyboardQwerty) android.content.res.Configuration.KEYBOARD_QWERTY else android.content.res.Configuration.KEYBOARD_NOKEYS,
        hardKeyboardHidden = if (hardKeyboardHiddenNo) android.content.res.Configuration.HARDKEYBOARDHIDDEN_NO else android.content.res.Configuration.HARDKEYBOARDHIDDEN_YES,
    )

    // ─── F3 ───────────────────────────────────────────────────────────────
    fun swipe(slop: Float, thresholdPx: Float, drags: List<Drag>, hasText: Boolean, attachments: Int, inputFocused: Boolean): SwipeOutcome {
        val tracker = SwipeToSendTracker(slop, thresholdPx)
        var haptics = 0
        val trace = drags.map { d -> tracker.onDelta(d.dx, d.dy, hasText) { haptics++ }; tracker.progress }
        val end = tracker.finish(hasText, inputFocused)
        return SwipeOutcome(trace, haptics, end.name.lowercase(), tracker.progress)
    }

    // ─── F7 / F8 ──────────────────────────────────────────────────────────
    fun isImeResidue(now: Long, lastSendTimeMs: Long, newText: String) = ComposerSendRules.isImeResidue(now, lastSendTimeMs, newText)
    fun isSoftEnterSend(oldText: String, newText: String, caret: Int, sendOnEnter: Boolean, mentionOpen: Boolean) =
        ComposerSendRules.isSoftEnterSend(oldText, newText, caret, sendOnEnter, mentionOpen)
    fun pasteRoute(length: Int, fileWriteSucceeds: Boolean): String =
        if (ComposerSendRules.pasteGoesToFile(length) && fileWriteSucceeds) "file" else "placeholder"

    fun valueChange(
        old: Pair<String, Int>, new: Pair<String, Int>, inputText: String, now: Long, lastSendTimeMs: Long,
        sendOnEnter: Boolean, mentionOpen: Boolean, fileOk: Boolean, rec: Recorder,
    ): Pair<String, Int>? {
        var shown: Pair<String, Int>? = null
        ComposerEdit.apply(
            TextFieldValue(old.first, TextRange(old.second)), TextFieldValue(new.first, TextRange(new.second)),
            inputText, now, lastSendTimeMs, sendOnEnter, mentionOpen,
            object : ComposerEditEffects {
                override fun captureReplacement(old: TextFieldValue, new: TextFieldValue) = rec.add("captureSelectionReplacement")
                override fun returnSend() = rec.add("performEnterSend")
                override fun stashAsFile(pasted: String): Boolean { rec.add("stashPastedTextAsFile(${pasted.length})"); return fileOk }
                override fun stashAsPlaceholder(pasted: String): String { rec.add("stashPastedText(${pasted.length})"); return "[Pasted#1]" }
                override fun showField(value: TextFieldValue) {
                    rec.add("field(${value.text.length},${value.selection.end})")
                    shown = value.text to value.selection.end
                }
                override fun publishText(text: String) { rec.add("setInputText($text)"); rec.add("updateSlashMenuState($text)") }
                override fun refreshMentions(text: String, caret: Int) = rec.add("updateMentionMenuState($text,$caret)")
            },
        )
        return shown
    }

    fun key(
        key: String, keyDown: Boolean, shift: Boolean, slashOpen: Boolean, hasFirstSlash: Boolean,
        mentionOpen: Boolean, mentionCommits: Boolean, sendOnEnter: Boolean, enterSendResult: Boolean, rec: Recorder,
    ): Boolean {
        val k = when (key) {
            "Tab" -> ComposerKey.TAB; "Up" -> ComposerKey.UP; "Down" -> ComposerKey.DOWN
            "Enter" -> ComposerKey.ENTER; "Escape" -> ComposerKey.ESCAPE; else -> ComposerKey.OTHER
        }
        fun run(route: KeyRoute): Boolean = when (route) {
            KeyRoute.CompleteSlash -> { rec.add("executeSlashCommand(first)"); rec.add("setInputText(slash)"); rec.add("field(caret=end)"); true }
            KeyRoute.MentionUp -> { rec.add("mentionMenuUp"); true }
            KeyRoute.MentionDown -> { rec.add("mentionMenuDown"); true }
            KeyRoute.DismissMention -> { rec.add("dismissMentionMenu"); true }
            is KeyRoute.CommitMention -> {
                rec.add("executeSelectedMention")
                if (mentionCommits) { rec.add("setInputText(mention)"); rec.add("field(mention)"); true } else run(route.otherwise)
            }
            KeyRoute.ReturnSend -> { rec.add("performEnterSend"); enterSendResult }
            KeyRoute.Consume -> true
            KeyRoute.Unhandled -> false
        }
        return run(ComposerKeys.route(k, keyDown, shift, slashOpen, hasFirstSlash, mentionOpen, sendOnEnter))
    }

    // ─── C5 / F4 ──────────────────────────────────────────────────────────
    fun fieldSync(fieldText: String, inputText: String, pendingCaret: Int?): Pair<String, Int>? =
        ComposerEdit.synced(fieldText, inputText, pendingCaret)?.let { it.text to it.selection.end }
    fun removePasted(text: String, marker: String): Pair<String, Int>? = ComposerEdit.withoutMarker(text, marker)?.let { it.text to it.selection.end }

    // ─── C3 / C4 / H6 ─────────────────────────────────────────────────────
    fun transferredInput(inputText: String, transferText: String) = DraftIntake.withMovedText(inputText, transferText)

    fun shareIntake(draftIn: String, items: List<Pair<String, String>>, rec: Recorder): String =
        ShareIntake.take(
            draftIn,
            items.map { (kind, value) -> if (kind == "text") DraftIntake.Shared.Text(value) else DraftIntake.Shared.File(value) },
            object : ShareIntakeEffects {
                override fun setInput(text: String) = rec.add("setInputText($text)")
                override fun addStagedFile(name: String) = rec.add("addAttachmentFromStagedShare($name)")
                override fun markInjected() = rec.add("markShareInjected")
                override fun cleanStagedFiles() = rec.add("cleanSharedFiles")
            },
        )

    fun moveToSession(inputText: String, attachments: Int, targetId: String, rec: Recorder) = MoveDraft.choose(targetId, object : MoveDraftEffects {
        override fun stash(targetId: String) = rec.add("stash($inputText,$attachments,$targetId)")
        override fun clearInput() = rec.add("setInputText()")
        override fun clearAttachments() = rec.add("clearAttachments")
        override fun clearShareFlag() = rec.add("clearShareInjectedFlag")
        override fun closeSheet() = rec.add("showMoveSheet=false")
        override fun navigate(targetId: String) = rec.add("onMoveToSession($targetId)")
    })

    // ─── I1–I3 ────────────────────────────────────────────────────────────
    private fun DraftIntake.Picked.triple() = Triple(fileName, mimeType, kind.name)
    fun mediaPick(mime: String?, name: String?) = DraftIntake.media(mime, name).triple()
    fun filePick(mime: String?, name: String?) = DraftIntake.file(mime, name).triple()
    fun pickKeeps(count: Int): Int = minOf(count, DraftIntake.PICK_LIMIT)
    fun pickWarns(count: Int): Boolean = DraftIntake.overLimit(count)
    fun cameraResult(hasUri: Boolean, hasFile: Boolean, exists: Boolean, length: Long): String = when (DraftIntake.camera(hasUri, hasFile, exists, length)) {
        DraftIntake.CameraOutcome.NOTHING_PENDING -> "none"
        DraftIntake.CameraOutcome.KEEP -> "add"
        DraftIntake.CameraOutcome.DISCARD -> "discard"
    }

    // ─── C9 ───────────────────────────────────────────────────────────────
    fun permissionRequest(perms: List<String>, granted: Set<String>): String =
        if (ChatScreenGates.alreadyGranted(perms) { it in granted }) "respond(true)" else "launch"
    fun permissionResult(perms: List<String>, grantedAfter: Set<String>): Boolean = ChatScreenGates.alreadyGranted(perms) { it in grantedAfter }

    // ─── F6 ───────────────────────────────────────────────────────────────
    fun micPermission(hasPerm: Boolean, request: String, pollGrants: Boolean, gate: String, rec: Recorder): Boolean = runBlocking {
        MicPermissionFlow.ensure(object : MicPermissionSteps {
            override fun granted() = hasPerm
            override suspend fun requestSystem(): Boolean? {
                rec.add("request")
                return when (request) { "GRANTED" -> true; "DENIED" -> false; else -> null }
            }
            override suspend fun pollGranted(): Boolean { rec.add("poll"); return pollGrants }
            override suspend fun settingsGate(): Boolean { rec.add("settingsGate"); return gate == "GRANTED" }
        })
    }

    // ─── misc ─────────────────────────────────────────────────────────────
    fun autoFocuses(sessionId: String) = ChatScreenGates.isDraft(sessionId)
    fun htmlDeepLinkPath(pendingSession: String, sessionId: String, resourcePath: String) = ChatLinks.pinnedHtmlPath(pendingSession, sessionId, resourcePath)
    fun closesToolDetail(selected: String?, blockIds: List<String>) = ChatScreenGates.toolDetailGone(selected, blockIds)
    fun docksComputer(maxWidthDp: Float) = ChatScreenGates.docksToolPanel(maxWidthDp)
    fun computerWidthDp(maxWidthDp: Float) = ChatScreenGates.toolPanelWidthDp(maxWidthDp)
    fun waitBannerShown(persistedId: String) = !ChatScreenGates.isDraft(persistedId)

    // ─── E1–E7 ────────────────────────────────────────────────────────────
    fun listKeys(compacting: Boolean, canResume: Boolean, streaming: Boolean, error: String?, messages: List<ChatMessage>, hasOlder: Boolean): List<String> = buildList {
        if (compacting) add(ChatRows.COMPACT_PROGRESS_KEY)
        if (ChatRows.resumeBannerShown(canResume, streaming, error, messages)) add(ChatRows.RESUME_BANNER_KEY)
        add("<rows>")
        if (hasOlder) add(ChatRows.LOAD_OLDER_KEY)
    }

    fun rowAlpha(item: FlatChatItem, messages: List<ChatMessage>) = ChatRows.alpha(item, ChatRows.compactedIds(messages))
    fun hangDiagLength(item: FlatChatItem) = ChatRows.hangDiagLength(item)
    fun hangDiagLogs(length: Int) = length >= ChatRows.HANG_DIAG_CHARS

    fun userBubbleActions(streaming: Boolean, queued: Boolean): List<String> {
        val a = ChatRows.userActions(streaming, queued)
        return listOf(
            ChatRows.UserAction.COPY to "copy", ChatRows.UserAction.RETRY to "retry", ChatRows.UserAction.DELETE_FROM_HERE to "deleteFromHere",
            ChatRows.UserAction.EDIT to "edit", ChatRows.UserAction.WITHDRAW to "withdraw",
        ).filter { it.first in a }.map { it.second }
    }

    fun toolPillActions(isLastCancelled: Boolean, streaming: Boolean, canResume: Boolean): List<String> {
        val a = ChatRows.toolActions(isLastCancelled, streaming, canResume)
        return listOf(
            ChatRows.ToolAction.RETRY to "retry", ChatRows.ToolAction.STOP to "stop", ChatRows.ToolAction.RERUN to "rerun",
            ChatRows.ToolAction.COPY_DETAILS to "copyDetails",
        ).filter { it.first in a }.map { it.second }
    }

    fun infoRevertible(toolName: String) = ChatRows.infoRevertible(toolName)
    fun thinkingRow(messageLevel: ThinkingLevel?, chatLevel: ThinkingLevel, isLastBlockOverall: Boolean, messageIsStreaming: Boolean) =
        ChatRows.thinkingShown(messageLevel, chatLevel) to ChatRows.thinkingStreams(isLastBlockOverall, messageIsStreaming)
    fun deleteFromHereCount(messages: List<ChatMessage>, targetId: String) = ChatDialogs.deleteFromHereCount(messages, targetId)
    fun voiceAssistantError(error: String?, messages: List<ChatMessage>) = ChatRows.voiceError(error, messages)

    // ─── E12 / E13 ────────────────────────────────────────────────────────
    fun gallery(messages: List<ChatMessage>, tappedMessageId: String, tappedUrl: String): Pair<List<Pair<String, String>>, Int>? {
        val images = MarkdownGallery.images(messages)
        if (images.isEmpty()) return null
        return images.map { it.source to it.title } to MarkdownGallery.startIndex(images, tappedMessageId, tappedUrl)
    }

    fun sandboxRoute(isDocument: Boolean, isSheet: Boolean, isImage: Boolean, isVideo: Boolean, isHtml: Boolean): String =
        when (ChatLinks.sandboxOpen(isDocument, isSheet, isImage, isVideo, isHtml)) {
            SandboxOpen.DOCS -> "docs"
            SandboxOpen.SHEETS -> "sheets"
            SandboxOpen.GALLERY -> "gallery"
            SandboxOpen.VIDEO -> "video"
            SandboxOpen.HTML_PREVIEW -> "html"
            SandboxOpen.FILE_PREVIEW -> "preview"
        }

    // ─── dismissals ───────────────────────────────────────────────────────
    fun dismissMenus(slashOpen: Boolean, mentionOpen: Boolean, rec: Recorder) = ComposerChromeRules.dismissMenus(slashOpen, mentionOpen, chrome(rec))
    fun plusTapped(slashOpen: Boolean, rec: Recorder) = ComposerChromeRules.openAttachMenu(slashOpen, chrome(rec))
    fun kebabTapped(slashOpen: Boolean, rec: Recorder) = ComposerChromeRules.openChatMenu(slashOpen, chrome(rec))

    // ─── F10 ──────────────────────────────────────────────────────────────
    fun attachmentTap(isImage: Boolean, scheme: String?, fileExists: Boolean): String = when (DraftIntake.chipOpen(isImage, scheme, fileExists)) {
        DraftIntake.ChipOpen.GALLERY -> "gallery"
        DraftIntake.ChipOpen.FILE_PREVIEW -> "preview"
        DraftIntake.ChipOpen.SYSTEM_VIEWER -> "view"
    }

    fun chipGallery(chips: List<Pair<String, Boolean>>, tappedId: String): Pair<List<String>, Int> {
        val (images, start) = DraftIntake.chipGallery(chips, { it.second }, { it.first }, tappedId)
        return images.map { it.first } to start
    }

    // ─── F13–F16 ──────────────────────────────────────────────────────────
    private fun state(s: String) = runCatching { RecognitionState.valueOf(s) }.getOrDefault(RecognitionState.IDLE)
    fun languagePillShown(sttAvailable: Boolean, voiceActive: Boolean, state: String) = VoiceRules.languagePillShown(sttAvailable, voiceActive, state(state))
    fun languagePillText(language: String) = VoiceRules.languageCode(language)
    fun micShowsRecording(voiceActive: Boolean, state: String) = VoiceRules.micShowsRecording(voiceActive, state(state))
    fun waveformShown(state: String) = VoiceRules.waveformShown(state(state))
    fun readRepliesPillShown(voiceActive: Boolean, editing: Boolean) = VoiceRules.readRepliesPillShown(voiceActive, editing)

    fun voiceToggle(voiceActive: Boolean, sttState: String, slashOpen: Boolean, rec: Recorder) =
        VoiceModeSwitch.press(VoiceRules.toggle(voiceActive, state(sttState)), slashOpen, object : VoiceModeEffects {
            override fun closeMenus(slashOpen: Boolean) {
                if (slashOpen) rec.add("setInputText(dismissSlashMenu)")
                rec.add("showAttachMenu=false")
                rec.add("showChatMenu=false")
            }
            override fun stopCapture() = rec.add("stopRecording")
            override fun setVoiceActive(active: Boolean) = rec.add("isVoiceActive=$active")
            override fun saveTextMode() = rec.add("saveInputMode(voice=false)")
            override fun setVoiceUsed(used: Boolean) = rec.add("voiceUsedSinceClear=$used")
            override fun refreshEngines() = rec.add("clearDegradationAndRefresh")
            override fun markEnteredFromText() = rec.add("enteredFromText=true")
        })

    fun readReplies(alreadySeen: Boolean, streamingAtEntry: Boolean, liveAtEntry: Boolean, ticks: List<FeedTick>, canonical: String?, rec: Recorder) {
        val feeder = ReadRepliesFeeder(object : ReplySpeaker {
            override fun stop() = rec.add("stop")
            override fun flush() = rec.add("flush")
            override fun announce(block: AssistantBlock) = rec.add("announce(${block.toolName})")
            override fun append(text: String) = rec.add("append($text)")
        })
        rec.add("markSeen")
        if (!feeder.begin(alreadySeen, streamingAtEntry, liveAtEntry)) return
        for (t in ticks) feeder.onTick(t.live, t.streaming, t.tools) { canonical }
    }

    // ─── F18–F21 ──────────────────────────────────────────────────────────
    fun popupPosition(anchor: Box4, windowWidth: Int, contentWidth: Int, contentHeight: Int, gap: Int): Pair<Int, Int> =
        PickerGeometry.place(anchor.left, anchor.top, anchor.right, windowWidth, contentWidth, contentHeight, gap)

    private fun SlashTint.role() = when (this) {
        SlashTint.PRIMARY_TEXT -> "primaryText"
        SlashTint.SECONDARY_TEXT -> "secondaryText"
        SlashTint.ACCENT -> "sendButton"
        SlashTint.ACCENT_DIM -> "sendButton@0.7"
    }

    fun slashRow(ids: List<Pair<String, Boolean>>, index: Int, title: String, thinkingEnabled: Boolean, thinkingSupported: Boolean, memoryOn: Boolean): SlashRowLook {
        val (id, isSkill) = ids[index]
        val s = SlashRows.style(id, title, isSkill, ids.getOrNull(index - 1)?.second, thinkingEnabled, thinkingSupported, memoryOn)
        val click = when (val t = s.tap) {
            is SlashTap.Execute -> if (t.focus) "execute+focus" else "execute"
            is SlashTap.SetThinking -> "thinking=${t.level.name}"
            SlashTap.Inert -> "none"
        }
        val trailing = when (s.trailing) {
            SlashTrailing.NONE -> ""
            SlashTrailing.MEMORY_ON -> "check"
            SlashTrailing.MEMORY_OFF -> "block"
            SlashTrailing.THINKING_PICKER -> "picker"
        }
        return SlashRowLook(s.dividerAbove, s.label, s.title.role(), s.subtitle.role(), s.icon.role(), click, trailing)
    }

    fun mentionEmptyText(scanning: Boolean): String = if (scanning) "mention_scanning" else "mention_no_match"
    fun mentionSpinner(scanning: Boolean): Boolean = scanning
    fun mentionBadge(mountName: String?, scopeLabel: String): String = mountName ?: scopeLabel
    fun mentionScrollTarget(selected: Int, count: Int): Int? = SlashRows.mentionScrollTarget(selected, count)

    fun pickerHeightDp(fontScale: Float, titleDp: Float, subtitleDp: Float, verticalPaddingDp: Float, iconDp: Float) =
        PickerGeometry.bandHeightDp(fontScale, titleDp, subtitleDp, verticalPaddingDp, iconDp)

    fun scrollbar(total: Int, visible: List<Row>, viewportHeight: Float, canvasWidth: Float, widthPx: Float): Thumb? =
        PickerGeometry.thumb(total, visible.map { PickerGeometry.Item(it.index, it.offset, it.size) }, viewportHeight)
            ?.let { (top, height) -> Thumb(top, height, canvasWidth - widthPx - 1f, widthPx) }

    // ─── G1–G4 ────────────────────────────────────────────────────────────
    fun subtitle(modelName: String): String = ChatMenu.subtitle(modelName) ?: "@chat_topbar_choose_model"

    fun navigation(twoPane: Boolean, hasToggle: Boolean, collapsed: Boolean): String = when (val n = TopBarNavigation.of(twoPane, hasToggle, collapsed)) {
        TopBarNavigation.Back -> "back"
        is TopBarNavigation.Sidebar -> if (n.collapsed) "sidebar:chat_show_sidebar" else "sidebar:chat_hide_sidebar"
        TopBarNavigation.Empty -> "none"
    }

    private fun MenuInputs.state() = ChatMenuState(
        sharedDraft = sharedDraft, hasDraftContent = inputText.isNotBlank() || attachments > 0, streaming = streaming,
        hasSkills = hasSkills, hasMcps = hasMcps, hasMemory = hasMemory, memoryEnabled = memoryEnabled,
        showEnhancedCache = showEnhancedCache, enhancedCacheOn = enhancedCacheOn, showFastMode = showFastMode, fastModeOn = fastModeOn,
        autoCompactOn = autoCompactOn, debugBuild = debug,
    )

    private val itemIds = mapOf(
        ChatMenuItem.SPOKEN_REPLIES to "spokenReplies", ChatMenuItem.MOVE_DRAFT to "moveDraft", ChatMenuItem.CHANGE_MODEL to "changeModel",
        ChatMenuItem.NEW_CHAT to "newChat", ChatMenuItem.OPEN_TERMINAL to "openTerminal", ChatMenuItem.OPEN_BROWSER to "openBrowser",
        ChatMenuItem.BROWSE_FILES to "browseChatFiles", ChatMenuItem.SKILLS to "skills", ChatMenuItem.MCPS to "mcps",
        ChatMenuItem.MEMORY to "memory", ChatMenuItem.TOKEN_USAGE to "tokenUsage", ChatMenuItem.ENHANCED_CACHE to "enhancedCache",
        ChatMenuItem.FAST_MODE to "fastMode", ChatMenuItem.AUTO_COMPACT to "autoCompact", ChatMenuItem.DEBUG_CRASH to "debugCrash",
        ChatMenuItem.CLEAR_CHAT to "clearChat",
    )

    fun menu(m: MenuInputs): List<String> {
        val s = m.state()
        fun flatten(entries: List<ChatMenuEntry>): List<String> = entries.flatMap { e ->
            when (e) {
                is ChatMenuEntry.Item -> listOf(itemIds.getValue(e.item) + (ChatMenu.checked(e.item, s)?.let { ":$it" } ?: ""))
                ChatMenuEntry.Divider -> listOf("divider")
                ChatMenuEntry.OnThisPhoneHeading -> listOf("heading:chat_menu_on_this_phone")
                is ChatMenuEntry.Section -> {
                    val title = if (e.kind == ChatMenuEntry.Section.Kind.CHAT_DETAILS) "chat_menu_chat_details" else "settings_advanced"
                    listOf("section:$title{") + flatten(e.entries) + "}"
                }
            }
        }
        return flatten(ChatMenu.entries(s))
    }

    fun menuTap(id: String, m: MenuInputs, confirmed: Boolean, rec: Recorder) {
        val s = m.state()
        val base = id.substringBefore('.')
        val item = itemIds.entries.first { it.value == base }.key
        val effects = if (id.contains(".switch")) {
            val checked = id.substringAfter("(", "").substringBefore(")").toBooleanStrictOrNull() ?: !(ChatMenu.checked(item, s) ?: false)
            ChatMenu.switched(item, checked, s, confirmed)
        } else ChatMenu.tap(item, s, confirmed)
        for (e in effects) rec.add(
            when (e) {
                MenuEffect.CloseMenu -> "showChatMenu=false"
                MenuEffect.Crash -> "throw"
                is MenuEffect.SetEnhancedCache -> "setEnhancedCacheEnabled(${e.on})"
                is MenuEffect.SetFastMode -> "setFastModeEnabled(${e.on})"
                is MenuEffect.SetAutoCompact -> "setAutoCompactEnabled(${e.on})"
                is MenuEffect.Open -> when (e.target) {
                    MenuEffect.Target.MOVE_SHEET -> "showMoveSheet=true"
                    MenuEffect.Target.MODEL_PICKER -> "showModelPicker=true"
                    MenuEffect.Target.NEW_CHAT -> "onNewChat"
                    MenuEffect.Target.NEW_CHAT_STOP_DIALOG -> "showNewChatStopDialog=true"
                    MenuEffect.Target.TERMINAL -> "onOpenTerminal"
                    MenuEffect.Target.BROWSER -> "toggleBrowserSheet"
                    MenuEffect.Target.FILES -> "onBrowseChatFiles"
                    MenuEffect.Target.SKILLS_SHEET -> "showSkillsSheet=true"
                    MenuEffect.Target.MCPS_SHEET -> "showMcpsSheet=true"
                    MenuEffect.Target.MEMORY_SHEET -> "toggleMemorySheet"
                    MenuEffect.Target.TOKEN_USAGE_SHEET -> "showTokenUsageSheet=true"
                    MenuEffect.Target.ENHANCED_CACHE_DIALOG -> "showEnhancedCacheDialog=true"
                    MenuEffect.Target.CLEAR_CHAT_DIALOG -> "showClearChatDialog=true"
                    MenuEffect.Target.REPORT_REPLY_SHEET -> "showContentReport=true"
                }
            },
        )
    }

    // ─── H1–H5 ────────────────────────────────────────────────────────────
    fun dialogAction(dialog: String, button: String, rec: Recorder) {
        val d = when (dialog) {
            "compact" -> ChatDialog.COMPACT_BEFORE_SEND; "clear" -> ChatDialog.CLEAR_CHAT; "deleteFromHere" -> ChatDialog.DELETE_FROM_HERE
            "newChat" -> ChatDialog.NEW_CHAT_STOP; else -> ChatDialog.ENHANCED_CACHE
        }
        val b = when (button) {
            "confirm" -> DialogButton.CONFIRM; "dismiss" -> DialogButton.DISMISS; "neutral" -> DialogButton.NEUTRAL; else -> DialogButton.OUTSIDE
        }
        val close = when (d) {
            ChatDialog.CLEAR_CHAT -> "showClearChatDialog=false"
            ChatDialog.DELETE_FROM_HERE -> "deleteTarget=null"
            ChatDialog.NEW_CHAT_STOP -> "showNewChatStopDialog=false"
            ChatDialog.ENHANCED_CACHE -> "showEnhancedCacheDialog=false"
            ChatDialog.COMPACT_BEFORE_SEND -> "close"
        }
        for (e in ChatDialogs.press(d, b)) rec.add(
            when (e) {
                DialogEffect.Close -> close
                DialogEffect.CancelCompactBeforeSend -> "cancelCompactBeforeSend"
                is DialogEffect.CompactAndSend -> "compactAndSendPending(${e.enableAutoCompact})"
                DialogEffect.SendWithoutCompacting -> "sendPendingWithoutCompacting"
                DialogEffect.ClearChat -> "clearChat"
                DialogEffect.ClearInput -> "setInputText()"
                DialogEffect.DeleteFromMessage -> "deleteFromMessage"
                DialogEffect.CancelStream -> "cancelStream"
                DialogEffect.NewChat -> "onNewChat"
                DialogEffect.EnableEnhancedCache -> "confirmAndEnableEnhancedCache"
            },
        )
    }

    // ─── J3 / J4 / J6 ─────────────────────────────────────────────────────
    private fun CircleTint.role() = when (this) {
        CircleTint.ICON_BG -> "inputIconBg"
        CircleTint.ICON_BORDER -> "inputIconBorder"
        CircleTint.TRANSPARENT -> "transparent"
        CircleTint.PRIMARY -> "primary"
        CircleTint.PRIMARY_WASH -> "primary@0.15"
        CircleTint.SEND -> "sendButton"
        CircleTint.SEND_WASH -> "sendButton@0.12"
        CircleTint.ON_SURFACE_VARIANT -> "onSurfaceVariant"
        CircleTint.ON_SURFACE_VARIANT_DISABLED -> "onSurfaceVariant@0.38"
    }

    fun micLook(isRecording: Boolean, enabled: Boolean, voiceActive: Boolean): List<String> {
        val l = CircleLooks.mic(isRecording, enabled, voiceActive)
        val label = when (l.label) {
            CircleLooks.Mic.Label.KEYBOARD -> "keyboardLabel"
            CircleLooks.Mic.Label.STOP_RECORDING -> "chat_composer_stop_recording"
            CircleLooks.Mic.Label.VOICE -> "voiceLabel"
        }
        return listOf(l.background.role(), l.tint.role(), l.border.role(), if (l.keyboardGlyph) "Keyboard" else "Mic", label)
    }

    fun circleLook(active: Boolean?): List<String> = CircleLooks.toggle(active).let { listOf(it.first.role(), it.second.role()) }

    fun statusBarPage(statuses: List<ToolBlockStatus?>, current: Int) = ToolBar.pageAfterGrowth(statuses, current)

    fun statusGlyph(status: ToolBlockStatus?): String = when (ToolBar.glyph(status)) {
        ToolBar.Glyph.SPINNER -> "spinner"
        ToolBar.Glyph.DONE -> "CheckCircle/ToolCheckColor/overlay_completion_completed"
        ToolBar.Glyph.FAILED -> "Error/ToolErrorColor/overlay_completion_failed"
        ToolBar.Glyph.CANCELLED -> "Close/ToolCancelColor/overlay_completion_cancelled"
        ToolBar.Glyph.OTHER -> "Build/onSurfaceVariant/null"
    }

    fun statusTitle(block: AssistantBlock) = ToolBar.title(block)
    fun pagination(current: Int, size: Int): Triple<Boolean, String, Boolean>? = ToolBar.pages(current, size)?.let { Triple(it.canGoBack, it.label, it.canGoForward) }
    fun browserFallback(blocks: List<AssistantBlock>, current: AssistantBlock) = ToolBar.borrowedScreenshot(blocks, current)
    fun barStartPaddingDp(previewEnabled: Boolean) = ToolBar.startPaddingDp(previewEnabled)
    fun barTopPaddingDp(previewEnabled: Boolean) = ToolBar.topPaddingDp(previewEnabled)
    fun thumbnailBackground(toolName: String): String = if (ToolThumbnailText.isFileTool(toolName)) "secondaryBg" else "codeBlockBg"
    fun lastLines(text: String) = ToolThumbnailText.tail(text)
    fun diffLines(oldStr: String, newStr: String): List<String> = ToolThumbnailText.diff(oldStr, newStr).map { it.second }
    fun fileHeader(path: String, toolName: String): String =
        ToolThumbnailText.fileName(path) ?: if (toolName == "file_write") "@chat_tool_write_file" else "@chat_tool_read_file"
    fun fileBody(toolName: String, argContent: String, partialContent: String?, blockContent: String): String =
        if (toolName == "file_write") ToolThumbnailText.writtenText(argContent, partialContent, blockContent) else blockContent
    fun memoryBody(toolName: String, argContent: String, partialContent: String?, blockContent: String, keywords: String): String {
        val body = if (toolName == "memory_write") ToolThumbnailText.writtenText(argContent, partialContent, blockContent) else blockContent
        return if (toolName == "memory_get" && keywords.isNotEmpty()) "@keywords($keywords)\n$body" else body
    }
    fun shellRibbon(toolName: String, status: ToolBlockStatus?) = ToolThumbnailText.showsResourceRibbon(toolName, status)

    fun thinkingCapsules(current: ThinkingLevel, available: List<ThinkingLevel>): List<Capsule> =
        ThinkingCapsules.of(current, available).map { Capsule(it.level.name, it.highlighted, it.clamped) }
    fun thinkingTap(level: ThinkingLevel, highlighted: Boolean) = ThinkingCapsules.tapped(ThinkingCapsule(level, highlighted, false))

    // ─── flatten pipeline ─────────────────────────────────────────────────
    fun frozenSplit(msgs: List<ChatMessage>, stream: Map<String, StreamingDelta>) = FlattenPlan.frozenEnd(msgs, stream)
    fun prewarmPick(rows: List<FlatChatItem>) = FlattenPlan.prewarm(rows)
    fun buildPerfSteps(wasEmpty: Boolean, streamEmpty: Boolean, buildMs: Long, rows: Int): List<String> =
        (if (wasEmpty && streamEmpty) listOf("buildFlatChatItems.start") else emptyList()) +
            FlattenPlan.perfSteps(wasEmpty, streamEmpty, buildMs, rows).map { it.label }
}
