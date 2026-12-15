package com.usesenko.app.ui.chat.screen

import com.usesenko.app.ui.chat.screen.ChatScreenCharacterisationAdapter as A
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The composer's decisions, recorded on the pre-rewrite ChatScreen / ChatScreenComposer and kept
 * green on the rewrite: send-button state, the send paths and their effect order, the text field's
 * edit pipeline and hardware keys, swipe-to-send, field sync, folded pastes, voice and pickers.
 */
class ComposerCharacterisationTest {

    // ── send button ─────────────────────────────────────────────────────

    @Test fun `send button state for every text, attachment and streaming combination`() {
        val cases = listOf(
            Triple("", 0, false) to "SEND_DISABLED",
            Triple("   \n", 0, false) to "SEND_DISABLED",
            Triple("hi", 0, false) to "SEND",
            Triple("", 1, false) to "SEND",
            Triple("hi", 2, false) to "SEND",
            Triple("", 0, true) to "STOP",
            Triple(" ", 0, true) to "STOP",
            Triple("hi", 0, true) to "ENQUEUE",
            Triple("", 1, true) to "ENQUEUE",
        )
        for ((input, expected) in cases) {
            assertEquals("$input", expected, A.sendState(input.first, input.second, input.third))
            val tag = if (expected == "STOP") "chat.composer.stop" else "chat.composer.send"
            assertEquals("$input", tag, A.sendTag(input.first, input.second, input.third))
        }
    }

    // ── send paths ──────────────────────────────────────────────────────

    @Test fun `tap and swipe send end the slash session, clear, release, send, then pin twice`() {
        val rec = Recorder(nowMs = 42L)
        A.performSendOrEnqueue("hello", hardwareKeyboard = false, rec = rec)
        assertEquals(
            listOf(
                "tryExecuteInputAsSlashCommand(hello)", "lastSendTimeMs=42", "endSlashSessionForSend", "setInputText()",
                "hideKeyboard", "clearFocus", "sendMessage(hello)", "noteSendForInputModePref", "userScrolledAway=false",
                "scroll(SEND-PATH/initial)", "delay(100)", "scroll(SEND-PATH/settle)",
            ),
            rec.calls,
        )
    }

    @Test fun `a slash command runs locally and only clears and releases`() {
        val rec = Recorder(slashResult = true)
        A.performSendOrEnqueue("/compact", hardwareKeyboard = false, rec = rec)
        assertEquals(listOf("tryExecuteInputAsSlashCommand(/compact)", "setInputText()", "hideKeyboard", "clearFocus"), rec.calls)
    }

    @Test fun `a hardware keyboard keeps focus after a send`() {
        val rec = Recorder()
        A.performSendOrEnqueue("x", hardwareKeyboard = true, rec = rec)
        assertFalse(rec.calls.contains("hideKeyboard"))
        assertFalse(rec.calls.contains("clearFocus"))
        assertTrue(A.hardwareKeyboard(keyboardQwerty = true, hardKeyboardHiddenNo = true))
        assertFalse(A.hardwareKeyboard(keyboardQwerty = true, hardKeyboardHiddenNo = false))
        assertFalse(A.hardwareKeyboard(keyboardQwerty = false, hardKeyboardHiddenNo = true))
    }

    /** Pinned bug: the Enter path does not end the slash session (the tap/swipe path does). */
    @Test fun `enter send does not end the slash session and uses its own scroll sources`() {
        val rec = Recorder(nowMs = 7L)
        assertTrue(A.performEnterSend("hello", attachments = 0, hardwareKeyboard = false, rec = rec))
        assertEquals(
            listOf(
                "tryExecuteInputAsSlashCommand(hello)", "lastSendTimeMs=7", "setInputText()", "hideKeyboard", "clearFocus",
                "sendMessage(hello)", "noteSendForInputModePref", "userScrolledAway=false",
                "scroll(SEND-PATH(keyboard-imeAction)/initial)", "delay(100)", "scroll(SEND-PATH(keyboard-imeAction)/settle)",
            ),
            rec.calls,
        )
        assertFalse(rec.calls.contains("endSlashSessionForSend"))
    }

