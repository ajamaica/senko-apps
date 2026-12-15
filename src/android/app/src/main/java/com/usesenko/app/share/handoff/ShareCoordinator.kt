package com.usesenko.app.share

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Moves persisted shares into a single-consumption composer buffer. */
object ShareCoordinator {
    private val lock = Any()
    private var buffer: PendingShare? = null
    private val version = MutableStateFlow(0)
    val bufferVersion: StateFlow<Int> = version.asStateFlow()
    val hasBufferedShare: Boolean get() = synchronized(lock) { buffer != null }
    private fun expired(share: PendingShare): Boolean = System.currentTimeMillis() - share.timestampMs > 300_000

    fun processPendingShare(context: Context) {
        synchronized(lock) {
            val incoming = SharedShareStore.loadPendingShare(context) ?: return
            SharedShareStore.clearPendingShare(context)
            if (expired(incoming)) {
                val keep = buffer?.items.orEmpty().filter { it.kind == PendingShare.Item.Kind.ATTACHMENT }.map { it.value }.toSet()
                SharedShareStore.cleanSharedFiles(context, keep)
                return
            }
            val previous = buffer?.takeUnless(::expired)
            buffer = if (previous == null) incoming else PendingShare((previous.items + incoming.items).distinct(), incoming.timestampMs)
            version.value += 1
        }
    }

    /**
     * The buffered share, or null. A share that waited too long is dropped and [onExpired] runs, so the screen
     * that drained it can say so (Chat shows it as a passing note).
     */
    fun consumeBuffer(context: Context, diagSessionId: String? = null, onExpired: () -> Unit): PendingShare? {
        synchronized(lock) {
            val pending = buffer ?: return null
            buffer = null
            if (!expired(pending)) return pending
            SharedShareStore.cleanSharedFiles(context)
        }
        onExpired()
        return null
    }
}
