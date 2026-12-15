package com.usesenko.app.speech

import android.content.Context
import android.content.SharedPreferences
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** Shared output preferences and the ordered collection of live read-aloud players. */
object VoiceOutputState {
    val SPEED_STEPS = floatArrayOf(1f, 1.25f, 1.5f, 2f)
    private val enabled = MutableStateFlow(false)
    private val muted = MutableStateFlow(false)
    private val rate = MutableStateFlow(1f)
    private val position = MutableStateFlow<Pair<Float, Float>?>(null)
    private val voiceName = MutableStateFlow<String?>(null)
    private val voiceLabel = MutableStateFlow<String?>(null)
    val isEnabled: StateFlow<Boolean> = enabled.asStateFlow()
    val isMuted: StateFlow<Boolean> = muted.asStateFlow()
    val speed: StateFlow<Float> = rate.asStateFlow()
    val dragOffsetDp: StateFlow<Pair<Float, Float>?> = position.asStateFlow()
    val systemVoiceName: StateFlow<String?> = voiceName.asStateFlow()
    val systemVoiceLabel: StateFlow<String?> = voiceLabel.asStateFlow()
    val isSpeaking = MutableStateFlow(false)
    val isSynthesizing = MutableStateFlow(false)
    val activeModelLabel = MutableStateFlow<String?>(null)
    private var preferences: SharedPreferences? = null
    private val players = mutableListOf<ReadAloudPlayer>()

    val activePlayer: ReadAloudPlayer? get() = synchronized(players) { players.lastOrNull() }
    val canPlay: Boolean get() = enabled.value && !muted.value

    fun registerPlayer(player: ReadAloudPlayer) {
        synchronized(players) { players.remove(player); players.add(player) }
    }

    fun unregisterPlayer(player: ReadAloudPlayer): Boolean = synchronized(players) { players.remove(player) }
    fun isActivePlayer(player: ReadAloudPlayer): Boolean = activePlayer === player

    fun suspendAllForCapture() {
        val current = synchronized(players) { players.toList() }
        current.forEach { runCatching { it.suspendForCapture() } }
    }

    fun resumeAllAfterCapture() {
        val current = synchronized(players) { players.toList() }
        current.forEach { runCatching { it.resumeAfterCapture() } }
    }

    @Synchronized fun init(context: Context) {
        if (preferences != null) return
        val stored = context.applicationContext.getSharedPreferences("voice_prefs", Context.MODE_PRIVATE)
        preferences = stored
        enabled.value = stored.getBoolean("readReplies", false)
        muted.value = stored.getBoolean("readReplies.muted", false)
        rate.value = stored.getFloat("readReplies.speed", 1f)
        voiceName.value = stored.getString("readReplies.systemVoice", null)
        voiceLabel.value = stored.getString("readReplies.systemVoiceLabel", null)
        position.value = if (stored.contains("readReplies.capsuleDragXDp") && stored.contains("readReplies.capsuleDragYDp")) {
            stored.getFloat("readReplies.capsuleDragXDp", 0f) to stored.getFloat("readReplies.capsuleDragYDp", 0f)
        } else null
    }

    fun setSystemVoice(name: String?, label: String?) {
        voiceName.value = name
        voiceLabel.value = label
        preferences?.edit()?.putString("readReplies.systemVoice", name)
            ?.putString("readReplies.systemVoiceLabel", label)?.apply()
    }

    fun setCapsuleDragOffsetDp(xDp: Float, yDp: Float) {
        position.value = xDp to yDp
        preferences?.edit()?.putFloat("readReplies.capsuleDragXDp", xDp)
            ?.putFloat("readReplies.capsuleDragYDp", yDp)?.apply()
    }

    fun setEnabled(value: Boolean) {
        if (enabled.value == value) return
        enabled.value = value
        preferences?.edit()?.putBoolean("readReplies", value)?.apply()
        if (!value) {
            activePlayer?.stop()
            setMuted(false)
        }
    }

    fun setMuted(value: Boolean) {
        if (muted.value == value) return
        muted.value = value
        preferences?.edit()?.putBoolean("readReplies.muted", value)?.apply()
        if (value) activePlayer?.stop()
    }

    fun setSpeed(value: Float) {
        if (rate.value == value) return
        rate.value = value
        preferences?.edit()?.putFloat("readReplies.speed", value)?.apply()
    }

    fun nextSpeed() {
        val current = SPEED_STEPS.indexOfFirst { kotlin.math.abs(it - rate.value) < 0.001f }
        setSpeed(SPEED_STEPS[(current + 1) % SPEED_STEPS.size])
    }

    fun speedLabel(s: Float = speed.value): String = s.toString().removeSuffix(".0") + "×"
}