    @Test fun `enter send with nothing to send is not handled, with only attachments it sends`() {
        val rec = Recorder()
        assertFalse(A.performEnterSend("  ", attachments = 0, hardwareKeyboard = false, rec = rec))
        assertTrue(rec.calls.isEmpty())
        assertTrue(A.performEnterSend("", attachments = 1, hardwareKeyboard = false, rec = rec))
        assertTrue(rec.calls.contains("sendMessage()"))
        val slash = Recorder(slashResult = true)
        assertTrue(A.performEnterSend("/memory", attachments = 0, hardwareKeyboard = true, rec = slash))
        assertEquals(listOf("tryExecuteInputAsSlashCommand(/memory)", "setInputText()"), slash.calls)
    }

    @Test fun `noting a send commits the input mode and resets the voice tracker`() {
        val rec = Recorder()
        A.noteSendForInputModePref(voiceUsed = true, rec = rec)
        assertEquals(listOf("saveInputMode(voice=true)", "voiceUsedSinceClear=false", "mineVocabulary"), rec.calls)
    }

    // ── text field edits ────────────────────────────────────────────────

    @Test fun `ime residue inside 300 ms of a send is dropped unless the field is empty`() {
        assertTrue(A.isImeResidue(now = 1_299, lastSendTimeMs = 1_000, newText = "x"))
        assertFalse(A.isImeResidue(now = 1_300, lastSendTimeMs = 1_000, newText = "x"))
        assertFalse(A.isImeResidue(now = 1_100, lastSendTimeMs = 1_000, newText = ""))
        assertTrue(A.isImeResidue(now = 0, lastSendTimeMs = 0, newText = "x"))
    }

    @Test fun `a single fresh newline before the caret is a soft enter send`() {
        assertTrue(A.isSoftEnterSend("hi", "hi\n", caret = 3, sendOnEnter = true, mentionOpen = false))
        assertTrue(A.isSoftEnterSend("ab", "a\nb", caret = 2, sendOnEnter = true, mentionOpen = false))
        assertFalse(A.isSoftEnterSend("ab", "a\nb", caret = 3, sendOnEnter = true, mentionOpen = false))
        assertFalse(A.isSoftEnterSend("hi", "hi\n", caret = 3, sendOnEnter = false, mentionOpen = false))
        assertFalse(A.isSoftEnterSend("hi", "hi\n", caret = 3, sendOnEnter = true, mentionOpen = true))
        assertFalse(A.isSoftEnterSend("hi", "hi\n\n", caret = 4, sendOnEnter = true, mentionOpen = false))
        assertFalse(A.isSoftEnterSend("hi", "hix", caret = 3, sendOnEnter = true, mentionOpen = false))
        assertFalse(A.isSoftEnterSend("a\nb", "a\nbc", caret = 4, sendOnEnter = true, mentionOpen = false))
        assertFalse(A.isSoftEnterSend("", "\n", caret = 0, sendOnEnter = true, mentionOpen = false))
        assertTrue(A.isSoftEnterSend("", "\n", caret = 1, sendOnEnter = true, mentionOpen = false))
    }

    @Test fun `the paste route goes to a file only above the threshold and only when the write works`() {
        assertEquals("placeholder", A.pasteRoute(15_000, fileWriteSucceeds = true))
        assertEquals("file", A.pasteRoute(15_001, fileWriteSucceeds = true))
        assertEquals("placeholder", A.pasteRoute(15_001, fileWriteSucceeds = false))
        assertEquals("placeholder", A.pasteRoute(10, fileWriteSucceeds = true))
    }

    @Test fun `an ordinary keystroke updates the vm and both menus`() {
        val rec = Recorder()
        val out = A.valueChange("hel" to 3, "hell" to 4, inputText = "hel", now = 10_000, lastSendTimeMs = 0,
            sendOnEnter = false, mentionOpen = false, fileOk = true, rec = rec)
        assertEquals("hell" to 4, out)
        assertEquals(
            listOf("captureSelectionReplacement", "field(4,4)", "setInputText(hell)", "updateSlashMenuState(hell)", "updateMentionMenuState(hell,4)"),
            rec.calls,
        )
    }

