package com.usesenko.app.peoplechat

import android.content.Context
import com.usesenko.app.ui.chat.ChatMessage
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What the group chat screens show over the app: one of these at a time. */
sealed interface PeopleChatRoute {
    data object New : PeopleChatRoute
    data class Join(val code: String) : PeopleChatRoute
    data class Chat(val id: String) : PeopleChatRoute
}

/** A message the person sent that the server has not confirmed yet. */
data class PeopleChatOutgoing(
    val id: UUID, val text: String,
    /** Pictures and files the message carries, copied aside on this phone until it is sent. */
    val files: List<PeopleChatSenkoFile> = emptyList(),
    /** The server's id for each file already kept there, by where it is on this phone: a retry sends the rest only. */
    val kept: Map<String, String> = emptyMap(),
    /** The chat's last message when this was written; the stored copy has a later one. */
    val afterSeq: Int, val failed: Boolean = false,
)

/** A link made in this run of the app, with when it stops working. A link cannot be read back from the server. */
data class PeopleChatHeldInvite(val invite: PeopleChatInvite, val endsAt: Long)

/** Whether the server has group chat switched on, remembered between runs. */
interface PeopleChatSaved {
    var available: Boolean
}

/**
 * The app's group chats: the list, each open chat's messages, and the live stream that keeps both current. Group
 * chats live on the server; nothing here is saved on the phone. Everything runs on [scope]'s one thread.
 */
