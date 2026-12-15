package com.usesenko.app.provider.local

import android.app.ActivityManager
import android.content.Context
import com.usesenko.app.data.model.LLMModel
import java.io.File

/**
 * A curated LiteRT-LM model the user can download from Hugging Face and run on
 * device. Weights are never bundled; they live in no-backup storage. Installed
 * models surface as models of the on-device provider instance, so they appear
 * in the model picker next to cloud models. Mirrors iOS `LocalModelSpec`.
 */
data class LocalModelSpec(
    /** Hugging Face repository, e.g. "litert-community/Qwen3-1.7B". */
    val repo: String,
    /** The single `.litertlm` file to download from [repo]. */
    val file: String,
    val displayName: String,
    /** Exact download size, shown before the download starts. */
    val bytes: Long,
    /** Lowercase hex SHA-256 of [file]; a mismatching download is discarded. */
    val sha256: String,
    /** Devices with less physical memory cannot load the model reliably. */
    val minimumMemoryGB: Int,
    val contextWindow: Int,
    val supportsTools: Boolean,
    val supportsReasoning: Boolean,
) {
    val id: String get() = LocalModelCatalog.ID_PREFIX + repo

    /** Thinking models spend much of a reply reasoning before they call a tool. */
    val maxOutputTokens: Int get() = if (supportsReasoning) 4096 else 2048

    val downloadUrl: String get() = "https://huggingface.co/$repo/resolve/main/$file"

    fun llmModel(label: String): LLMModel = LLMModel(
        id = id,
        displayName = label,
        provider = LocalModelCatalog.PROVIDER_NAME,
        contextWindow = contextWindow,
        maxOutputTokens = maxOutputTokens,
        supportsReasoning = supportsReasoning,
        inputModalities = listOf("text"),
        outputModalities = listOf("text"),
    )
}

object LocalModelCatalog {
    const val ID_PREFIX = "litertlm:"
    const val PROVIDER_NAME = "On device"

    // Qwen3 0.6B is chat only: on a phone task it calls the wrong tool and
    // then invents an answer, so it gets no tools (like Gemma 3 1B on iOS).
    // Ungated, Apache-2.0 builds from litert-community only (Gemma 3 is gated
    // behind a Hugging Face login). Sizes and hashes are the files' LFS
    // metadata; the Qwen3 files need LiteRT-LM 0.18 for tool-call parsing.
    val all: List<LocalModelSpec> = listOf(
        LocalModelSpec("litert-community/Qwen3-0.6B", "Qwen3-0.6B_dynamic_wi4b32_afp32.litertlm", "Qwen3 0.6B",
            bytes = 344_671_744, sha256 = "03e7da1eb1108b50dffaa9bb52cc7bcbad2eb0c66ca990267f480c1e545d2856",
            minimumMemoryGB = 4, contextWindow = 4096, supportsTools = false, supportsReasoning = true),
        LocalModelSpec("litert-community/Qwen3-1.7B", "Qwen3-1.7B_dynamic_wi4b32_afp32.litertlm", "Qwen3 1.7B",
            bytes = 977_184_032, sha256 = "2a72330b504a6596d53a2c00923c57173b10f1b83e6a541213ffec08d1fc5de8",
            minimumMemoryGB = 6, contextWindow = 4096, supportsTools = true, supportsReasoning = true),
        LocalModelSpec("litert-community/gemma-4-E2B-it-litert-lm", "gemma-4-E2B-it.litertlm", "Gemma 4 E2B",
            bytes = 2_588_147_712, sha256 = "181938105e0eefd105961417e8da75903eacda102c4fce9ce90f50b97139a63c",
            minimumMemoryGB = 8, contextWindow = 8192, supportsTools = true, supportsReasoning = false),
        LocalModelSpec("litert-community/gemma-4-E4B-it-litert-lm", "gemma-4-E4B-it.litertlm", "Gemma 4 E4B",
            bytes = 3_659_530_240, sha256 = "0b2a8980ce155fd97673d8e820b4d29d9c7d99b8fa6806f425d969b145bd52e0",
            minimumMemoryGB = 12, contextWindow = 8192, supportsTools = true, supportsReasoning = false),
    )

    fun spec(modelId: String): LocalModelSpec? =
        if (isLocalModelId(modelId)) all.firstOrNull { it.id == modelId } else null

    fun isLocalModelId(modelId: String): Boolean = modelId.startsWith(ID_PREFIX)

    fun deviceMemoryGB(context: Context): Int {
        val info = ActivityManager.MemoryInfo()
        (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(info)
        return Math.round(info.totalMem / 1_073_741_824.0).toInt()
    }

    fun fitsDevice(context: Context, spec: LocalModelSpec): Boolean =
        deviceMemoryGB(context) >= spec.minimumMemoryGB
}

/** On-disk layout: one `.litertlm` per model under no-backup storage. */
object LocalModelFiles {
    fun rootDirectory(context: Context): File = File(context.noBackupFilesDir, "LocalModels")

    fun modelFile(context: Context, spec: LocalModelSpec): File =
        File(rootDirectory(context), spec.repo.replace('/', '_') + ".litertlm")

    fun partialFile(context: Context, spec: LocalModelSpec): File =
        File(rootDirectory(context), spec.repo.replace('/', '_') + ".partial")

    /** Downloads are renamed into place only when complete. */
    fun isInstalled(context: Context, spec: LocalModelSpec): Boolean = modelFile(context, spec).isFile

    /** Engine compilation cache (GPU kernels, prefill plans); safe to drop. */
    fun cacheDirectory(context: Context): File = File(context.cacheDir, "litertlm").apply { mkdirs() }
}