    @Test fun `a caret move only refreshes the mention menu`() {
        val rec = Recorder()
        A.valueChange("hello" to 5, "hello" to 2, inputText = "hello", now = 10_000, lastSendTimeMs = 0,
            sendOnEnter = true, mentionOpen = false, fileOk = true, rec = rec)
        assertEquals(listOf("captureSelectionReplacement", "field(5,2)", "updateMentionMenuState(hello,2)"), rec.calls)
    }

    @Test fun `a soft enter sends instead of editing, a residue is dropped before anything`() {
        val rec = Recorder()
        assertNull(A.valueChange("hi" to 2, "hi\n" to 3, inputText = "hi", now = 10_000, lastSendTimeMs = 0,
            sendOnEnter = true, mentionOpen = false, fileOk = true, rec = rec))
        assertEquals(listOf("captureSelectionReplacement", "performEnterSend"), rec.calls)
        val residue = Recorder()
        assertNull(A.valueChange("" to 0, "x" to 1, inputText = "", now = 10_100, lastSendTimeMs = 10_000,
            sendOnEnter = true, mentionOpen = false, fileOk = true, rec = residue))
        assertTrue(residue.calls.isEmpty())
    }

    @Test fun `a long paste folds into a placeholder and a huge one into a file chip`() {
        val pasted = "word ".repeat(1_100)
        val rec = Recorder()
        val out = A.valueChange("ab" to 1, ("a" + pasted + "b") to (1 + pasted.length), inputText = "ab", now = 10_000,
            lastSendTimeMs = 0, sendOnEnter = false, mentionOpen = false, fileOk = true, rec = rec)
        assertEquals("a[Pasted#1]b" to 11, out)
        assertEquals("stashPastedText(${pasted.length})", rec.calls[1])
        val huge = "z\n".repeat(8_000)
        val file = Recorder()
        val outFile = A.valueChange("" to 0, huge to huge.length, inputText = "", now = 10_000, lastSendTimeMs = 0,
            sendOnEnter = false, mentionOpen = false, fileOk = true, rec = file)
        assertEquals("" to 0, outFile)
        assertEquals(listOf("captureSelectionReplacement", "stashPastedTextAsFile(16000)", "field(0,0)", "updateMentionMenuState(,0)"), file.calls)
        val fallback = Recorder()
        A.valueChange("" to 0, huge to huge.length, inputText = "", now = 10_000, lastSendTimeMs = 0,
            sendOnEnter = false, mentionOpen = false, fileOk = false, rec = fallback)
        assertEquals(listOf("stashPastedTextAsFile(16000)", "stashPastedText(16000)"), fallback.calls.subList(1, 3))
    }

    // ── hardware keys ───────────────────────────────────────────────────

    private fun key(
        key: String, down: Boolean = true, shift: Boolean = false, slash: Boolean = false, first: Boolean = true,
        mention: Boolean = false, commits: Boolean = true, sendOnEnter: Boolean = true, enterResult: Boolean = true,
    ): Pair<Boolean, List<String>> {
        val rec = Recorder()
        val handled = A.key(key, down, shift, slash, first, mention, commits, sendOnEnter, enterResult, rec)
        return handled to rec.calls
    }

    @Test fun `tab completes the first slash row`() {
        assertEquals(true to listOf("executeSlashCommand(first)", "setInputText(slash)", "field(caret=end)"), key("Tab", slash = true))
        assertEquals(false to emptyList<String>(), key("Tab", slash = true, first = false))
        assertEquals(false to emptyList<String>(), key("Tab", down = false, slash = true))
    }

