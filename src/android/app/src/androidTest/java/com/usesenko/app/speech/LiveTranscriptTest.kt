package com.usesenko.app.speech

import android.os.Bundle
import android.speech.RecognitionListener
import android.speech.SpeechRecognizer
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test

class LiveTranscriptTest {
    @Test fun hypothesesDoNotCommitAndLatePartialsCannotReviveFinishedCapture() {
        check(android.os.Build.FINGERPRINT.contains("generic") || android.os.Build.MODEL.contains("sdk"))
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        instrumentation.runOnMainSync {
            val engine = SystemSpeechRecognitionEngine(instrumentation.targetContext)
            val partials = mutableListOf<String>()
            val finals = mutableListOf<String>()
            val listener = object : SpeechRecognitionEngine.Listener {
                override fun onPartial(text: String) { partials += text }
                override fun onFinal(text: String) { finals += text }
                override fun onError(error: RecognitionError, message: String?) { fail("Unexpected recognition error: $error") }
            }
            // Inject platform callbacks without opening a microphone or relying
            // on a vendor speech service in the disposable emulator.
            engine.javaClass.getDeclaredField("listener").apply { isAccessible = true }.set(engine, listener)
            val callbacks = engine.javaClass.getDeclaredField("callbacks").apply { isAccessible = true }.get(engine) as RecognitionListener
            fun result(text: String) = Bundle().apply { putStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION, arrayListOf(text)) }
            callbacks.onPartialResults(result("Set a"))
            callbacks.onPartialResults(result("Set a reminder"))
            assertEquals(listOf("Set a", "Set a reminder"), partials)
            assertTrue(finals.isEmpty())
            callbacks.onResults(result("Set a reminder tomorrow"))
            assertEquals(listOf("Set a reminder tomorrow"), finals)
            callbacks.onPartialResults(result("Late words"))
            callbacks.onResults(result("Duplicate final"))
            assertEquals(2, partials.size)
            assertEquals(1, finals.size)
        }
    }
}
