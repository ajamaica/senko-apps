package com.usesenko.app.auth

import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith

/** The JVM test feeds parts directly; this one proves what a real Uri hands over. */
@RunWith(AndroidJUnit4::class)
class OAuthRedirectUriTest {
    @Test fun anEncodedCodeIsForwardedAsReceived() {
        val redirect = Uri.parse("http://localhost:1455/auth/callback?code=a%2Bb%26c&state=s%20t")
        assertEquals("http://127.0.0.1:1455/auth/callback?code=a%2Bb%26c&state=s%20t", oauthForwardUrl(redirect))
    }

    @Test fun anOpaqueOrForeignUriIsRefused() {
        assertNull(oauthForwardUrl(Uri.parse("mailto:code=a")))
        assertNull(oauthForwardUrl(Uri.parse("http://localhost:54545@evil.example:1455/auth/callback?code=a")))
    }
}
