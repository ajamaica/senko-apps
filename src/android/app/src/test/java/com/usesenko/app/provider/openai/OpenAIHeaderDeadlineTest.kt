package com.usesenko.app.provider.openai

import org.junit.Assert.*
import org.junit.Test

class OpenAIHeaderDeadlineTest {
    private fun ms(value: Long) = value * 1_000_000L

    @Test fun `upload expires at its exact budget once`() {
        val deadline = OpenAIHeaderDeadline(ms(10), 120, 50)
        assertNull(deadline.poll(ms(129)))
        assertEquals(OpenAIHeaderDeadline.Phase.UPLOAD, deadline.poll(ms(130)))
        assertFalse(deadline.waiting())
        assertNull(deadline.poll(ms(500)))
        assertEquals(OpenAIHeaderDeadline.Phase.UPLOAD, deadline.timeout())
    }

    @Test fun `completed upload starts a fresh header budget`() {
        val deadline = OpenAIHeaderDeadline(ms(10), 120, 50)
        deadline.uploadFinished(ms(129))
        assertNull(deadline.poll(ms(130)))
        assertNull(deadline.poll(ms(178)))
        assertEquals(OpenAIHeaderDeadline.Phase.HEADERS, deadline.poll(ms(179)))
    }

    @Test fun `upload completion at zero is a timestamp rather than a sentinel`() {
        val deadline = OpenAIHeaderDeadline(0, 120, 50)
        deadline.uploadFinished(0)
        assertEquals(OpenAIHeaderDeadline.Phase.HEADERS, deadline.poll(ms(50)))
    }

    @Test fun `headers or call failure stop both deadline phases`() {
        for (uploaded in listOf(false, true)) {
            val deadline = OpenAIHeaderDeadline(0, 120, 50)
            if (uploaded) deadline.uploadFinished(ms(100))
            deadline.finish()
            deadline.uploadFinished(ms(200))
            assertNull(deadline.poll(ms(10_000)))
            assertFalse(deadline.waiting())
            assertNull(deadline.timeout())
        }
    }

    @Test fun `a claimed timeout survives later headers and upload callbacks`() {
        val deadline = OpenAIHeaderDeadline(0, 120, 50)
        deadline.poll(ms(120))
        deadline.uploadFinished(ms(121))
        deadline.finish()
        assertEquals(OpenAIHeaderDeadline.Phase.UPLOAD, deadline.timeout())
        assertNull(deadline.poll(ms(500)))
    }

    @Test fun `retry upload completion resets header wait as before`() {
        val deadline = OpenAIHeaderDeadline(0, 120, 50)
        deadline.uploadFinished(ms(20))
        deadline.uploadFinished(ms(60))
        assertNull(deadline.poll(ms(109)))
        assertEquals(OpenAIHeaderDeadline.Phase.HEADERS, deadline.poll(ms(110)))
    }

    @Test fun `monotonic nanosecond wrap retains elapsed time`() {
        val start = Long.MAX_VALUE - ms(10)
        val deadline = OpenAIHeaderDeadline(start, 120, 50)
        assertNull(deadline.poll(start + ms(119)))
        assertEquals(OpenAIHeaderDeadline.Phase.UPLOAD, deadline.poll(start + ms(120)))
    }
}
