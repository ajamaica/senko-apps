package com.usesenko.app.logging

import com.usesenko.app.util.SecretRedaction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** What a log line keeps of a provider's answer to a failed request. Made-up values only. */
class LogErrorAnswersTest {
    private val mask = SecretRedaction.MASK
    private fun shown(text: String, cap: Int = 2000) = SecretRedaction.errorAnswer(text, cap)
    private fun assertHides(shown: String, vararg secrets: String) {
        for (secret in secrets) assertFalse("'$shown' must not contain '$secret'", shown.contains(secret))
    }

    @Test fun anAnswerWithNothingToHideIsKeptAsItIs() {
        for (plain in listOf(
            "", "upstream timed out",
            """{"error":{"message":"The model made-up-model does not exist","type":"invalid_request_error","param":null,"code":"model_not_found"}}""",
            """{"usage":{"prompt_tokens":12,"completion_tokens":0,"total_tokens":12},"max_tokens":4096}""",
            "<html><body><h1>502 Bad Gateway</h1></body></html>",
        )) assertEquals(plain, shown(plain))
    }

    @Test fun theValueOfAJsonFieldWithASecretNameIsMasked() {
        val answer = """{"api_key":"made-up-key-000","accessToken": "made up token","client_secret":"s3","password":"p w","session_id":"abc","Authorization":"made-up","x-api-key":"k","apikey":"zzz","detail":"kept"}"""
        val text = shown(answer)
        assertEquals(
            """{"api_key":"$mask","accessToken": "$mask","client_secret":"$mask","password":"$mask","session_id":"$mask","Authorization":"$mask","x-api-key":"$mask","apikey":"$mask","detail":"kept"}""",
            text,
        )
        assertHides(text, "made-up-key-000", "made up token", "s3", "p w", "abc", "zzz")
    }

    @Test fun aNumberOrALiteralUnderASecretNameIsReadForWhatItIs() {
        assertEquals("""{"token":$mask,"has_key":true,"secret":null,"max_token":4096}""", shown("""{"token":123456,"has_key":true,"secret":null,"max_token":4096}"""))
    }

    @Test fun aJsonTextInsideAStringIsMaskedToo() {
        val text = shown("""{"message":"upstream said {\"api_key\":\"made up key\",\"code\":\"bad\"}"}""")
        assertEquals("""{"message":"upstream said {\"api_key\":\"$mask\",\"code\":\"bad\"}"}""", text)
    }

    @Test fun aStringCutOffByTheEndOfTheAnswerIsStillMasked() {
        assertHides(shown("""{"error":"x","api_key":"made-up-key-that-never-en"""), "made-up-key")
    }

    @Test fun headerLikePairsLoseTheirValues() {
        val text = shown("X-Api-Key: made-up-key-1\nAuthorization: Bearer made-up-bearer-token\napi_key=made-up-key-2&model=m\nerror: token=made-up-3 status=401\nSet-Cookie: sid=made-up-4; Path=/; theme=made-up-5")
        assertEquals(
            "X-Api-Key: $mask\nAuthorization: $mask\napi_key=$mask&model=m\nerror: token=$mask status=401\nSet-Cookie: $mask",
            text,
        )
    }

    @Test fun singleQuotedFieldsAndPairsAreMaskedLikeDoubleQuotedOnes() {
        val text = shown("""{'api_key': 'made up key', 'detail': 'kept', 'token':'made-up-token', 'max_tokens': 4096}""")
        assertEquals("""{'api_key': '$mask', 'detail': 'kept', 'token':'$mask', 'max_tokens': 4096}""", text)
    }

    @Test fun anAuthorizationLikeHeaderIsMaskedToTheEndOfItsLine() {
        val text = shown("Authorization: Token made-up-1\nProxy-Authorization: Custom a b c\nauth: made up words\nnext: kept\nCookie: a=b; c=d")
        assertEquals("Authorization: $mask\nProxy-Authorization: $mask\nauth: $mask\nnext: kept\nCookie: $mask", text)
        // In a quoted value the line ends with the quote.
        assertEquals("""{"sent":"Authorization: $mask","ok":false}""", shown("""{"sent":"Authorization: Token made-up-2","ok":false}"""))
    }

    @Test fun aCredentialAfterASchemeWordIsMaskedWhereverItStands() {
        assertEquals("sent ApiKey $mask and Token $mask and Api-Key $mask", shown("sent ApiKey made-up-key-1 and Token made-up-key-2 and Api-Key made-up-key-3"))
    }

