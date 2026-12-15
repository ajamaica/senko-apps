package com.usesenko.app.config

import android.content.Context
import android.graphics.BitmapFactory
import com.usesenko.app.agent.*
import com.usesenko.app.sandbox.SandboxKernel
import com.usesenko.app.ui.chat.ChatViewModelStore

internal fun registerSoulBuiltins(r: ConfigRegistry, context: Context) {
    fun current(): SoulFile = SoulStore.load(context) ?: SoulMDParser.parse(SoulStore.DEFAULT_CONTENT)
    for (part in listOf("name", "style", "lang", "body", "icon")) {
        r.bindBuiltin("soul.$part", {
            val file = current()
            ConfigValue.Str(when (part) {
                "name" -> file.metadata.name
                "style" -> file.metadata.style
                "lang" -> file.metadata.lang
                "body" -> file.body
                else -> if (SoulIcon.isDataUri(file.metadata.icon)) "<image>" else file.metadata.icon
            })
        }, { value ->
            val input = value.stringValue()
            val text = when (part) {
                "name" -> input.trim().ifEmpty { "Senko" }
                "style" -> input.trim()
                "body" -> { validateSoulBody(input); input }
                "icon" -> prepareSoulIcon(context, input)
                else -> input
            }
            val file = current()
            val updated = when (part) {
                "name" -> file.copy(metadata = file.metadata.copy(name = text))
                "style" -> file.copy(metadata = file.metadata.copy(style = text))
                "lang" -> file.copy(metadata = file.metadata.copy(lang = text))
                "icon" -> file.copy(metadata = file.metadata.copy(icon = text))
                else -> file.copy(body = text)
            }
            SoulStore.save(context, updated)
        })
    }
}

private fun validateSoulBody(body: String) {
    when (val limit = SoulStore.isOverLimit(body)) {
        is SoulBodyLimitCheck.OverLimitChinese -> invalidBuiltin("Over limit: ${limit.chars} Chinese chars exceeds cap of ${limit.cap}. Either trim to ≤ ${limit.cap} chars, or rewrite mostly in English to use the ≤ 1000-word cap.")
        is SoulBodyLimitCheck.OverLimitEnglish -> invalidBuiltin("Over limit: ${limit.words} English words exceeds cap of ${limit.cap}. Either trim to ≤ ${limit.cap} words, or rewrite mostly in Chinese to use the ≤ 1600-char cap.")
        SoulBodyLimitCheck.Ok -> Unit
    }
    if (SystemPromptBuilder.containsInjectionPattern(body)) invalidBuiltin("Body contains a prompt-injection pattern (\"ignore/disregard/forget … previous/prior instructions\"). SOUL.md is for personality, not instructions to the model.")
}

private fun prepareSoulIcon(context: Context, input: String): String {
    val text = input.trim()
    if (text.isEmpty() || (SoulIcon.graphemeClusters(text).size == 1 && SoulIcon.isEmojiGlyph(text))) return text
    val bytes = when (val source = SoulIcon.classifySource(text)) {
        is SoulIcon.Source.Unsupported -> invalidBuiltin(source.reason)
        is SoulIcon.Source.Bytes -> source.data
        is SoulIcon.Source.LinuxPath -> {
            val root = SoulIcon.ALLOWED_LINUX_ROOTS.firstOrNull { source.path == it || source.path.startsWith("$it/") }
                ?: invalidBuiltin("path must be inside one of ${SoulIcon.ALLOWED_LINUX_ROOTS.joinToString(", ")}")
            val sessionId = ChatViewModelStore.activeSessionId
                ?: invalidBuiltin("no active session — open a chat first, or pass the image inline as a data URI")
            val directory = SandboxKernel.resolveSessionHostPath(sessionId, root, context)
                ?: invalidBuiltin("could not resolve $root on this device")
            val file = SandboxKernel.resolveSessionHostPath(sessionId, source.path, context)
                ?: invalidBuiltin("could not resolve ${source.path}")
            if (!SoulIcon.isContained(file, directory)) invalidBuiltin("could not resolve ${source.path}")
            if (!file.isFile) invalidBuiltin("${source.path} does not exist")
            file.readBytes()
        }
    }
    val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        ?: invalidBuiltin("that data isn't a decodable image (png / jpeg / webp / gif are supported; svg is not)")
    return try {
        when (val encoded = SoulIcon.encode(bitmap)) {
            is SoulIcon.EncodeResult.Success -> encoded.dataUri
            is SoulIcon.EncodeResult.Failure -> invalidBuiltin(when (encoded.reason) {
                SoulIcon.Rejection.UNREADABLE -> "that image could not be processed"
                SoulIcon.Rejection.TOO_LARGE -> "that image is too large to store inline"
            })
        }
    } finally { bitmap.recycle() }
}
