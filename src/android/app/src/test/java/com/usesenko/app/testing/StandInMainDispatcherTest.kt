package com.usesenko.app.testing

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class StandInMainDispatcherTest {
    @Test fun mainStillRunsWorkAfterResetMain() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        Dispatchers.resetMain()
        val thread = runBlocking { withContext(Dispatchers.Main) { Thread.currentThread().name.substringBefore(" @") } }
        assertEquals("stand-in-main", thread)
    }
}
