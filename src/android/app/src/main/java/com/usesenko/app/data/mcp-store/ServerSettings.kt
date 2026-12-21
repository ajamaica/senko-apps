package com.usesenko.app.data.repository

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import com.usesenko.app.agent.PromptTags
import com.usesenko.app.mcp.oauth.MCPOAuthConfig
import com.usesenko.app.sandbox.GuestFolderFiles
import com.usesenko.app.util.SecretRedaction
import java.io.File
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject

class MCPRepository(private val context: Context) {
    data class MCPServerConfig(
        val id: String, val note: String? = null, val enabled: Boolean = true,
        val url: String? = null, val headers: Map<String, String> = emptyMap(),
        val command: String? = null, val args: List<String> = emptyList(), val env: Map<String, String> = emptyMap(),
        val startupTimeoutSeconds: Int? = null, val oauth: MCPOAuthConfig? = null,
        val createdAt: Long = System.currentTimeMillis(),
    ) {
        /** The app's managed service: its id with exactly its command and script, nothing a backup or the guest can pass for it. */
        val isSenkoManaged: Boolean get() = id == MANAGED_ID && command == MANAGED_COMMAND && args == listOf(MANAGED_SCRIPT)
        val isStdio: Boolean get() = !command.isNullOrBlank()
        /**
         * The address or the command line as a list may show it: redacted, so a token typed into a query string or
         * an argument is not readable wherever a service is listed. Never what is stored, sent or run.
         */
        val transportSummary: String get() = if (isStdio) SecretRedaction.commandLine(command.orEmpty(), args) else SecretRedaction.address(url.orEmpty())
    }
    private val state = MutableStateFlow<List<MCPServerConfig>>(emptyList())
    val servers: StateFlow<List<MCPServerConfig>> = state.asStateFlow()
    /** The guest's `mcp-servers` folder: it can write here, so the file is never read or written through a link. */
    private val folder: File get() = File(context.filesDir, "senko-global/mcp-servers")
    private val storage: File get() = File(folder, "servers.json")
    private val helper by lazy { OverrideDatabase(context) }
    /** servers.json is there but was not read (too large, not a file): it is not rewritten from memory. */
    @Volatile private var fileRefused = false
    /**
     * Services a restore brought in that the user has not turned on in the app yet. Kept in the app's own
     * database, which the guest cannot write: the guest can rewrite `servers.json` (and its CLI can set
     * `enabled`), but none of these is listed to the model or reported as on until the user turns it on.
     */
    private val awaitingApproval = MutableStateFlow<Set<String>>(emptySet())
    val pendingApproval: StateFlow<Set<String>> = awaitingApproval.asStateFlow()
    /**
     * The entries a restore brought in, kept here (not in `servers.json`, which the guest reads) until the user
     * approves them; by id. A mark from before entries were kept (database version 2) has none.
     */
    private val pendingConfigs = MutableStateFlow<Map<String, MCPServerConfig>>(emptyMap())
    val pendingEntries: StateFlow<Map<String, MCPServerConfig>> = pendingConfigs.asStateFlow()
    init { load() }

