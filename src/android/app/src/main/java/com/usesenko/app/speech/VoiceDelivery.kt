package com.usesenko.app.speech

import kotlin.math.log10
import kotlin.math.log2

enum class VoicePose { STEADY, SOFT, LIVELY }

/** A short, local measurement of delivery for the listening illustration only. */
class VoiceDelivery(private val changed: (VoicePose) -> Unit) {
    private var pose = VoicePose.STEADY
    private var candidate = pose
    private var consecutive = 0
    private var quiet = 0
    private val levels = mutableListOf<Double>()
    private val pitches = mutableListOf<Double>()
    private var baseline: Pair<Double, Double>? = null
    // At 8 kHz this holds 50 ms. Both capture paths supply mono PCM16.
    private val window = DoubleArray(400)
    private var count = 0
    private var offset = 0
    private var hasSamples = false
    private var lastMeterTime = -1L

    @Synchronized
    fun samples(buffer: ByteArray, length: Int, rate: Int) {
        if ((rate != 16000 && rate != 48000) || length !in 1..buffer.size) return
        if (!hasSamples) {
            hasSamples = true
            levels.clear()
            pitches.clear()
            baseline = null
            consecutive = 0
        }
        val step = rate / 8000 * 2
        while (offset + 1 < length) {
            val sample = (buffer[offset].toInt() and 255) or (buffer[offset + 1].toInt() shl 8)
            window[count++] = sample / 32768.0
            offset += step
            if (count == window.size) {
                measure()
                count = 0
            }
        }
        offset -= length - length % 2
    }

    // Platform recognizers that own the microphone sometimes report only RMS.
    @Synchronized
    fun meter(db: Float, now: Long) {
        if (hasSamples || !db.isFinite() || (lastMeterTime >= 0 && now - lastMeterTime < 40)) return
        lastMeterTime = now
        if (db <= 0) silence() else observe(db.toDouble(), null)
    }

    private fun measure() {
        val power = window.sumOf { it * it } / window.size
        if (power < 0.0000004) return silence()
        // Normalized autocorrelation for the first strong peak between 72 and 440 Hz.
        val last = 8000 / 72
        var previous = 0.0
        var best = 0.58
        var period = 0
        var rising = false
        for (lag in 8000 / 440..last) {
            var pair = 0.0
            var energy = 0.0
            for (i in 0 until window.size - last) {
                val a = window[i]
                val b = window[i + lag]
                pair += a * b
                energy += a * a + b * b
            }
            val match = 2 * pair / (energy + 1e-12)
            if (rising && previous > match && previous > best) {
                best = previous
                period = lag - 1
                if (best > 0.83) break
            }
            rising = match > previous
            previous = match
        }
        if (period == 0) silence() else observe(10 * log10(power), 8000.0 / period)
    }

    private fun silence() {
        if (++quiet >= 6) {
            consecutive = 0
            if (baseline != null) { levels.clear(); pitches.clear() }
        }
        if (quiet >= 20) show(VoicePose.STEADY)
    }

    private fun show(next: VoicePose) {
        if (next == pose) return
        pose = next
        changed(next)
    }

    private fun observe(db: Double, pitch: Double?) {
        quiet = 0
        levels.add(db)
        pitches.add(pitch ?: 1.0)
        val base = baseline
        if (base == null) {
            val size = if (pitch == null) 8 else 16
            if (levels.size >= size) {
                baseline = levels.sorted()[size / 2] to pitches.sorted()[size / 2]
                levels.clear()
                pitches.clear()
            }
            return
        }
        if (levels.size > 7) { levels.removeAt(0); pitches.removeAt(0) }
        if (levels.size < 4) return
        val volume = levels.sorted()[levels.size / 2] - base.first
        val rise = 12 * log2(pitches.sorted()[pitches.size / 2] / base.second)
        val threshold = if (pitch == null) 2.5 else 5.0
        val next = when {
            volume < -(if (pose == VoicePose.SOFT) threshold * .6 else threshold) -> VoicePose.SOFT
            volume > (if (pose == VoicePose.LIVELY) threshold * .6 else threshold) ||
                (volume >= -2 && rise > 4 && rise < 10) -> VoicePose.LIVELY
            else -> VoicePose.STEADY
        }
        if (next != candidate) { candidate = next; consecutive = 0 }
        if (++consecutive >= 6) show(next)
    }
}
