package com.usesenko.app.ui.chat

import android.util.Log
import androidx.lifecycle.viewModelScope
import com.usesenko.app.R
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ProviderConfig
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.RoutingStrategy
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.provider.LLMProvider
import com.usesenko.app.provider.ProviderFactory
import com.usesenko.app.ui.chat.ChatViewModel.Companion.TAG
import com.usesenko.app.ui.chat.engine.lifecycle.GroupFallbackOrder
import com.usesenko.app.ui.chat.engine.lifecycle.ModelBinding
import kotlinx.coroutines.launch

// Which model a chat talks to: a model group or one pinned entry, how that
// choice is saved and restored, and the group's fallback members.

/** A provider for [model] on [instance], with the instance's key (empty when it needs none). */
internal fun ChatViewModel.buildProvider(instance: ProviderInstance, model: LLMModel): LLMProvider =
    ProviderFactory.create(instance, providerRepository.usableApiKey(instance) ?: "", model, context)

/** The provider label shown for [entry]: the instance's label, else the model's vendor. */
internal fun providerLabel(instance: ProviderInstance, entry: ModelEntry): String =
    instance.label.ifEmpty { entry.model.provider }

/**
 * The config record for entry [entryId], hidden ones included. A config can
 * hold several records with one id; the first one counts (spec M15).
 */
internal fun ProviderConfig.entryById(entryId: String): ModelEntry? =
    modelEntries.firstOrNull { it.id == entryId }

/** The config record for provider instance [instanceId] (first record with that id). */
internal fun ProviderConfig.instanceById(instanceId: String): ProviderInstance? =
    instances.firstOrNull { it.id == instanceId }

/** [ProviderConfig.entryById] on the current provider config. */
internal fun ChatViewModel.configEntry(entryId: String): ModelEntry? =
    providerRepository.config.value.entryById(entryId)

/** Makes [entry] the chat's model, provider included. */
private fun ChatViewModel.useEntry(entry: ModelEntry, instance: ProviderInstance) {
    currentModel = entry.model
    _modelName.value = entry.model.displayName
    _providerName.value = providerLabel(instance, entry)
    _activeEntryId.value = entry.id
    currentProvider = buildProvider(instance, entry.model)
}

/**
 * Picks a usable member of group [groupId]: [preferredEntryId] when it is
 * one, else by the group's strategy. Sets the model and the group's name,
 * not the selected group itself. False (nothing changed) when the group is
 * missing or has no usable member.
 */
internal fun ChatViewModel.resolveProviderFromGroup(groupId: String, preferredEntryId: String? = null): Boolean {
    val group = providerRepository.group(groupId) ?: return false
    val members = providerRepository.availableMemberEntries(group)
    if (members.isEmpty()) return false
    val entry = members.firstOrNull { it.id == preferredEntryId } ?: when (group.strategy) {
        RoutingStrategy.fallback -> members.first()
        RoutingStrategy.loadBalance -> members[Math.floorMod(activeSessionId.hashCode(), members.size)]
    }
    val instance = providerRepository.instance(entry.providerInstanceId) ?: return false
    useEntry(entry, instance)
    _selectedGroupName.value = group.name
    return true
}

/**
 * A new chat's model: the last one used, else the newest provider's newest
 * text model. The provider is built only when the instance has a
 * credential. Never touches the selected group.
 */
internal fun ChatViewModel.applyNewChatDefaultModel(): Boolean {
    val entry = providerRepository.lastUsedVisibleEntry()
        ?: providerRepository.newestProviderNewestTextEntry()
        ?: return false
    val instance = providerRepository.instance(entry.providerInstanceId) ?: return false
    currentModel = entry.model
    _modelName.value = entry.model.displayName
    _providerName.value = providerLabel(instance, entry)
    _activeEntryId.value = entry.id
    if (providerRepository.hasAnyCredential(instance)) currentProvider = buildProvider(instance, entry.model)
    return true
}

/** Applies a stored binding. False when it is absent, unreadable or no longer usable. */
internal fun ChatViewModel.restoreFromBinding(bindingJson: String?): Boolean {
    if (bindingJson == null) return false
    return try {
        when (val binding = ModelBinding.parse(bindingJson)) {
            is ModelBinding.Group -> resolveProviderFromGroup(binding.groupId, binding.lastEntryId).also { resolved ->
                if (resolved) _selectedGroupId.value = binding.groupId
            }
            is ModelBinding.Entry -> pinEntry(binding.entryId)
            null -> false
        }
    } catch (e: Exception) {
        Log.w(TAG, "Model binding could not be restored: ${e.message}")
        false
    }
}

/**
 * Makes entry [entryId] the chat's model with no group, when it exists in
 * the config (hidden or not) and its instance (enabled or not) has a credential.
 */
private fun ChatViewModel.pinEntry(entryId: String): Boolean {
    val entry = configEntry(entryId) ?: return false
    val instance = providerRepository.instance(entry.providerInstanceId) ?: return false
    if (!providerRepository.hasAnyCredential(instance)) return false
    useEntry(entry, instance)
    _selectedGroupId.value = null
    _selectedGroupName.value = ""
    return true
}

