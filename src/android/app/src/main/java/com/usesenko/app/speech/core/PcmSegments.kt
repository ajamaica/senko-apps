package com.usesenko.app.speech

import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Joins capture-format WAV payloads, retaining the first usable segment's format. */
object WavSegmentMerger {
    fun merge(segments: List<ByteArray>): ByteArray? {
        val header = VoiceActivityDetector.WAV_HEADER_BYTES
        val usable = segments.filter { it.size > header }
        if (usable.isEmpty()) return null
        if (usable.size == 1) return usable.single()
        val payloadSize = usable.sumOf { (it.size - header).toLong() }
        require(payloadSize <= Int.MAX_VALUE - header) { "Combined recording is too large" }
        val joined = ByteArray(header + payloadSize.toInt())
        usable.first().copyInto(joined, endIndex = header)
        var cursor = header
        for (segment in usable) {
            segment.copyInto(joined, cursor, header)
            cursor += segment.size - header
        }
        ByteBuffer.wrap(joined).order(ByteOrder.LITTLE_ENDIAN).apply {
            putInt(4, joined.size - 8)
            putInt(40, payloadSize.toInt())
        }
        return joined
    }

    fun totalSeconds(segments: List<ByteArray>, sampleRate: Int = VoiceActivityDetector.WAV_SAMPLE_RATE): Float =
        if (sampleRate <= 0) 0f else segments.sumOf { (it.size - VoiceActivityDetector.WAV_HEADER_BYTES).coerceAtLeast(0).toLong() }
            .toFloat() / (sampleRate * 2f)
}
