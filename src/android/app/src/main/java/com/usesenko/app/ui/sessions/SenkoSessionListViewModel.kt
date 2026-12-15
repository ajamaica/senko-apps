package com.usesenko.app.ui.sessions

import android.content.Context
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.FolderEntity
import com.usesenko.app.auth.ClaudeOAuthManager
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.data.model.LLMMessage
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.data.storage.ChatArtifact
import com.usesenko.app.data.storage.ChatArtifacts
import com.usesenko.app.sandbox.ExecutionCoordinator
import com.usesenko.app.suggestions.SuggestionOptInActions
import com.usesenko.app.ui.chat.ChatViewModelStore
import com.usesenko.app.ui.preview.pinsAfterChatDeleted
import com.usesenko.app.ui.chat.core.ChatDisplayText
import com.usesenko.app.ui.chat.titleConversationBlock
import com.usesenko.app.ui.chat.titleLanguageDirective
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.flow.*
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

/** History state and commands, reconstructed from public contracts and native observations. */
@OptIn(FlowPreview::class)
class SessionListViewModel(
    private val chatRepository: ChatRepository,
    private val providerRepository: ProviderRepository,
    private val context: Context,
) : ViewModel() {
    data class GroupPickerRequest(val sessionIds: List<String>, val anyFiled: Boolean, val fromMultiSelect: Boolean)

    sealed interface GroupSuggestion {
        data class Merge(val folderId: String, val folderName: String) : GroupSuggestion
        data class Create(val name: String, val description: String?) : GroupSuggestion
    }

    private val sessions = MutableStateFlow<List<ChatSessionEntity>>(emptyList())
    val allSessions: StateFlow<List<ChatSessionEntity>> = sessions.asStateFlow()
    private val loaded = MutableStateFlow(false)
    val isInitialLoadComplete: StateFlow<Boolean> = loaded.asStateFlow()
    val searchQuery = MutableStateFlow("")
    val isSearchActive = MutableStateFlow(false)
    val searchResults = MutableStateFlow<List<ChatSessionEntity>>(emptyList())
    val isSearching = MutableStateFlow(false)
    val searchSnippets = MutableStateFlow<Map<String, String>>(emptyMap())
    val displayedSessions: StateFlow<List<ChatSessionEntity>> = combine(sessions, searchResults, isSearchActive, searchQuery) { all, matches, active, query ->
        if (active && query.isNotBlank()) matches else all
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyList())
    val folders = MutableStateFlow<List<FolderEntity>>(emptyList())
    private val preferences = context.getSharedPreferences("session_list_ui", Context.MODE_PRIVATE)
    val collapsedFolderIds = MutableStateFlow(preferences.getStringSet("collapsedFolderIds", emptySet()).orEmpty().toSet())
    val groupPickerRequest = MutableStateFlow<GroupPickerRequest?>(null)
    val groupSuggesting = MutableStateFlow(false)
    val groupSuggestion = MutableStateFlow<GroupSuggestion?>(null)
    val groupSuggestFailed = MutableStateFlow(false)
    /** The last group choice failed (the chats were not moved); the open picker says so until the next choice. */
    val groupApplyFailed = MutableStateFlow(false)
    val isSelecting = MutableStateFlow(false)
    val selectedIds = MutableStateFlow<Set<String>>(emptySet())
    val regeneratingIds = MutableStateFlow<Set<String>>(emptySet())
    val newTopSessionEvent = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
    val folderMemberCounts: StateFlow<Map<String, Int>> = sessions.map { rows ->
        rows.mapNotNull { it.folderId }.groupingBy { it }.eachCount()
    }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), emptyMap())
    private var previousIds: Set<String>? = null

    init {
        viewModelScope.launch {
            chatRepository.observeSessions().collect { rows ->
                val previous = previousIds
                val first = rows.firstOrNull()?.id
                previousIds = rows.mapTo(mutableSetOf()) { it.id }
                sessions.value = rows
                loaded.value = true
                if (previous != null && first != null && first !in previous) newTopSessionEvent.tryEmit(Unit)
            }
        }
        viewModelScope.launch { chatRepository.observeFolders().collect { folders.value = it } }
        viewModelScope.launch {
            combine(searchQuery, isSearchActive) { query, active -> query to active }
                .distinctUntilChanged()
                .onEach { (query, active) -> isSearching.value = active && query.isNotBlank() }
                .debounce(300).collect { (query, active) ->
                    try {
                        val matches = if (active && query.isNotBlank()) withContext(Dispatchers.IO) {
                            chatRepository.searchSessions(query)
                        } else emptyList()
                        searchResults.value = matches
                        searchSnippets.value = withContext(Dispatchers.IO) { snippets(matches, query) }
                    } finally { isSearching.value = false }
                }
        }
    }

    fun toggleSelect(id: String) {
        selectedIds.value = selectedIds.value.let { if (id in it) it - id else it + id }
    }

    fun enterSelection(id: String) {
        isSelecting.value = true
        selectedIds.value = selectedIds.value + id
    }

    fun selectAll() { selectedIds.value = sessions.value.mapTo(linkedSetOf()) { it.id } }

    fun clearSelection() {
        isSelecting.value = false
        selectedIds.value = emptySet()
    }

    /** The files the delete dialog lists for `ids`, one per top-level item. */
    suspend fun chatArtifacts(ids: Set<String>): List<ChatArtifact> = withContext(Dispatchers.IO) {
        val titles = sessions.value.associate { it.id to it.title.orEmpty() }
        ids.sorted().flatMap { ChatArtifacts.list(context.filesDir, it, titles[it].orEmpty()) }
    }

    /**
     * Deletes the chats. Of `artifacts`, the ones whose id is in `deleting` go with them; the rest
     * move to shared/Kept from chats. Everything else in each chat's folder is removed.
     */
    fun deleteSessions(ids: Set<String>, artifacts: List<ChatArtifact>, deleting: Set<String>) {
        viewModelScope.launch { removeSessions(ids, artifacts, deleting) }
    }

    private suspend fun removeSessions(ids: Set<String>, artifacts: List<ChatArtifact>, deleting: Set<String>) {
        for (id in ids) {
            ExecutionCoordinator.sessionDidTerminate(id)
            chatRepository.deleteSession(id)
            ChatViewModelStore.release(id)
            withContext(Dispatchers.IO) {
                val kept = artifacts.filter { it.sessionId == id && it.id !in deleting }
                val moves = ChatArtifacts.keep(context.filesDir, kept)
                val dir = ChatArtifacts.sessionDir(context.filesDir, id)
                // The guest can leave links in the chat's folders: remove them, never what they name.
                com.usesenko.app.sandbox.GuestFolderFiles.deleteTree(dir)
                pinsAfterChatDeleted(context, dir, moves)
            }
        }
        // A pick-up suggestion may point at a deleted chat; replans on the suggestions' background thread.
        SuggestionOptInActions.replanAsync(context)
    }

    private fun filed(id: String): Boolean {
        val folder = sessions.value.firstOrNull { it.id == id }?.folderId ?: return false
        return folders.value.any { it.id == folder }
    }

    private fun resetSuggestion() {
        groupSuggestion.value = null
        groupSuggestFailed.value = false
        groupSuggesting.value = false
    }

    fun requestGroupPicker(sessionId: String) {
        resetSuggestion()
        groupPickerRequest.value = GroupPickerRequest(listOf(sessionId), filed(sessionId), false)
    }

    fun requestGroupPickerForSelection() {
        val ids = selectedIds.value.toList()
        if (ids.isEmpty()) return
        resetSuggestion()
        groupPickerRequest.value = GroupPickerRequest(ids, ids.any(::filed), true)
    }

    // Dismissal resets presentation state; an already-submitted request may finish later.
    fun dismissGroupPicker() {
        groupApplyFailed.value = false
        if (groupPickerRequest.value?.fromMultiSelect == true) clearSelection()
        groupPickerRequest.value = null
        resetSuggestion()
    }

    fun suggestGroup() {
        val request = groupPickerRequest.value ?: return
        if (groupSuggesting.value) return
        groupSuggesting.value = true
        groupSuggestion.value = null
        groupSuggestFailed.value = false
        viewModelScope.launch {
            try {
                val selected = request.sessionIds.sorted().mapNotNull { chatRepository.getSession(it) }
                check(selected.isNotEmpty()) { "No sessions selected" }
                val currentFolders = chatRepository.listFolders()
                val prompt = groupingPrompt(selected, currentFolders, chatRepository.dao.listSessions())
                groupSuggestion.value = requestResponse(prompt, GROUP_SYSTEM, 256, selected.firstOrNull()?.modelId,
                    request.sessionIds.joinToString(",")) { parseGroupSuggestion(it, currentFolders) }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                groupSuggestFailed.value = true
                AppLogger.warning(TAG, "group.failed error=${error.javaClass.simpleName}")
            } finally { groupSuggesting.value = false }
        }
    }

    // The choice being applied; a second tap while it runs is ignored, so one choice makes one folder.
    private var applyingGroupChoice: kotlinx.coroutines.Job? = null

    fun applyGroupChoice(choice: GroupChoice) {
        val request = groupPickerRequest.value ?: return
        if (applyingGroupChoice?.isActive == true) return
        groupApplyFailed.value = false
        applyingGroupChoice = viewModelScope.launch {
            try {
                val folderId = when (choice) {
                    is GroupChoice.Existing -> choice.folderId
                    is GroupChoice.Create -> {
                        val suggested = groupSuggestion.value as? GroupSuggestion.Create
                        val fromSuggestion = suggested != null && suggested.name.trim().equals(choice.name.trim(), ignoreCase = true)
                        val origin = if (fromSuggestion) FolderEntity.ORIGIN_AI else FolderEntity.ORIGIN_MANUAL
                        chatRepository.createFolder(choice.name, choice.description, origin).id
                    }
                    GroupChoice.RemoveFromGroup -> null
                }
                chatRepository.setFolderForSessions(folderId, request.sessionIds)
                if (choice is GroupChoice.Create && folderId != null) focusFolder(folderId)
                dismissGroupPicker()
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                // The picker stays open and says so, so the choice can be tried again.
                groupApplyFailed.value = true
                AppLogger.warning(TAG, "group.apply_failed error=${error.javaClass.simpleName}")
            }
        }
    }

    private fun setCollapsed(ids: Set<String>) {
        collapsedFolderIds.value = ids
        preferences.edit().putStringSet("collapsedFolderIds", ids).apply()
    }

    private fun focusFolder(id: String) { setCollapsed(folders.value.mapTo(mutableSetOf()) { it.id } - id) }

    fun deleteFolderWithSessions(folderId: String) {
        viewModelScope.launch {
            // This path has no file list to tick, so every file the chats made is kept.
            val ids = chatRepository.sessionIdsInFolder(folderId).toSet()
            removeSessions(ids, chatArtifacts(ids), emptySet())
            chatRepository.dao.deleteFolder(folderId)
            setCollapsed(collapsedFolderIds.value - folderId)
        }
    }

    fun toggleFolderPin(folderId: String) { viewModelScope.launch { chatRepository.toggleFolderPin(folderId) } }

    fun renameFolder(folderId: String, name: String, description: String?) {
        viewModelScope.launch { chatRepository.renameFolder(folderId, name, description) }
    }

    fun dissolveFolder(folderId: String) {
        viewModelScope.launch { chatRepository.dissolveFolder(folderId); setCollapsed(collapsedFolderIds.value - folderId) }
    }

    fun togglePin(id: String) {
        viewModelScope.launch {
            val row = chatRepository.getSession(id) ?: return@launch
            chatRepository.dao.updatePinnedAt(id, if (row.pinnedAt == null) System.currentTimeMillis() else null)
        }
    }

    fun updateTitleAndCategory(id: String, title: String, category: String?) {
        viewModelScope.launch { chatRepository.updateSessionTitleAndCategory(id, title, category) }
    }

    fun regenerateTitle(id: String) {
        if (id in regeneratingIds.value) {
            AppLogger.info(TAG, "title.skipped session=$id reason=busy")
            return
        }
        viewModelScope.launch {
            try { regenerate(id) } finally { regeneratingIds.value -= id }
        }
    }

    private suspend fun regenerate(id: String) {
        val row = chatRepository.getSession(id) ?: run {
            AppLogger.info(TAG, "title.skipped session=$id reason=missing_session")
            return
        }
        val messages = chatRepository.loadMessages(id)
        val firstUser = messages.firstOrNull { it.role == "user" }?.let { storedText(it.partsJson, "\n", true) } ?: run {
            AppLogger.info(TAG, "title.skipped session=$id reason=no_user_message")
            return
        }
        regeneratingIds.value += id
        try {
            val conversation = listOfNotNull(
                messages.firstOrNull { it.role == "user" },
                messages.firstOrNull { it.role == "assistant" && storedText(it.partsJson, "\n", true).isNotBlank() },
                messages.lastOrNull { it.role == "user" },
                messages.lastOrNull { it.role == "assistant" }?.takeIf { storedText(it.partsJson, "\n", true).isNotBlank() },
            ).distinctBy { it.id }.joinToString("\n") { message ->
                    val label = if (message.role == "user") "User" else "Assistant"
                    "$label: ${storedText(message.partsJson, "\n", true).take(200)}"
                }.trimEnd()
            val parsed = requestResponse(titlePrompt(conversation), TITLE_SYSTEM, 100, row.modelId, id) {
                titleResult(it).takeIf { result -> result.first.isNotBlank() }
            }
            chatRepository.updateSessionTitleAndCategory(id, parsed.first, parsed.second)
            AppLogger.info(TAG, "title.saved session=$id category=${parsed.second != null}")
            return
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            AppLogger.warning(TAG, "title.failed session=$id error=${error.javaClass.simpleName}")
        }
        // A manual edit may have arrived while the provider was responding.
        val latest = chatRepository.getSession(id) ?: return
        if (latest.title.isNullOrBlank() || latest.title.trim() == "New Chat") {
            val text = ChatDisplayText.withoutAttachedFiles(firstUser).replace(Regex("\\s+"), " ").trim()
            if (text.isNotEmpty()) {
                chatRepository.updateSessionTitle(id, if (text.length > 30) text.take(30) + "…" else text)
                AppLogger.info(TAG, "title.fallback_applied session=$id")
            } else AppLogger.info(TAG, "title.fallback_skipped session=$id reason=empty_text")
        } else AppLogger.info(TAG, "title.fallback_skipped session=$id reason=existing_title")
    }

    private suspend fun <T> requestResponse(
        prompt: String,
        system: String,
        tokens: Int,
        primaryModelId: String?,
        sessionLabel: String,
        decode: (String) -> T?,
    ): T {
        val visible = providerRepository.allVisibleEntries()
        val preferred = visible.firstOrNull { it.model.id == primaryModelId || it.id == primaryModelId }
        val candidates = (listOfNotNull(providerRepository.resolveTitleSubEntry(), preferred) + visible)
            .filter { it.model.isTextOutput }.distinctBy(ModelEntry::id)
        for (entry in candidates) {
            try {
                val instance = providerRepository.instance(entry.providerInstanceId) ?: continue
                var key = providerRepository.usableApiKey(instance) ?: continue
                if (instance.providerType == ProviderType.anthropic && instance.credentialType == ProviderCredential.oauth) {
                    ClaudeOAuthManager(context, instance.id).validAccessToken()?.let { refreshed ->
                        key = refreshed
                        providerRepository.saveApiKey(instance.id, refreshed)
                    }
                }
                val budget = if (entry.model.supportsReasoning == true) 2048 else tokens
                AppLogger.info(TAG, "request.dispatch sessions=$sessionLabel model=${entry.model.id} tokens=$budget")
                val response = withContext(Dispatchers.IO) {
                    ProviderFactory.create(instance, key, entry.model, context).sendMessage(
                        listOf(LLMMessage(LLMMessage.Role.USER, prompt)), system, budget, thinkingLevel = ThinkingLevel.OFF,
                    ).text
                }
                val decoded = decode(response)
                if (decoded != null) {
                    AppLogger.info(TAG, "request.accepted sessions=$sessionLabel model=${entry.model.id}")
                    return decoded
                }
                AppLogger.info(TAG, "request.empty_or_invalid sessions=$sessionLabel model=${entry.model.id}")
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                AppLogger.warning(TAG, "request.failed sessions=$sessionLabel model=${entry.model.id} error=${error.javaClass.simpleName}")
            }
        }
        throw IllegalStateException("No model produced a usable response")
    }

    private fun titlePrompt(conversation: String): String =
        TITLE_INTRO + titleLanguageDirective() + TITLE_FORMAT + titleConversationBlock(conversation)

    private fun groupingPrompt(selected: List<ChatSessionEntity>, existing: List<FolderEntity>, all: List<ChatSessionEntity>): String = buildString {
        append("The user selected these chat sessions to file into a folder:\n")
        selected.sortedBy { it.id }.take(20).forEach { append("- ${it.title ?: "Untitled"} [${it.category ?: "other"}]\n") }
        append("\nExisting folders with sample member titles:\n")
        existing.forEach { folder ->
            val titles = all.filter { it.folderId == folder.id }.take(3).mapNotNull { it.title }
            val detail = folder.description?.takeIf { it.isNotBlank() }?.let { " ($it)" }.orEmpty()
            append("- \"${folder.name}\"$detail: ${titles.joinToString(" / ")}\n")
        }
        append("\n")
        append(GROUP_REQUEST)
    }

    fun duplicateSession(id: String) {
        viewModelScope.launch { duplicateHistorySession(chatRepository, id, context.filesDir) }
    }

    fun createNewSession(groupId: String? = null, folderId: String? = null): String? {
        if (providerRepository.allVisibleEntries().isEmpty()) return null
        return buildString {
            append("__new__"); append(UUID.randomUUID())
            if (groupId != null) { append("__grp__"); append(groupId) }
            if (folderId != null) { append("__fld__"); append(folderId) }
        }
    }

    fun hasProviders(): Boolean = providerRepository.instances.isNotEmpty()

    private suspend fun snippets(rows: List<ChatSessionEntity>, query: String): Map<String, String> {
        if (query.isBlank()) return emptyMap()
        val found = linkedMapOf<String, String>()
        for (row in rows) {
            if (row.title?.contains(query, ignoreCase = true) == true) continue
            val text = chatRepository.loadMessages(row.id).asSequence().map { storedText(it.partsJson) }
                .firstOrNull { it.contains(query, ignoreCase = true) } ?: continue
            val position = text.indexOf(query, ignoreCase = true)
            val start = (position - 50).coerceAtLeast(0)
            val end = (position + query.length + 50).coerceAtMost(text.length)
            found[row.id] = (if (start > 0) "…" else "") + text.substring(start, end).replace('\n', ' ') + if (end < text.length) "…" else ""
        }
        return found
    }

    companion object {
        private const val TAG = "SessionListViewModel"
        private const val GROUP_SYSTEM = "You organize chat sessions into folders. Respond with a single valid JSON object only."
        private const val TITLE_SYSTEM = "You generate concise titles for conversations. You MUST respond with a single valid JSON object: {\"title\": \"...\", \"category\": \"...\"} (plus \"folder\" when the request asks for it). No other text."
        private const val TITLE_INTRO = "Based on the following conversation, generate a short title (max 6 words) that captures the topic. Also pick a task category from: code, writing, research, analysis, creative, chat, math, translation, health, finance, travel, education, design, productivity, support, other."
        private const val TITLE_FORMAT = "\n\nYou MUST respond with valid JSON only. Example:\n{\"title\": \"Debug Login Page Issue\", \"category\": \"code\"}\n\n"
        private const val GROUP_REQUEST = "Decide: merge them into ONE existing group (only if they clearly fit it), or propose ONE new group name (2-8 characters preferred, in the same language as the session titles). For a new group also write \"description\": one sentence (under 100 characters, same language as the name) describing what belongs in it — it will guide future automatic grouping.\n\nYou MUST respond with valid JSON only. Examples:\n{\"decision\": \"merge\", \"folder\": \"Work\"}\n{\"decision\": \"create\", \"name\": \"Trip Planning\", \"description\": \"Flights, hotels and itineraries for upcoming trips\"}"

        private fun jsonObject(text: String): JSONObject? = try {
            val first = text.indexOf('{')
            val last = text.lastIndexOf('}')
            if (first < 0 || last < first) null else JSONObject(text.substring(first, last + 1))
        } catch (_: Exception) { null }

        internal fun parseGroupSuggestion(text: String, folders: List<FolderEntity>): GroupSuggestion? {
            val json = jsonObject(text) ?: return null
            val folder = json.optString("folder").trim()
            if (json.optString("decision").equals("merge", ignoreCase = true)) {
                folders.filter { it.name.trim().equals(folder, ignoreCase = true) }.maxByOrNull { it.updatedAt }?.let { return GroupSuggestion.Merge(it.id, it.name) }
            }
            val name = json.optString("name", folder).trim()
            if (name.isBlank()) return null
            return GroupSuggestion.Create(name, json.optString("description").trim().take(100).ifEmpty { null })
        }

        private fun titleResult(text: String): Pair<String, String?> {
            val cleaned = text.replace("```json", "").replace("```", "").trim()
            val json = jsonObject(cleaned)
            val title = json?.optString("title")?.trim().orEmpty()
            if (title.isNotEmpty()) return title to json?.optString("category")?.trim()?.ifEmpty { null }
            val partial = Regex("\"title\"\\s*:\\s*\"([^\"]+)\"").find(cleaned)?.groupValues?.get(1)?.trim()
            if (!partial.isNullOrEmpty()) return partial to null
            return cleaned.lineSequence().firstOrNull().orEmpty().take(50) to null
        }

        private fun storedText(raw: String, separator: String = " ", keepEmpty: Boolean = false): String = try {
            val parts = JSONArray(raw)
            (0 until parts.length()).mapNotNull { index ->
                val part = parts.optJSONObject(index)
                if (part?.optString("type") == "text") part.optString("value").takeIf { keepEmpty || it.isNotEmpty() } else null
            }.joinToString(separator).let(ChatDisplayText::withoutAttachedFiles)
        } catch (_: Exception) { "" }

        fun factory(chatRepository: ChatRepository, providerRepository: ProviderRepository, appContext: Context): ViewModelProvider.Factory =
            object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T = SessionListViewModel(chatRepository, providerRepository, appContext) as T
            }
    }
}
