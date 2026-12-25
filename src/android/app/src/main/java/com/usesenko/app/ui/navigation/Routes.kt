package com.usesenko.app.ui.navigation

import android.net.Uri
import java.net.URLEncoder

/** Stable destinations shared by navigation, deep links, and screen callbacks. */
object Routes {
    const val SESSION_LIST = "sessions"
    const val CHAT = "chat/{sessionId}"
    const val SETTINGS = "settings"
    const val PROVIDER_LIST = "providers"
    const val ADD_PROVIDER = "add_provider"
    const val CONNECT_OPENAI = "connect_openai"
    const val PROVIDER_DETAIL = "provider/{instanceId}"
    const val LOCAL_MODELS = "local_models"
    const val SHADOW_VOICE_DETAIL = "voice_service/{instanceId}"
    const val MODEL_GROUPS = "model_groups"
    const val MODEL_GROUP_DETAIL = "model_group/{groupId}"
    const val ADD_MODELS_TO_GROUP = "add_models_to_group/{groupId}"
    const val ADD_MODELS_TO_AGENT_LOOP = "add_models_to_agent_loop"
    const val ADD_GROUPS_TO_AGENT_LOOP = "add_groups_to_agent_loop"
    const val AGENT_LOOP_MODELS = "agent_loop_models"
    const val MODEL_ENTRY_DETAIL = "model_entry/{instanceId}/{entryId}"
    const val ADD_CUSTOM_MODEL = "add_custom_model/{instanceId}"
    const val STORAGE = "storage"
    const val BACKUP = "backup"
    const val BACKUP_HISTORY_DETAIL = "backup_history_detail"
    const val SESSION_STORAGE_DETAIL = "session_storage/{sessionId}"
    const val ROOTFS_MANAGEMENT = "rootfs_management"
    const val MIRROR_CATEGORY_DETAIL = "mirror_category/{categoryKey}"
    const val FILE_BROWSER = "file_browser"
    const val FILE_PREVIEW = "file_preview"
    const val ENV_VARS = "env_vars"
    const val INTEGRATIONS = "service_integrations"
    /** Settings › Build machines (Senko Code; registered only while CodeFeature.isEnabled). */
    const val BUILD_MACHINES = "build_machines"
    const val SKILLS = "skills"
    const val SKILL_DETAIL = "skill/{skillId}"
    const val SKILL_FILE = "skill_file/{skillId}/{relativePath}"
    const val SENKO_SKILLS_BROWSER = "senko_skills_browser"
    const val TERMINAL = "terminal?initCommand={initCommand}&sessionId={sessionId}"
    const val CHAT_FILES = "chat_files?sessionId={sessionId}"
    const val MEMORY = "memory"
    const val MCP = "mcp"
    const val SOUL = "soul"
    const val MEMORY_FILE_EDIT = "memory_file/{fileName}/{isGlobal}"
    const val PERMISSIONS = "permissions"
    const val SHIZUKU = "shizuku"
    const val SYSTEM_PERMISSIONS = "system_permissions"
    const val USAGE_STATS = "usage_stats"
    const val PUBLISHED_APPS = "published_apps"
    const val LOGS = "logs"
    const val LOG_DETAIL = "log_detail/{fileName}"
    const val APPEARANCE = "appearance"
    const val CHAT_PREFERENCES = "chat_preferences"
    const val BACKGROUND = "background"
    const val APP_LOCK = "app_lock"
    const val ABOUT = "about"
    const val LICENSES = "about_licenses"
    const val ONBOARDING_MODELS = "onboarding_models"
    const val MOUNTED_FOLDERS = "mounted_folders"
    const val MOUNTED_FOLDERS_DETAIL = "mounted_folders_detail/{mountId}"
    const val SHARED_FOLDERS = "shared_folders"
    const val SHARED_FOLDERS_DETAIL = "shared_folders_detail/{folderId}"
    const val SCHEDULED_TASKS = "scheduled_tasks"
    const val SCHEDULED_TASK_EDIT = "scheduled_tasks/edit?taskId={taskId}"
    const val SCHEDULED_TASK_RUNS = "scheduled_tasks/runs/{taskId}"
    const val WEBHOOK_TASK_EDIT = "scheduled_tasks/webhook?taskId={taskId}"

    fun chat(sessionId: String): String = "chat/$sessionId"
    fun providerDetail(instanceId: String): String = "provider/$instanceId"
    fun shadowVoiceDetail(instanceId: String): String = "voice_service/$instanceId"
    fun modelGroupDetail(groupId: String): String = "model_group/$groupId"
    fun addModelsToGroup(groupId: String): String = "add_models_to_group/$groupId"
    fun addCustomModel(instanceId: String): String = "add_custom_model/$instanceId"
    fun mirrorCategoryDetail(categoryKey: String): String = "mirror_category/$categoryKey"
    fun skillDetail(skillId: String): String = "skill/$skillId"
    fun mountedFoldersDetail(mountId: String): String = "mounted_folders_detail/$mountId"
    fun sharedFoldersDetail(folderId: String): String = "shared_folders_detail/$folderId"
    fun scheduledTaskRuns(taskId: String): String = "scheduled_tasks/runs/$taskId"
    fun logDetail(fileName: String): String = "log_detail/$fileName"
    fun sessionStorageDetail(sessionId: String): String = "session_storage/$sessionId"
    fun memoryFileEdit(fileName: String, isGlobal: Boolean): String = "memory_file/$fileName/$isGlobal"

    // These two contracts use different encoders. Uri keeps !~'() literal;
    // the existing skill-file contract escapes them, while keeping '*' literal.
    fun modelEntryDetail(instanceId: String, entryId: String): String =
        "model_entry/${Uri.encode(instanceId)}/${Uri.encode(entryId)}"

    fun skillFile(skillId: String, relativePath: String = "SKILL.md"): String =
        "skill_file/$skillId/${escapedValue(relativePath)}"

    fun terminal(initCommand: String? = null, sessionId: String? = null): String =
        queryRoute("terminal", "initCommand" to initCommand, "sessionId" to sessionId)

    fun chatFiles(sessionId: String? = null): String =
        queryRoute("chat_files", "sessionId" to sessionId)

    // Preserve the raw task identifier, including an explicitly empty value.
    fun scheduledTaskEdit(taskId: String? = null): String =
        if (taskId == null) "scheduled_tasks/edit" else "scheduled_tasks/edit?taskId=$taskId"

    fun webhookTaskEdit(taskId: String? = null): String =
        if (taskId == null) "scheduled_tasks/webhook" else "scheduled_tasks/webhook?taskId=$taskId"

    private fun queryRoute(path: String, vararg parameters: Pair<String, String?>): String {
        val query = parameters.mapNotNull { (name, value) ->
            value?.let { "$name=${escapedValue(it)}" }
        }.joinToString("&")
        return if (query.isEmpty()) path else "$path?$query"
    }

    private fun escapedValue(value: String): String =
        URLEncoder.encode(value, "UTF-8").replace("+", "%20")
}
