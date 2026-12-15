package com.usesenko.app.ui.sessions

import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.repository.ProviderEntrySelection

/**
 * Home can start a chat only when the model a new chat would bind can
 * authenticate. Installed managed models alone are not enough: a guest session
 * dropped on a backend change (debug → release) or revoked keeps them, and a
 * credential on some other provider does not help if the chat still picks the
 * managed model. Home must then offer Retry instead of failing the first send.
 *
 * Mirrors the draft chain in ChatViewModel: the default group's first
 * credentialed member, then the last-used model, then the newest provider's
 * newest text model (applyNewChatDefaultModel).
 */
internal fun homeCanStart(
    config: ProviderConfig,
    lastUsedEntryId: String?,
    hasCredential: (ProviderInstance) -> Boolean,
): Boolean {
    if (config.agentLoopModelEntryIds.isEmpty() && config.agentLoopGroupIds.isEmpty()) return false
    val selection = ProviderEntrySelection(config)
    val group = config.defaultPrimaryGroupId?.let { id -> config.modelGroups.firstOrNull { it.id == id } }
    if (group != null && selection.availableMembers(group, hasCredential).isNotEmpty()) return true
    val fallback = lastUsedEntryId?.let { selection.lastUsed(it, anyOrder) } ?: selection.newestText() ?: return false
    val owner = config.instances.firstOrNull { it.id == fallback.providerInstanceId } ?: return false
    return owner.isEnabled && hasCredential(owner)
}

// lastUsed matches a single id, so ranking does not matter.
private val anyOrder = Comparator<ModelEntry> { _, _ -> 0 }