    fun load() {
        runCatching { readApprovals(helper.readableDatabase) }.onSuccess { rows ->
            awaitingApproval.value = rows.keys
            pendingConfigs.value = rows.mapNotNull { (id, entry) ->
                entry?.let { text -> runCatching { decode(id, JSONObject(text)) }.getOrNull() }?.let { id to it }
            }.toMap()
        }
        val file = storage
        val read = GuestFolderFiles.read(folder, file)
        fileRefused = read.blocksUpdate
        val text = (read as? GuestFolderFiles.Read.Bytes)?.bytes?.toString(Charsets.UTF_8) ?: run {
            if (read != GuestFolderFiles.Read.Missing) Log.w(TAG, "servers.json was not read: ${read.javaClass.simpleName}")
            state.value = emptyList(); return
        }
        var needsTimestamp = false
        state.value = try {
            val source = JSONObject(text).optJSONObject("mcpServers")
            val timestamp = System.currentTimeMillis()
            source?.keys()?.asSequence()?.mapIndexedNotNull { index, id ->
                val row = source.optJSONObject(id) ?: return@mapIndexedNotNull null
                if (!row.has("createdAt")) {
                    row.put("createdAt", timestamp - index)
                    needsTimestamp = true
                }
                decode(id, row)
            }?.toList().orEmpty().sortedByDescending { it.createdAt }
        }
        // The parser's message quotes the file, header values included; only its class and position are logged.
        catch (error: Exception) { Log.w(TAG, "servers.json is not valid JSON: ${SecretRedaction.parseFailure(error)}"); emptyList() }
        if (needsTimestamp) persist()
    }
    fun reloadFromDisk() = load()
    fun exportServerJSON(server: MCPServerConfig): String = JSONObject().put("mcpServers", JSONObject().put(server.id, encode(server))).toString(2)
    fun add(server: MCPServerConfig): Boolean {
        // A servers.json that was not read is never written over: the form shows mcp_save_failed.
        if (server.id.isBlank() || fileRefused) return false
        state.value = state.value.filterNot { it.id == server.id } + server
        persist()
        Log.i(TAG, "MCP server added: ${server.id}")
        return true
    }
    fun update(server: MCPServerConfig): Boolean {
        // Saving a waiting entry's form changes the entry that waits; it still waits, off, and is written into
        // servers.json only when the user turns it on after the review (the form masks values and re-splits arguments,
        // so it is not that review).
        if (server.id in awaitingApproval.value) {
            val waiting = server.copy(enabled = false)
            helper.writableDatabase.execSQL("INSERT OR REPLACE INTO mcp_awaiting_approval(mcp_id, entry) VALUES(?, ?)", arrayOf(server.id, encode(waiting).toString()))
            pendingConfigs.value = pendingConfigs.value + (server.id to waiting)
            return true
        }
        if (fileRefused || state.value.none { it.id == server.id }) return false
        state.value = state.value.map { if (it.id == server.id) server else it }
        persist()
        return true
    }
    /** False, with nothing changed, when servers.json was not read: the delete could not be saved. */
    fun delete(id: String): Boolean {
        if (fileRefused) return false
        helper.writableDatabase.execSQL("DELETE FROM mcp_session_overrides WHERE mcp_id=?", arrayOf(id))
        forgetPending(id)
        state.value = state.value.filterNot { it.id == id }
        persist()
        Log.i(TAG, "Deleted MCP server: $id")
        return true
    }
    fun setEnabled(id: String, enabled: Boolean) {
        state.value.firstOrNull { it.id == id }?.let { update(it.copy(enabled = enabled)) }
    }
    fun toggle(id: String) { state.value.firstOrNull { it.id == id }?.let { setEnabled(id, !it.enabled) } }
    /**
     * The user reviewed this service ([review]) and turned it on in the app: the waiting entry is written into
     * `servers.json` now (over the device's own one of that id, if any) and no longer waits. Only the entry the user
     * saw ([reviewed]) is ever written ([approvable]): false, and still waiting, when the waiting entry is another
     * one by now, when it has both a command and an address, when the file was not read, or when it no longer waits.
     */
    fun approve(id: String, reviewed: MCPServerConfig): Boolean {
        // No longer waiting (deleted, or approved elsewhere, while the review showed): nothing reviewed is turned on.
        if (id !in awaitingApproval.value) return false
        val entry = pendingConfigs.value[id]
        if (!approvable(id, reviewed, entry, state.value.firstOrNull { it.id == id })) return false
        if (fileRefused) return false
        // A mark kept from before entries were stored has none: the entry reviewed is written back, so exactly what the
        // user saw is what the file holds (a guest's rewrite since the last read is replaced).
        val written = entry ?: reviewed
        state.value = (state.value.filterNot { it.id == id } + written).sortedByDescending { it.createdAt }
        persist()
        forgetPending(id)
        return true
    }
    private fun forgetPending(id: String) {
        helper.writableDatabase.execSQL("DELETE FROM mcp_awaiting_approval WHERE mcp_id=?", arrayOf(id))
        awaitingApproval.value = awaitingApproval.value - id
        pendingConfigs.value = pendingConfigs.value - id
    }
    fun isEnabledForSession(mcpId: String, sessionId: String): Boolean {
        if (mcpId in awaitingApproval.value) return false
        helper.readableDatabase.rawQuery("SELECT is_enabled FROM mcp_session_overrides WHERE session_id=? AND mcp_id=?", arrayOf(sessionId, mcpId)).use { cursor ->
            if (cursor.moveToFirst()) return cursor.getInt(0) != 0
        }
        return state.value.firstOrNull { it.id == mcpId }?.enabled ?: false
    }
    fun setSessionOverride(sessionId: String, mcpId: String, enabled: Boolean) {
        val global = state.value.firstOrNull { it.id == mcpId }?.enabled
        val db = helper.writableDatabase
        if (enabled == global) db.execSQL("DELETE FROM mcp_session_overrides WHERE session_id=? AND mcp_id=?", arrayOf(sessionId, mcpId))
        else db.execSQL("INSERT OR REPLACE INTO mcp_session_overrides(session_id,mcp_id,is_enabled) VALUES(?,?,?)", arrayOf(sessionId, mcpId, if (enabled) 1 else 0))
    }
    fun clearSessionOverrides(sessionId: String) { helper.writableDatabase.execSQL("DELETE FROM mcp_session_overrides WHERE session_id=?", arrayOf(sessionId)) }
    fun renameSessionOverrides(fromDraft: String, toReal: String) {
        if (fromDraft == toReal) return
        helper.writableDatabase.execSQL("UPDATE OR REPLACE mcp_session_overrides SET session_id=? WHERE session_id=?", arrayOf(toReal, fromDraft))
    }
    fun importJSON(text: String): List<MCPServerConfig> {
        val imported = try { importEntries(JSONObject(text)) } catch (error: Exception) {
            Log.w(TAG, "importJSON: not valid JSON: ${SecretRedaction.parseFailure(error)}")
            return emptyList()
        }
        if (imported.isEmpty() || fileRefused) return emptyList()
        for (server in imported) {
            state.value = if (state.value.any { it.id == server.id }) state.value.map { if (it.id == server.id) server else it } else state.value + server
        }
        state.value = state.value.sortedByDescending { it.createdAt }
        persist()
        Log.i(TAG, "Imported ${imported.size} MCP server(s)")
        return imported
    }
    fun previewImport(text: String): Int = try { importEntries(JSONObject(text)).size } catch (_: Exception) { 0 }
    fun mcpPromptFragment(sessionId: String, usesSenko: Boolean = false): String? {
        val pending = awaitingApproval.value
        val enabled = state.value.filter { listedToModel(it, usesSenko, pending) { id -> isEnabledForSession(id, sessionId) } }
        val api = if (usesSenko) com.usesenko.app.managed.SenkoApiClient.get(context) else null
        return promptSnippet(enabled, api?.connectedAppsAvailable == true, api?.webToolsAvailable == true)
    }

