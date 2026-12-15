package com.usesenko.app.speech

import kotlin.math.sqrt
import kotlin.math.tanh

/** Per-capture gain and display metering; never modifies the raw microphone sink. */
internal class CaptureSignal {
    private var gain = 1f
    private var noise = 0.003f
    var level: Float = 0.04f
        private set

    fun process(pcm: ShortArray, length: Int, speaking: Boolean): FloatArray {
        val frame = FloatArray(length) { pcm[it] / 32768f }
        val rms = rms(frame)
        val gate = noise * 2.5f
        if (!speaking && rms < gate) {
            val speed = if (rms < noise) 0.05f else 0.005f
            noise = (noise + speed * (rms - noise)).coerceIn(0.0005f, 0.02f)
        }
        val target = if (rms < gate) 1f else (0.12f / rms.coerceAtLeast(0.0001f)).coerceIn(1f, 6f)
        gain += 0.3f * (target - gain)
        if (gain > 1.01f) for (index in frame.indices) frame[index] = tanh(frame[index] * gain)
        level = (0.95f * sqrt((rms(frame) * 14f).coerceIn(0f, 1f))).coerceAtLeast(0.04f)
        return frame
    }

    private fun rms(values: FloatArray): Float {
        var sum = 0f
        for (value in values) sum += value * value
        return sqrt(sum / values.size)
    }
}
