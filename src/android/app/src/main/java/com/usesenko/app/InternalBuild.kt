package com.usesenko.app

/**
 * Whether this is an internal build: `BuildConfig.SENKO_INTERNAL`, from `SENKO_INTERNAL_BUILD=1` in
 * provider-customization.properties. Store builds leave it unset, so features behind it stay hidden. iOS twin:
 * Shared/InternalBuild.swift (the `SenkoInternalBuild` Info.plist key).
 */
object InternalBuild {
    /** The key alone; a debug build is not an internal build by itself. */
    val isEnabled: Boolean
        get() = resolve(debug = false, key = if (BuildConfig.SENKO_INTERNAL) "1" else null)

    /** On for a debug build, or when the key is exactly "1". */
    fun resolve(debug: Boolean, key: String?): Boolean = debug || key?.trim() == "1"
}
