package com.usesenko.app.data.repository

import android.content.Context
import android.content.SharedPreferences
import android.util.Base64
import com.usesenko.app.auth.*
import com.usesenko.app.backup.BackupSecrets
import com.usesenko.app.backup.BackupThinkingRuleRecord
import com.usesenko.app.data.db.ProviderConfigDao
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.*
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.managed.SenkoMediaPolicy
import com.usesenko.app.provider.ModelReleaseIndex
import com.usesenko.app.provider.thinking.*
import com.usesenko.app.provider.voice.VoiceProviderFactory
import com.usesenko.app.util.EncryptedPrefsFactory
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.*
import kotlinx.serialization.json.Json
import java.util.UUID

/** Publishes provider configuration only after loading, with serialized edits and detached snapshots. */
class ProviderRepository @JvmOverloads internal constructor(
    private val context: Context,
    private val prefs: SharedPreferences,
    private val providerDao: ProviderConfigDao,
    private val startLoading: Boolean,
    private val openSecrets: () -> SharedPreferences = {
        EncryptedPrefsFactory.safeCreate(context, "provider_secrets")
    },
) {
    constructor(context: Context) : this(context,
        context.getSharedPreferences("provider_config", Context.MODE_PRIVATE),
        ProviderDatabase.getInstance(context).providerConfigDao(), true)

    companion object {
        fun normalizedShadowKey(baseURL: String?): String = ProviderVoiceShadows.key(baseURL)
    }

    private val lock = Any()
    // Settings stay in plain provider_config; API keys live in encrypted provider_secrets.
    private val secrets: SharedPreferences by lazy(openSecrets)
    // A few builds kept keys in an encrypted view of provider_config. Open it only when its
    // keyset is present; ordinary provider settings must not be interpreted as encrypted entries.
    private val strayKeys: SharedPreferences? by lazy {
        if (!prefs.contains("__androidx_security_crypto_encrypted_prefs_key_keyset__")) null else runCatching {
            val master = androidx.security.crypto.MasterKey.Builder(context, androidx.security.crypto.MasterKey.DEFAULT_MASTER_KEY_ALIAS)
                .setKeyScheme(androidx.security.crypto.MasterKey.KeyScheme.AES256_GCM).build()
            androidx.security.crypto.EncryptedSharedPreferences.create(context, "provider_config", master,
                androidx.security.crypto.EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
                androidx.security.crypto.EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM)
        }.getOrNull()
    }
    private val state = MutableStateFlow(ProviderConfig())
    private val loaded = MutableStateFlow(false)
    private val initialLoad = CompletableDeferred<Unit>()
    val config: StateFlow<ProviderConfig> = state.asStateFlow()
    val configLoaded: StateFlow<Boolean> = loaded.asStateFlow()
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true; coerceInputValues = true }
    private val storage by lazy { ProviderConfigStorage(providerDao, json,
        { prefs.getString("config", null) }, { prefs.edit().putString("config", it).commit() },
        { lastUsedEntryId }, { lastUsedEntryId = it }, info = ::info, warn = ::info, error = ::info) }
    private val rules by lazy { ProviderThinkingRuleStore(providerDao,
        ThinkingRuleResolver::setCustomRules, ThinkingRuleResolver::setAllCustomRules) }
    private val publications by lazy { ProviderConfigState(lock, { loaded.value }, { loaded.value = true },
        { state.value }, { state.value = it }, { runBlocking { storage.load() } },
        { runBlocking { storage.save(it) } }, { loadAllThinkingRulesIntoCache() },
        { initialLoad.complete(Unit) }, info = ::info, error = { message, _ -> info(message) }) }
    private val edits = ProviderCatalogEdits()
    private val seeds = ProviderModelSeeding()
    private val defaults = ProviderDefaultGroups()
    private val reconciliation = ProviderModelReconciliation()
    private val refresh by lazy { ProviderModelRefresh(SenkoApiClient.INSTANCE_ID,
        { refreshManaged() }, ::usableApiKey, { OAuthManager.forInstance(context, it)?.validAccessToken() }, ::saveApiKey, ::replaceEntries,
        info = ::info, warn = ::info, error = { message, _ -> info(message) }) }
    private val schedule by lazy { ProviderRefreshSchedule(
        { prefs.getLong("lastModelsRefreshDate", 0) }, { prefs.edit().putLong("lastModelsRefreshDate", it).apply() },
        { awaitConfigLoaded() }, { state.value }, ::refreshModels, info = ::info) }

    init {
        if (startLoading) CoroutineScope(SupervisorJob() + Dispatchers.IO).launch {
            publications.initialize {
                loadAllThinkingRulesIntoCache()
                ensureVoiceTemplateModels()
            }
        }
    }

    suspend fun awaitConfigLoaded() { initialLoad.await() }
    internal fun ensureConfigLoaded(): Boolean = publications.ensure()
    private fun info(message: String) { com.usesenko.app.logging.AppLogger.info("ProviderRepository", message) }
    private fun mutate(change: (ProviderConfig) -> ProviderConfig?) {
        synchronized(lock) {
            if (!ensureConfigLoaded()) return
            change(publications.workingCopy())?.let { publications.save(it) }
        }
    }
    private fun selection() = ProviderEntrySelection(state.value)
    private val order = Comparator<ModelEntry> { a, b ->
        fun rank(entry: ModelEntry) = ModelReleaseIndex.rank(entry.baseModel.id, entry.baseModel.displayName, entry.baseModel.contextWindow)
        ModelReleaseIndex.comparator.compare(rank(a), rank(b)).takeIf { it != 0 } ?: a.baseModel.id.compareTo(b.baseModel.id)
    }

    val instances: List<ProviderInstance> get() = state.value.instances
    fun instance(id: String): ProviderInstance? = instances.firstOrNull { it.id == id }
    fun addInstance(instance: ProviderInstance) = mutate { seeds.add(it, instance).also { result -> result.notices.forEach(::info) }.config }
    fun ensureVoiceTemplateModels() = mutate { seeds.reconcile(it).also { result -> result.notices.forEach(::info) }.takeIf { it.changed }?.config }
    fun updateInstance(instance: ProviderInstance) = mutate { edits.updateProvider(it, instance) }
    fun removeInstance(instanceId: String) {
        synchronized(lock) {
            if (!ensureConfigLoaded()) return
            publications.save(edits.removeProvider(publications.workingCopy(), instanceId))
            deleteApiKey(instanceId)
            runBlocking { rules.removeProvider(instanceId) }
        }
    }
    fun setImageEndpointResolved(instanceId: String, endpoint: ImageEndpointMode) = mutate { edits.imageEndpoint(it, instanceId, endpoint) }
    fun entriesFor(instanceId: String): List<ModelEntry> = selection().forProvider(instanceId, false, order)
    fun visibleEntries(instanceId: String): List<ModelEntry> = selection().forProvider(instanceId, true, order)
    fun allVisibleEntries(): List<ModelEntry> = selection().visible(order)
    var lastUsedEntryId: String?
        get() = prefs.getString("lastUsedModelEntryId", null)
        set(value) { preference("lastUsedModelEntryId", value) }
    fun lastUsedVisibleEntry(): ModelEntry? = lastUsedEntryId?.let { selection().lastUsed(it, order) }
    fun newestProviderNewestTextEntry(): ModelEntry? = selection().newestText()
    fun enabledMemberEntries(group: ModelGroup): List<ModelEntry> = selection().enabledMembers(group)
    fun availableMemberEntries(group: ModelGroup): List<ModelEntry> = selection().availableMembers(group, ::hasAnyCredential)
    fun resolveTitleSubEntry(): ModelEntry? = defaultSubGroupId?.let(::group)?.let(::availableMemberEntries)?.firstOrNull()
    fun isEntryProviderEnabled(entryId: String): Boolean = state.value.modelEntries.firstOrNull { it.id == entryId }
        ?.let { entry -> instance(entry.providerInstanceId)?.isEnabled } ?: false
    fun replaceEntries(instanceId: String, models: List<LLMModel>) = mutate {
        reconciliation.reconcile(it, instanceId, models).also { result -> result.notices.forEach { notice -> info(notice.message) } }.config
    }
    fun addEntry(entry: ModelEntry) = mutate { edits.addEntry(it, entry) }
    fun updateEntry(entry: ModelEntry) = mutate { edits.updateEntry(it, entry) }
    fun removeEntry(entryId: String) = mutate { edits.removeEntry(it, entryId) }
    fun useAsDefault(entry: ModelEntry) = mutate { defaults.choose(it, entry) }
    fun addGroup(group: ModelGroup) = mutate { edits.addGroup(it, group) }
    fun updateGroup(group: ModelGroup) = mutate { edits.updateGroup(it, group) }
    fun removeGroup(groupId: String) = mutate { edits.removeGroup(it, groupId) }
    fun group(id: String): ModelGroup? = state.value.modelGroups.firstOrNull { it.id == id }
    private fun pins(config: ProviderConfig, groups: Boolean) = if (groups) config.agentLoopGroupIds else config.agentLoopModelEntryIds
    private fun withPins(config: ProviderConfig, groups: Boolean, ids: List<String>): ProviderConfig =
        if (groups) config.copy(agentLoopGroupIds = ids.distinct().toMutableList()) else config.copy(agentLoopModelEntryIds = ids.distinct().toMutableList())
    fun setAgentLoopEntryIds(ids: List<String>) = mutate { withPins(it, false, ids) }
    fun setAgentLoopGroupIds(ids: List<String>) = mutate { withPins(it, true, ids) }
    private fun editPin(groups: Boolean, id: String, add: Boolean) = mutate {
        val old = pins(it, groups)
        if ((id in old) == add) null else withPins(it, groups, if (add) old + id else old.filterNot { it == id })
    }
    fun addAgentLoopEntry(entryId: String) = editPin(false, entryId, true)
    fun removeAgentLoopEntry(entryId: String) = editPin(false, entryId, false)
    fun addAgentLoopGroup(groupId: String) = editPin(true, groupId, true)
    fun removeAgentLoopGroup(groupId: String) = editPin(true, groupId, false)
    private fun reorderPins(groups: Boolean, ids: List<String>) = mutate {
        if (pins(it, groups).toSet() == ids.toSet()) withPins(it, groups, ids) else null
    }
    fun reorderAgentLoopEntries(newOrder: List<String>) = reorderPins(false, newOrder)
    fun reorderAgentLoopGroups(newOrder: List<String>) = reorderPins(true, newOrder)
    fun reorderInstances(newOrder: List<String>) = mutate { source ->
        ProviderConfigOrder.reorder(source.instances, newOrder) { it.id }?.let { source.copy(instances = it.toMutableList()) }
    }
    fun reorderModelGroups(newOrder: List<String>) = mutate { source ->
        ProviderConfigOrder.reorder(source.modelGroups, newOrder) { it.id }?.let { source.copy(modelGroups = it.toMutableList()) }
    }
    fun resolvedAgentLoopEntries(): List<ModelEntry> = selection().pinned()
    suspend fun usesSenko(sessionId: String?): Boolean {
        ensureConfigLoaded()
        val session = sessionId?.let { (context.applicationContext as? com.usesenko.app.SenkoApp)?.chatRepositoryOrNull?.getSession(it) }
        return SenkoMediaPolicy.usesSenko(state.value, session?.modelBinding, session?.modelId, sessionId == null)
    }
    suspend fun agentLoopEntries(sessionId: String?): List<ModelEntry> {
        val managed = usesSenko(sessionId)
        val custom = resolvedAgentLoopEntries().filter { it.providerInstanceId != SenkoApiClient.INSTANCE_ID }
        if (!managed) return custom
        // Senko chats use every managed model except the voice, and never a custom image model.
        return custom.filter { "image" !in it.model.outputModalities.orEmpty() } +
            state.value.modelEntries.filter { it.providerInstanceId == SenkoApiClient.INSTANCE_ID && it.model.id != "senko-voice" }
    }
    private fun managedVoiceOutputEntry(): Pair<ProviderInstance, ModelEntry>? {
        val entry = state.value.modelEntries.firstOrNull {
            it.providerInstanceId == SenkoApiClient.INSTANCE_ID && it.model.id == "senko-voice" && it.model.hasAudioOutput
        } ?: return null
        return instance(entry.providerInstanceId)?.takeIf { it.isEnabled }?.let { it to entry }
    }
    suspend fun senkoVoiceOutputEntry(sessionId: String?): Pair<ProviderInstance, ModelEntry>? =
        if (usesSenko(sessionId)) managedVoiceOutputEntry() else null
    suspend fun voiceOutputEntryForSession(sessionId: String?): Pair<ProviderInstance, ModelEntry>? =
        if (usesSenko(sessionId)) managedVoiceOutputEntry() else resolveVoiceOutputEntry()

    var defaultPrimaryGroupId: String?
        get() = state.value.defaultPrimaryGroupId
        set(value) { mutate { it.copy(defaultPrimaryGroupId = value) } }
    var defaultSubGroupId: String?
        get() = state.value.defaultSubGroupId
        set(value) { mutate { it.copy(defaultSubGroupId = value) } }
    var voiceInputGroupId: String?
        get() = state.value.voiceInputGroupId
        set(value) { mutate { it.copy(voiceInputGroupId = value) } }
    var voiceOutputGroupId: String?
        get() = state.value.voiceOutputGroupId
        set(value) { mutate { it.copy(voiceOutputGroupId = value) } }
    var visionGroupId: String?
        get() = state.value.visionGroupId
        set(value) { mutate { it.copy(visionGroupId = value) } }
    fun visionGroupName(): String? = visionGroupId?.let(::group)?.name
    fun voiceInputGroupName(): String? = voiceInputGroupId?.let(::group)?.name
    fun voiceOutputGroupName(): String? = voiceOutputGroupId?.let(::group)?.name
    private fun media(): ProviderMediaSelection { ensureConfigLoaded(); return ProviderMediaSelection(state.value) }
    fun resolveVisionCandidates(loadBalanceSeed: Int = 0): List<Pair<ProviderInstance, ModelEntry>> = media().visionCandidates(loadBalanceSeed)
    fun resolveVoiceInputCandidates(loadBalanceSeed: Int = 0): List<Pair<ProviderInstance, ModelEntry>> = media().inputCandidates(voiceInputOverrideEntryId, loadBalanceSeed)
    private fun ensureVoiceGroup(output: Boolean): String? = synchronized(lock) {
        if (!ensureConfigLoaded()) return@synchronized null
        defaults.voice(publications.workingCopy(), output).let { result ->
            result.config?.let { publications.save(it) }; result.notice?.let(::info); result.id
        }
    }
    fun ensureDefaultVoiceInputGroup(): String? = ensureVoiceGroup(false)
    fun ensureDefaultVoiceOutputGroup(): String? = ensureVoiceGroup(true)
    private fun preference(key: String, value: String?) { prefs.edit().putString(key, value).apply() }
    var voiceInputOverrideEntryId: String?
        get() = prefs.getString("voice.input.overrideEntryId", null)
        set(value) { preference("voice.input.overrideEntryId", value); publications.touch() }
    var voiceOutputOverrideEntryId: String?
        get() = prefs.getString("voice.output.overrideEntryId", null)
        set(value) { preference("voice.output.overrideEntryId", value); publications.touch() }
    data class VoiceInputChoice(val systemPreferOffline: Boolean?, val entry: Pair<ProviderInstance, ModelEntry>?) {
        val isSystem: Boolean get() = entry == null
    }
    data class VoiceOutputChoice(val isSystemEngine: Boolean, val entry: Pair<ProviderInstance, ModelEntry>?) {
        val isSystem: Boolean get() = entry == null
    }
    fun resolveVoiceInputChoice(): VoiceInputChoice {
        val choice = media().voice(false, voiceInputOverrideEntryId)
        val preference = when (choice.memberId) {
            "${SystemVoiceIds.BUILTIN_PROVIDER_ID}/${SystemVoiceIds.SYSTEM_ASR_OFFLINE}" -> true
            "${SystemVoiceIds.BUILTIN_PROVIDER_ID}/${SystemVoiceIds.SYSTEM_ASR_ONLINE}" -> false
            else -> null
        }
        return VoiceInputChoice(preference, choice.entry)
    }
    fun resolveVoiceOutputChoice(): VoiceOutputChoice = media().voice(true, voiceOutputOverrideEntryId).let { VoiceOutputChoice(it.entry == null, it.entry) }
    fun resolveVoiceInputEntry(): Pair<ProviderInstance, ModelEntry>? = resolveVoiceInputChoice().entry
    fun resolveVoiceOutputEntry(): Pair<ProviderInstance, ModelEntry>? = resolveVoiceOutputChoice().entry
    fun activeVoiceGroupMemberId(output: Boolean): String? = media().voice(output).memberId
    fun hasVoiceModels(instanceId: String): Boolean = state.value.modelEntries.any { it.providerInstanceId == instanceId && it.model.hasVoiceModality }
    fun isVoiceShadowDisabled(instanceId: String): Boolean = prefs.getBoolean("voiceShadowDisabled.$instanceId", false)
    fun setVoiceShadowDisabled(instanceId: String, disabled: Boolean) {
        prefs.edit().putBoolean("voiceShadowDisabled.$instanceId", disabled).apply(); publications.touch()
    }
    data class ShadowVoiceProvider(val instanceId: String, val displayName: String, val inputModels: List<ModelEntry>, val outputModels: List<ModelEntry>)
    data class VoiceShadowProjection(val providers: List<ShadowVoiceProvider>, val hasFoldedDuplicates: Boolean)
    fun voiceShadowProjection(): VoiceShadowProjection {
        ensureConfigLoaded()
        return ProviderVoiceShadows.project(state.value, ::isVoiceShadowDisabled) { VoiceProviderFactory.supports(it, loadApiKey(it.id).orEmpty()) }
    }
    fun shadowVoiceProviders(): List<ShadowVoiceProvider> = voiceShadowProjection().providers
    fun hasFoldedShadowDuplicates(): Boolean = voiceShadowProjection().hasFoldedDuplicates

    fun thinkingRules(instanceId: String): List<ThinkingRule> = runBlocking { rules.rules(instanceId) }
    fun thinkingRulesForSettings(instanceId: String): List<ThinkingRule> = runBlocking { rules.settings(instanceId) }
    fun thinkingRuleIds(instanceId: String): List<String> = runBlocking { rules.ids(instanceId) }
    fun firstModelId(instanceId: String): String? {
        ensureConfigLoaded()
        return state.value.modelEntries.firstOrNull { it.providerInstanceId == instanceId }?.baseModel?.id
    }
    fun loadAllThinkingRulesIntoCache() { runBlocking { rules.warm() } }
    fun saveThinkingRule(instanceId: String, rule: ThinkingRule, id: String? = null): String = runBlocking { rules.save(instanceId, rule, id) }
    fun deleteThinkingRule(instanceId: String, id: String) { runBlocking { rules.delete(instanceId, id) } }
    fun reorderThinkingRules(instanceId: String, orderedIds: List<String>) { runBlocking { rules.reorder(instanceId, orderedIds) } }
    fun builtInThinkingRulesForDisplay(instanceId: String): List<ThinkingRule> {
        val owner = instance(instanceId) ?: return emptyList()
        val base = owner.effectiveBaseURL.orEmpty().lowercase()
        return ThinkingRuleResolver.builtInRules(ThinkingResolveContext(modelId = "", instanceId = null,
            supportsReasoning = null, declaredEffortValues = null, level = ThinkingLevel.OFF, maxTokens = 0,
            isOpenRouter = "openrouter.ai" in base, usesUnifiedReasoningEffort = false,
            isMistral = "mistral.ai" in base, isDashScope = "dashscope" in base, offEffort = null))
    }
    suspend fun refreshModels(instance: ProviderInstance) { refresh.refresh(instance) }
    fun refreshAllModelsIfNeeded(scope: CoroutineScope) { schedule.schedule(scope) }
    private fun dropStrayKey(name: String) { runCatching { strayKeys?.edit()?.remove(name)?.apply() } }
    fun saveApiKey(instanceId: String, key: String) {
        secrets.edit().putString("apikey_$instanceId", key).apply(); dropStrayKey("apikey_$instanceId")
    }
    fun loadApiKey(instanceId: String): String? {
        val name = "apikey_$instanceId"
        // A stray key is the newer one: move it into the secrets file once.
        runCatching { strayKeys?.getString(name, null) }.getOrNull()?.let { saveApiKey(instanceId, it); return it }
        return secrets.getString(name, null)
    }
    fun deleteApiKey(instanceId: String) {
        secrets.edit().remove("apikey_$instanceId").apply(); dropStrayKey("apikey_$instanceId")
    }
    fun usableApiKey(instance: ProviderInstance): String? {
        if (instance.id == SenkoApiClient.INSTANCE_ID) return SenkoApiClient.get(context).let { if (it.configured && it.signedIn) "" else null }
        return loadApiKey(instance.id) ?: if (instance.allowsEmptyAPIKey) "" else null
    }
    fun hasAnyCredential(instance: ProviderInstance): Boolean = usableApiKey(instance) != null ||
        OAuthManager.hasStoredCredential(context, instance.id)

    private fun oauth(instance: ProviderInstance): OAuthManager? = when (instance.providerType) {
        ProviderType.anthropic -> ClaudeOAuthManager(context, instance.id)
        ProviderType.openAI -> OpenAIOAuthManager(context, instance.id)
        ProviderType.gemini -> GeminiOAuthManager(context, instance.id)
        ProviderType.antigravity -> null
        ProviderType.xAI -> XAIOAuthManager(context, instance.id)
        ProviderType.kimiCode -> KimiOAuthManager(context, instance.id)
        else -> null
    }
    private fun encode(value: String): String = Base64.encodeToString(value.toByteArray(Charsets.UTF_8), Base64.NO_WRAP)
    private fun decode(value: String): String = String(Base64.decode(value, Base64.DEFAULT), Charsets.UTF_8)
    fun collectBackupProviderSecret(instance: ProviderInstance): BackupSecrets.ProviderSecret? {
        val manager = oauth(instance)
        val google = instance.providerType in setOf(ProviderType.gemini, ProviderType.antigravity)
        return BackupSecrets.ProviderSecret(instance.id, instance.label, instance.providerType.name,
            loadApiKey(instance.id)?.let(::encode), if (google) null else manager?.loadManualBearerToken()?.let(::encode),
            manager?.exportStoredTokensJson()?.let(::encode),
            if (google) manager?.exportOAuthString("email")?.let(::encode) else null,
            if (google) manager?.exportOAuthString("gcp_project")?.let(::encode) else null).takeUnless { it.isEmpty }
    }
    fun exportInstanceJSON(instanceId: String): String? {
        if (!ensureConfigLoaded()) return null
        val owner = instance(instanceId) ?: return null
        val result = ProviderShareCodec.encode(owner, entriesFor(instanceId))
        collectBackupProviderSecret(owner)?.let { secret ->
            result.put("apiKey", secret.apiKey); result.put("manualOAuthToken", secret.manualOAuthToken)
            result.put("oauthToken", secret.oauthToken); result.put("oauthEmail", secret.oauthEmail); result.put("oauthGcpProject", secret.oauthGcpProject)
        }
        return result.toString(2)
    }
    fun restoreBackupProviderSecret(secret: BackupSecrets.ProviderSecret): Boolean {
        if (!ensureConfigLoaded()) return false
        val owner = instance(secret.instanceId) ?: return false
        val manager = oauth(owner)
        var restored = false
        // Credentials already on this device win; only empty slots are filled, and only those count as restored.
        fun restore(value: String?, existing: () -> String?, save: (String) -> Unit) {
            if (value == null) return
            try {
                val decoded = decode(value)
                if (existing().isNullOrEmpty()) { save(decoded); restored = true }
            } catch (_: Exception) { }
        }
        restore(secret.apiKey, { loadApiKey(owner.id) }) { saveApiKey(owner.id, it) }
        if (manager != null) {
            if (owner.providerType !in setOf(ProviderType.gemini, ProviderType.antigravity)) restore(secret.manualOAuthToken, manager::loadManualBearerToken, manager::saveManualBearerToken)
            restore(secret.oauthToken, manager::exportStoredTokensJson, manager::importStoredTokensJson)
            if (owner.providerType in setOf(ProviderType.gemini, ProviderType.antigravity)) {
                restore(secret.oauthEmail, { manager.exportOAuthString("email") }) { manager.importOAuthString("email", it) }
                restore(secret.oauthGcpProject, { manager.exportOAuthString("gcp_project") }) { manager.importOAuthString("gcp_project", it) }
            }
        }
        return restored
    }
    fun mergeBackupProviderConfig(remote: ProviderConfig): Pair<Int, Int> = synchronized(lock) {
        if (!ensureConfigLoaded()) return@synchronized 0 to 0
        val result = ProviderBackupMerge.merge(publications.workingCopy(), remote)
        publications.save(result.config); info(result.notice); result.before to result.after
    }
    fun restoreBackupThinkingRules(rules: List<BackupThinkingRuleRecord>): Pair<Int, Int> = runBlocking { this@ProviderRepository.rules.restore(rules) }
    fun importInstanceJSON(jsonStr: String): String? = synchronized(lock) {
        if (!ensureConfigLoaded()) return@synchronized null
        val imported = ProviderShareCodec.decode(jsonStr) ?: return@synchronized null
        val owner = imported.instance(UUID.randomUUID().toString(), instances.map { it.label }.toSet())
        addInstance(owner)
        imported.secret("apiKey", ::decode)?.let { saveApiKey(owner.id, it) }
        oauth(owner)?.let { manager ->
            if (owner.providerType != ProviderType.gemini) imported.secret("manualOAuthToken", ::decode)?.let(manager::saveManualBearerToken)
            imported.secret("oauthToken", ::decode)?.let(manager::importStoredTokensJson)
            if (owner.providerType == ProviderType.gemini) {
                imported.secret("oauthEmail", ::decode)?.let { manager.importOAuthString("email", it) }
                imported.secret("oauthGcpProject", ::decode)?.let { manager.importOAuthString("gcp_project", it) }
            }
        }
        imported.models(owner)?.let { entries -> mutate { it.copy(modelEntries = (it.modelEntries.filterNot { entry -> entry.providerInstanceId == owner.id } + entries).toMutableList()) } }
        owner.label
    }
    private suspend fun refreshManaged() {
        val bootstrap = SenkoApiClient.get(context).bootstrap()
        if (ensureConfigLoaded()) com.usesenko.app.managed.installManagedModels(this, bootstrap)
    }
}
