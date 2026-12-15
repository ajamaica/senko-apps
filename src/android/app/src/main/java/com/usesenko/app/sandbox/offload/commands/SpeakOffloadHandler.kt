package com.usesenko.app.sandbox.offload

import android.content.Context
import android.speech.tts.TextToSpeech
import android.speech.tts.Voice
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.speech.TextToSpeechManager
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

class SpeakOffloadHandler(private val context: Context) : NativeOffloadHandler {
    private val speaker = TextToSpeechManager().also { it.init(context) }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1))
        fun result(code: Int, body: String) = NativeOffloadResult(code, OffloadOutput.formatBody(body.removeSuffix("\n"), args) + "\n")
        fun json(code: Int, body: JSONObject) = result(code, body.toString() + "\n")
        if (args.hasFlag("help", "h")) return result(0, CommandHelp.speak)
        val verb = args.positional.firstOrNull() ?: return result(2, "android-speak: missing command\n" + CommandHelp.speak)
        return try {
            when (verb) {
                "stop" -> { speaker.stop(); json(0, JSONObject().put("status", "stopped")) }
                "voices" -> {
                    if (!ready()) return json(1, JSONObject().put("voices", JSONArray()).put("count", 0).put("error", "tts_unavailable"))
                    val engine = TextToSpeech(context, null)
                    val rows = JSONArray()
                    try {
                        Thread.sleep(200)
                        val language = args.get("language")
                        engine.voices.orEmpty().forEach { voice ->
                            val tag = voice.locale.toLanguageTag()
                            if (language.isNullOrEmpty() || tag.startsWith(language)) {
                                val quality = when (voice.quality) {
                                    Voice.QUALITY_VERY_HIGH, Voice.QUALITY_HIGH -> "premium"
                                    Voice.QUALITY_NORMAL -> "enhanced"
                                    else -> "default"
                                }
                                rows.put(JSONObject().put("id", voice.name).put("name", voice.name).put("language", tag)
                                    .put("gender", "unspecified").put("quality", quality))
                            }
                        }
                    } finally { engine.shutdown() }
                    json(0, JSONObject().put("voices", rows).put("count", rows.length()))
                }
                else -> {
                    val words = if (verb == "speak") args.positional.drop(1) else args.positional
                    val text = (args.get("text") ?: words.joinToString(" ")).trim()
                    if (text.isEmpty()) return result(2, "android-speak: missing <text>\n" + CommandHelp.speak)
                    if (!ready()) return json(1, JSONObject().put("error", "tts_unavailable")
                        .put("message", CommandHelp.ttsUnavailable).put("available_engines", installedEngines()))
                    val language = args.get("voice")
                    if (!language.isNullOrEmpty()) speaker.setLanguage(Locale.forLanguageTag(language))
                    args.get("rate")?.toFloatOrNull()?.let { speaker.speechRate = it }
                    args.get("pitch")?.toFloatOrNull()?.let { speaker.speechPitch = it }
                    args.get("volume")?.toFloatOrNull()?.let { speaker.speechVolume = it }
                    speaker.speak(text)
                    json(0, JSONObject().put("status", "speaking").put("text", text).put("characters", text.length)
                        .put("voice", language ?: "auto").put("rate", speaker.speechRate.toDouble()).put("pitch", speaker.speechPitch.toDouble()))
                }
            }
        } catch (error: Exception) {
            json(1, JSONObject().put("error", "internal").put("message", error.message ?: ""))
        }
    }

    private fun ready(): Boolean {
        val deadline = System.currentTimeMillis() + 2000
        while (!speaker.isInitialized && System.currentTimeMillis() < deadline) Thread.sleep(50)
        return speaker.isInitialized
    }

    private fun installedEngines(): JSONArray = try {
        val engine = TextToSpeech(context, null)
        try { JSONArray(engine.engines.map { it.name }) } finally { engine.shutdown() }
    } catch (_: Exception) { JSONArray() }
}
