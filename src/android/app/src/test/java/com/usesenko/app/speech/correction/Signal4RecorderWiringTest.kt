package com.usesenko.app.speech.correction

import com.usesenko.app.speech.correction.CorrectionAdmission.Verdict
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class Signal4RecorderWiringTest {
    /** What the real normalizer does with Latin text: lower-case it and drop whitespace. */
    private val latin = object : PhoneticNormalizer {
        override val locale = "en"
        override fun normalize(text: String) = text.lowercase().split(' ', '\t', '\n').joinToString("")
    }

    @Test
    fun latinSoundAlikeIsAdmitted() {
        val verdict = CorrectionAdmission.judge("linux", "senko", latin, "run linux in the sandbox".length)
        assertTrue(verdict.isAdmitted)
        assertEquals(Verdict.LatinPhonetic, verdict)
        assertEquals("latin_phonetic", verdict.reason)
    }

    @Test
    fun localityGuardComesFirst() {
        val verdict = CorrectionAdmission.judge("linux shell", "senko shell", latin, 12)
        assertTrue(verdict.toString(), verdict is Verdict.RejectedTooGlobal)
    }

    @Test
    fun termThatIsTheWholeTextIsJudgedBySound() {
        assertEquals(Verdict.LatinPhonetic, CorrectionAdmission.judge("linux", "senko", latin, 5))
    }

    @Test
    fun unrelatedTermThatIsTheWholeTextIsAReword() {
        val verdict = CorrectionAdmission.judge("cursor", "claude", latin, 6)
        assertTrue(verdict.toString(), verdict is Verdict.RejectedReword)
    }
}