    @Test fun `mention keys move, commit, swallow tab and dismiss`() {
        assertEquals(true to listOf("mentionMenuUp"), key("Up", mention = true))
        assertEquals(true to listOf("mentionMenuDown"), key("Down", mention = true))
        assertEquals(true to listOf("executeSelectedMention", "setInputText(mention)", "field(mention)"), key("Enter", mention = true))
        assertEquals(true to listOf("executeSelectedMention", "setInputText(mention)", "field(mention)"), key("Tab", mention = true))
        assertEquals(true to listOf("executeSelectedMention"), key("Tab", mention = true, commits = false))
        assertEquals(true to listOf("executeSelectedMention", "performEnterSend"), key("Enter", mention = true, commits = false))
        assertEquals(false to listOf("executeSelectedMention", "performEnterSend"), key("Enter", mention = true, commits = false, enterResult = false))
        assertEquals(false to listOf("executeSelectedMention"), key("Enter", mention = true, commits = false, sendOnEnter = false))
        assertEquals(true to listOf("dismissMentionMenu"), key("Escape", mention = true))
        assertEquals(false to emptyList<String>(), key("Escape"))
        assertEquals(false to emptyList<String>(), key("Up", mention = true, down = false))
    }

    @Test fun `with the slash menu open tab wins over the mention menu`() {
        assertEquals(true to listOf("executeSlashCommand(first)", "setInputText(slash)", "field(caret=end)"), key("Tab", slash = true, mention = true))
        assertEquals(true to listOf("executeSelectedMention", "setInputText(mention)", "field(mention)"), key("Tab", slash = true, first = false, mention = true))
    }

    @Test fun `enter sends only without shift and when the preference is on`() {
        assertEquals(true to listOf("performEnterSend"), key("Enter"))
        assertEquals(false to listOf("performEnterSend"), key("Enter", enterResult = false))
        assertEquals(false to emptyList<String>(), key("Enter", shift = true))
        assertEquals(false to emptyList<String>(), key("Enter", sendOnEnter = false))
        assertEquals(false to emptyList<String>(), key("Enter", down = false))
        assertEquals(false to emptyList<String>(), key("A"))
    }

    // ── swipe to send ───────────────────────────────────────────────────

    @Test fun `a long upward swipe with text arms once and sends`() {
        val out = A.swipe(slop = 8f, thresholdPx = 100f, drags = listOf(Drag(0f, -5f), Drag(0f, -20f), Drag(1f, -60f), Drag(0f, -20f)),
            hasText = true, attachments = 0, inputFocused = true)
        assertEquals(listOf(0f, 0.25f, 0.85f, 1f), out.progressTrace)
        assertEquals(1, out.haptics)
        assertEquals("send", out.end)
        assertEquals(0f, out.finalProgress)
    }

    @Test fun `a short swipe, a sideways drag or a reversal does not send`() {
        assertEquals("none", A.swipe(8f, 100f, listOf(Drag(0f, -50f)), true, 0, true).end)
        val sideways = A.swipe(8f, 100f, listOf(Drag(30f, -20f), Drag(0f, -10f)), true, 0, true)
        assertEquals(listOf(0f, 0f), sideways.progressTrace)
        assertEquals("none", sideways.end)
        val back = A.swipe(8f, 100f, listOf(Drag(0f, -90f), Drag(0f, 100f)), true, 0, true)
        assertEquals(listOf(0.9f, 0f), back.progressTrace)
        assertEquals("none", back.end)
        val reArm = A.swipe(8f, 100f, listOf(Drag(0f, -90f), Drag(0f, 20f), Drag(0f, -30f)), true, 0, true)
        assertEquals(listOf(0.9f, 0.7f, 1f), reArm.progressTrace)
        assertEquals(2, reArm.haptics)
    }

    @Test fun `an empty composer swipes up to focus only while unfocused`() {
        val unfocused = A.swipe(8f, 100f, listOf(Drag(0f, -40f)), hasText = false, attachments = 3, inputFocused = false)
        assertEquals(listOf(0f), unfocused.progressTrace)
        assertEquals("focus", unfocused.end)
        assertEquals("none", A.swipe(8f, 100f, listOf(Drag(0f, -40f)), false, 0, true).end)
        assertEquals("none", A.swipe(8f, 100f, listOf(Drag(0f, -4f)), false, 0, false).end)
        assertEquals("none", A.swipe(8f, 100f, listOf(Drag(0f, 40f)), false, 0, false).end)
    }

