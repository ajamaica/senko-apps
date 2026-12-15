package com.usesenko.app.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** What may be shown of an address or a command line. Made-up values only. */
class SecretRedactionTest {
    private val mask = SecretRedaction.MASK

    private fun assertHides(shown: String, vararg secrets: String) {
        for (secret in secrets) assertFalse("'$shown' must not contain '$secret'", shown.contains(secret))
    }

    // Addresses

    @Test fun anAddressWithNothingToHideIsShownAsItIs() {
        for (plain in listOf(
            "https://mcp.stub.invalid/v1/sse", "http://10.0.2.2:9", "http://[::1]:8080/mcp", "HTTPS://MCP.STUB.INVALID/",
            "", "mcp.stub.invalid/path", "https://\$\$HOST/mcp", "https://mcp.stub.invalid:\$\$PORT/mcp",
            "https://mcp.stub.invalid/?flag&empty=", "https://mcp.stub.invalid/?key=\$\$MADE_UP", "file:///made/up",
            "jdbc:postgresql://db.stub.invalid:5432/made_up",
        )) assertEquals(plain, SecretRedaction.address(plain))
    }

    @Test fun userInfoIsReplacedByAMarkAndTheHostStays() {
        assertEquals("https://$mask@mcp.stub.invalid/v1", SecretRedaction.address("https://made-up-user:made-up-pass@mcp.stub.invalid/v1"))
        assertEquals("https://$mask@mcp.stub.invalid", SecretRedaction.address("https://made-up-token@mcp.stub.invalid"))
        assertEquals("http://$mask@[::1]:8080/mcp", SecretRedaction.address("http://u:p@[::1]:8080/mcp"))
        assertEquals("http://$mask@[2001:db8::1]/mcp", SecretRedaction.address("http://made-up-user:made-up-pass@[2001:db8::1]/mcp"))
        // A password may hold an `@` of its own; the host is what follows the last one of the authority.
        assertEquals("https://$mask@mcp.stub.invalid/x", SecretRedaction.address("https://user:p@ss@mcp.stub.invalid/x"))
        assertEquals("$mask@mcp.stub.invalid/path", SecretRedaction.address("made-up-user:made-up-pass@mcp.stub.invalid/path"))
        assertEquals("jdbc:postgresql://$mask@db.stub.invalid/x", SecretRedaction.address("jdbc:postgresql://u:p@db.stub.invalid/x"))
        // An encoded `@` belongs to the user-info, not to the host.
        val encoded = SecretRedaction.address("https://made-up%40corp:made-up-pass@mcp.stub.invalid/")
        assertEquals("https://$mask@mcp.stub.invalid/", encoded)
        assertHides(encoded, "made-up", "corp")
        assertEquals("  https://$mask@mcp.stub.invalid ".trim(), SecretRedaction.address("  https://u:p@mcp.stub.invalid \n"))
    }

    @Test fun theHostShownIsTheHostThatWouldBeContacted() {
        // The authority ends at the first `/`, `\`, `?` or `#`, as it does for the app's HTTP client: these go to
        // evil.stub.invalid, and nothing shown may read as api.stub.invalid being the host.
        for (trick in listOf(
            "https://evil.stub.invalid\\@api.stub.invalid/v1", "https://evil.stub.invalid?@api.stub.invalid/v1",
            "https://evil.stub.invalid#@api.stub.invalid/v1", "https://evil.stub.invalid/@api.stub.invalid/v1",
            "https://evil.stub.invalid\\made-up-user:made-up-pass@api.stub.invalid/v1",
        )) {
            val shown = SecretRedaction.address(trick)
            assertFalse("'$trick' is shown as '$shown'", shown.contains("api.stub.invalid"))
            assertTrue("'$trick' is shown as '$shown'", shown == "https://$mask" || shown.startsWith("https://evil.stub.invalid"))
        }
        // An `@` in the query or the fragment of an address without user-info: nothing but the scheme is shown.
        assertEquals("https://$mask", SecretRedaction.address("https://evil.stub.invalid?@api.stub.invalid/v1"))
        assertEquals("https://$mask", SecretRedaction.address("https://evil.stub.invalid#@api.stub.invalid/v1"))
    }

