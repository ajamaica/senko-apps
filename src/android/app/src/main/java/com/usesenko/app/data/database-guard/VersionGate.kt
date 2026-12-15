package com.usesenko.app.data.db

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import com.usesenko.app.logging.AppLogger

object DatabaseVersionGuard {
    const val CODE_DB_VERSION = 13
    enum class Decision { PROCEED, SHOW_NEWER_DB_GUIDANCE }

    fun readOnDiskVersion(context: Context): Int? {
        val database = context.getDatabasePath("senko.db")
        if (!database.exists()) return null
        return try {
            SQLiteDatabase.openDatabase(database.path, null, SQLiteDatabase.OPEN_READONLY).use { it.version }
        } catch (failure: Throwable) {
            AppLogger.warning("DbVersionGuard", "could not probe db version: ${failure.javaClass.simpleName}")
            null
        }
    }
    @Suppress("UNUSED_PARAMETER")
    fun isHandledDowngrade(onDiskVersion: Int): Boolean = false

    fun evaluate(context: Context): Decision {
        val version = readOnDiskVersion(context) ?: return Decision.PROCEED
        return if (version > CODE_DB_VERSION && !isHandledDowngrade(version)) Decision.SHOW_NEWER_DB_GUIDANCE else Decision.PROCEED
    }
}
