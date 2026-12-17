package com.usesenko.app.speech

import android.content.Context
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.ProcessLifecycleOwner
import com.usesenko.app.R
import com.usesenko.app.i18n.LocaleWrap
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.util.Locale

/** Coordinates recognition engines and exposes the current capture to the UI. */
object SpeechRecognitionManager {
    var conversationalCapture = false
    private val currentState = MutableStateFlow(RecognitionState.IDLE)
    private val text = MutableStateFlow("")
    private val language = MutableStateFlow(Locale.getDefault())
    private val selection = MutableStateFlow("system")
    private val error = MutableStateFlow<RecognitionError?>(null)
    private val availability = MutableStateFlow(false)
    private val languages = MutableStateFlow<List<Locale>>(emptyList())
    const val WAVEFORM_SIZE = 40
    private val waveform = MutableStateFlow(List(WAVEFORM_SIZE) { 0f })
    val state: StateFlow<RecognitionState> = currentState.asStateFlow()
    val recognizedText: StateFlow<String> = text.asStateFlow()
    val locale: StateFlow<Locale> = language.asStateFlow()
    val selectedEngineId: StateFlow<String> = selection.asStateFlow()
    val lastError: StateFlow<RecognitionError?> = error.asStateFlow()
    val isAvailable: StateFlow<Boolean> = availability.asStateFlow()
    val supportedLocales: StateFlow<List<Locale>> = languages.asStateFlow()
    val audioLevels: StateFlow<List<Float>> = waveform.asStateFlow()
    private var app: Context? = null
    private lateinit var prefs: SharedPreferences
    private var engines: List<SpeechRecognitionEngine> = emptyList()
    private class Capture(val engine: SpeechRecognitionEngine)
    private var capture: Capture? = null

    val hasMicrophoneHardware: Boolean
        get() = app?.packageManager?.hasSystemFeature(PackageManager.FEATURE_MICROPHONE) ?: true

    internal fun pushLevel(rawDb: Float) {
        waveform.value = waveform.value.drop(1) + (rawDb / 12f).coerceIn(0f, 1f)
    }

    fun init(context: Context) {
        if (app != null) return
        app = context.applicationContext
        prefs = context.getSharedPreferences("speech_recognition", Context.MODE_PRIVATE)
        selection.value = prefs.getString("engineId", "system") ?: "system"
        language.value = Locale.forLanguageTag(prefs.getString("locale", Locale.getDefault().toLanguageTag()) ?: Locale.getDefault().toLanguageTag())
        engines = listOf(SystemSpeechRecognitionEngine(app!!), ProviderSpeechRecognitionEngine(app!!))
        refreshSupportedLocales()
        refreshAvailability()
        Handler(Looper.getMainLooper()).post {
            ProcessLifecycleOwner.get().lifecycle.addObserver(LifecycleEventObserver { _, event ->
                when (event) {
                    Lifecycle.Event.ON_START -> backgrounded(false)
                    Lifecycle.Event.ON_STOP -> backgrounded(true)
                    else -> Unit
                }
            })
        }
    }

    private fun backgrounded(value: Boolean) {
        engines.forEach {
            when (it) {
                is SystemSpeechRecognitionEngine -> it.setBackgrounded(value)
                is ProviderSpeechRecognitionEngine -> it.setBackgrounded(value)
            }
        }
    }

    private fun preferred(): SpeechRecognitionEngine? =
        engines.firstOrNull { it.id == selection.value && it.isAvailable } ?: engines.firstOrNull { it.isAvailable }

    fun refreshSupportedLocales() {
        when (val engine = preferred()) {
            is SystemSpeechRecognitionEngine -> engine.fetchSupportedLocales { result ->
                languages.value = result
                if (result.isNotEmpty() && language.value !in result) {
                    language.value = result.firstOrNull { it.language == Locale.getDefault().language } ?: result.first()
                }
            }
            null -> Unit
            else -> languages.value = engine.supportedLocales
        }
    }

    fun selectEngine(id: String) {
        if (selection.value == id) return
        selection.value = id
        prefs.edit().putString("engineId", id).apply()
        engines.firstOrNull { it.id == id }?.clearDegraded()
        refreshAvailability()
    }

    fun clearDegradationAndRefresh() {
        engines.forEach { it.clearDegraded() }
        refreshAvailability()
    }

    fun selectLocale(locale: Locale) {
        if (language.value == locale) return
        language.value = locale
        prefs.edit().putString("locale", locale.toLanguageTag()).apply()
    }

    fun availableEngines(): List<SpeechRecognitionEngine> = engines

    fun refreshAvailability() {
        availability.value = engines.any { it.isAvailable }
    }

    @Synchronized
    fun startRecording(
        onPartialOrFinal: (String, Boolean) -> Unit,
        onError: (RecognitionError, String?) -> Unit,
        onPose: ((VoicePose) -> Unit)? = null,
    ) {
        if (currentState.value != RecognitionState.IDLE) return
        val engine = preferred()?.takeIf { it.isAvailable } ?: engines.firstOrNull { it.isAvailable }
        if (engine == null) {
            error.value = RecognitionError.OEM_NO_SERVICE
            onError(RecognitionError.OEM_NO_SERVICE, app?.let { LocaleWrap.wrap(it).getString(R.string.speech_error_no_engine) } ?: "No recognition engine available")
            return
        }
        val session = Capture(engine)
        capture = session
        text.value = ""
        error.value = null
        waveform.value = List(WAVEFORM_SIZE) { 0f }
        VoiceOutputState.suspendAllForCapture()
        currentState.value = RecognitionState.STARTING
        val listener = object : SpeechRecognitionEngine.Listener {
            override val delivery = onPose?.let { VoiceDelivery(it) }
            private fun accept(terminal: Boolean = false, action: () -> Unit) {
                synchronized(this@SpeechRecognitionManager) {
                    if (capture !== session) return
                    if (terminal) capture = null
                    action()
                }
            }
            override fun onReadyForSpeech() = accept { currentState.value = RecognitionState.RECORDING }
            override fun onRmsDb(rms: Float) = accept {
                pushLevel(rms)
                delivery?.meter(rms, android.os.SystemClock.elapsedRealtime())
            }
            override fun onPartial(text: String) = accept {
                this@SpeechRecognitionManager.text.value = text
                onPartialOrFinal(text, false)
            }
            override fun onFinal(text: String) = accept(terminal = true) {
                this@SpeechRecognitionManager.text.value = text
                finishCapture()
                onPartialOrFinal(text, true)
            }
            override fun onError(error: RecognitionError, message: String?) = accept(terminal = true) {
                this@SpeechRecognitionManager.error.value = error
                finishCapture()
                onError(error, message)
            }
        }
        try { engine.start(language.value, listener) }
        catch (failure: Exception) { listener.onError(RecognitionError.UNKNOWN, failure.message) }
    }

    private fun finishCapture() {
        val wasActive = currentState.value != RecognitionState.IDLE
        currentState.value = RecognitionState.IDLE
        if (wasActive) VoiceOutputState.resumeAllAfterCapture()
    }

    @Synchronized
    fun stopRecording() {
        if (currentState.value != RecognitionState.STARTING && currentState.value != RecognitionState.RECORDING) return
        currentState.value = RecognitionState.FINISHING
        capture?.engine?.stop()
    }

    @Synchronized
    fun cancelRecording() {
        val engine = capture?.engine ?: preferred()
        // Retire before calling the backend: cancellation may synchronously deliver callbacks.
        capture = null
        try { engine?.cancel() }
        finally {
            finishCapture()
            text.value = ""
        }
    }
}