    @Test fun pluralSecretNamesCountUnlessTheyHoldACount() {
        assertEquals("""{"keys":"$mask","api_tokens":"$mask","secrets":"$mask","passwords":"$mask","apikeys":"$mask"}""",
            shown("""{"keys":"made-up-1","api_tokens":"made-up-2","secrets":"made-up-3","passwords":"made-up-4","apikeys":"made-up-5"}"""))
        val counts = """{"tokens":1200,"prompt_tokens":12,"max_tokens":4096,"keys":3}"""
        assertEquals(counts, shown(counts))
    }

    @Test fun anArrayOrAnObjectUnderASecretNameIsMaskedWhole() {
        assertEquals("""{"api_keys":[$mask],"auth":{$mask},"detail":["kept"],"n":1}""",
            shown("""{"api_keys":["made-up-1","made-up-2",{"x":["made-up-3"]}],"auth":{"user":"made-up-4","nested":{"p":"made ] up } 5"}},"detail":["kept"],"n":1}"""))
        // One that the end of the answer cuts off is masked to the end.
        assertHides(shown("""{"tokens":["made-up-6","made-up-7"""), "made-up-6", "made-up-7")
        assertEquals("""{'secrets': [$mask]}""", shown("""{'secrets': ['made-up-8']}"""))
    }

    @Test fun moreWellKnownPrefixesAreMasked() {
        for (token in listOf("pplx-madeupmadeupmadeup", "nvapi-madeupmadeupmadeup", "npm_madeupmadeupmadeup", "ASIAMADEUPMADEUP0000", "SG.madeupmadeup.madeupmadeup", "tvly-madeupmadeupmadeup")) {
            assertHides(shown("refused: $token."), token.drop(7))
        }
    }

    @Test fun aLongUnbrokenRunIsReadInLinearTime() {
        val run = "a".repeat(400_000)
        val started = System.nanoTime()
        assertEquals(run.take(2000), shown(run))
        assertEquals("x".repeat(500), shown("\"".repeat(1) + "x".repeat(300_000), 501).drop(1))
        assertTrue("took ${(System.nanoTime() - started) / 1_000_000} ms", System.nanoTime() - started < 3_000_000_000L)
    }

    @Test fun aSecretFarIntoALongAnswerIsNeverCutInTwoByTheWindow() {
        // Enough masked text in front that the kept part reaches far into the answer.
        val many = (1..1200).joinToString(",") { "\"token\":\"${"t".repeat(40)}\"" }
        val text = shown("{$many,\"api_key\":\"made-up-key-at-the-far-end\"}", cap = 100_000)
        assertHides(text, "ttt", "made-up-key")
        assertTrue(text.endsWith("\"api_key\":\"$mask\"}"))
    }

    @Test fun onlyTheFirst64KiBAreMaskedAndAKeyAtTheWindowsEdgeIsNotCutInTwo() {
        val window = SecretRedaction.ANSWER_WINDOW
        for (shift in 0..12) {
            // A prefixed key that the 64 KiB edge would cut at each of its characters.
            val filler = "abcd ".repeat(window / 4).take(window - 6 + shift)
            val text = shown("$filler sk-madeupmadeup1234 tail", cap = 200_000)
            assertTrue("shift $shift: ${text.length}", text.length <= window)
            assertHides(text, "sk-m", "made", "1234")
        }
        // An answer with no place where it can be cut safely loses the end of its window, where a key could be cut.
        val blob = shown("y".repeat(window - 4) + "sk-madeupmadeup1234", cap = 200_000)
        assertTrue(blob.length < window - 100)
        assertHides(blob, "sk-", "made")
    }

    @Test(timeout = 60_000) fun manyNamedContainersAreMaskedInLinearTime() {
        // A 422 answer echoing a long chat request: 20,000 named arrays and objects, some under a secret name.
        val parts = (0 until 20_000).joinToString(",") { i ->
            if (i % 50 == 0) "\"api_keys\":[\"made-up-$i\"]" else "\"content\":[{\"type\":\"text\",\"text\":\"m$i\"}]"
        }
        val answer = "{\"echo\":{$parts}}"
        val started = System.nanoTime()
        val text = shown(answer, cap = SecretRedaction.ANSWER_WINDOW)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000
        assertTrue("took $elapsedMs ms", elapsedMs < 5_000)
        assertHides(text, "made-up-")
        assertTrue(text.contains("\"api_keys\":[$mask]"))
        assertTrue(text.contains("\"content\":[{\"type\":\"text\",\"text\":\"m1\"}]"))
    }