    private fun persist() {
        if (fileRefused) { Log.e(TAG, "servers.json was not read, so it is not overwritten"); return }
        try {
            folder.mkdirs()
            val values = JSONObject()
            state.value.forEach { values.put(it.id, encode(it)) }
            GuestFolderFiles.writeText(folder, storage, JSONObject().put("mcpServers", values).toString(2))
        } catch (error: Exception) { Log.e(TAG, "Failed to write servers.json: ${error.message}") }
    }
    private fun encode(server: MCPServerConfig): JSONObject = JSONObject().also { value ->
        if (server.isStdio) {
            value.put("command", server.command)
            if (server.args.isNotEmpty()) value.put("args", JSONArray(server.args))
            if (server.env.isNotEmpty()) value.put("env", JSONObject(server.env))
            server.startupTimeoutSeconds?.let { value.put("startupTimeoutSeconds", it) }
        } else if (!server.url.isNullOrBlank()) {
            value.put("url", server.url)
            if (server.headers.isNotEmpty()) value.put("headers", JSONObject(server.headers))
            server.oauth?.takeIf { it.isConfigured }?.let { value.put("oauth", it.toJson()) }
        }
        server.note?.takeIf { it.isNotBlank() }?.let { value.put("note", it) }
        value.put("enabled", server.enabled).put("createdAt", server.createdAt)
    }
    private fun entries(values: JSONObject?): List<MCPServerConfig> = values?.keys()?.asSequence()?.mapNotNull { id -> values.optJSONObject(id)?.let { decode(id, it) } }?.toList() ?: emptyList()
    private fun decode(id: String, obj: JSONObject): MCPServerConfig {
        fun optional(name: String) = obj.optString(name).takeIf { it.isNotBlank() }
        fun map(name: String): Map<String, String> = obj.optJSONObject(name)?.let { value -> value.keys().asSequence().associateWith { value.optString(it) } } ?: emptyMap()
        val args = obj.optJSONArray("args")
        return MCPServerConfig(id, optional("note"), obj.optBoolean("enabled", !obj.optBoolean("disabled", false)), optional("url"), map("headers"), optional("command"),
            args?.let { (0 until it.length()).map { index -> args.optString(index) } } ?: emptyList(), map("env"),
            listOf("startupTimeoutSeconds", "startup_timeout_sec", "startupTimeout", "handshakeTimeout", "initializeTimeout").firstNotNullOfOrNull { key ->
                when (val value = obj.opt(key)) { is Number -> value.toInt(); is String -> value.trim().toIntOrNull(); else -> null }
            }, MCPOAuthConfig.fromJson(obj.optJSONObject("oauth")), obj.optLong("createdAt", System.currentTimeMillis()))
    }
    private fun importEntries(obj: JSONObject): List<MCPServerConfig> = when {
        obj.has("mcpServers") -> entries(obj.optJSONObject("mcpServers"))
        obj.has("url") || obj.has("command") -> listOf(decode(obj.optString("name", "").ifBlank { "imported-mcp" }, obj))
        else -> obj.keys().asSequence().mapNotNull { id -> obj.optJSONObject(id)?.takeIf { it.has("command") || it.has("url") }?.let { decode(id, it) } }.toList()
    }
    private class OverrideDatabase(context: Context) : SQLiteOpenHelper(context, "mcp.db", null, DATABASE_VERSION) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE mcp_session_overrides(session_id TEXT NOT NULL,mcp_id TEXT NOT NULL,is_enabled INTEGER NOT NULL,PRIMARY KEY(session_id,mcp_id))")
            onUpgrade(db, 1, DATABASE_VERSION)
        }
        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
            upgradeStatements(oldVersion).forEach(db::execSQL)
        }
        /** A rollback build opens a newer database as it is: the extra column is ignored, nothing is dropped. */
        override fun onDowngrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
    }
    /**
     * A restore's merge of a backup's servers into the device's file: [text] to write, null when nothing changes;
     * [pending] the entries (by id, as JSON) it added or changed in what they run, which wait for the user in the
     * app's database and are not in [text]; [refused] the entries that would pass for the app's managed service.
     */
    data class BackupMerge(
        val text: String?, val added: Int = 0, val replaced: Int = 0, val kept: Int = 0, val unreadable: Int = 0,
        val refused: Int = 0, val pending: Map<String, String> = emptyMap(),
    )

    /**
     * What the user sees before turning on a service a restore brought in, in full and never redacted (unlike
     * [MCPServerConfig.transportSummary]): the command and every argument, or the address and every header; every
     * variable with its value; the sign-in endpoints and the rest of the sign-in settings. [signIn] pairs a label's
     * key with its value.
     */
    data class Review(
        /** The service's id as the title names it ([visible]). */
        val name: String,
        val command: String?, val arguments: List<String>, val address: String?, val headers: List<String>,
        val variables: List<String>, val signIn: List<Pair<SignIn, String>>,
    )

    enum class SignIn { AUTHORIZATION_ENDPOINT, TOKEN_ENDPOINT, CLIENT_ID, SCOPES, REDIRECT }

    companion object {
        private const val TAG = "MCPRepository"

        /** Both a command and an address: which one would run is not clear, so such an entry is never turned on. */
        fun runsBoth(server: MCPServerConfig): Boolean = !server.command.isNullOrBlank() && !server.url.isNullOrBlank()

        private fun runsBoth(entry: JSONObject): Boolean = entry.optString("command").isNotBlank() && entry.optString("url").isNotBlank()

        /**
         * [text] with every character outside printable ASCII (U+0020 to U+007E) written as its code, `⟨U+000A⟩`: a
         * line break, a tab, a bidi control, a zero-width or blank-drawing character, or any other script cannot hide
         * or reorder what is shown, and nothing is collapsed.
         */
        fun visible(text: String): String = buildString {
            var index = 0
            while (index < text.length) {
                val point = text.codePointAt(index)
                index += Character.charCount(point)
                if (point in 0x20..0x7E) append(point.toChar()) else append("⟨U+").append("%04X".format(point)).append('⟩')
            }
        }

        /**
         * [MCPServerConfig.transportSummary] made from [visible] values: still redacted, and a line break, bidi control
         * or invisible character in the command, an argument or the address shows by its code.
         */
        fun visibleSummary(server: MCPServerConfig): String =
            if (server.isStdio) SecretRedaction.commandLine(visible(server.command.orEmpty()), server.args.map(::visible))
            else SecretRedaction.address(visible(server.url.orEmpty()))

        /** [server] as [Review] shows it: every field as stored, nothing cut, hidden or collapsed ([visible]). */
        fun review(server: MCPServerConfig): Review = Review(
            name = visible(server.id),
            command = server.command?.takeIf { it.isNotBlank() }?.let(::visible),
            arguments = server.args.map(::visible),
            address = server.url?.takeIf { it.isNotBlank() }?.let(::visible),
            headers = server.headers.map { (name, value) -> visible("$name: $value") },
            variables = server.env.map { (name, value) -> visible("$name=$value") },
            signIn = server.oauth?.let { oauth ->
                listOf(
                    SignIn.AUTHORIZATION_ENDPOINT to oauth.authorizationEndpoint, SignIn.TOKEN_ENDPOINT to oauth.tokenEndpoint,
                    SignIn.CLIENT_ID to oauth.clientId, SignIn.SCOPES to oauth.scopes.orEmpty(), SignIn.REDIRECT to oauth.redirectUri.orEmpty(),
                ).filter { it.second.isNotBlank() }.map { (kind, value) -> kind to visible(value) }
            }.orEmpty(),
        )

        /**
         * Whether turning on [id] after the user reviewed [reviewed] may write anything: the entry waiting ([pending])
         * must be exactly the one reviewed (or, for a mark kept from before entries were stored, the file's own entry
         * [current]), and it must not have both a command and an address.
         */
        fun approvable(id: String, reviewed: MCPServerConfig, pending: MCPServerConfig?, current: MCPServerConfig?): Boolean {
            if (reviewed.id != id || runsBoth(reviewed)) return false
            return (pending ?: current) == reviewed
        }
        internal fun promptSnippet(servers: List<MCPServerConfig>, connectedApps: Boolean, webTools: Boolean = true): String? {
            // Keep the managed server visible even after many newer imports.
            val enabled = servers.sortedWith(
                compareByDescending<MCPServerConfig> { connectedApps && it.isSenkoManaged }.thenByDescending { it.createdAt }
            ).take(20)
            if (enabled.isEmpty()) return null
            return buildString {
                append(MCP_PROMPT_HEADING)
                append(enabled.joinToString("\n") { PromptTags.wrap("mcp_server", listOf("id" to it.id), it.note.orEmpty().let { note -> if (note.length > 200) note.take(200) + "…" else note }) })
                append(MCP_USAGE_GUIDANCE)
                if (enabled.any { it.isSenkoManaged }) {
                    if (connectedApps) append(MCP_CONNECTED_APPS_GUIDANCE).append("\n\n")
                    if (webTools) append(SENKO_TOOLS_GUIDANCE).append('\n')
                }
                append(MCP_ENV_GUIDANCE)
            }
        }

        const val MANAGED_ID = "senko-web"
        const val MANAGED_COMMAND = "python3"
        const val MANAGED_SCRIPT = "/usr/local/lib/senko-mcp-cli/managed_senko.py"

        /** Whether a stored entry would claim to be the managed service: its id, or its script anywhere. */
        private fun claimsManaged(id: String, entry: JSONObject): Boolean {
            if (id == MANAGED_ID) return true
            val args = entry.optJSONArray("args") ?: return false
            return (0 until args.length()).any { args.optString(it).endsWith("managed_senko.py") }
        }

        /**
         * Whether [server] is listed to the model in a chat: never while it waits for approval ([pending]) or is
         * off; the managed service only in chats that use Senko; any other only when on for the chat.
         */
        fun listedToModel(server: MCPServerConfig, usesSenko: Boolean, pending: Set<String>, enabledForSession: (String) -> Boolean): Boolean = when {
            server.id in pending -> false
            server.isSenkoManaged -> usesSenko && server.enabled
            else -> enabledForSession(server.id)
        }

        /** The version of `mcp.db`: 2 added the approval marks, 3 the waiting entries themselves. */
        const val DATABASE_VERSION = 3

        /** What brings `mcp.db` from [oldVersion] to [DATABASE_VERSION]. */
        fun upgradeStatements(oldVersion: Int): List<String> = when {
            oldVersion < 2 -> listOf("CREATE TABLE IF NOT EXISTS mcp_awaiting_approval(mcp_id TEXT PRIMARY KEY NOT NULL, entry TEXT)")
            oldVersion < 3 -> listOf("ALTER TABLE mcp_awaiting_approval ADD COLUMN entry TEXT")
            else -> emptyList()
        }

        /** The list a settings page or a chat's sheet shows: the device's services, a waiting entry in place of its id's, then the other waiting ones. */
        fun shown(servers: List<MCPServerConfig>, pending: Map<String, MCPServerConfig>): List<MCPServerConfig> =
            servers.map { pending[it.id] ?: it } + pending.values.filter { entry -> servers.none { it.id == entry.id } }

        /** Whether a service's switch shows on: what the daemon would run (on in the file) and not waiting for approval. */
        fun switchOn(server: MCPServerConfig, pending: Set<String>): Boolean = server.enabled && server.id !in pending

        private fun readApprovals(db: SQLiteDatabase): Map<String, String?> =
            db.rawQuery("SELECT mcp_id, entry FROM mcp_awaiting_approval", null).use { cursor ->
                buildMap { while (cursor.moveToNext()) put(cursor.getString(0), if (cursor.isNull(1)) null else cursor.getString(1)) }
            }

        /** Keeps [entries] (id to JSON) waiting for the user (done by a restore, also when no repository is running yet). */
        fun storePending(context: Context, entries: Map<String, String>) {
            if (entries.isEmpty()) return
            OverrideDatabase(context).use { helper ->
                val db = helper.writableDatabase
                for ((id, entry) in entries) db.execSQL("INSERT OR REPLACE INTO mcp_awaiting_approval(mcp_id, entry) VALUES(?, ?)", arrayOf(id, entry))
            }
        }

        /**
         * Merges a backup's `servers.json` ([backup]) into the device's ([device], null when there is none), by id,
         * as the restore page promises: a server only on the device stays; a server in both is replaced only when
         * both copies carry an edit time (`updatedAt`) and the backup's is later, keeping the earlier `createdAt`
         * (this app's own file never carries one, so on Android the device's copy is kept); a server only in the
         * backup is added turned off, so a service the user did not set up on this device does nothing until it is
         * turned on. The device file's other top-level keys stay. An entry that is not an object is counted.
         */
        fun mergeBackupServers(device: String?, backup: String, now: Long = System.currentTimeMillis()): BackupMerge {
            if (!com.usesenko.app.backup.BackupRestoreLimits.nestingWithin(backup)) return BackupMerge(null, unreadable = 1)
            val incoming = runCatching { JSONObject(backup).optJSONObject("mcpServers") }.getOrNull()
                ?: return BackupMerge(null, unreadable = 1)
            val root = device?.let { runCatching { JSONObject(it) }.getOrNull() } ?: JSONObject()
            val servers = root.optJSONObject("mcpServers") ?: JSONObject().also { root.put("mcpServers", it) }
            var added = 0; var replaced = 0; var kept = 0; var unreadable = 0; var refused = 0
            var fileChanged = false
            val approval = linkedMapOf<String, String>()
            for (id in incoming.keys().asSequence().toList()) {
                val entry = incoming.opt(id) as? JSONObject
                if (entry == null) { unreadable++; continue }
                // The managed service's id or script, or both a command and an address (which would run is unclear): refused.
                if (claimsManaged(id, entry) || runsBoth(entry)) { refused++; continue }
                val existing = servers.optJSONObject(id)
                if (existing == null) {
                    // Its times are the restore's: a later restore cannot win by claiming a newer one.
                    approval[id] = JSONObject(entry.toString()).put("enabled", false).put("createdAt", now).apply { remove("disabled"); remove("updatedAt") }.toString()
                    added++
                    continue
                }
                val ours = (existing.opt("updatedAt") as? Number)?.toLong()
                val theirs = (entry.opt("updatedAt") as? Number)?.toLong()
                if (ours != null && theirs != null && theirs > ours) {
                    val created = listOfNotNull((existing.opt("createdAt") as? Number)?.toLong(), (entry.opt("createdAt") as? Number)?.toLong()).minOrNull()
                    val sameRun = listOf("command", "args", "url", "env").all { field -> sameJson(existing.opt(field), entry.opt(field)) }
                    val enabled = sameRun && existing.optBoolean("enabled", !existing.optBoolean("disabled", false))
                    val replacement = JSONObject(entry.toString()).put("enabled", enabled).apply { remove("disabled"); created?.let { put("createdAt", it) } }
                    // What it runs changed: the device's own entry stays in the file until the user approves the swap.
                    if (sameRun) servers.put(id, replacement) else approval[id] = replacement.toString()
                    replaced++
                    if (sameRun) fileChanged = true
                } else kept++
            }
            return BackupMerge(if (fileChanged) root.toString(2) else null, added, replaced, kept, unreadable, refused, approval)
        }

        /** Two stored JSON values as equal content (null and absent alike). */
        private fun sameJson(a: Any?, b: Any?): Boolean {
            fun norm(value: Any?): String? = when (value) {
                null, JSONObject.NULL -> null
                is JSONObject -> JSONObject(value.keys().asSequence().sorted().associateWith { norm(value.opt(it)) }).toString()
                is org.json.JSONArray -> (0 until value.length()).joinToString(",", "[", "]") { norm(value.opt(it)).toString() }
                else -> value.toString()
            }
            return norm(a) == norm(b)
        }
        const val SENKO_TOOLS_GUIDANCE = MCP_SENKO_GUIDANCE
    }
}
