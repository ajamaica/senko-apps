package com.usesenko.app.sandbox.offload

import android.os.Build
import android.system.OsConstants

internal object OsCompat {
    const val LINUX_O_CLOEXEC: Int = 524288

    val isXiaomi: Boolean
        get() = matchesManufacturer("Xiaomi", "Redmi")

    val isHuawei: Boolean
        get() = matchesManufacturer("Huawei", "Honor")

    val oCloexec: Int
        get() = when {
            Build.VERSION.SDK_INT < 27 -> LINUX_O_CLOEXEC
            else -> OsConstants.O_CLOEXEC
        }

    fun oemLabel(): String = Build.MANUFACTURER
        .ifBlank { "Android" }
        .replaceFirstChar { character -> character.titlecase() }

    private fun matchesManufacturer(first: String, second: String): Boolean {
        val manufacturer = Build.MANUFACTURER
        return manufacturer.equals(first, ignoreCase = true) ||
            manufacturer.equals(second, ignoreCase = true)
    }
}
