package com.usesenko.app.speech

import kotlin.math.PI
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Test

class VoiceDeliveryTest {
    @Test fun pitchVolumeSilenceAndImpulses() {
        for (rate in listOf(16000, 48000)) {
            var pose = VoicePose.STEADY
            val detector = VoiceDelivery { pose = it }
            fun play(frames: Int, amplitude: Double, frequency: Double = 180.0) {
                val data = ByteArray(frames * rate / 10)
                for (i in 0 until data.size / 2) {
                    val sample = (32767 * amplitude * sin(2 * PI * frequency * i / rate)).toInt()
                    data[2 * i] = sample.toByte()
                    data[2 * i + 1] = (sample shr 8).toByte()
                }
                var cursor = 0
                while (cursor < data.size) {
                    val end = minOf(data.size, cursor + 1024)
                    detector.samples(data.copyOfRange(cursor, end), end - cursor, rate)
                    cursor = end
                }
            }
            play(20, .1)
            play(2, .5)
            assertEquals(VoicePose.STEADY, pose)
            play(15, .02)
            assertEquals(VoicePose.SOFT, pose)
            play(15, .1, 245.0)
            assertEquals(VoicePose.LIVELY, pose)
            play(15, .1)
            assertEquals(VoicePose.STEADY, pose)
            play(15, .3)
            assertEquals(VoicePose.LIVELY, pose)
            play(24, 0.0)
            assertEquals(VoicePose.STEADY, pose)
        }
    }

    @Test fun platformMeterUsesRelativeVolumeWhenAudioIsUnavailable() {
        var pose = VoicePose.STEADY
        val detector = VoiceDelivery { pose = it }
        var time = 0L
        fun play(db: Float) = repeat(16) {
            detector.meter(db, time)
            time += 55
        }
        play(5f)
        assertEquals(VoicePose.STEADY, pose)
        play(1f)
        assertEquals(VoicePose.SOFT, pose)
        play(10f)
        assertEquals(VoicePose.LIVELY, pose)
    }
}