    @Test fun aSeparatorInsideAPasswordLeaksNothingAndShiftsNoHost() {
        // The text cannot be read in one way only: all of it but the scheme is hidden.
        for (unclear in listOf(
            "https://made-up-user:pa?ss@mcp.stub.invalid/x", "https://made-up-user:pa/ss@mcp.stub.invalid/x",
            "https://made-up-user:pa#ss@mcp.stub.invalid/x", "https://made-up-user:pa\\ss@mcp.stub.invalid/x",
            "https://made-up-user:1234/ss@mcp.stub.invalid/x", "https://evil.stub.invalid%40mcp.stub.invalid/x",
            "https://[::1/x", "https://mcp.stub.invalid:80a/x",
            // A password with `?` or `#` in it, where what stands before reads as a host, or as a host and a port.
            "https://made-up-user:12?ss@mcp.stub.invalid", "https://tok#en@mcp.stub.invalid", "https://tok?en@mcp.stub.invalid/x",
        )) {
            val shown = SecretRedaction.address(unclear)
            assertEquals("'$unclear'", "https://$mask", shown)
        }
        // Without a scheme there is nothing left to show; the form still says that an address stood here.
        assertEquals("$mask@$mask", SecretRedaction.address("made-up-user:pa/ss@mcp.stub.invalid"))
        // With user-info in the authority, an `@` further on is only a value, masked like any other.
        assertEquals("https://$mask@mcp.stub.invalid/?mail=$mask#$mask", SecretRedaction.address("https://u:p@mcp.stub.invalid/?mail=a@b.c#x@y"))
    }

    @Test fun queryNamesStayAndTheirValuesAreMasked() {
        val shown = SecretRedaction.address("https://mcp.stub.invalid/sse?api_key=made-up-key-000&version=2&flag&empty=")
        assertEquals("https://mcp.stub.invalid/sse?api_key=$mask&version=$mask&flag&empty=", shown)
        assertHides(shown, "made-up-key-000")
        // A value may hold `=` of its own.
        assertEquals("https://mcp.stub.invalid/?token=$mask", SecretRedaction.address("https://mcp.stub.invalid/?token=abc=def=="))
        assertEquals("https://mcp.stub.invalid/?", SecretRedaction.address("https://mcp.stub.invalid/?"))
        // A long parameter without a value is a token as often as a name.
        assertEquals("https://hooks.stub.invalid/x?$mask", SecretRedaction.address("https://hooks.stub.invalid/x?made-up-token-000"))
        assertEquals("https://hooks.stub.invalid/x?$mask&v=$mask&short", SecretRedaction.address("https://hooks.stub.invalid/x?T0000000B000&v=1&short"))
    }

    @Test fun theFragmentIsMasked() {
        val shown = SecretRedaction.address("https://u:p@mcp.stub.invalid/cb?state=made-up-state#access_token=made-up-token-000")
        assertEquals("https://$mask@mcp.stub.invalid/cb?state=$mask#$mask", shown)
        assertHides(shown, "made-up-state", "made-up-token-000", "u:p")
        assertEquals("https://mcp.stub.invalid/#", SecretRedaction.address("https://mcp.stub.invalid/#"))
    }

    // Addresses inside other text

    @Test fun everyAddressInsideATextIsRedacted() {
        assertEquals("https://$mask@h.stub.invalid/?k=$mask", SecretRedaction.inText("https://u@h.stub.invalid/?k=made-up"))
        // White space around it, words before it, more than one of them.
        assertEquals(" https://$mask@h.stub.invalid\n", SecretRedaction.inText(" https://u:p@h.stub.invalid\n"))
        assertEquals("see https://$mask@api.stub.invalid", SecretRedaction.inText("see https://u:p@api.stub.invalid"))
        assertEquals("a (https://$mask@a.stub.invalid) and wss://b.stub.invalid/?t=$mask",
            SecretRedaction.inText("a (https://u:p@a.stub.invalid) and wss://b.stub.invalid/?t=made-up-token"))
        // Without a scheme, with another scheme in front of the authority.
        assertEquals("$mask@host.stub.invalid/?key=$mask", SecretRedaction.inText("u:p@host.stub.invalid/?key=made-up-key"))
        assertEquals("host.stub.invalid/x?key=$mask", SecretRedaction.inText("host.stub.invalid/x?key=made-up-key"))
        assertEquals("jdbc:postgresql://$mask@h.stub.invalid", SecretRedaction.inText("jdbc:postgresql://u:p@h.stub.invalid"))
    }

