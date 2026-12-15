package com.usesenko.app.data.repository

import com.usesenko.app.data.model.ProviderConfig
import kotlinx.coroutines.CancellationException

/** Coordinate loading, publication and saves under the repository's mutation lock. */
internal class ProviderConfigState(
    private val lock: Any,
    private val loaded: () -> Boolean,
    private val markLoaded: () -> Unit,
    private val snapshot: () -> ProviderConfig,
    private val publish: (ProviderConfig) -> Unit,
    private val read: () -> ProviderConfig,
    private val persist: (ProviderConfig) -> ProviderConfig,
    private val warm: () -> Unit,
    private val complete: () -> Unit,
    private val info: (String) -> Unit = {},
    private val error: (String, Exception?) -> Unit = { _, _ -> },
) {
    fun initialize(afterLoad: () -> Unit) {
        try {
            synchronized(lock) {
                if (!loaded() && adopt("initial load failed; leaving config unloaded for retry")) {
                    info("[ProviderStore] async loader adopted ${snapshot().instances.size} instances")
                }
            }
        } finally {
            complete()
        }
        afterLoad()
    }

    fun ensure(): Boolean {
        if (loaded()) return true
        synchronized(lock) {
            if (loaded()) return true
            if (!adopt("ensureConfigLoaded failed; staying unloaded for retry")) return false
        }
        try { warm() } finally { complete() }
        return true
    }

    private fun adopt(message: String): Boolean {
        val value = try { read() } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            error("[ProviderStore] $message: ${failure.message}", failure)
            return false
        }
        publish(value)
        markLoaded()
        return true
    }

    fun save(value: ProviderConfig): Boolean = synchronized(lock) {
        // Retrying load here would make a pre-load working copy look valid. Reject it instead.
        if (!loaded()) {
            error("[ProviderStore] refusing save before configuration loaded", null)
            return@synchronized false
        }
        val stored = try { persist(value) } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            error("[ProviderStore] saveConfig persistence failed; emitting in-memory only: ${failure.message}", failure)
            value
        }
        publish(detach(stored).copy(revision = ProviderConfig.nextRevision()))
        true
    }

    fun workingCopy(): ProviderConfig = synchronized(lock) { detach(snapshot()) }

    fun touch() = synchronized(lock) { publish(snapshot().copy(revision = ProviderConfig.nextRevision())) }

    private fun detach(value: ProviderConfig): ProviderConfig = value.copy(
        instances = value.instances.toMutableList(),
        modelEntries = value.modelEntries.toMutableList(),
        modelGroups = value.modelGroups.map { it.copy(memberEntryIds = it.memberEntryIds.toMutableList()) }.toMutableList(),
        agentLoopModelEntryIds = value.agentLoopModelEntryIds.toMutableList(),
        agentLoopGroupIds = value.agentLoopGroupIds.toMutableList(),
    )
}
