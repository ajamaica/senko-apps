package com.usesenko.app.provider.local

import android.content.Context
import android.os.Build
import android.util.Log
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/**
 * Holds at most one loaded model. Weights take gigabytes, so switching models
 * releases the previous engine first, and [release] frees it when Android
 * reports memory pressure. Generation is serialized by [lock].
 */
object LocalModelRuntime {
    private const val TAG = "LocalModelRuntime"

    val lock = Mutex()

    private var loadedId: String? = null
    private var bridge: LiteRtLmBridge? = null

    @Volatile var isGenerating = false
        internal set

    /** The engine for [spec], loading it on first use. Call while holding [lock]. */
    fun engine(context: Context, spec: LocalModelSpec): LiteRtLmBridge {
        bridge?.takeIf { loadedId == spec.id }?.let { return it }
        closeLoaded()
        val path = LocalModelFiles.modelFile(context, spec).absolutePath
        val cache = LocalModelFiles.cacheDirectory(context).absolutePath
        // GPU (OpenCL) is several times faster when the device supports it;
        // the CPU backend works everywhere.
        val loaded = if (usesGpu(context, spec)) {
            try {
                LiteRtLmBridge(path, cache, spec.contextWindow, true)
            } catch (gpuFailure: Throwable) {
                if (gpuFailure is VirtualMachineError) throw gpuFailure
                Log.w(TAG, "GPU load failed for ${spec.id}; using CPU", gpuFailure)
                LiteRtLmBridge(path, cache, spec.contextWindow, false)
            }
        } else {
            LiteRtLmBridge(path, cache, spec.contextWindow, false)
        }
        Log.i(TAG, "Loaded ${spec.id} on ${if (loaded.usesGpu()) "GPU" else "CPU"}")
        loadedId = spec.id
        bridge = loaded
        return loaded
    }

    /**
     * Keeps [spec] on the CPU from now on and unloads it, after its GPU engine
     * failed mid-reply. Call while holding [lock].
     */
    fun disableGpu(context: Context, spec: LocalModelSpec) {
        prefs(context).edit().putBoolean(GPU_FAILED + spec.id, true).apply()
        closeLoaded()
    }

    // Emulators expose a virtual GPU whose OpenCL times out in LiteRT-LM's decoder.
    private fun usesGpu(context: Context, spec: LocalModelSpec): Boolean =
        Build.HARDWARE != "ranchu" && !Build.FINGERPRINT.contains("generic") &&
            !prefs(context).getBoolean(GPU_FAILED + spec.id, false)

    private fun prefs(context: Context) = context.getSharedPreferences("local_models", Context.MODE_PRIVATE)

    private const val GPU_FAILED = "gpu_failed:"

    /** Frees the loaded weights unless a reply is in progress. They reload on next use. */
    fun release(reason: String) {
        if (isGenerating || !lock.tryLock()) return
        try {
            if (bridge != null) Log.i(TAG, "Releasing $loadedId ($reason)")
            closeLoaded()
        } finally {
            lock.unlock()
        }
    }

    /** Releases [spec]'s engine before its file is deleted. */
    suspend fun evict(spec: LocalModelSpec) = lock.withLock {
        if (loadedId == spec.id) closeLoaded()
    }

    private fun closeLoaded() {
        runCatching { bridge?.close() }.onFailure { Log.w(TAG, "Engine close failed", it) }
        bridge = null
        loadedId = null
    }
}