    @Test fun textWithoutAnAddressIsNotTouched() {
        for (plain in listOf("", "made-up", "a note with ? and = and @ in it", "Made-Up-Agent/1", "\$\$MADE_UP", "me@stub.invalid",
            "https://mcp.stub.invalid/v1", "$mask (hidden)", "12:30 @ the usual place")) {
            assertEquals(plain, SecretRedaction.inText(plain))
        }
    }

    @Test fun aShownTextThatHoldsAHiddenAddressPartIsRecognised() {
        for (redacted in listOf("https://$mask@h.stub.invalid/x", "https://h.stub.invalid/x?key=$mask", "https://h.stub.invalid/#$mask",
            "https://$mask", "see https://h.stub.invalid/?a=$mask now", "see https://h.stub.invalid/x?$mask", "$mask@h.stub.invalid/x",
            "https://h.stub.invalid/x?a=1&$mask", "jdbc:postgresql://$mask@db.stub.invalid/x", "h.stub.invalid/x?key=$mask",
            "(https://$mask@h.stub.invalid)")) {
            assertTrue(redacted, SecretRedaction.holdsHiddenAddressPart(redacted))
        }
    }

    @Test fun whateverTheRedactionHidesIsRecognisedAndWhatItLeavesAloneIsNot() {
        // Every branch of the redaction: if it changed the text, the result must be recognised as a display (so it
        // is never written back); the original, which holds no mark, must not be.
        val inputs = listOf(
            // the example from the review, verbatim
            "host.invalid/x?key=\$\$KEY&made-up-token-000",
            // with a scheme: user-info, values, bare parameters first, in the middle and last, fragment
            "https://made-up-user:made-up-pass@h.stub.invalid/x", "https://made-up-token@h.stub.invalid",
            "https://h.stub.invalid/x?key=made-up", "https://h.stub.invalid/x?a=1&key=made-up&b=2",
            "https://h.stub.invalid/x?made-up-token-000", "https://h.stub.invalid/x?a=\$\$A&made-up-token-000&b=\$\$B",
            "https://h.stub.invalid/x?a=\$\$A&made-up-token-000", "https://h.stub.invalid/x?made-up-token-000&a=\$\$A",
            "https://h.stub.invalid/x#made-up-fragment", "https://h.stub.invalid/x?a=\$\$A#made-up-fragment",
            "https://u:p@h.stub.invalid/x?mail=a@b.c#x@y", "jdbc:postgresql://u:p@db.stub.invalid/x", "http://u:p@[::1]:8080/x",
            // addresses that cannot be read in one way only
            "https://made-up-user:pa/ss@h.stub.invalid/x", "https://made-up-user:12?ss@h.stub.invalid", "https://tok#en@h.stub.invalid",
            "https://evil.stub.invalid\\@h.stub.invalid/x", "https://evil.stub.invalid%40h.stub.invalid/x", "https://h.stub.invalid:80a/x",
            // without a scheme
            "made-up-user:made-up-pass@h.stub.invalid/x", "u:p@h.stub.invalid/?key=made-up", "h.stub.invalid/x?key=made-up",
            "h.stub.invalid/x?a=1&made-up-token-000&b=2", "h.stub.invalid/x?made-up-token-000&a=1", "h.stub.invalid/x?a=\$\$A&b=\$\$B&made-up-token-000",
            "made-up-user:pa/ss@h.stub.invalid", "made-up-user:pa?ss@h.stub.invalid", "h.stub.invalid:80a/x?key=made-up",
            // inside other text
            "see https://u:p@h.stub.invalid now", "(https://h.stub.invalid/?k=made-up)", "use u:p@h.stub.invalid/x or wss://h.stub.invalid/?t=made-up",
            "first line\nhttps://h.stub.invalid/x?made-up-token-000\n", "note: h.stub.invalid/x?key=\$\$KEY&made-up-token-000 is the hook",
            // nothing to hide: kept as they are
            "https://h.stub.invalid/x", "https://h.stub.invalid/x?key=\$\$KEY", "https://h.stub.invalid/x?flag&a=\$\$A&empty=", "h.stub.invalid/x?key=\$\$KEY",
            "h.stub.invalid/x", "me@stub.invalid", "a note with ? and = and @ in it", "Made-Up-Agent/1", "", "file:///made/up",
        )
        var changed = 0
        for (original in inputs) {
            val redacted = SecretRedaction.inText(original)
            assertFalse("the original '$original' is taken for a display", SecretRedaction.holdsHiddenAddressPart(original))
            if (redacted != original) {
                changed++
                assertTrue("'$original' is shown as '$redacted', which is not recognised", SecretRedaction.holdsHiddenAddressPart(redacted))
                // Showing what is already a display changes nothing more and stays recognised.
                assertEquals(redacted, SecretRedaction.inText(redacted))
            }
        }
        assertEquals("the table reaches the redacting branches", 34, changed)
        assertEquals("host.invalid/x?key=\$\$KEY&$mask", SecretRedaction.inText("host.invalid/x?key=\$\$KEY&made-up-token-000"))
    }

