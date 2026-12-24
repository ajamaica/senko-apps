package com.usesenko.app.managed

import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Test

class PublishClientTest {
    private val base = OkHttpClient.Builder().retryOnConnectionFailure(false).build()

    @Test fun onlyReadsAreRetriedOverADeadConnection() {
        assertEquals(true, publishClient(base, "GET", 5).retryOnConnectionFailure)
        for (method in listOf("POST", "PUT", "PATCH", "DELETE")) {
            assertEquals(method, false, publishClient(base, method, 5).retryOnConnectionFailure)
        }
        assertEquals(5_000, publishClient(base, "GET", 5).callTimeoutMillis)
    }
}