class PeopleChatStore internal constructor(
    private val service: PeopleChatService,
    private val scope: CoroutineScope,
    private val saved: PeopleChatSaved,
    private val now: () -> Long = System::currentTimeMillis,
    private val senko: PeopleChatSenkoRunner? = null,
    /** Where files read from the server are kept on this phone. Null: none are read. */
    private val files: java.io.File? = null,
    /** A message's files as they are sent: its pictures made smaller. */
    private val slim: suspend (List<PeopleChatSenkoFile>) -> List<PeopleChatSenkoFile> = { it },
) {
    data class State(
        /** False until the server has answered the list once: the Home icon and the rows stay hidden while off. */
        val available: Boolean = false,
        val chats: List<PeopleChat> = emptyList(),
        /** Chat id to its loaded messages, oldest first. A chat that was never opened has no entry. */
        val messages: Map<String, List<PeopleChatMessage>> = emptyMap(),
        val outgoing: Map<String, List<PeopleChatOutgoing>> = emptyMap(),
        /** Chat id → member id → what they are doing right now. */
        val activity: Map<String, Map<String, PeopleChatActivity>> = emptyMap(),
        /** Chats whose earliest message is loaded. */
        val reachedStart: Set<String> = emptySet(),
        val invites: Map<String, PeopleChatHeldInvite> = emptyMap(),
        val route: PeopleChatRoute? = null,
        /** Chats where Senko is working on this person's request right now. */
        val senkoWorking: Set<String> = emptySet(),
        /** Chat id → something only this person is told about their request. */
        val senkoNotice: Map<String, PeopleChatSenkoNotice> = emptyMap(),
        /** Chat id → the reply Senko is working on for this person's request. Never sent anywhere: it can hold their data. */
        val senkoRun: Map<String, ChatMessage> = emptyMap(),
    ) {
        fun chat(id: String): PeopleChat? = chats.firstOrNull { it.id == id }
        val unreadChats: Int get() = chats.count { it.hasUnread }
    }

    private val held = MutableStateFlow(State(available = saved.available))
    val state: StateFlow<State> = held.asStateFlow()
    private val current get() = held.value

    private var streamJob: Job? = null
    /** Which run of the stream loop is the current one: an older run that ends late leaves the newer one alone. */
    private var streamRun = 0
    private val activityExpiry = mutableMapOf<String, Job>()
    private val lastTyping = mutableMapOf<String, Long>()
    private val senkoRuns = mutableMapOf<String, Job>()
    /** The chat on screen: its new messages are read as they arrive. */
    var visibleChat: String? = null
        private set

    private inline fun change(block: (State) -> State) { held.value = block(held.value) }

    // Screens

    fun present(route: PeopleChatRoute?) = change { it.copy(route = route) }

    /** An invitation link was opened: the join sheet shows over whatever is on screen. */
    fun openInvite(code: String) {
        present(PeopleChatRoute.Join(code))
        start()
    }

    // Staying current

    /** Loads the list and listens for changes until [stop]. Safe to call again. */
    fun start() {
        if (streamJob != null) return
        val run = ++streamRun
        streamJob = scope.launch { run(run) }
    }

    fun stop() {
        streamJob?.cancel()
        streamJob = null
        streamRun++
    }

    /** The Senko session ended: nothing of the chats stays on screen. May be called from any thread. */
    fun signedOut() {
        scope.launch {
            stop()
            activityExpiry.values.forEach(Job::cancel)
            activityExpiry.clear()
            lastTyping.clear()
            senkoRuns.values.toList().forEach(Job::cancel)
            senkoRuns.clear()
            held.value = State(available = current.available)
        }
    }

    /** This run of the loop is over; [start] may begin another. */
    private fun ended(run: Int) { if (streamRun == run) streamJob = null }

    /**
     * Where the stream starts for each chat: after the last message held, or after the list's last one for a chat
     * that has not been opened. An opened chat with nothing in it starts from the beginning.
     */
    val streamPositions: Map<String, Int>
        get() = current.chats.associate { chat -> chat.id to (current.messages[chat.id]?.let { it.lastOrNull()?.seq ?: 0 } ?: chat.lastSeq) }

    private suspend fun run(run: Int) {
        var wait = FIRST_WAIT_MS
        while (scope.isActive && streamRun == run) {
            try {
                refresh()
                // The server answered: the next lost connection is retried soon again.
                wait = FIRST_WAIT_MS
                // Someone in no group chat, with none on screen, keeps no connection open.
                if (current.chats.isEmpty() && current.route == null) { ended(run); return }
                service.stream(streamPositions).collect { event ->
                    wait = FIRST_WAIT_MS
                    apply(event)
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                if ((error as? PeopleChatException)?.isSwitchedOff == true) {
                    if (streamRun == run) setAvailable(false)
                    ended(run)
                    return
                }
                // Never reached the server (no Senko session, or offline at launch): the next time the app comes to
                // the front tries again, instead of asking every few seconds for a feature the person may not have.
                if (!current.available) { ended(run); return }
                wait = (wait * 2).coerceAtMost(LONGEST_WAIT_MS)
            }
            delay(wait)
        }
        ended(run)
    }

    suspend fun refresh() {
        val list = service.chats()
        setAvailable(true)
        val ids = list.map { it.id }.toSet()
        // A chat that is gone while its screen is up (removed, or deleted, while the app was away) closes.
        change { it.copy(chats = ordered(list), route = it.route.takeUnless { route -> route is PeopleChatRoute.Chat && route.id !in ids }) }
        current.messages.keys.filter { it !in ids }.forEach(::forget)
    }

    private fun setAvailable(value: Boolean) {
        if (current.available != value) change { it.copy(available = value) }
        saved.available = value
    }

    suspend fun apply(event: PeopleChatStreamEvent) {
        val id = event.chat ?: return
        when (event.event) {
            "message" -> event.message?.let { received(it, id) }
            "chat" -> quietly { refresh() }
            "activity" -> {
                val member = event.member ?: return
                val state = PeopleChatActivity.of(event.state) ?: return
                setActivity(state, member, id)
            }
            "presence" -> {
                val member = event.member ?: return
                val online = event.online ?: return
                change { state ->
                    state.copy(chats = state.chats.map { chat ->
                        if (chat.id != id) chat
                        else chat.copy(members = chat.members.map { if (it.id == member) it.copy(online = online) else it })
                    })
                }
                // Someone who closed the app is not typing any more.
                if (!online) setActivity(PeopleChatActivity.Idle, member, id)
            }
            "gone" -> {
                forget(id)
                change { it.copy(chats = it.chats.filter { chat -> chat.id != id }, route = it.route.takeUnless { route -> route == PeopleChatRoute.Chat(id) }) }
            }
        }
    }

    private suspend fun received(message: PeopleChatMessage, id: String) {
        val chat = current.chat(id)
        if (chat == null) {
            // A chat this phone has not heard of yet (joined on another screen): the list has it.
            quietly { refresh() }
            return
        }
        val updated = chat.copy(
            lastSeq = maxOf(chat.lastSeq, message.seq),
            lastMessage = if (!message.isEvent && message.seq >= (chat.lastMessage?.seq ?: 0)) message else chat.lastMessage,
        )
        change { it.copy(chats = ordered(it.chats.map { each -> if (each.id == id) updated else each })) }
        message.sender?.let { setActivity(PeopleChatActivity.Idle, it, id) }
        current.messages[id]?.let { loaded ->
            val last = loaded.lastOrNull()?.seq ?: 0
            if (message.seq == last + 1 || loaded.any { it.id == message.id }) insert(listOf(message), id)
            // A gap: the list of messages has the truth.
            else if (message.seq > last + 1) catchUp(id)
        }
        if (visibleChat == id) markRead(id)
    }

    private fun forget(id: String) {
        change {
            it.copy(messages = it.messages - id, outgoing = it.outgoing - id, activity = it.activity - id,
                invites = it.invites - id, reachedStart = it.reachedStart - id)
        }
    }

    private fun insert(new: List<PeopleChatMessage>, id: String) {
        val loaded = current.messages[id].orEmpty()
        val known = loaded.map { it.id }.toSet()
        val fresh = new.filter { it.id !in known }
        // A sent message is stored now: its waiting copy goes. One stored message takes one waiting copy, the
        // earliest, so the same words sent twice stay two messages.
        val waiting = current.outgoing[id].orEmpty().toMutableList()
        val mine = current.chat(id)?.me?.id
        if (mine != null && waiting.isNotEmpty()) {
            for (message in fresh) {
                if (message.sender != mine) continue
                val at = waiting.indexOfFirst { !it.failed && it.text == message.text && message.seq > it.afterSeq }
                if (at >= 0) waiting.removeAt(at)
            }
        }
        change { it.copy(messages = it.messages + (id to (loaded + fresh).sortedBy { message -> message.seq }), outgoing = it.outgoing + (id to waiting)) }
    }

    // One chat

    /** The chat came on screen: its latest messages load and count as read. */
    suspend fun show(id: String) {
        visibleChat = id
        // Until the first page arrives (the chat stays on its spinner while offline).
        while (current.messages[id] == null && visibleChat == id) {
            val page = try { service.messages(id, null, null, PAGE_SIZE) } catch (cancelled: CancellationException) { throw cancelled } catch (error: Exception) {
                if ((error as? PeopleChatException)?.code == "chat_not_found") {
                    // Not a chat any more: waiting would never end.
                    change { it.copy(chats = it.chats.filter { chat -> chat.id != id }, route = it.route.takeUnless { route -> route == PeopleChatRoute.Chat(id) }) }
                    visibleChat = null
                    return
                }
                null
            }
            if (page != null) {
                if (page.messages.size < PAGE_SIZE) change { it.copy(reachedStart = it.reachedStart + id) }
                insert(page.messages, id)
            } else {
                delay(FIRST_WAIT_MS)
            }
        }
        if (current.messages[id] == null) return
        // Whatever arrived while the page loaded, or while the chat was off screen.
        catchUp(id)
        markRead(id)
    }

    fun hide(id: String) { if (visibleChat == id) visibleChat = null }

    private suspend fun catchUp(id: String) {
        while (true) {
            val loaded = current.messages[id] ?: return
            val page = attempt { service.messages(id, loaded.lastOrNull()?.seq ?: 0, null, CATCH_UP_SIZE) } ?: return
            if (page.messages.isEmpty()) return
            insert(page.messages, id)
            if (page.messages.size < CATCH_UP_SIZE) return
        }
    }

    suspend fun loadEarlier(id: String) {
        val first = current.messages[id]?.firstOrNull()?.seq
        if (id in current.reachedStart || first == null || first <= 1) {
            change { it.copy(reachedStart = it.reachedStart + id) }
            return
        }
        val page = attempt { service.messages(id, null, first, PAGE_SIZE) } ?: return
        if (page.messages.size < PAGE_SIZE) change { it.copy(reachedStart = it.reachedStart + id) }
        insert(page.messages, id)
    }

    /** Read here at once; the server is told without holding up the messages behind this one. */
    private fun markRead(id: String) {
        val chat = current.chat(id)?.takeIf { it.hasUnread } ?: return
        val seq = chat.lastSeq
        change { it.copy(chats = it.chats.map { each -> if (each.id == id) each.copy(readSeq = seq) else each }) }
        scope.launch { quietly { service.read(id, seq) } }
    }

    fun send(text: String, id: String, files: List<PeopleChatSenkoFile> = emptyList()) {
        val trimmed = text.trim()
        if (trimmed.isEmpty() && files.isEmpty()) return
        val item = PeopleChatOutgoing(UUID.randomUUID(), trimmed, files, afterSeq = current.chat(id)?.lastSeq ?: 0)
        change { it.copy(outgoing = it.outgoing + (id to (it.outgoing[id].orEmpty() + item))) }
        lastTyping.remove(id)
        scope.launch { deliver(item, id) }
    }

    fun retry(item: PeopleChatOutgoing, id: String) {
        // The store's own copy: it knows which files the server already has.
        val held = current.outgoing[id].orEmpty().firstOrNull { it.id == item.id } ?: return
        revise(held.id, id) { it.copy(failed = false) }
        scope.launch { deliver(held.copy(failed = false), id) }
    }

    fun discard(item: PeopleChatOutgoing, id: String) {
        val held = current.outgoing[id].orEmpty().firstOrNull { it.id == item.id } ?: item
        change { it.copy(outgoing = it.outgoing + (id to it.outgoing[id].orEmpty().filter { each -> each.id != item.id })) }
        drop(held.files)
    }

    /** A message's copies on this phone are done with: they go, and the folder made for them once it is empty. */
    private fun drop(files: List<PeopleChatSenkoFile>) = files.forEach { runCatching { it.file.delete(); it.file.parentFile?.delete() } }

    private fun revise(item: UUID, id: String, edit: (PeopleChatOutgoing) -> PeopleChatOutgoing) =
        change { it.copy(outgoing = it.outgoing + (id to it.outgoing[id].orEmpty().map { each -> if (each.id == item) edit(each) else each })) }

    private suspend fun deliver(item: PeopleChatOutgoing, id: String) {
        // Pictures go up smaller, made so off the main thread. A retry finds them already done.
        val files = if (item.files.isEmpty()) item.files else slim(item.files)
        if (files != item.files) revise(item.id, id) { it.copy(files = files) }
        var kept = item.kept
        try {
            for (file in files) {
                if (kept[file.file.path] != null) continue
                kept = kept + (file.file.path to service.upload(id, file.name, file.mime, file.file).id)
                revise(item.id, id) { it.copy(kept = kept) }
            }
            // The same client id on a retry: the server keeps one copy.
            val stored = service.send(id, item.id, PeopleChatMessage.KIND_TEXT, item.text, files.mapNotNull { kept[it.file.path] })
            received(stored, id)
            discard(item, id)
            // The stored copy may already have taken the waiting one's place: the files sent are named here.
            drop(files)
            PeopleChatSenko.request(item.text)?.let { askSenko(it, stored, id) }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            // The server no longer has a file it kept for this message (it drops unused ones): the next try sends all.
            val forgotten = (failure as? PeopleChatException)?.code == "invalid_files"
            revise(item.id, id) { it.copy(failed = true, kept = if (forgotten) emptyMap() else it.kept) }
        }
    }

    /** The person called Senko: it runs on this phone, and only its finished answer is posted. */
    private fun askSenko(request: String, asked: PeopleChatMessage, id: String) {
        val runner = senko ?: return
        if (senkoRuns[id] != null) { notice(id, PeopleChatSenkoNotice.Busy); return }
        change { it.copy(senkoWorking = it.senkoWorking + id, senkoNotice = it.senkoNotice - id) }
        senkoRuns[id] = scope.launch {
            // Senko reads the whole chat, not only the part this phone has shown so far.
            var pages = 0
            while (id !in current.reachedStart && pages++ < PeopleChatSenko.CONTEXT_PAGES &&
                current.messages[id].orEmpty().sumOf { it.text.length } < PeopleChatSenko.CONTEXT_LENGTH
            ) {
                val held = current.messages[id].orEmpty().size
                loadEarlier(id)
                if (current.messages[id].orEmpty().size == held) break
            }
            val context = PeopleChatSenko.context(current.messages[id].orEmpty(), current.chat(id), asked.seq)
            // The others' "Senko is working for …" line fades by itself: it is said again while the run lasts.
            val beat = launch {
                while (isActive) {
                    quietly { service.activity(id, PeopleChatActivity.Senko) }
                    delay(SENKO_BEAT_MS)
                }
            }
            val outcome = try {
                runner.answer(request, context) { reply -> change { it.copy(senkoRun = it.senkoRun + (id to reply)) } }
            } catch (stopped: CancellationException) {
                PeopleChatSenkoOutcome.Failed
            } finally {
                beat.cancel()
            }
            // A stopped run still tells the chat: what follows must not be cut short with it.
            withContext(NonCancellable) {
                quietly { service.activity(id, PeopleChatActivity.Idle) }
                finishSenko(outcome, runner, id)
                senkoRuns.remove(id)
                change { it.copy(senkoWorking = it.senkoWorking - id, senkoRun = it.senkoRun - id) }
            }
        }
    }

    /** The person stopped their request: the run ends and the chat is told Senko did not finish. */
    fun stopSenko(id: String) { senkoRuns[id]?.cancel() }

    fun dismissSenkoNotice(id: String) = change { it.copy(senkoNotice = it.senkoNotice - id) }

    private fun notice(id: String, notice: PeopleChatSenkoNotice) = change { it.copy(senkoNotice = it.senkoNotice + (id to notice)) }

    private suspend fun finishSenko(outcome: PeopleChatSenkoOutcome, runner: PeopleChatSenkoRunner, id: String) {
        val text = when (outcome) {
            is PeopleChatSenkoOutcome.Answer -> PeopleChatSenko.posted(outcome.text)
            PeopleChatSenkoOutcome.Failed -> runner.couldNotFinish
            PeopleChatSenkoOutcome.Allowance -> return notice(id, PeopleChatSenkoNotice.Allowance)
            PeopleChatSenkoOutcome.Unavailable -> return notice(id, PeopleChatSenkoNotice.Unavailable)
        }
        val carried = (outcome as? PeopleChatSenkoOutcome.Answer)?.files.orEmpty()
        try {
            // A file that cannot be sent is left out: the words still arrive.
            val sent = carried.mapNotNull { file ->
                (attempt { service.upload(id, file.name, file.mime, file.file) } ?: attempt { service.upload(id, file.name, file.mime, file.file) })?.id
            }
            // The same client id on each try: the server keeps one copy.
            val client = UUID.randomUUID()
            repeat(SENKO_POST_TRIES) { tried ->
                if (tried > 0) delay(SENKO_POST_WAIT_MS)
                attempt { service.send(id, client, PeopleChatMessage.KIND_SENKO, text, sent) }?.let { stored ->
                    received(stored, id)
                    return
                }
            }
            notice(id, PeopleChatSenkoNotice.NotPosted)
        } finally {
            carried.forEach { runCatching { it.file.delete() } }
        }
    }

    /**
     * A file of a chat's message on this phone, read from the server the first time. Null when it cannot be read
     * now. The name on disk is the sender's, cleaned: it is only ever a name inside this chat's own folder.
     */
    suspend fun localFile(chat: String, file: PeopleChatFile): java.io.File? {
        val root = files ?: return null
        if (!SAFE_ID.matches(chat) || !SAFE_ID.matches(file.id)) return null
        val name = file.name.replace(Regex("""[\\/\u0000-\u001f]"""), "_").trim('.', ' ').take(80).ifEmpty { "file" }
        val kept = java.io.File(root, "$chat/${file.id}/$name")
        if (kept.isFile) return kept
        return attempt { service.download(chat, file.id, kept) }?.let { kept.takeIf(java.io.File::isFile) }
    }

    /** The person is writing: the others see it, at most one signal every few seconds. */
    fun typed(id: String, empty: Boolean) {
        if (empty) {
            if (lastTyping.remove(id) != null) scope.launch { quietly { service.activity(id, PeopleChatActivity.Idle) } }
            return
        }
        val last = lastTyping[id]
        if (last != null && now() - last < TYPING_EVERY_MS) return
        lastTyping[id] = now()
        scope.launch { quietly { service.activity(id, PeopleChatActivity.Typing) } }
    }

    private fun setActivity(state: PeopleChatActivity, member: String, id: String) {
        val key = "$id/$member"
        activityExpiry.remove(key)?.cancel()
        if (state == PeopleChatActivity.Idle || current.chat(id)?.me?.id == member) {
            clearActivity(member, id)
            return
        }
        change { it.copy(activity = it.activity + (id to (it.activity[id].orEmpty() + (member to state)))) }
        // Nobody says "stopped" when they put the phone down: the line fades by itself.
        activityExpiry[key] = scope.launch {
            delay(TYPING_LIFE_MS)
            activityExpiry.remove(key)
            clearActivity(member, id)
        }
    }

    private fun clearActivity(member: String, id: String) {
        if (current.activity[id]?.containsKey(member) != true) return
        change { it.copy(activity = it.activity + (id to (it.activity[id].orEmpty() - member))) }
    }

    // Chats, people and links

    private fun keep(chat: PeopleChat) = change { it.copy(chats = ordered(it.chats.filter { each -> each.id != chat.id } + chat)) }

    suspend fun create(title: String): PeopleChat {
        val chat = service.create(title.trim().ifEmpty { null })
        keep(chat)
        // The stream in flight does not know this chat: a new one does.
        stop()
        start()
        return chat
    }

    suspend fun rename(id: String, title: String) = keep(service.rename(id, title.trim()))

    suspend fun setProfile(id: String, name: String?, cat: String?) = keep(service.setProfile(id, name?.trim(), cat))

    suspend fun suggestion(id: String): PeopleChatSuggestion = service.suggestion(id)

    /** Leaves the chat (the last person out deletes it). */
    suspend fun leave(id: String) {
        val me = current.chat(id)?.me ?: return
        service.remove(id, me.id)
        forget(id)
        change { it.copy(chats = it.chats.filter { chat -> chat.id != id }, route = it.route.takeUnless { route -> route == PeopleChatRoute.Chat(id) }) }
    }

    suspend fun remove(member: PeopleChatMember, id: String) {
        service.remove(id, member.id)
        // Removing someone turns the link off.
        change { it.copy(invites = it.invites - id) }
        quietly { refresh() }
    }

    /** A new link; any earlier one stops working. */
    suspend fun makeInvite(id: String) {
        val invite = service.newInvite(id)
        change { it.copy(invites = it.invites + (id to PeopleChatHeldInvite(invite, now() + invite.expiresIn * 1000L))) }
    }

    /** The link made in this run of the app, while it still works. */
    fun invite(id: String): PeopleChatInvite? = current.invites[id]?.takeIf { it.endsAt > now() }?.invite

    fun inviteSecondsLeft(id: String): Int = current.invites[id]?.let { ((it.endsAt - now()) / 1000).toInt().coerceAtLeast(0) } ?: 0

    /** Seconds an earlier link still works; null when the server did not say. */
    suspend fun inviteLife(id: String): Int? = attempt { service.inviteLife(id) }

    suspend fun preview(code: String): PeopleChatInvitePreview = service.preview(code)

    suspend fun join(code: String, name: String?, cat: String?): PeopleChat {
        val chat = service.join(code, name, cat)
        keep(chat)
        // The stream in flight does not know this chat: a new one does.
        stop()
        start()
        return chat
    }

    /** The answer, or null when the call failed. Cancellation still stops the caller. */
    private suspend fun <T> attempt(call: suspend () -> T): T? =
        try { call() } catch (cancelled: CancellationException) { throw cancelled } catch (_: Exception) { null }

    private suspend fun quietly(call: suspend () -> Unit) { attempt(call) }

    companion object {
        const val PAGE_SIZE = 50
        private val SAFE_ID = Regex("[A-Za-z0-9-]{1,64}")
        private const val CATCH_UP_SIZE = 100
        const val TYPING_LIFE_MS = 6_000L
        const val TYPING_EVERY_MS = 4_000L
        const val SENKO_BEAT_MS = 4_000L
        private const val SENKO_POST_TRIES = 3
        private const val SENKO_POST_WAIT_MS = 2_000L
        private const val FIRST_WAIT_MS = 2_000L
        private const val LONGEST_WAIT_MS = 30_000L
        private const val PREFERENCES = "people_chat"
        private const val AVAILABLE_KEY = "available_v1"

        /** Newest activity first; the id settles a tie so the order never flickers. */
        fun ordered(chats: List<PeopleChat>): List<PeopleChat> =
            chats.sortedWith(compareByDescending<PeopleChat> { it.activity }.thenByDescending { it.id })

        @Volatile private var instance: PeopleChatStore? = null

        fun get(context: Context): PeopleChatStore = instance ?: synchronized(this) {
            instance ?: run {
                val app = context.applicationContext
                val preferences = app.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
                PeopleChatStore(
                    PeopleChatLaunch.service(app),
                    CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate),
                    saved = object : PeopleChatSaved {
                        override var available: Boolean
                            get() = preferences.getBoolean(AVAILABLE_KEY, false)
                            set(value) = preferences.edit().putBoolean(AVAILABLE_KEY, value).apply()
                    },
                    senko = PeopleChatLaunch.senko(app),
                    // Under the folder other apps can be handed files from, for "Open with".
                    files = java.io.File(app.cacheDir, "shared/people-chat"),
                    slim = { files -> withContext(Dispatchers.IO) { files.map(PeopleChatPictures::slimmed) } },
                ).also { instance = it }
            }
        }

        /** The Senko session ended or changed: a store that was never made has nothing to clear. */
        fun sessionEnded() { instance?.signedOut() }
    }
}