    // The round trip, for every address shape: generated, seeded, the same cases on every run

    private class Generated(val text: String, val secrets: List<String>, val hasScheme: Boolean, val hasPassword: Boolean)

    /** Addresses put together from parts, some of them inside other words. Every secret part is a text of its own. */
    private fun generated(count: Int, seed: Long): List<Generated> {
        val random = java.util.Random(seed)
        var serial = 0
        fun <T> pick(options: List<T>): T = options[random.nextInt(options.size)]
        fun letters(length: Int) = (1..length).map { pick(("abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789").toList()) }.joinToString("")
        return (1..count).map {
            val secrets = mutableListOf<String>()
            // Unlike any name, host or word used below, so finding one in a shown text is a leak and nothing else.
            fun secret(length: Int = 6) = ("Zq" + serial++ + "x" + letters(length)).also { secrets += it }
            fun parameters(atMost: Int): String {
                val parts = (0 until random.nextInt(atMost + 1)).map {
                    when (random.nextInt(5)) {
                        0 -> pick(listOf("key", "token", "v", "page", "api_key", "")) + "=" + secret()
                        1 -> pick(listOf("flag", "debug", "v2", "on"))
                        2 -> secret(length = 14)
                        3 -> pick(listOf("key", "page")) + "="
                        else -> pick(listOf("key", "token")) + "=\$\$" + pick(listOf("MADE_UP", "KEY_1"))
                    }
                }
                return parts.fold("") { joined, part -> if (joined.isEmpty()) part else joined + pick(listOf("&", "&", ";")) + part }
            }
            val scheme = pick(listOf("", "", "https://", "http://", "wss://", "jdbc:postgresql://"))
            val password = random.nextInt(3) == 0
            val userInfo = when {
                password -> secret() + ":" + secret() + "@"
                random.nextInt(4) == 0 -> secret() + "@"
                else -> ""
            }
            val host = pick(listOf("h.stub.invalid", "10.0.2.2", "[::1]", "[2001:db8::1]", "localhost")) + pick(listOf("", "", ":8080"))
            val path = pick(listOf("", "", "/", "/v1/mcp", "/a.b/c"))
            val query = if (random.nextInt(3) == 0) "" else "?" + parameters(4)
            val fragment = when (random.nextInt(5)) {
                0 -> "#" + parameters(3)
                1 -> "#" + pick(listOf("top", "section-2"))
                else -> ""
            }
            val address = scheme + userInfo + host + path + query + fragment
            val text = when (random.nextInt(6)) {
                0 -> "see $address now"
                1 -> "($address)"
                2 -> "first line\n$address\n"
                else -> address
            }
            Generated(text, secrets, scheme.isNotEmpty(), password)
        }
    }

