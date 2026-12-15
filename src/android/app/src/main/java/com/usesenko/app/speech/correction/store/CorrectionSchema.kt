package com.usesenko.app.speech.correction

// Schema reconstructed from SQLite metadata observed through the baseline store.
internal object CorrectionSchema {
    val statements: List<String> = listOf(
        """CREATE TABLE IF NOT EXISTS confusion_dictionary (
            id TEXT PRIMARY KEY,
            original_phonetic_key TEXT NOT NULL,
            original_variants TEXT NOT NULL,
            corrected_term TEXT NOT NULL,
            locale TEXT NOT NULL,
            frequency INTEGER NOT NULL DEFAULT 1,
            negative_feedback_count INTEGER NOT NULL DEFAULT 0,
            confidence REAL NOT NULL DEFAULT 0.5,
            context_before_sample TEXT,
            asr_provider TEXT NOT NULL DEFAULT '',
            source TEXT NOT NULL DEFAULT 'voice',
            last_seen REAL NOT NULL,
            archived_at REAL DEFAULT NULL,
            device_id TEXT,
            last_synced_at REAL
        )""".trimIndent(),
        """CREATE TABLE IF NOT EXISTS typed_vocabulary (
            id TEXT PRIMARY KEY,
            term TEXT NOT NULL,
            phonetic_key TEXT NOT NULL,
            locale TEXT NOT NULL,
            pos_tag TEXT,
            frequency INTEGER NOT NULL DEFAULT 1,
            distinct_days INTEGER NOT NULL DEFAULT 1,
            last_day TEXT,
            background_rank INTEGER,
            last_seen REAL NOT NULL,
            source TEXT NOT NULL DEFAULT 'typed',
            archived_at REAL DEFAULT NULL
        )""".trimIndent(),
        """CREATE TABLE IF NOT EXISTS correction_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        )""".trimIndent(),
        """CREATE TABLE IF NOT EXISTS correction_events (
            id TEXT PRIMARY KEY,
            created_at REAL NOT NULL,
            original TEXT NOT NULL,
            corrected TEXT NOT NULL,
            outcome TEXT NOT NULL,
            source_summary TEXT
        )""".trimIndent(),
        "CREATE INDEX IF NOT EXISTS idx_confusion_confidence ON confusion_dictionary(confidence DESC)",
        "CREATE INDEX IF NOT EXISTS idx_confusion_locale ON confusion_dictionary(locale)",
        "CREATE INDEX IF NOT EXISTS idx_confusion_phonetic ON confusion_dictionary(original_phonetic_key)",
        "CREATE INDEX IF NOT EXISTS idx_vocab_phonetic ON typed_vocabulary(phonetic_key)",
        "CREATE INDEX IF NOT EXISTS idx_events_created ON correction_events(created_at DESC)",
    )
}
