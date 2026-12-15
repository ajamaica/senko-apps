package com.usesenko.app.config

import org.json.JSONArray
import org.json.JSONObject

/** Public command API shared by native offloads and the settings audit screen. */
object ConfigBridge {
    fun isEnabled(): Boolean = CommandResults.isEnabled()

    fun unavailableErrorEnvelope(path: String, reason: String): JSONObject =
        CommandResults.unavailableErrorEnvelope(path, reason)

    fun disabledErrorEnvelope(): JSONObject = CommandResults.disabledErrorEnvelope()

    fun allTopics(): JSONArray = ConfigReadCommands.allTopics()

    fun fieldsForTopic(topic: String): JSONArray = ConfigReadCommands.fieldsForTopic(topic)

    fun readField(path: String, filter: String? = null, page: Int = 0, pageSize: Int = 0): JSONObject =
        ConfigReadCommands.readField(path, filter, page, pageSize)

    fun writeFields(items: JSONArray, caption: String?, actorRaw: String, sessionId: String?): JSONObject =
        ConfigWriteCommands.writeFields(items, caption, actorRaw, sessionId)

    suspend fun performWriteBatch(
        items: JSONArray, caption: String?, actorRaw: String, sessionId: String?, skipConfirmation: Boolean,
    ): JSONObject = ConfigWriteCommands.performWriteBatch(items, caption, actorRaw, sessionId, skipConfirmation)

    /** A recorded value as it may be shown: an address without what it may hide. */
    fun shownAuditValue(recorded: String): String = ConfigAuditCommands.shownValue(recorded)

    /** Whether an entry's earlier value can be written back; false when it was recorded with a hidden part. */
    fun canRevert(entry: com.usesenko.app.config.audit.ConfigAuditEntry): Boolean = ConfigAuditCommands.canBePutBack(entry)

    fun auditList(limit: Int, scope: String?): JSONObject = ConfigAuditCommands.auditList(limit, scope)

    fun auditGet(id: String): JSONObject = ConfigAuditCommands.auditGet(id)

    fun auditRevert(id: String, actorRaw: String, sessionId: String?, skipConfirmation: Boolean): JSONObject =
        ConfigAuditCommands.auditRevert(id, actorRaw, sessionId, skipConfirmation)
}