    @Test fun theRoundTripHoldsForEveryGeneratedAddress() {
        // Without a scheme an address is only looked for in two shapes (the spec's "still open" list has the rest):
        // `user:password@…` and `…?…name=value…`. Any other scheme-less text must come back untouched.
        val schemeLessQuery = Regex("[^\\s?#]+\\?\\S*=\\S+")
        fun isLookedFor(case: Generated) = case.hasScheme || case.hasPassword || Regex("\\S+").findAll(case.text).any { schemeLessQuery.matches(it.value) }

        val fixed = listOf(
            Generated("host.invalid/x?flag#token=made-up-secret", listOf("made-up-secret"), hasScheme = false, hasPassword = false),
            Generated("host.invalid/x?key=\$\$KEY&made-up-token-000", listOf("made-up-token-000"), hasScheme = false, hasPassword = false),
            Generated("host.invalid/x?#token=made-up-secret", listOf("made-up-secret"), hasScheme = false, hasPassword = false),
            Generated("host.invalid/x?a=\$\$A;made-up-token-000;page=", listOf("made-up-token-000"), hasScheme = false, hasPassword = false),
            // An address as the value of a parameter: the outer one decides where the address begins.
            Generated("made-up-user:made-up-pass@host.invalid/?next=https://other.invalid/x", listOf("made-up-user", "made-up-pass"), hasScheme = false, hasPassword = true),
            Generated("host.invalid/?next=https://made-up-user:made-up-pass@other.invalid/x", listOf("made-up-user", "made-up-pass"), hasScheme = false, hasPassword = false),
        )
        val failures = linkedMapOf<String, MutableList<String>>()
        fun fail(kind: String, case: Generated, shown: String) {
            failures.getOrPut(kind) { mutableListOf() } += "'${case.text}' shown as '$shown'"
        }
        val cases = fixed + generated(count = 4000, seed = 20261127L)
        var changed = 0
        for (case in cases) {
            val shown = SecretRedaction.inText(case.text)
            val where = if (case.hasScheme) "with a scheme" else "without a scheme"
            if (SecretRedaction.holdsHiddenAddressPart(case.text)) fail("(a) the original is taken for a display, $where", case, shown)
            if (!isLookedFor(case)) {
                if (shown != case.text) fail("a text outside the two scheme-less shapes was changed", case, shown)
                continue
            }
            if (shown != case.text) {
                changed++
                if (!SecretRedaction.holdsHiddenAddressPart(shown)) fail("(b) the shown text is not recognised as a display, $where", case, shown)
            }
            if (SecretRedaction.inText(shown) != shown) fail("(c) showing the shown text changes it again, $where", case, shown)
            if (case.secrets.any { it in shown }) fail("(d) a secret part is still in the shown text, $where", case, shown)
        }
        assertTrue("the generator reaches the redaction: $changed of ${cases.size} changed", changed > cases.size / 2)
        assertTrue(
            failures.entries.joinToString("\n", prefix = "${failures.values.sumOf { it.size }} of ${cases.size} cases fail:\n") { (kind, found) ->
                "${found.size} x $kind; first: ${found.first()}"
            },
            failures.isEmpty(),
        )
    }

    @Test fun theMarkOutsideAnAddressIsOrdinaryText() {
        // A prompt, a note or a label may hold the mark, also right after an equals sign.
        for (text in listOf("Show passwords as password=$mask", mask, " $mask ", "a $mask b", "$mask (hidden)", "key=$mask", "mask: #$mask",
            "write $mask@ for a hidden user", "name?$mask", "https://u:p@h.stub.invalid/?k=v", "https://h.stub.invalid/$mask/x",
            "see https://h.stub.invalid and then password=$mask", "made-up", "")) {
            assertFalse(text, SecretRedaction.holdsHiddenAddressPart(text))
        }
    }

    // Command lines

    private fun line(command: String, vararg arguments: String) = SecretRedaction.commandLine(command, arguments.toList())

    @Test fun aCommandWithoutSecretsIsShownAsItIs() {
        assertEquals("made-up-command", line("made-up-command"))
        assertEquals("npx -y made-up-server --port 8080 --verbose --mode=fast ./folder",
            line("npx", "-y", "made-up-server", "--port", "8080", "--verbose", "--mode=fast", "./folder"))
        assertEquals("", line("  "))
    }

    @Test fun theValueAfterAFlagWithASecretNameIsMasked() {
        for (flag in listOf("--api-key", "--token", "--client-secret", "--password", "--auth", "--bearer", "-apikey",
            "--API_KEY", "--Access-Token", "--db-PASSWORD", "--authorization", "--pass", "--db-pwd", "--credentials",
            "--cookie", "--session-id", "--jwt", "--sig", "-p")) {
            assertEquals("made-up-command $flag $mask --port 80", line("made-up-command", flag, "made-up-arg-000", "--port", "80"))
        }
    }

