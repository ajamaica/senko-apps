package com.usesenko.app.diagnostics

import android.app.ActivityManager
import android.content.Context
import android.os.Build
import com.usesenko.app.logging.AppLogger

object EnvironmentBanner {
    fun log(context: Context) {
        try {
            val manager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            val memory = ActivityManager.MemoryInfo()
            manager?.getMemoryInfo(memory)
            val runtime = Runtime.getRuntime()
            AppLogger.info("Env", "[Env] device=${Build.MANUFACTURER}/${Build.BRAND}/${Build.MODEL} device_codename=${Build.DEVICE} product=${Build.PRODUCT} android=${Build.VERSION.RELEASE} sdk=${Build.VERSION.SDK_INT} rom=${Build.DISPLAY} abi=${Build.SUPPORTED_ABIS.joinToString("|")}")
            AppLogger.info("Env", "[Env] heapCeilingMB=${runtime.maxMemory() / 1048576} memoryClassMB=${manager?.memoryClass ?: -1} largeMemoryClassMB=${manager?.largeMemoryClass ?: -1} deviceTotalRamMB=${memory.totalMem / 1048576} deviceAvailRamMB=${memory.availMem / 1048576} lowMemThresholdMB=${memory.threshold / 1048576} deviceLowMemory=${memory.lowMemory} cpuCores=${runtime.availableProcessors()}")
            AppLogger.info("Env", "[Env] memory ${MemorySnapshot.capture().toLogString()}")
        } catch (failure: Throwable) {
            AppLogger.warning("Env", "[Env] banner failed: ${failure.javaClass.simpleName}: ${failure.message}")
        }
    }
}
