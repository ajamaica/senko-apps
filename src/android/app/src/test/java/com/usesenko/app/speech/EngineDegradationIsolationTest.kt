package com.usesenko.app.speech

import android.content.ContextWrapper
import org.junit.Assert.assertFalse
import org.junit.Test

/**
 * The real engines' degradation switch. On the JVM neither engine can find a recognizer
 * (no system recognition service, no app with a configured provider), so these checks cover
 * an engine that is not installed: clearing degradation must never override that probe.
 */
class EngineDegradationIsolationTest {
    private val context = object : ContextWrapper(null) {
        override fun getApplicationContext() = this
    }

    private fun engines(): List<SpeechRecognitionEngine> =
        listOf(SystemSpeechRecognitionEngine(context), ProviderSpeechRecognitionEngine(context))

    @Test
    fun missingEngineStaysUnavailableAfterDegradeAndClear() {
        engines().forEach { engine ->
            assertFalse(engine.id, engine.isAvailable)
            engine.markDegraded()
            assertFalse(engine.id, engine.isAvailable)
            engine.clearDegraded()
            assertFalse(engine.id, engine.isAvailable)
        }
    }
}
