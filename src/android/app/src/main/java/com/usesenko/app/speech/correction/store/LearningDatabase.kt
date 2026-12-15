package com.usesenko.app.speech.correction

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteDatabaseCorruptException
import android.util.Log
import org.json.JSONArray
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

/** Local correction storage; read/modify/write operations share one transaction lock. */
class VoiceCorrectionDb private constructor(private val dbFile: File) {
    private var db: SQLiteDatabase? = null

    // Existing isolated device fixtures construct the store directly.
    init { connection() }

    private fun connection(): SQLiteDatabase {
        db?.takeIf { it.isOpen && dbFile.exists() }?.let { return it }
        db?.close()
        val opened=SQLiteDatabase.openOrCreateDatabase(dbFile,null)
        try {
            opened.rawQuery("PRAGMA quick_check",null).use { cursor ->
                if (!cursor.moveToFirst() || cursor.getString(0)!="ok") throw SQLiteDatabaseCorruptException("Correction database integrity check failed")
            }
            opened.execSQL("PRAGMA auto_vacuum = INCREMENTAL")
            opened.enableWriteAheadLogging()
            CorrectionSchema.statements.forEach(opened::execSQL)
            repair(opened,"confusion_dictionary","archived_at","REAL DEFAULT NULL")
            repair(opened,"confusion_dictionary","source","TEXT NOT NULL DEFAULT 'voice'")
            repair(opened,"typed_vocabulary","archived_at","REAL DEFAULT NULL")
            repair(opened,"typed_vocabulary","last_day","TEXT")
            if (opened.version < SCHEMA_VERSION) opened.version=SCHEMA_VERSION
            db=opened
            return opened
        } catch (error: Throwable) {
            opened.close()
            throw error
        }
    }

    private fun repair(database: SQLiteDatabase,table: String,column: String,type: String) {
        val exists=database.rawQuery("PRAGMA table_info($table)",null).use { rows ->
            var found=false
            while(rows.moveToNext()) if(rows.string("name")==column) found=true
            found
        }
        if (!exists) database.execSQL("ALTER TABLE $table ADD COLUMN $column $type")
    }

    @Synchronized private fun <T> read(fallback: T, operation: (SQLiteDatabase) -> T): T = try {
        operation(connection())
    } catch (error: Exception) {
        Log.w("VoiceCorrectionDB","Learning read failed: ${error.javaClass.simpleName}")
        fallback
    }

    @Synchronized private fun write(afterCommit: (SQLiteDatabase) -> Unit = {}, operation: (SQLiteDatabase) -> Unit) {
        try {
            val database=connection()
            database.beginTransaction()
            try { operation(database);database.setTransactionSuccessful() }
            finally { database.endTransaction() }
            afterCommit(database)
        } catch (error: Exception) {
            Log.w("VoiceCorrectionDB","Learning write failed: ${error.javaClass.simpleName}")
        }
    }

    fun upsertConfusion(phoneticKey: String, originalVariant: String, correctedTerm: String, locale: String,
                        contextSample: String?, asrProvider: String, source: String = SOURCE_VOICE) = write { database ->
        database.rawQuery("SELECT * FROM confusion_dictionary WHERE original_phonetic_key=? AND corrected_term=? AND locale=? LIMIT 1",
            arrayOf(phoneticKey,correctedTerm,locale)).use { rows ->
            val values=ContentValues().apply {
                put("last_seen",now());put("context_before_sample",contextSample);putNull("archived_at")
            }
            if(rows.moveToFirst()) {
                val variants=decodeVariants(rows.string("original_variants")).toMutableList()
                if(originalVariant !in variants) variants.add(originalVariant)
                val frequency=rows.integer("frequency")+1
                values.put("frequency",frequency)
                values.put("confidence",confidence(frequency,rows.integer("negative_feedback_count")))
                values.put("original_variants",encodeVariants(variants))
                database.update("confusion_dictionary",values,"id=?",arrayOf(rows.string("id")))
            } else {
                values.put("id",UUID.randomUUID().toString());values.put("original_phonetic_key",phoneticKey)
                values.put("original_variants",encodeVariants(listOf(originalVariant)));values.put("corrected_term",correctedTerm)
                values.put("locale",locale);values.put("frequency",1);values.put("negative_feedback_count",0)
                values.put("confidence",confidence(1,0));values.put("asr_provider",asrProvider);values.put("source",source)
                database.insert("confusion_dictionary",null,values)
            }
        }
    }

