package com.usesenko.app.speech

import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.withTimeoutOrNull
import java.util.Locale
import java.util.UUID

/** Owns a system speech engine, its streamed text, and pause/resume playback state. */
class TextToSpeechManager : TextToSpeech.OnInitListener {
    companion object { const val INIT_TIMEOUT_MS = 4_000L }

    @Volatile private var engine: TextToSpeech? = null
    private val handler = Handler(Looper.getMainLooper())
    @Volatile private var readiness = CompletableDeferred<Boolean>()
    @Volatile private var closed = false
    @Volatile private var generation = 0L
    private val speaking = MutableStateFlow(false)
    val isSpeaking: StateFlow<Boolean> = speaking.asStateFlow()
    @Volatile var isInitialized = false
        private set
    @Volatile var initFailed = false
        private set
    var speechRate = 1f
        set(value) { field = value.coerceIn(0.1f, 3f); engine?.setSpeechRate(field) }
    var speechPitch = 1f
        set(value) { field = value.coerceIn(0.5f, 2f); engine?.setPitch(field) }
    var speechVolume = 1f
        set(value) { field = value.coerceIn(0f, 1f) }
    var preferredVoiceName: String? = null

    private val fragment = StringBuilder()
    private val waiting = mutableListOf<String>()
    private val submitted = mutableListOf<String>()
    private var completed = 0
    private var paused = false

    @Synchronized fun init(context: Context) {
        val constructionLock = Any()
        val next = generation + 1
        var constructing = true
        var synchronousStatus: Int? = null
        val replacement = TextToSpeech(context.applicationContext) { status ->
            val dispatch = synchronized(constructionLock) {
                if (constructing) { synchronousStatus = status; false } else true
            }
            if (dispatch) acceptInitialization(status, next)
        }
        engine = replacement
        generation = next
        if (closed) readiness = CompletableDeferred()
        closed = false
        val pending = synchronized(constructionLock) { constructing = false; synchronousStatus }
        pending?.let { acceptInitialization(it, next) }
    }

    @Synchronized private fun acceptInitialization(status: Int, expectedGeneration: Long) {
        if (generation == expectedGeneration) onInit(status)
    }

    @Synchronized override fun onInit(status: Int) {
        if (closed) return
        val activeGeneration = generation
        if (status != TextToSpeech.SUCCESS) {
            initFailed = true
            waiting.clear()
            speaking.value = false
            readiness.complete(false)
            return
        }
        isInitialized = true
        engine?.apply {
            setSpeechRate(speechRate)
            setPitch(speechPitch)
            setLanguage(Locale.US)
            setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(utteranceId: String?) { if (!closed && generation == activeGeneration) speaking.value = true }
                override fun onError(utteranceId: String?) { if (!closed && generation == activeGeneration) speaking.value = false }
                override fun onDone(utteranceId: String?) {
                    handler.post {
                        if (closed || generation != activeGeneration) return@post
                        completed++
                        if (completed >= submitted.size) speaking.value = false
                    }
                }
            })
        }
        readiness.complete(true)
        if (waiting.isNotEmpty()) {
            val queued = waiting.toList()
            waiting.clear()
            handler.post { if (!closed && generation == activeGeneration) queued.forEach(::speakQueued) }
        }
    }

    suspend fun awaitReady(timeoutMs: Long = INIT_TIMEOUT_MS): Boolean =
        if (closed) false else if (isInitialized) true else withTimeoutOrNull(timeoutMs) { readiness.await() } ?: false

    fun speak(text: String, language: Locale? = null) {
        if (text.isBlank()) return
        fragment.clear(); waiting.clear()
        if (isInitialized) { submitted.clear(); completed = 0; paused = false }
        submit(text, TextToSpeech.QUEUE_FLUSH, language)
    }

    fun speakQueued(text: String) {
        if (text.isNotBlank()) submit(text, TextToSpeech.QUEUE_ADD, null)
    }

    fun appendText(chunk: String) {
        fragment.append(chunk)
        SpeechSentenceSplitter.extractCompleteSentences(fragment).forEach(::speakQueued)
    }

    fun flush() {
        SpeechSentenceSplitter.extractCompleteSentences(fragment, streaming = false).forEach(::speakQueued)
        val tail = fragment.toString().trim()
        fragment.clear()
        if (tail.isNotEmpty()) speakQueued(tail)
    }

    private fun submit(text: String, queue: Int, language: Locale?) {
        if (!isInitialized) {
            waiting.add(text)
            speaking.value = true
            return
        }
        val active = engine ?: return
        if (!selectVoice(active, language, text)) return
        val result = active.speak(text, queue, Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, speechVolume) }, UUID.randomUUID().toString())
        if (result == TextToSpeech.SUCCESS) {
            submitted.add(text)
            speaking.value = true
        } else speaking.value = false
    }

    private fun selectVoice(active: TextToSpeech, language: Locale?, text: String): Boolean {
        if (language == null && preferredVoiceName != null) {
            val voice = active.voices?.firstOrNull { it.name == preferredVoiceName }
            if (voice != null) { active.setVoice(voice); return true }
        }
        val result = active.setLanguage(language ?: if (text.any { it in '\u3400'..'\u4dbf' || it in '\u4e00'..'\u9fff' }) Locale.SIMPLIFIED_CHINESE else Locale.US)
        return language == null || (result != TextToSpeech.LANG_MISSING_DATA && result != TextToSpeech.LANG_NOT_SUPPORTED)
    }

    fun setLanguage(locale: Locale) { engine?.setLanguage(locale) }

    fun togglePause() {
        if (!paused) {
            engine?.stop()
            paused = true
            speaking.value = false
        } else {
            paused = false
            val remaining = submitted.drop(completed)
            submitted.clear(); completed = 0
            remaining.forEachIndexed { index, text -> submit(text, if (index == 0) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD, null) }
        }
    }

    fun stop() {
        engine?.stop()
        fragment.clear(); waiting.clear(); submitted.clear(); completed = 0; paused = false
        speaking.value = false
    }

    @Synchronized fun shutdown() {
        stop()
        engine?.shutdown()
        engine = null
        isInitialized = false
        closed = true
        generation++
    }
}