    @Test fun theValueJoinedToAFlagWithASecretNameIsMasked() {
        val shown = line("made-up-command", "--api-key=made-up-arg-000", "--Token=made-up-arg-111", "--mode=fast", "--secret=")
        assertEquals("made-up-command --api-key=$mask --Token=$mask --mode=fast --secret=", shown)
        assertHides(shown, "made-up-arg-000", "made-up-arg-111")
    }

    @Test fun theValueOfEveryAssignmentIsMasked() {
        val shown = line("env", "MADE_UP=made-up-arg-000", "other=/made/up", "made-up-command", "X=")
        assertEquals("env MADE_UP=$mask other=$mask made-up-command X=", shown)
        // A command typed with its assignments in the command field is treated the same way.
        assertEquals("MADE_UP=$mask made-up-command --one", line("MADE_UP=made-up-arg-000  made-up-command", "--one"))
    }

    @Test fun anArgumentThatHoldsWhiteSpaceIsReadWordByWord() {
        // As an imported configuration can hold it: a whole shell line in one argument.
        val shown = line("sh", "-c", "export TOKEN=made-up-arg-000 && made-up-command --api-key made-up-arg-111\n--port 80")
        assertEquals("sh -c export TOKEN=$mask && made-up-command --api-key $mask --port 80", shown)
        assertHides(shown, "made-up-arg-000", "made-up-arg-111")
    }

    @Test fun theRulesApplyAgainToWhatFollowsTheEqualsSignOfAFlag() {
        val shown = line("docker", "run", "--env=MADE_UP=made-up-arg-000", "-eOTHER=made-up-arg-111", "-e", "THIRD=made-up-arg-222",
            "--header=Authorization: Bearer made-up-arg-333", "--header=X-Api-Key:made-up-arg-444",
            "--url=https://u:p@mcp.stub.invalid/?k=made-up-arg-555", "--name=plain")
        assertEquals("docker run --env=MADE_UP=$mask -eOTHER=$mask -e THIRD=$mask --header=Authorization: $mask $mask " +
            "--header=X-Api-Key:$mask --url=https://$mask@mcp.stub.invalid/?k=$mask --name=plain", shown)
        assertHides(shown, "made-up-arg-000", "made-up-arg-111", "made-up-arg-222", "made-up-arg-333", "made-up-arg-444", "made-up-arg-555")
    }

    @Test fun afterAHeaderNameWithASecretNameEverythingUpToTheNextFlagIsHidden() {
        val shown = line("made-up-command", "--header", "Authorization:", "token", "made-up-arg-000", "--header", "X-Api-Key:",
            "made-up-arg-111", "--header", "Accept:", "text/plain", "--header", "Cookie:made-up-arg-222", "Basic", "made-up-arg-333")
        assertEquals("made-up-command --header Authorization: $mask $mask --header X-Api-Key: $mask --header Accept: text/plain " +
            "--header Cookie:$mask $mask $mask", shown)
        assertHides(shown, "made-up-arg-000", "made-up-arg-111", "made-up-arg-222", "made-up-arg-333")
    }

    @Test fun aSchemeWordJoinedToASecretNameHidesTheTokenAfterIt() {
        // No space after the colon, or the scheme as the value of a secret flag: the token is the next word.
        assertEquals("made-up-command Authorization:$mask $mask --port 80", line("made-up-command", "Authorization:Bearer", "made-up-arg-000", "--port", "80"))
        assertEquals("made-up-command --header=Authorization:$mask $mask", line("made-up-command", "--header=Authorization:Bearer made-up-arg-000"))
        assertEquals("made-up-command --auth=$mask $mask --port 80", line("made-up-command", "--auth=Bearer", "made-up-arg-000", "--port", "80"))
        assertEquals("made-up-command --authorization=$mask $mask", line("made-up-command", "--authorization=basic", "made-up-arg-000"))
        // A secret flag whose value is the secret itself announces nothing more.
        assertEquals("made-up-command --auth=$mask plain", line("made-up-command", "--auth=made-up-arg-000", "plain"))
        for (shown in listOf(line("x", "Authorization:Bearer", "made-up-arg-000"), line("x", "--auth=Bearer made-up-arg-000"))) {
            assertHides(shown, "made-up-arg-000")
        }
    }

