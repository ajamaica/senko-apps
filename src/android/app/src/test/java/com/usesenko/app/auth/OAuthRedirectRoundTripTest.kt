package com.usesenko.app.auth

import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** A redirect through the forwarder and a real callback server, checking what sign-in receives. */
class OAuthRedirectRoundTripTest {
    private fun received(query: String): Pair<String, String?> = delivered { port ->
        val target = requireNotNull(oauthForwardUrl("http", "localhost", 1455, "/auth/callback", query))
        forward(target.replace(":1455/", ":$port/"), "test")
    }

    private fun delivered(send: (port: Int) -> Unit): Pair<String, String?> {
        val port = ServerSocket(0).use { it.localPort }
        val arrived = CountDownLatch(1)
        var result: Pair<String, String?>? = null
        val server = OAuthCallbackServer(port) { code, state ->
            result = code to state
            arrived.countDown()
        }
        server.start()
        try {
            awaitListening(port)
            send(port)
            assertTrue("the server never reported a code", arrived.await(5, TimeUnit.SECONDS))
            return result!!
        } finally {
            server.stop()
        }
    }

    private fun awaitListening(port: Int) {
        val deadline = System.currentTimeMillis() + 5_000
        while (true) {
            try {
                Socket("127.0.0.1", port).close()
                return
            } catch (error: java.io.IOException) {
                assertTrue("the server never bound", System.currentTimeMillis() < deadline)
                Thread.sleep(20)
            }
        }
    }

    @Test fun `escapes in a code arrive decoded once`() {
        assertEquals("a+b&c" to "s=1", received("code=a%2Bb%26c&state=s%3D1"))
    }

    /** Claude, OpenAI, Gemini and OpenRouter, whose redirects pass through the forwarder. */
    @Test fun `every forwarded redirect delivers the same code`() {
        val redirects = listOf(
            54545 to "/callback",
            1455 to "/auth/callback",
            8085 to "/oauth2callback",
            3000 to "/callback",
            3001 to "/callback",
            3002 to "/callback",
        )
        for ((providerPort, path) in redirects) {
            val result = delivered { port ->
                val target = oauthForwardUrl("http", "localhost", providerPort, path, "code=a%2Bb%26c&state=s")
                forward(requireNotNull(target).replace(":$providerPort/", ":$port/"), "test")
            }
            assertEquals("$providerPort$path", "a+b&c" to "s", result)
        }
    }

    /** xAI, Antigravity and MCP, which no filter catches, so the browser reaches the server itself. */
    @Test fun `a direct redirect delivers the same code`() {
        for (path in listOf("/callback", "/oauth2callback")) {
            val result = delivered { port -> forward("http://127.0.0.1:$port$path?code=a%2Bb%26c&state=s", "test") }
            assertEquals(path, "a+b&c" to "s", result)
        }
    }

    @Test fun `an encoded percent is not decoded twice`() {
        assertEquals("a%2Bb" to "s", received("code=a%252Bb&state=s"))
    }

    @Test fun `a form space and utf-8 decode as such`() {
        assertEquals("a b é" to null, received("code=a+b%20%C3%A9"))
    }

    @Test fun `a plain code passes unchanged`() {
        assertEquals("4/0Ab_c-d.e~f" to "xyz", received("state=xyz&code=4/0Ab_c-d.e~f"))
    }
}
