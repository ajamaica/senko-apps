package com.usesenko.app.speech

import java.util.Locale

/** Common callbacks and lifecycle operations for device and provider recognizers. */
interface SpeechRecognitionEngine {
    val id: String
    val displayName: String
    val isAvailable: Boolean
    val supportsPartialResults: Boolean
    val supportedLocales: List<Locale>

    fun start(locale: Locale, listener: Listener)
    fun stop()
    fun cancel()
    fun markDegraded() {}
    fun clearDegraded() {}

    interface Listener {
        val delivery: VoiceDelivery? get() = null
        fun onPartial(text: String)
        fun onFinal(text: String)
        fun onError(error: RecognitionError, message: String? = null)
        fun onRmsDb(rms: Float) {}
        fun onReadyForSpeech() {}
    }
}

enum class RecognitionError {
    NO_MATCH,
    TRANSCRIPTION_FAILED,
    NETWORK,
    PERMISSION_DENIED,
    OEM_NO_SERVICE,
    RECOGNIZER_BUSY,
    LANGUAGE_UNSUPPORTED,
    AUDIO_ERROR,
    UNKNOWN,
}

enum class RecognitionState { IDLE, STARTING, RECORDING, FINISHING }