    @Test fun aSchemeWordGivenAsTheValueOfASecretFlagHidesTheTokenAfterItToo() {
        // The flag's value is only the scheme; the secret is the word after it.
        assertEquals("made-up-command --auth $mask $mask --port 80", line("made-up-command", "--auth", "Bearer", "made-up-arg-000", "--port", "80"))
        assertEquals("made-up-command --authorization $mask $mask plain", line("made-up-command", "--authorization", "basic", "bWFkZS11cA==", "plain"))
        assertEquals("made-up-command --token $mask $mask", line("made-up-command", "--token", "BEARER", "made-up-arg-000"))
        // A header given to -H: as one quoted argument, and as separate words.
        assertEquals("curl -H \"Authorization: $mask $mask\" --url https://mcp.stub.invalid",
            line("curl", "-H", "\"Authorization: Bearer made-up-arg-000\"", "--url", "https://mcp.stub.invalid"))
        assertEquals("curl -H Authorization: $mask $mask -v", line("curl", "-H", "Authorization:", "Bearer", "made-up-arg-000", "-v"))
        // A value that is not a scheme word is the secret itself: exactly one word is hidden.
        assertEquals("made-up-command --auth $mask plain --token $mask other", line("made-up-command", "--auth", "made-up-arg-000", "plain", "--token", "made-up-arg-111", "other"))
        for (shown in listOf(line("x", "--auth", "Bearer", "made-up-arg-000"), line("x", "--authorization", "basic", "made-up-arg-000"))) {
            assertHides(shown, "made-up-arg-000")
        }
    }

    @Test fun aNameIsReadSegmentBySegmentNotByWhatItHappensToContain() {
        // `min` in ADMIN and `count` in ACCOUNT count nothing; `file` in profile is no place.
        assertEquals("made-up-command ADMIN_PASSWORD=$mask --account-key $mask --auth-profile $mask TOKEN_PROFILE=$mask --admin.token=$mask",
            line("made-up-command", "ADMIN_PASSWORD=123456", "--account-key", "99887766", "--auth-profile", "made-up-arg-000",
                "TOKEN_PROFILE=made-up-arg-111", "--admin.token=4242"))
        // The real ones are still kept.
        assertEquals("made-up-command --max-tokens 4096 --password-file /made/up --token.limit=5 MAX_TOKENS=8 KEY_PATH=/made/up",
            line("made-up-command", "--max-tokens", "4096", "--password-file", "/made/up", "--token.limit=5", "MAX_TOKENS=8", "KEY_PATH=/made/up"))
        // `file`, `path` or `dir` has to be the last segment.
        assertEquals("made-up-command --file-token $mask PATH_SECRET=$mask", line("made-up-command", "--file-token", "made-up-arg-000", "PATH_SECRET=made-up-arg-111"))
    }

    @Test fun quotesAroundAWordDoNotHideItFromTheRules() {
        assertEquals("made-up-command '$mask' --name 'plain'".replace("'$mask'", "'TOKEN=$mask'"),
            line("made-up-command", "'TOKEN=made-up-arg-000'", "--name", "'plain'"))
        assertEquals("made-up-command \"--api-key\" \"$mask\" \"--token=$mask\" 'Authorization:$mask' '$mask'",
            line("made-up-command", "\"--api-key\"", "\"made-up-arg-000\"", "\"--token=made-up-arg-111\"", "'Authorization:Bearer'", "'made-up-arg-222'"))
        assertEquals("made-up-command \"https://$mask@mcp.stub.invalid/?k=$mask\"", line("made-up-command", "\"https://u:p@mcp.stub.invalid/?k=made-up-arg-000\""))
        assertEquals("made-up-command ' \"", line("made-up-command", "'", "\""))
    }

    @Test fun aSecretThatBeginsWithADashIsStillTheValueOfItsFlag() {
        assertEquals("made-up-command --token $mask --port 80", line("made-up-command", "--token", "-made-up-arg-000", "--port", "80"))
        assertEquals("made-up-command -p $mask Bearer $mask", line("made-up-command", "-p", "-made-up-arg-000", "Bearer", "-made-up-arg-111"))
        // Two dashes start another flag: the first one had no value.
        assertEquals("made-up-command --token --verbose", line("made-up-command", "--token", "--verbose"))
    }