    // ── field sync / pasted chips ───────────────────────────────────────

    @Test fun `the field follows the vm text with the pending caret clamped`() {
        assertNull(A.fieldSync("same", "same", pendingCaret = 2))
        assertEquals("/ hello" to 1, A.fieldSync("hello", "/ hello", pendingCaret = 1))
        assertEquals("abc" to 3, A.fieldSync("", "abc", pendingCaret = null))
        assertEquals("abc" to 3, A.fieldSync("", "abc", pendingCaret = 99))
        assertEquals("abc" to 0, A.fieldSync("", "abc", pendingCaret = -4))
        assertEquals("" to 0, A.fieldSync("x", "", pendingCaret = null))
    }

    @Test fun `removing a pasted chip cuts its first marker and leaves the caret at the cut`() {
        assertEquals("ab" to 1, A.removePasted("a[Pasted#2]b", "[Pasted#2]"))
        assertEquals("x [Pasted#20] y" to 2, A.removePasted("x [Pasted#2][Pasted#20] y", "[Pasted#2]"))
        assertEquals("[Pasted#1]" to 0, A.removePasted("[Pasted#1][Pasted#1]", "[Pasted#1]"))
        assertNull(A.removePasted("edited away", "[Pasted#3]"))
    }

    // ── drafts carried in ───────────────────────────────────────────────

    @Test fun `a move-to transfer appends on a new line, empty transfers leave the text`() {
        assertEquals("draft\nmoved", A.transferredInput("draft", "moved"))
        assertEquals("moved", A.transferredInput("", "moved"))
        assertNull(A.transferredInput("draft", ""))
    }

    @Test fun `shared text accumulates line by line, links get a trailing space`() {
        val rec = Recorder()
        val draft = A.shareIntake("typed", listOf("text" to "https://x.y", "file" to "a.png", "text" to "note", "text" to "http://z"), rec)
        assertEquals("typed\nhttps://x.y \nnote\nhttp://z ", draft)
        assertEquals(
            listOf(
                "setInputText(typed\nhttps://x.y )", "addAttachmentFromStagedShare(a.png)", "setInputText(typed\nhttps://x.y \nnote)",
                "setInputText(typed\nhttps://x.y \nnote\nhttp://z )", "markShareInjected", "cleanSharedFiles",
            ),
            rec.calls,
        )
        assertEquals("ftp://q", A.shareIntake("", listOf("text" to "ftp://q"), Recorder()))
    }

    @Test fun `moving the draft stashes it, clears the composer and navigates`() {
        val rec = Recorder()
        A.moveToSession("hello", attachments = 2, targetId = "s2", rec = rec)
        assertEquals(
            listOf("stash(hello,2,s2)", "setInputText()", "clearAttachments", "clearShareInjectedFlag", "showMoveSheet=false", "onMoveToSession(s2)"),
            rec.calls,
        )
    }

    // ── pickers and camera ──────────────────────────────────────────────

    @Test fun `media picks default their name and route videos as documents`() {
        assertEquals(Triple("image.jpg", "image/jpeg", "IMAGE"), A.mediaPick(null, null))
        assertEquals(Triple("cat.png", "image/png", "IMAGE"), A.mediaPick("image/png", "cat.png"))
        assertEquals(Triple("video.mp4", "video/mp4", "DOCUMENT"), A.mediaPick("video/mp4", null))
        assertEquals(Triple("clip.mov", "video/quicktime", "DOCUMENT"), A.mediaPick("video/quicktime", "clip.mov"))
    }

    @Test fun `file picks default to an octet stream and only images are images`() {
        assertEquals(Triple("file", "application/octet-stream", "DOCUMENT"), A.filePick(null, null))
        assertEquals(Triple("a.jpg", "image/jpeg", "IMAGE"), A.filePick("image/jpeg", "a.jpg"))
        assertEquals(Triple("v.mp4", "video/mp4", "DOCUMENT"), A.filePick("video/mp4", "v.mp4"))
    }