    @Test(timeout = 60_000) fun aLongMinifiedWordWithManyColonsAndNoAtIsReadInLinearTime() {
        // About 1 MB, no white space, no `@`, a `:` every few characters and no `/` before them.
        val body = StringBuilder("{")
        var i = 0
        while (body.length < 1_000_000) {
            body.append(if (i % 100 == 0) "\"token\":\"made-up-$i\"," else "\"k$i\":\"v:$i\",")
            i++
        }
        body.append("\"end\":1}")
        val started = System.nanoTime()
        val text = shown(body.toString(), cap = SecretRedaction.ANSWER_WINDOW)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000
        assertTrue("took $elapsedMs ms", elapsedMs < 5_000)
        assertHides(text, "made-up-")
        assertTrue(text.startsWith("{\"token\":\"$mask\",\"k1\":\"v:1\","))
    }

    @Test fun theWordAfterBearerOrBasicIsMasked() {
        assertEquals("sent Bearer $mask and basic $mask", shown("sent Bearer made-up.bearer_value and basic bWFkZS11cDptYWRlLXVw"))
        // Too short to be a credential: ordinary words stay.
        assertEquals("Bearer auth is required", shown("Bearer auth is required"))
    }

    @Test fun aKeyWithAWellKnownPrefixIsMaskedWhereverItStands() {
        val text = shown("""{"error":{"message":"Incorrect API key provided: sk-made-up*************0000. Find yours at https://platform.stub.invalid/keys.","code":"invalid_api_key"}}""")
        assertEquals("""{"error":{"message":"Incorrect API key provided: sk-$mask Find yours at https://platform.stub.invalid/keys.","code":"invalid_api_key"}}""", text)
        for (token in listOf("ghp_madeupmadeupmadeup00", "AIzaMadeUpMadeUpMadeUp", "xoxb-000-made-up-000", "eyJtYWRlIjoidXAifQ.eyJtYWRlIjoidXAifQ.c2ln", "github_pat_made_up_000")) {
            assertHides(shown("the token $token was refused"), token.drop(6))
        }
        // The prefix must begin a word: these are ordinary words.
        assertEquals("the task-management-service and risk-assessment", shown("the task-management-service and risk-assessment"))
    }

    @Test fun addressesInAnAnswerLoseUserInfoAndQueryValues() {
        val text = shown("failed to reach https://made-up-user:made-up-pass@upstream.stub.invalid/v1?sig=made-up-sig&x=1 today")
        assertHides(text, "made-up-user", "made-up-pass", "made-up-sig")
        assertTrue(text, text.contains("upstream.stub.invalid/v1"))
    }

    @Test fun theCapIsAppliedAfterTheMaskSoNoSecretIsCutInTwo() {
        val answer = """{"api_key":"${"k".repeat(40)}","message":"${"m".repeat(100)}"}"""
        val text = shown(answer, cap = 30)
        assertEquals(30, text.length)
        assertEquals("""{"api_key":"$mask","message":"mmmmmmmmmmmmmmmmmmmmmmmmmmmmmm""".take(30), text)
        assertHides(text, "kkk")
        assertEquals("x".repeat(500), shown("x".repeat(9000), cap = 500))
    }

    /** Each file and the expression its log line cut the provider's answer with before. */
    private val rawAnswers = mapOf(
        "provider/transports/OpenAIProvider.kt" to ("\${raw.take(2000)}" to "SecretRedaction.errorAnswer(raw, 2000)"),
        "provider/transports/AnthropicProvider.kt" to ("\${raw.take(500)}" to "SecretRedaction.errorAnswer(raw, 500)"),
        "provider/voice/vendors/OpenRouterVoiceProvider.kt" to (".take(500)}" to ", 500)"),
        "provider/discovery/AnthropicModelsApi.kt" to ("\${body.take(200)}" to "SecretRedaction.errorAnswer(body, 200)"),
        "provider/openai/OpenAIImageExchange.kt" to ("\${reply.body.take(300)}" to "SecretRedaction.errorAnswer(reply.body, 300)"),
    )

    /** These lines once logged the answer masked; they now log its length only (provider/support/FailureText.kt). */
    @Test fun everyLoggedProviderAnswerIsReducedToItsLength() {
        for ((file, change) in rawAnswers) {
            val lines = LogSources.logLines(file)
            assertTrue("$file still logs ${change.first}", lines.none { change.first in it })
            assertTrue("$file still logs ${change.second}", lines.none { change.second in it })
            assertTrue("$file does not log the answer's length", lines.any { "bodyLen=" in it })
        }
    }
}