    @Test fun userAndPasswordFlags() {
        assertEquals("curl -u made-up-user:$mask --user other:$mask -u alone --user=third:$mask",
            line("curl", "-u", "made-up-user:made-up-arg-000", "--user", "other:made-up-arg-111", "-u", "alone", "--user=third:made-up-arg-222"))
        // `-p` is a password as often as a port: a number is kept, anything else hidden.
        assertEquals("made-up-command -p 8080 -p $mask", line("made-up-command", "-p", "8080", "-p", "made-up-arg-000"))
    }

    @Test fun whatIsNotASecretIsNotHidden() {
        // A flag without a value: followed by another flag, or by nothing.
        assertEquals("made-up-command --auth --token $mask --port 80", line("made-up-command", "--auth", "--token", "made-up-arg-000", "--port", "80"))
        assertEquals("made-up-command --no-auth --verbose", line("made-up-command", "--no-auth", "--verbose"))
        assertEquals("made-up-command --token", line("made-up-command", "--token"))
        // A number after a name that counts something.
        assertEquals("made-up-command --max-tokens 4096 --token-limit=10 --session-timeout 30 MAX_TOKENS=8",
            line("made-up-command", "--max-tokens", "4096", "--token-limit=10", "--session-timeout", "30", "MAX_TOKENS=8"))
        assertEquals("made-up-command --max-tokens $mask", line("made-up-command", "--max-tokens", "made-up-arg-000"))
        // A name that says its value is a place, not the secret.
        assertEquals("made-up-command --key-file /made/up.pem --token-path=/made/up --credentials-dir ./made KEY_FILE=/made/up.pem",
            line("made-up-command", "--key-file", "/made/up.pem", "--token-path=/made/up", "--credentials-dir", "./made", "KEY_FILE=/made/up.pem"))
        // A reference names a variable; it does not hold its value.
        assertEquals("made-up-command --api-key \$\$MADE_UP --token=\$\$MADE_UP MADE_UP=\$\$MADE_UP Authorization:\$\$MADE_UP",
            line("made-up-command", "--api-key", "\$\$MADE_UP", "--token=\$\$MADE_UP", "MADE_UP=\$\$MADE_UP", "Authorization:\$\$MADE_UP"))
    }

    @Test fun addressesAmongTheArgumentsAreMasked() {
        val shown = line("npx", "made-up-remote", "https://u:p@mcp.stub.invalid/sse?api_key=made-up-arg-000", "Accept:text/plain",
            "u:made-up-arg-111@db.stub.invalid/x")
        assertEquals("npx made-up-remote https://$mask@mcp.stub.invalid/sse?api_key=$mask Accept:text/plain $mask@db.stub.invalid/x", shown)
        assertHides(shown, "made-up-arg-000", "made-up-arg-111", "u:p")
    }

    // A parse failure in a log line

    @Test fun aParseFailureIsItsClassAndItsPositionAndNothingOfTheText() {
        // The platform's parser ends its message with the whole text it was given.
        val platform = org.json.JSONException(
            "Unterminated object at character 71 of {\"mcpServers\":{\"made-up\":{\"headers\":{\"X-Made-Up\":\"made-up-header-000\" oops")
        assertEquals("JSONException at character 71", SecretRedaction.parseFailure(platform))
        // Text that is JSON but of the wrong kind is quoted at the start of the message, without a position.
        val mismatch = org.json.JSONException("Value made-up-header-000 of type java.lang.String cannot be converted to JSONObject")
        assertEquals("JSONException", SecretRedaction.parseFailure(mismatch))
        assertEquals("IllegalStateException", SecretRedaction.parseFailure(IllegalStateException()))
        // Only digits are ever taken from a message, also when the quoted text imitates a position.
        val imitation = org.json.JSONException("Value at character made-up-header-000 of type java.lang.String cannot be converted")
        assertEquals("JSONException", SecretRedaction.parseFailure(imitation))
    }

    @Test fun aRealParseFailureCarriesNothingOfItsInput() {
        for (text in listOf("{\"X-Made-Up\":\"made-up-header-000\" oops", "\"made-up-header-000\"", "made-up-header-000", "{\"a\":made-up-header-000")) {
            val failure = runCatching { org.json.JSONObject(text) }.exceptionOrNull() ?: continue
            val logged = SecretRedaction.parseFailure(failure)
            assertTrue(logged, logged.startsWith("JSONException"))
            assertHides(logged, "made-up", "X-Made-Up", "oops")
        }
    }
}
