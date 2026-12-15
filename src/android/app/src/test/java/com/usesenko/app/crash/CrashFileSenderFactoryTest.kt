package com.usesenko.app.crash

import org.acra.sender.ReportSenderFactory
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.ServiceLoader

class CrashFileSenderFactoryTest {
    @Test
    fun `service loader discovers the local crash sender factory`() {
        // Use only the runtime registration, not a direct factory reference:
        // deleting a reflectively loaded provider must fail even without R8.
        val factories = ServiceLoader.load(
            ReportSenderFactory::class.java,
            javaClass.classLoader
        ).toList()

        assertEquals(
            1,
            factories.count { it.javaClass.name == "com.usesenko.app.crash.CrashFileSenderFactory" }
        )
    }
}