/** Saves [bindingJson] on the stored row in the background; skipped for a draft or without a model. */
internal fun ChatViewModel.persistBinding(bindingJson: String) {
    val id = realSessionId
    val modelId = currentModel?.id ?: return
    if (id.isEmpty()) return
    viewModelScope.launch { chatRepository.updateSessionBinding(id, bindingJson, modelId) }
}

/**
 * Switches to the group's default thinking level when it has one that
 * differs, and saves it as the chat's override. Saving creates the stored
 * row of a draft (spec L6, kept on purpose).
 */
internal fun ChatViewModel.applyGroupThinkingDefault(groupId: String) {
    val level = providerRepository.group(groupId)?.defaultThinkingLevel ?: return
    if (level == _thinkingLevel.value) return
    _thinkingLevel.value = level
    viewModelScope.launch {
        val id = ensureSession()
        chatRepository.dao.updateThinkingOverride(id, level.name)
    }
}

/**
 * Binds the chat to group [groupId]. The group is shown as selected even
 * when none of its members can be used (spec M5, kept on purpose).
 */
fun ChatViewModel.selectGroup(groupId: String) {
    _selectedGroupId.value = groupId
    _selectedGroupName.value = providerRepository.group(groupId)?.name ?: ""
    if (!resolveProviderFromGroup(groupId)) return
    persistBinding(ModelBinding.Group(groupId).toJson())
    applyGroupThinkingDefault(groupId)
}

/**
 * Binds the chat to group [groupId] preferring member [entryId]. The saved
 * binding names [entryId] even when another member was used (spec M6,
 * kept on purpose); "last used" remembers the member actually active.
 */
fun ChatViewModel.selectGroupEntry(groupId: String, entryId: String) {
    _selectedGroupId.value = groupId
    _selectedGroupName.value = providerRepository.group(groupId)?.name ?: ""
    if (!resolveProviderFromGroup(groupId, entryId)) return
    persistBinding(ModelBinding.Group(groupId, entryId).toJson())
    applyGroupThinkingDefault(groupId)
    providerRepository.lastUsedEntryId = _activeEntryId.value
}

/** Pins the chat to entry [entryId]; nothing happens when it cannot be used. */
fun ChatViewModel.selectEntry(entryId: String) {
    if (!pinEntry(entryId)) return
    persistBinding(ModelBinding.Entry(entryId).toJson())
    providerRepository.lastUsedEntryId = entryId
}

/**
 * Providers to fall back to, in order, when [primaryProvider] fails: the
 * selected group's other usable members. None for a chat without a group
 * or on a managed (Senko account) group or member. Groups, entries and
 * instances all come from the config read at the start (M16), so a provider
 * edited meanwhile does not change this list.
 */
internal fun ChatViewModel.buildFallbackProviders(primaryProvider: LLMProvider): List<ChatViewModel.FallbackCandidate> {
    val groupId = _selectedGroupId.value ?: return emptyList()
    val config = providerRepository.config.value
    val group = config.modelGroups.firstOrNull { it.id == groupId } ?: return emptyList()
    if (groupId.startsWith(GroupFallbackOrder.MANAGED_GROUP_PREFIX)) return emptyList()
    val activeId = _activeEntryId.value
    if (activeId != null && config.entryById(activeId)?.providerInstanceId == SenkoApiClient.INSTANCE_ID) return emptyList()
    val members = group.memberEntryIds.filter { config.entryById(it)?.providerInstanceId != SenkoApiClient.INSTANCE_ID }
    val start = GroupFallbackOrder.start(members, activeId, primaryProvider.model.id) { config.entryById(it)?.model?.id }
    return GroupFallbackOrder.after(members, start).mapNotNull { memberId ->
        val entry = config.entryById(memberId) ?: return@mapNotNull null
        val instance = config.instanceById(entry.providerInstanceId) ?: return@mapNotNull null
        if (!instance.isEnabled || !providerRepository.hasAnyCredential(instance)) return@mapNotNull null
        val provider = try {
            buildProvider(instance, entry.model)
        } catch (e: Exception) {
            Log.w(TAG, "Fallback provider for ${entry.id} could not be built: ${e.message}")
            return@mapNotNull null
        }
        ChatViewModel.FallbackCandidate(provider, entry.id)
    }
}

/**
 * One line per member of the selected group that cannot be used, with the
 * reason. Groups, entries and instances all come from one config snapshot (M16).
 */
internal fun ChatViewModel.unavailableGroupMembers(): List<String> {
    val groupId = _selectedGroupId.value ?: return emptyList()
    val config = providerRepository.config.value
    val group = config.modelGroups.firstOrNull { it.id == groupId } ?: return emptyList()
    return group.memberEntryIds.mapNotNull { memberId ->
        val entry = config.entryById(memberId) ?: return@mapNotNull null
        val instance = config.instanceById(entry.providerInstanceId) ?: return@mapNotNull null
        val reason = when {
            entry.isHidden -> R.string.model_entry_hidden
            !instance.isEnabled -> R.string.provider_list_disabled
            !providerRepository.hasAnyCredential(instance) -> R.string.chat_fallback_reason_not_logged_in
            else -> return@mapNotNull null
        }
        "⚠️ ${entry.model.displayName} (${providerLabel(instance, entry)}): ${context.getString(reason)}"
    }
}
