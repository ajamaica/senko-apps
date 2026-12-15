package com.usesenko.app.sandbox.offload

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.AndroidPermissionResult
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import com.usesenko.app.sandbox.RustRuntimeJob
import java.io.File
import java.util.Locale
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject

internal data class SpeechCommandReply(val code: Int, val body: String) {
    companion object {
        fun error(kind: String, message: String, code: Int = 1) =
            SpeechCommandReply(code, JSONObject().put("error", kind).put("message", message).toString())
    }
}

/** Native command adapter; each invocation owns its asynchronous recognition work. */
class SpeechOffloadHandler(context: Context, private val job: RustRuntimeJob? = null) : NativeOffloadHandler {
    private val application = context.applicationContext

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val options = OffloadArgs(request.argv.drop(1), OffloadOutput.OUTPUT_FLAGS)
        // Help that was asked for is not an error, with or without a command word.
        if (options.hasFlag("help", "h")) return NativeOffloadResult(0, speechCommandHelp)
        val command = options.positional.firstOrNull() ?: return NativeOffloadResult(2, speechCommandHelp)
        val reply = try {
            when (command) {
                "status" -> SpeechCommandReply(0, JSONObject().put("available", available())
                    .put("has_record_audio_permission", microphoneGranted()).toString(2))
                "languages" -> languages(options.get("language"))
                "transcribe", "listen" -> transcribe(options)
                else -> return NativeOffloadResult(2, "android-speech: unknown subcommand '$command'\n$speechCommandHelp")
            }
        } catch (interrupted: InterruptedException) {
            Thread.currentThread().interrupt()
            SpeechCommandReply.error("internal", interrupted.message ?: "unknown")
        } catch (error: Throwable) {
            SpeechCommandReply.error("internal", error.message ?: "unknown")
        }
        return NativeOffloadResult(reply.code, OffloadOutput.formatBody(reply.body, options) + "\n")
    }

    private fun available() = runCatching { SpeechRecognizer.isRecognitionAvailable(application) }.getOrDefault(false)
    private fun microphoneGranted() = ContextCompat.checkSelfPermission(application, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun languages(prefix: String?): SpeechCommandReply {
        val found = AtomicReference<List<String>>(emptyList())
        val arrived = CountDownLatch(1)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                found.set(getResultExtras(false)?.getStringArrayList(RecognizerIntent.EXTRA_SUPPORTED_LANGUAGES)?.toList().orEmpty())
                arrived.countDown()
            }
        }
        try {
            application.sendOrderedBroadcast(Intent(RecognizerIntent.ACTION_GET_LANGUAGE_DETAILS), null,
                receiver, Handler(Looper.getMainLooper()), 0, null, null)
            arrived.await(3, TimeUnit.SECONDS)
        } catch (interrupted: InterruptedException) {
            throw interrupted
        } catch (_: Throwable) {
            // A device may have recognition without a language-details receiver.
        }
        val values = JSONArray()
        for (identifier in found.get().sorted().filter { prefix == null || it.startsWith(prefix) }) {
            val label = Locale.forLanguageTag(identifier.replace('_', '-')).getDisplayName(Locale.getDefault()).ifBlank { identifier }
            values.put(JSONObject().put("locale", identifier).put("display_name", label))
        }
        return SpeechCommandReply(0, JSONObject().put("locales", values).put("count", values.length()).toString())
    }

    private fun transcribe(options: OffloadArgs): SpeechCommandReply {
        if (!available()) return SpeechCommandReply.error("recognizer_unavailable",
            "No speech recognition service is registered on this device. This is common on devices without Google Mobile Services (Huawei HMS-only, some stripped China ROMs). Ask the user to install a speech recognition engine (e.g. Google, or an OEM-provided alternative).")
        val source = options.get("source")?.trim().orEmpty().ifEmpty { "mic" }
        if (!source.equals("mic", ignoreCase = true)) {
            val file = job?.file(source, false) ?: File(source)
            val exists = file.exists()
            val message = "Audio-file transcription is not yet supported on Android. Only microphone source works today. The given path was ${if (exists) "found" else "not found"} on the host. Use `android-speech transcribe --source mic` or omit --source."
            return SpeechCommandReply(2, JSONObject().put("error", "not_supported").put("message", message)
                .put("requested_path", source).put("resolved_host_path", file.absolutePath).put("file_exists", exists).toString())
        }
        job?.checkActive()
        if (!microphoneGranted()) {
            permission()?.let { return it }
            job?.checkActive()
        }
        return SystemDictation(application, options.get("language"), options.getInt("max") ?: 3,
            options.getInt("duration") ?: 30).execute()
    }

    private fun permission(): SpeechCommandReply? = runBlocking {
        var decision = OffloadPermissionManager.requestAndroidPermission(listOf(Manifest.permission.RECORD_AUDIO))
        if (decision == AndroidPermissionResult.DENIED && OffloadPermissionManager.pollForPermissionGrant(::microphoneGranted))
            decision = AndroidPermissionResult.GRANTED
        if (decision == AndroidPermissionResult.DENIED) {
            val localized = LocaleWrap.wrap(application)
            decision = OffloadPermissionManager.requestSettingsGate(OffloadPermissionManager.SettingsGateRequest(
                id = UUID.randomUUID().toString(), title = localized.getString(R.string.mic_permission_title),
                message = localized.getString(R.string.offload_gate_microphone_message),
                settingsAction = "android.settings.APPLICATION_DETAILS_SETTINGS", requiresPackageUri = true,
                positiveLabel = localized.getString(R.string.mic_permission_open_settings),
            ), ::microphoneGranted)
        }
        when (decision) {
            AndroidPermissionResult.GRANTED -> null
            AndroidPermissionResult.DENIED -> SpeechCommandReply.error("permission_denied", "The user declined the microphone permission.", 77)
            AndroidPermissionResult.TIMEOUT -> SpeechCommandReply.error("timeout", "Timed out waiting for the user to grant the microphone permission.", 77)
        }
    }
}
