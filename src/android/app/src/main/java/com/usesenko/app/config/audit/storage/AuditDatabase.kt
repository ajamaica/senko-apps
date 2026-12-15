package com.usesenko.app.config.audit

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File

/** Existing version-1 layout, retained so installed audit histories open unchanged. */
internal class AuditDatabase(context: Context) : SQLiteOpenHelper(
    context, File(context.filesDir, "senko-config-audit.db").absolutePath, null, 1,
) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("""
            CREATE TABLE config_audit (
                id TEXT PRIMARY KEY,
                at INTEGER NOT NULL,
                actor TEXT NOT NULL,
                session_id TEXT,
                scope TEXT NOT NULL,
                key TEXT NOT NULL,
                old_value TEXT NOT NULL,
                new_value TEXT NOT NULL,
                confirmed_at INTEGER,
                status TEXT NOT NULL,
                revert_of TEXT,
                caption TEXT
            )
        """.trimIndent())
        db.execSQL("CREATE INDEX idx_audit_at ON config_audit (at DESC)")
        db.execSQL("CREATE INDEX idx_audit_scope ON config_audit (scope, at DESC)")
        db.execSQL("CREATE INDEX idx_audit_revert_of ON config_audit (revert_of)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
}
