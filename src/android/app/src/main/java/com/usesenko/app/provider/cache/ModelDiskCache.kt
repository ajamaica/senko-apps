package com.usesenko.app.provider

import android.content.Context
import com.usesenko.app.data.model.LLMModel
import java.io.File
import java.security.MessageDigest
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Shared wire format for the existing credential-keyed model caches. */
internal class ModelDiskCache(private val directory: String, private val ttlMs: Long) {
    @Serializable
    private data class Envelope(val models: List<LLMModel>, val savedAt: Long)

    private val json = Json { encodeDefaults = true; ignoreUnknownKeys = true }

    private fun file(context: Context, key: String): File {
        val parent = File(context.cacheDir, directory).apply { mkdirs() }
        val digest = MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
        val name = digest.joinToString("") { "%02x".format(it) }
        return File(parent, "$name.json")
    }

    fun load(context: Context, key: String): List<LLMModel>? {
        val target = file(context, key)
        return runCatching {
            val cached = json.decodeFromString<Envelope>(target.readText())
            if (System.currentTimeMillis() - cached.savedAt > ttlMs) null else cached.models
        }.getOrNull()
    }

    fun save(context: Context, key: String, models: List<LLMModel>) {
        val target = file(context, key)
        runCatching { target.writeText(json.encodeToString(Envelope(models, System.currentTimeMillis()))) }
    }

    fun invalidate(context: Context, key: String) {
        runCatching { file(context, key).delete() }
    }
}
