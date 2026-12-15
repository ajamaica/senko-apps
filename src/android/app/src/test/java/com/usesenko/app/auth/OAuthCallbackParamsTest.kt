package com.usesenko.app.auth

import org.junit.Assert.assertEquals
import org.junit.Test

class OAuthCallbackParamsTest {
    @Test fun `splits before decoding`() {
        assertEquals(
            mapOf("code" to "a&b=c", "state" to "s"),
            oauthCallbackParams("/callback?code=a%26b%3Dc&state=s"),
        )
    }

    @Test fun `a name with no value is empty`() {
        assertEquals(mapOf("code" to "", "state" to ""), oauthCallbackParams("/callback?code&state="))
    }

    @Test fun `no query means no parameters`() {
        assertEquals(emptyMap<String, String>(), oauthCallbackParams("/callback"))
        assertEquals(emptyMap<String, String>(), oauthCallbackParams("/callback?"))
    }

    @Test fun `a fragment and empty pairs are ignored`() {
        assertEquals(mapOf("code" to "a"), oauthCallbackParams("/callback?&code=a&#frag"))
    }

    @Test(expected = IllegalArgumentException::class)
    fun `a broken escape is refused, not passed on`() {
        oauthCallbackParams("/callback?code=%zz")
    }
}