    fun recordNegativeFeedback(phoneticKey: String, correctedTerm: String, locale: String) = write { database ->
        database.rawQuery("SELECT id,frequency,negative_feedback_count FROM confusion_dictionary WHERE original_phonetic_key=? AND corrected_term=? AND locale=?",
            arrayOf(phoneticKey,correctedTerm,locale)).use { rows ->
            while(rows.moveToNext()) {
                val negative=rows.integer("negative_feedback_count")+1
                val values=ContentValues().apply { put("negative_feedback_count",negative);put("confidence",confidence(rows.integer("frequency"),negative)) }
                database.update("confusion_dictionary",values,"id=?",arrayOf(rows.string("id")))
            }
        }
    }

    fun lookupConfusion(phoneticKeys: List<String>, locale: String, minConfidence: Double, limit: Int): List<ConfusionRow> {
        if(phoneticKeys.isEmpty()) return emptyList()
        return read(emptyList()) { database ->
            val placeholders=phoneticKeys.joinToString(",") { "?" }
            database.rawQuery("SELECT * FROM confusion_dictionary WHERE original_phonetic_key IN ($placeholders) AND locale=? AND archived_at IS NULL AND confidence>=? ORDER BY confidence DESC,frequency DESC LIMIT ?",
                (phoneticKeys+listOf(locale,minConfidence.toString(),limit.toString())).toTypedArray()).use { rows -> buildList {
                while(rows.moveToNext()) add(ConfusionRow(rows.string("id"),rows.string("original_phonetic_key"),decodeVariants(rows.string("original_variants")),rows.string("corrected_term"),rows.string("locale"),rows.integer("frequency"),rows.integer("negative_feedback_count"),rows.number("confidence"),rows.number("last_seen")))
            } }
        }
    }

    fun upsertVocabulary(term: String, phoneticKey: String, locale: String, posTag: String?, backgroundRank: Int?, occurrences: Int, day: String) = write { database ->
        database.rawQuery("SELECT * FROM typed_vocabulary WHERE term=? AND locale=? LIMIT 1",arrayOf(term,locale)).use { rows ->
            val values=ContentValues().apply { put("last_seen",now());put("last_day",day);putNull("archived_at") }
            if(posTag!=null) values.put("pos_tag",posTag)
            if(backgroundRank!=null) values.put("background_rank",backgroundRank)
            if(rows.moveToFirst()) {
                values.put("frequency",rows.integer("frequency")+occurrences)
                values.put("distinct_days",rows.integer("distinct_days")+if(rows.nullable("last_day")==day) 0 else 1)
                database.update("typed_vocabulary",values,"id=?",arrayOf(rows.string("id")))
            } else {
                values.put("id",UUID.randomUUID().toString());values.put("term",term);values.put("phonetic_key",phoneticKey)
                values.put("locale",locale);values.put("frequency",occurrences);values.put("distinct_days",1);values.put("source","typed")
                database.insert("typed_vocabulary",null,values)
            }
        }
    }

    fun lookupVocabulary(phoneticKeys: List<String>, locale: String, limit: Int,
                         minFrequency: Int = VoiceCorrectionConfig.VOCAB_MIN_FREQUENCY,
                         minDistinctDays: Int = VoiceCorrectionConfig.VOCAB_MIN_DISTINCT_DAYS): List<VocabularyRow> {
        if(phoneticKeys.isEmpty()) return emptyList()
        return read(emptyList()) { database ->
            val placeholders=phoneticKeys.joinToString(",") { "?" }
            database.rawQuery("SELECT * FROM typed_vocabulary WHERE phonetic_key IN ($placeholders) AND locale=? AND archived_at IS NULL AND frequency>=? AND distinct_days>=? ORDER BY frequency DESC LIMIT ?",
                (phoneticKeys+listOf(locale,minFrequency.toString(),minDistinctDays.toString(),limit.toString())).toTypedArray()).use { rows -> buildList {
                while(rows.moveToNext()) add(VocabularyRow(rows.string("id"),rows.string("term"),rows.string("phonetic_key"),rows.string("locale"),rows.nullable("pos_tag"),rows.integer("frequency"),rows.integer("distinct_days")))
            } }
        }
    }

