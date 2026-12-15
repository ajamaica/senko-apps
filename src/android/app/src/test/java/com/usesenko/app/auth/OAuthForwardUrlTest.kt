package com.usesenko.app.auth

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class OAuthForwardUrlTest {
    private fun forward(port: Int, path: String?, query: String?, scheme: String? = "http", host: String? = "localhost") =
        oauthForwardUrl(scheme, host, port, path, query)

    @Test fun `every manifest pair forwards to loopback`() {
        listOf(
            54545 to "/callback", 1455 to "/auth/callback", 8085 to "/oauth2callback",
            3000 to "/callback", 3001 to "/callback", 3002 to "/callback",
        ).forEach { (port, path) ->
            assertEquals("http://127.0.0.1:$port$path?code=a&state=b", forward(port, path, "code=a&state=b"))
        }
    }

    @Test fun `no port means the default callback`() {
        assertEquals("http://127.0.0.1:54545/callback?code=a", forward(-1, "/callback", "code=a"))
        assertNull(forward(-1, "/auth/callback", "code=a"))
    }

    @Test fun `encoded characters survive untouched`() {
        assertEquals(
            "http://127.0.0.1:54545/callback?code=a%2Bb%26c+d&state=s%3D",
            forward(54545, "/callback", "code=a%2Bb%26c+d&state=s%3D"),
        )
    }

    @Test fun `code may follow other parameters`() {
        assertEquals("http://127.0.0.1:8085/oauth2callback?state=s&code=a", forward(8085, "/oauth2callback", "state=s&code=a"))
    }

    @Test fun `a port outside the list is refused`() {
        assertNull(forward(8080, "/callback", "code=a"))
        assertNull(forward(56121, "/callback", "code=a"))
    }

    @Test fun `a path that belongs to another port is refused`() {
        assertNull(forward(54545, "/auth/callback", "code=a"))
        assertNull(forward(54545, "/callback/admin", "code=a"))
        assertNull(forward(1455, "/callback", "code=a"))
        assertNull(forward(54545, null, "code=a"))
    }

    @Test fun `only http on localhost is accepted`() {
        assertNull(forward(54545, "/callback", "code=a", host = "127.0.0.1"))
        assertNull(forward(54545, "/callback", "code=a", host = "evil.example"))
        assertNull(forward(54545, "/callback", "code=a", host = null))
        assertNull(forward(54545, "/callback", "code=a", scheme = "https"))
    }

    @Test fun `no code forwards nothing`() {
        assertNull(forward(54545, "/callback", null))
        assertNull(forward(54545, "/callback", ""))
        assertNull(forward(54545, "/callback", "error=access_denied&state=s"))
        assertNull(forward(54545, "/callback", "passcode=a"))
    }
}