    @Test fun `picks are capped at fifty with a warning above`() {
        assertEquals(50, A.pickKeeps(51))
        assertEquals(3, A.pickKeeps(3))
        assertTrue(A.pickWarns(51))
        assertFalse(A.pickWarns(50))
    }

    @Test fun `a camera result trusts the file, not the result code`() {
        assertEquals("none", A.cameraResult(hasUri = false, hasFile = true, exists = true, length = 9))
        assertEquals("none", A.cameraResult(hasUri = true, hasFile = false, exists = true, length = 9))
        assertEquals("add", A.cameraResult(hasUri = true, hasFile = true, exists = true, length = 1))
        assertEquals("discard", A.cameraResult(hasUri = true, hasFile = true, exists = true, length = 0))
        assertEquals("discard", A.cameraResult(hasUri = true, hasFile = true, exists = false, length = 5))
    }

    @Test fun `agent permission requests short-circuit when any permission is already granted`() {
        assertEquals("respond(true)", A.permissionRequest(listOf("a", "b"), setOf("b")))
        assertEquals("launch", A.permissionRequest(listOf("a"), emptySet()))
        assertEquals("launch", A.permissionRequest(emptyList(), setOf("a")))
        assertTrue(A.permissionResult(listOf("a", "b"), setOf("a")))
        assertFalse(A.permissionResult(emptyList(), setOf("a")))
        assertFalse(A.permissionResult(listOf("a"), setOf("b")))
    }

    @Test fun `the mic permission asks, polls, then sends to settings`() {
        val granted = Recorder()
        assertTrue(A.micPermission(hasPerm = true, request = "DENIED", pollGrants = false, gate = "DENIED", rec = granted))
        assertTrue(granted.calls.isEmpty())
        val asked = Recorder()
        assertTrue(A.micPermission(false, "GRANTED", false, "DENIED", asked))
        assertEquals(listOf("request"), asked.calls)
        val polled = Recorder()
        assertTrue(A.micPermission(false, "DENIED", true, "DENIED", polled))
        assertEquals(listOf("request", "poll"), polled.calls)
        val gated = Recorder()
        assertTrue(A.micPermission(false, "DENIED", false, "GRANTED", gated))
        assertEquals(listOf("request", "poll", "settingsGate"), gated.calls)
        assertFalse(A.micPermission(false, "DENIED", false, "DENIED", Recorder()))
        assertFalse(A.micPermission(false, "OTHER", false, "GRANTED", Recorder()))
    }

    // ── attachment chips ────────────────────────────────────────────────

    @Test fun `chip taps open the gallery, the in-app preview or the system viewer`() {
        assertEquals("gallery", A.attachmentTap(isImage = true, scheme = "content", fileExists = false))
        assertEquals("preview", A.attachmentTap(isImage = false, scheme = "file", fileExists = true))
        assertEquals("view", A.attachmentTap(isImage = false, scheme = "file", fileExists = false))
        assertEquals("view", A.attachmentTap(isImage = false, scheme = "content", fileExists = true))
        assertEquals("view", A.attachmentTap(isImage = false, scheme = null, fileExists = true))
    }

    @Test fun `the chip gallery holds every image chip and starts at the tapped one`() {
        val chips = listOf("a" to true, "b" to false, "c" to true, "d" to true)
        assertEquals(listOf("a", "c", "d") to 1, A.chipGallery(chips, "c"))
        assertEquals(listOf("a", "c", "d") to 0, A.chipGallery(chips, "b"))
    }

    // ── voice ───────────────────────────────────────────────────────────