    fun metaValue(key: String): String? = read(null) { database ->
        database.rawQuery("SELECT value FROM correction_meta WHERE key=?",arrayOf(key)).use { rows -> if(rows.moveToFirst()) rows.string("value") else null }
    }
    fun setMetaValue(key: String, value: String) = write { database ->
        database.insertWithOnConflict("correction_meta",null,ContentValues().apply { put("key",key);put("value",value) },SQLiteDatabase.CONFLICT_REPLACE)
    }
    fun recordCorrectionEvent(original: String, corrected: String, outcome: String, sourceSummary: String?) = write { database ->
        database.insert("correction_events",null,ContentValues().apply {
            put("id",UUID.randomUUID().toString());put("created_at",now());put("original",original)
            put("corrected",corrected);put("outcome",outcome);put("source_summary",sourceSummary)
        })
    }
    fun counts(): Map<String,Int> = read(emptyMap()) { database ->
        listOf("confusion_dictionary","typed_vocabulary","correction_events").associateWith { table ->
            database.rawQuery("SELECT COUNT(*) FROM $table",null).use { rows -> rows.moveToFirst();rows.getInt(0) }
        }
    }
    fun clearAll() = write(afterCommit = { it.execSQL("PRAGMA incremental_vacuum(1000)") }) { database ->
        listOf("confusion_dictionary","typed_vocabulary","correction_events","correction_meta").forEach { database.delete(it,null,null) }
    }

    companion object {
        const val SCHEMA_VERSION = 1
        const val SOURCE_VOICE = "voice"
        const val SOURCE_TEXT = "text_input"
        @Volatile private var instance: VoiceCorrectionDb? = null
        fun getInstance(context: Context): VoiceCorrectionDb? = instance ?: synchronized(this) {
            instance ?: run {
                val file=File(context.applicationContext.filesDir,"voice-correction.db")
                fun open()=VoiceCorrectionDb(file)
                try { open() } catch (corrupt: SQLiteDatabaseCorruptException) {
                    Log.w("VoiceCorrectionDB","Rebuilding corrupt correction storage: ${corrupt.javaClass.simpleName}")
                    file.delete();File(file.path+"-wal").delete();File(file.path+"-shm").delete()
                    runCatching { open() }.getOrNull()
                } catch (error: Exception) {
                    Log.w("VoiceCorrectionDB","Correction storage unavailable: ${error.javaClass.simpleName}")
                    null
                }
            }?.also { instance=it }
        }
        fun confidence(frequency: Int, negative: Int): Double {
            val positive=frequency.coerceAtLeast(0).toDouble()
            val denominator=positive+2.0*negative.coerceAtLeast(0)
            return if(denominator==0.0) 0.5 else positive/denominator
        }
        fun dayKey(epochSeconds: Double): String = SimpleDateFormat("yyyy-MM-dd",Locale.US).format(Date((epochSeconds*1000).toLong()))
        internal fun decodeVariants(json: String): List<String> = runCatching {
            val array=JSONArray(json);List(array.length()) { array.getString(it) }
        }.getOrDefault(emptyList())
        internal fun encodeVariants(variants: List<String>): String = JSONArray(variants).toString()
        private fun now(): Double = System.currentTimeMillis()/1000.0
        private fun Cursor.string(column: String): String = getString(getColumnIndexOrThrow(column))
        private fun Cursor.nullable(column: String): String? = getColumnIndexOrThrow(column).let { if(isNull(it)) null else getString(it) }
        private fun Cursor.integer(column: String): Int = getInt(getColumnIndexOrThrow(column))
        private fun Cursor.number(column: String): Double = getDouble(getColumnIndexOrThrow(column))
    }
}

data class ConfusionRow(val id: String, val phoneticKey: String, val variants: List<String>, val correctedTerm: String,
    val locale: String, val frequency: Int, val negativeFeedbackCount: Int, val confidence: Double, val lastSeen: Double)
data class VocabularyRow(val id: String, val term: String, val phoneticKey: String, val locale: String, val posTag: String?,
    val frequency: Int, val distinctDays: Int)