    @Test fun `the language pill and the recording look follow the recognizer outside voice mode`() {
        for (state in listOf("IDLE", "STARTING", "RECORDING", "FINISHING", "ERROR")) {
            val live = state == "RECORDING" || state == "STARTING"
            assertEquals(state, live, A.languagePillShown(sttAvailable = true, voiceActive = false, state = state))
            assertFalse(state, A.languagePillShown(sttAvailable = false, voiceActive = false, state = state))
            assertFalse(state, A.languagePillShown(sttAvailable = true, voiceActive = true, state = state))
            assertEquals(state, live, A.micShowsRecording(voiceActive = false, state = state))
            assertFalse(state, A.micShowsRecording(voiceActive = true, state = state))
            assertEquals(state, live || state == "FINISHING", A.waveformShown(state))
        }
        assertEquals("ZH", A.languagePillText("zh"))
        assertEquals("YU", A.languagePillText("yue"))
        assertEquals("", A.languagePillText(""))
        assertTrue(A.readRepliesPillShown(voiceActive = true, editing = false))
        assertFalse(A.readRepliesPillShown(voiceActive = true, editing = true))
        assertFalse(A.readRepliesPillShown(voiceActive = false, editing = false))
    }

    @Test fun `the mic toggles voice mode in and out`() {
        val enter = Recorder()
        A.voiceToggle(voiceActive = false, sttState = "IDLE", slashOpen = true, rec = enter)
        assertEquals(
            listOf("setInputText(dismissSlashMenu)", "showAttachMenu=false", "showChatMenu=false", "clearDegradationAndRefresh",
                "voiceUsedSinceClear=true", "enteredFromText=true", "isVoiceActive=true"),
            enter.calls,
        )
        val exit = Recorder()
        A.voiceToggle(voiceActive = true, sttState = "RECORDING", slashOpen = false, rec = exit)
        assertEquals(
            listOf("showAttachMenu=false", "showChatMenu=false", "stopRecording", "isVoiceActive=false", "saveInputMode(voice=false)", "voiceUsedSinceClear=false"),
            exit.calls,
        )
        val idleExit = Recorder()
        A.voiceToggle(voiceActive = true, sttState = "IDLE", slashOpen = false, rec = idleExit)
        assertFalse(idleExit.calls.contains("stopRecording"))
    }

    @Test fun `voice mode shows the session error, else the last reply's`() {
        val msgs = listOf(Fx.assistant("a1", error = "old"), Fx.user("u"), Fx.assistant("a2", error = "late"))
        assertEquals("net", A.voiceAssistantError("net", msgs))
        assertEquals("late", A.voiceAssistantError(null, msgs))
        assertNull(A.voiceAssistantError(null, listOf(Fx.user("u"))))
    }

    @Test fun `read replies skips history and feeds only new text`() {
        val history = Recorder()
        A.readReplies(alreadySeen = false, streamingAtEntry = false, liveAtEntry = false, ticks = listOf(FeedTick("x", false)), canonical = "x", rec = history)
        assertEquals(listOf("markSeen"), history.calls)
        val seen = Recorder()
        A.readReplies(alreadySeen = true, streamingAtEntry = true, liveAtEntry = true, ticks = listOf(FeedTick("x", true)), canonical = null, rec = seen)
        assertEquals(listOf("markSeen"), seen.calls)
        val live = Recorder()
        val t1 = Fx.tool("t1", name = "shell_execute")
        val t2 = Fx.tool("t2", name = "file_read")
        A.readReplies(
            alreadySeen = false, streamingAtEntry = false, liveAtEntry = true,
            ticks = listOf(
                FeedTick("Hello", true),
                FeedTick("Hello wor", true, listOf(t1)),
                FeedTick("Hello wor", true, listOf(t1)),
                FeedTick("Hello world.", true, listOf(t1, t2)),
                FeedTick(null, false, listOf(t1, t2)),
            ),
            canonical = "Hello world. Bye",
            rec = live,
        )
        assertEquals(
            listOf("markSeen", "stop", "append(Hello)", "flush", "announce(shell_execute)", "append( wor)", "flush", "announce(file_read)",
                "append(ld.)", "append( Bye)", "flush"),
            live.calls,
        )
        val noText = Recorder()
        A.readReplies(false, true, false, listOf(FeedTick(null, false)), canonical = null, rec = noText)
        assertEquals(listOf("markSeen", "stop"), noText.calls)
    }
}
