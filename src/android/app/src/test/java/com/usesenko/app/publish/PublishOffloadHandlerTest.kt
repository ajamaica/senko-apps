package com.usesenko.app.publish

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.util.concurrent.atomic.AtomicInteger

/** Runs every case of the shared contract (src/shared/publish/fixtures/cases.json) through the command. */
class PublishOffloadHandlerTest {
    /** Plays a case's `backend` list: each call must be the next one expected. */
    private class ScriptedBackend(private val label: String, private val script: JSONArray) : PublishTransport {
        var next = 0
        override suspend fun send(call: PublishCall): PublishReply? {
            assertTrue("$label: unexpected call ${call.method} ${call.path}", next < script.length())
            val step = script.getJSONObject(next++)
            assertEquals("$label: method of call $next", step.getString("method"), call.method)
            assertEquals("$label: path of call $next", step.getString("path"), call.path)
            step.optJSONObject("body")?.let { subset("$label: body of call $next", it, call.fields ?: JSONObject()) }
            if (step.has("files")) assertEquals("$label: files of call $next", step.getInt("files"), call.files?.size)
            val status = step.getInt("status")
            return if (status == 0) null else PublishReply(status, step.opt("json").toString())
        }
    }

    private companion object {
        fun isNull(value: Any?) = value == null || value == JSONObject.NULL

        /** Everything in [expected] is in [actual] with the same value; lists must match item for item. */
        fun subset(label: String, expected: Any?, actual: Any?) {
            when {
                isNull(expected) -> assertTrue("$label: expected null, was $actual", isNull(actual))
                expected is JSONObject -> {
                    assertTrue("$label: expected an object, was $actual", actual is JSONObject)
                    for (key in expected.keys()) {
                        assertTrue("$label: missing \"$key\" in $actual", (actual as JSONObject).has(key))
                        subset("$label.$key", expected.get(key), actual.get(key))
                    }
                }
                expected is JSONArray -> {
                    assertTrue("$label: expected a list, was $actual", actual is JSONArray)
                    assertEquals("$label: length", expected.length(), (actual as JSONArray).length())
                    for (index in 0 until expected.length()) subset("$label[$index]", expected.get(index), actual.get(index))
                }
                expected is Number && actual is Number -> assertEquals(label, expected.toDouble(), actual.toDouble(), 0.0)
                else -> assertEquals(label, expected, actual)
            }
        }

        fun asked(request: PublishConsentRequest): JSONObject = JSONObject()
            .put("kind", request.kind.name.lowercase()).put("name", request.name)
            .put("folder", request.folder ?: JSONObject.NULL).put("url", request.url ?: JSONObject.NULL)
            .put("files", request.files).put("bytes", request.bytes).put("shows_terms", request.showsTerms)

        fun strings(array: JSONArray): List<String> = (0 until array.length()).map(array::getString)

        fun map(json: JSONObject): Map<String, String> = json.keys().asSequence().associateWith { json.getString(it) }
    }

    @Test fun everySharedCase() {
        val fixtures = PublishFixtures.cases
        val chat = fixtures.getString("chat")
        val cases = fixtures.getJSONArray("cases")
        assertEquals(61, cases.length())
        for (index in 0 until cases.length()) {
            val case = cases.getJSONObject(index)
            val label = case.getString("name")
            val argv = case.getJSONArray("argv").let { array -> (0 until array.length()).map(array::getString) }
            val links = PublishedAppLinks(null)
            for ((folder, app) in map(case.getJSONObject("links"))) links.set(app, chat, folder)
            case.optJSONObject("pending")?.let { pending ->
                for (folder in pending.keys()) {
                    val note = pending.getJSONObject(folder)
                    links.notePending(note.getString("name"), chat, folder, strings(note.getJSONArray("known")))
                }
            }
            val backend = ScriptedBackend(label, case.getJSONArray("backend"))
            val requests = ArrayList<PublishConsentRequest>()
            val consent = case.getString("consent")
            val standing = if (case.isNull("folder")) null else PublishFixtures.pack(case.getString("folder"))
            val environment = PublishEnvironment(
                chat = chat, backend = PublishBackend(backend), links = links,
                folder = { path -> standing?.takeIf { argv.getOrNull(1) == path }?.let(NioPublishDirectory::open) },
                ask = { request ->
                    requests.add(request)
                    when (consent) {
                        "accept" -> PublishConsentAnswer.ACCEPTED
                        "cancel" -> PublishConsentAnswer.CANCELLED
                        "needs_user" -> PublishConsentAnswer.NEEDS_USER
                        else -> { fail("$label: the sheet must not be shown"); PublishConsentAnswer.CANCELLED }
                    }
                },
                attended = { case.optBoolean("attended", true) },
                inFlight = PublishInFlight(),
            )

            val result = runBlocking { PublishCommand.run(argv, environment) }
            val envelope = result.envelope()
            val expect = case.getJSONObject("expect")

            assertEquals("$label: exit", expect.getInt("exit"), result.exit)
            assertEquals("$label: every expected backend call was made", case.getJSONArray("backend").length(), backend.next)
            assertEquals("$label: ok", result.exit == 0, envelope.getBoolean("ok"))
            assertEquals("$label: tool", "senko-publish", envelope.getString("tool"))
            expect.optJSONObject("data")?.let { subset("$label: data", it, envelope.opt("data")) }
            expect.optJSONObject("error")?.let { subset("$label: error", it, envelope.opt("error")) }
            if (result.exit != 0) assertTrue("$label: an error has a message", envelope.getJSONObject("error").getString("message").isNotBlank())
            if (consent == "none") assertTrue("$label: nothing was asked", requests.isEmpty())
            if (expect.has("asked")) {
                if (expect.isNull("asked")) assertTrue("$label: nothing was asked", requests.isEmpty())
                else {
                    assertEquals("$label: one sheet", 1, requests.size)
                    subset("$label: asked", expect.getJSONObject("asked"), asked(requests.single()))
                }
            }
            expect.optJSONObject("links_after")?.let { assertEquals("$label: links after", map(it), links.all(chat)) }
            expect.optJSONObject("pending_after")?.let { assertEquals("$label: pending after", map(it), links.allPending(chat)) }
            expect.optJSONObject("pending_known_after")?.let { known ->
                assertEquals(
                    "$label: pending known after",
                    known.keys().asSequence().associateWith { strings(known.getJSONArray(it)).sorted() },
                    links.allPendingKnown(chat).mapValues { it.value.sorted() },
                )
            }
        }
    }

    // Beyond the shared cases: the behaviours the plan's review list names.

    private val folder = "/var/senko/workspace/trip"
    private val deployed = """{"id":"app-1","url":"https://trip-x.apps.example","status":"active"}"""
    private fun account(apps: String = "") =
        """{"apps":[$apps],"limit":10,"terms_version":"2026-11","terms_accepted":true,"can_publish":true}"""

    private class Recorder(private val reply: (PublishCall) -> PublishReply?) : PublishTransport {
        val calls = java.util.Collections.synchronizedList(ArrayList<PublishCall>())
        override suspend fun send(call: PublishCall): PublishReply? { calls.add(call); return reply(call) }
        fun deploys() = calls.filter { it.path == "/v1/apps/deploy" }
    }

    private fun environment(
        transport: PublishTransport, links: PublishedAppLinks = PublishedAppLinks(null), chat: String = "chat-1",
        inFlight: PublishInFlight = PublishInFlight(), host: File? = PublishFixtures.pack("plain"),
        ask: suspend (PublishConsentRequest) -> PublishConsentAnswer = { PublishConsentAnswer.ACCEPTED },
    ) = PublishEnvironment(chat, PublishBackend(transport), links, { path -> host?.takeIf { path == folder }?.let(NioPublishDirectory::open) }, ask, inFlight = inFlight)

    @Test fun aSecondDeployOfAFolderWhileOneRunsIsTurnedAwayAtOnce() = runBlocking {
        val backend = Recorder { call -> if (call.method == "GET") PublishReply(200, account()) else PublishReply(200, deployed) }
        val sheets = AtomicInteger()
        val tap = CompletableDeferred<PublishConsentAnswer>()
        val shown = CompletableDeferred<Unit>()
        val environment = environment(backend, ask = { sheets.incrementAndGet(); shown.complete(Unit); tap.await() })

        val first = async(Dispatchers.Default) { PublishCommand.run(listOf("deploy", folder), environment) }
        withTimeout(5_000) { shown.await() }
        // The first is still waiting on its sheet. The second does not wait behind it.
        val second = withTimeout(5_000) { PublishCommand.run(listOf("deploy", "$folder/"), environment) }
        assertEquals(8, second.exit)
        assertEquals("deploy_in_progress", second.error!!.code)
        assertEquals(1, sheets.get())
        assertTrue(backend.deploys().isEmpty())

        tap.complete(PublishConsentAnswer.ACCEPTED)
        assertEquals(0, withTimeout(5_000) { first.await() }.exit)
        assertEquals(1, backend.deploys().size)

        // Once it is done the folder is free again.
        assertEquals(0, PublishCommand.run(listOf("deploy", folder), environment).exit)
        assertEquals(listOf(true, false), backend.deploys().map { it.fields!!.isNull("app_id") })
    }

    @Test fun aRunningDeployInOneChatDoesNotBlockAnother() = runBlocking {
        val backend = Recorder { call -> if (call.method == "GET") PublishReply(200, account()) else PublishReply(200, deployed) }
        val tap = CompletableDeferred<PublishConsentAnswer>()
        val shown = CompletableDeferred<Unit>()
        val inFlight = PublishInFlight()
        val first = async(Dispatchers.Default) {
            PublishCommand.run(listOf("deploy", folder), environment(backend, inFlight = inFlight, ask = { shown.complete(Unit); tap.await() }))
        }
        withTimeout(5_000) { shown.await() }
        assertEquals(0, PublishCommand.run(listOf("deploy", folder), environment(backend, chat = "chat-2", inFlight = inFlight)).exit)
        tap.complete(PublishConsentAnswer.CANCELLED)
        assertEquals(4, withTimeout(5_000) { first.await() }.exit)
    }

    @Test fun noScreenLockIsSaidPlainly() = runBlocking {
        val backend = Recorder { PublishReply(200, account()) }
        val result = PublishCommand.run(listOf("deploy", folder), environment(backend, ask = { PublishConsentAnswer.NEEDS_SCREEN_LOCK }))
        assertEquals(3, result.exit)
        assertEquals("needs_user", result.error!!.code)
        assertTrue(result.error!!.message!!.startsWith("Set a screen lock to publish while Shizuku is allowed"))
        assertTrue(backend.deploys().isEmpty())
    }

    @Test fun deletingTheChatOrTheFolderBreaksNothing() = runBlocking {
        val links = PublishedAppLinks(null)
        links.set("app-1", "deleted-chat", folder)
        val listed = account("""{"id":"app-1","name":"Trip","url":"https://trip-x.apps.example","status":"active","paused_reason":null,"updated_at":"t"}""")
        val backend = Recorder { call -> if (call.method == "GET") PublishReply(200, listed) else PublishReply(200, """{"id":"app-2","url":"https://b.apps.example","status":"active"}""") }

        // Another chat still lists the app, without a folder.
        val list = PublishCommand.run(listOf("list"), environment(backend, links, chat = "chat-2"))
        assertEquals(0, list.exit)
        assertTrue(list.data!!.getJSONArray("apps").getJSONObject(0).isNull("folder"))

        // The folder is gone in the chat that published it: a usage error, and the record stays.
        val gone = PublishCommand.run(listOf("deploy", folder), environment(backend, links, chat = "deleted-chat", host = null))
        assertEquals(2, gone.exit)

        // A new chat with a folder at the same path publishes a new app, with the sheet.
        var asked = 0
        val fresh = PublishCommand.run(listOf("deploy", folder), environment(backend, links, chat = "chat-2", ask = { asked++; PublishConsentAnswer.ACCEPTED }))
        assertEquals(0, fresh.exit)
        assertEquals(1, asked)
        assertTrue(backend.deploys().single().fields!!.isNull("app_id"))
        assertEquals("app-2", links.appId("chat-2", folder))
        assertEquals("app-1", links.appId("deleted-chat", folder))
    }

    @Test fun aFolderOutsideTheChatsFilesIsNeverResolved() = runBlocking {
        for (path in listOf("/etc", "/var/senko/memory", "/var/senko/workspace/../memory", "/var/senko/skills/x", "/var/senko/workspacex", "/")) {
            var resolved = false
            val environment = PublishEnvironment("chat-1", PublishBackend { fail("no call"); null }, PublishedAppLinks(null),
                { resolved = true; PublishFixtures.opened("plain") }, { PublishConsentAnswer.ACCEPTED }, inFlight = PublishInFlight())
            assertEquals(path, 2, PublishCommand.run(listOf("deploy", path), environment).exit)
            assertFalse(path, resolved)
        }
        assertEquals("/var/senko/workspace/trip", PublishCommand.guestFolder("trip/", "/var/senko/workspace"))
        assertEquals("/var/senko/workspace/trip", PublishCommand.guestFolder("/var/minis/workspace/./trip", "/"))
        assertEquals("/var/senko/mounts/vault/site", PublishCommand.guestFolder("/var/senko/mounts//vault/site/", "/"))
        assertNull(PublishCommand.guestFolder("/var/senko/mounts/vault/.", "/"))
        assertNull(PublishCommand.guestFolder(".", "/var/senko/workspace"))
        assertNull(PublishCommand.guestFolder("/var/senko/workspace/a/../b", "/"))
        assertNull(PublishCommand.guestFolder("../memory", "/var/senko/workspace"))
    }

    @Test fun nobodyThereMeansNoBackendCallForAnyChange() = runBlocking {
        for (argv in listOf(listOf("deploy", folder), listOf("deploy", folder, "--app", "app-1"), listOf("delete", "app-1"))) {
            val backend = Recorder { fail("no call"); null }
            val links = PublishedAppLinks(null).apply { set("app-1", "chat-1", folder) }
            val environment = PublishEnvironment("chat-1", PublishBackend(backend), links, { PublishFixtures.opened("plain") },
                { fail("no sheet"); PublishConsentAnswer.ACCEPTED }, attended = { false }, inFlight = PublishInFlight())
            val result = PublishCommand.run(argv, environment)
            assertEquals(argv.toString(), 3, result.exit)
            assertEquals("needs_user", result.error!!.code)
        }
        // Reading is not changing: list works with nobody there.
        val reading = Recorder { PublishReply(200, account()) }
        val environment = PublishEnvironment("chat-1", PublishBackend(reading), PublishedAppLinks(null), { null },
            { PublishConsentAnswer.ACCEPTED }, attended = { false }, inFlight = PublishInFlight())
        assertEquals(0, PublishCommand.run(listOf("list"), environment).exit)
    }

    @Test fun aLinkedAppThatDeployCannotFindButTheListHasKeepsItsLink() = runBlocking {
        val links = PublishedAppLinks(null).apply { set("app-1", "chat-1", folder) }
        val listed = account("""{"id":"app-1","name":"Trip","url":"https://trip-x.apps.example","status":"active","paused_reason":null,"updated_at":"t"}""")
        val backend = Recorder { call ->
            if (call.method == "GET") PublishReply(200, listed)
            else PublishReply(404, """{"error":{"code":"not_found","type":"senko_error","message":"No such app."}}""")
        }
        val result = PublishCommand.run(listOf("deploy", folder), environment(backend, links, ask = { fail("no sheet"); PublishConsentAnswer.ACCEPTED }))
        assertEquals(6, result.exit)
        assertEquals("app-1", links.appId("chat-1", folder))
        assertEquals(1, backend.deploys().size)
    }

    @Test fun aPendingFirstDeployPicksTheNewestUnlinkedAppOfThatName() = runBlocking {
        val links = PublishedAppLinks(null).apply {
            notePending("Trip", "chat-1", folder)
            set("taken", "chat-9", "/var/senko/workspace/other")
        }
        fun app(id: String, updated: String) = """{"id":"$id","name":"Trip","url":"https://$id.apps.example","status":"active","paused_reason":null,"updated_at":"$updated"}"""
        val listed = account(listOf(app("old", "2026-11-22T10:00:00+00:00"), app("taken", "2026-11-23T12:00:00+00:00"), app("new", "2026-11-23T10:00:00+00:00")).joinToString(","))
        val backend = Recorder { call -> if (call.method == "GET") PublishReply(200, listed) else PublishReply(200, """{"id":"new","url":"https://new.apps.example","status":"active"}""") }
        val asked = ArrayList<PublishConsentRequest>()
        val result = PublishCommand.run(listOf("deploy", folder, "--name", "Renamed"), environment(backend, links, ask = { asked.add(it); PublishConsentAnswer.ACCEPTED }))
        assertEquals(0, result.exit)
        assertEquals("new", backend.deploys().single().fields!!.getString("app_id"))
        // It has an address, and that address is about to serve something else: the sheet names it.
        assertEquals(PublishConsentRequest.Kind.REPLACE, asked.single().kind)
        assertEquals("https://new.apps.example", asked.single().url)
        assertEquals(emptyMap<String, String>(), links.allPending("chat-1"))
        assertEquals("new", links.appId("chat-1", folder))
    }

    @Test fun aRefusalWhileCatchingUpWithAPendingDeployKeepsTheNote() = runBlocking {
        val links = PublishedAppLinks(null).apply { notePending("Trip", "chat-1", folder) }
        val listed = account("""{"id":"app-1","name":"Trip","url":null,"status":"active","paused_reason":null,"updated_at":"t"}""")
        val backend = Recorder { call ->
            if (call.method == "GET") PublishReply(200, listed)
            else PublishReply(400, """{"error":{"code":"bad_import","type":"senko_error","message":"No."}}""")
        }
        assertEquals(7, PublishCommand.run(listOf("deploy", folder), environment(backend, links)).exit)
        // Dropping it now would make the next try publish a second app.
        assertEquals(mapOf(folder to "Trip"), links.allPending("chat-1"))
    }

    @Test fun anAdoptedAppWithNoAddressYetKeepsThePublishSheet() = runBlocking {
        val links = PublishedAppLinks(null).apply { notePending("Trip", "chat-1", folder, listOf("old")) }
        fun app(id: String) = """{"id":"$id","name":"Trip","url":null,"status":"active","paused_reason":null,"updated_at":"t"}"""
        val backend = Recorder { call -> if (call.method == "GET") PublishReply(200, account(app("old") + "," + app("lost"))) else PublishReply(200, deployed) }
        val asked = ArrayList<PublishConsentRequest>()
        val result = PublishCommand.run(listOf("deploy", folder), environment(backend, links, ask = { asked.add(it); PublishConsentAnswer.ACCEPTED }))
        assertEquals(0, result.exit)
        // "old" has the name too, but it was there before the lost attempt.
        assertEquals("lost", backend.deploys().single().fields!!.getString("app_id"))
        assertEquals(PublishConsentRequest.Kind.PUBLISH, asked.single().kind)
        assertNull(asked.single().url)
    }

    @Test fun theNoteOfALostFirstDeploySurvivesARestartWithItsIds() {
        val file = java.io.File.createTempFile("published-apps", ".json").apply { deleteOnExit() }
        PublishedAppLinks(file).notePending("Trip", "chat-1", folder, listOf("a", "b"))
        val reloaded = PublishedAppLinks(file)
        assertEquals("Trip", reloaded.pending("chat-1", folder)!!.name)
        assertEquals(listOf("a", "b"), reloaded.pending("chat-1", folder)!!.known)
    }

    @Test fun pausingByAddressWithNobodyThereAsksTheBackendNothing() = runBlocking {
        val backend = Recorder { fail("no call"); null }
        val environment = PublishEnvironment("chat-1", PublishBackend(backend), PublishedAppLinks(null), { null },
            { PublishConsentAnswer.ACCEPTED }, attended = { false }, inFlight = PublishInFlight())
        // A URL would need the list to find its id; even that is not fetched.
        for (verb in listOf("pause", "resume")) assertEquals(3, PublishCommand.run(listOf(verb, "https://trip-x.apps.example"), environment).exit)
    }

    @Test fun aUrlIsLookedUpBeforePausing() = runBlocking {
        val listed = account("""{"id":"app-1","name":"Trip","url":"https://trip-x.apps.example","status":"active","paused_reason":null,"updated_at":"t"}""")
        val backend = Recorder { call -> if (call.method == "GET") PublishReply(200, listed) else PublishReply(200, """{"id":"app-1","status":"paused","paused_reason":"owner"}""") }
        val result = PublishCommand.run(listOf("pause", "https://trip-x.apps.example/", "--compact"), environment(backend))
        assertEquals(0, result.exit)
        assertEquals(listOf("GET /v1/apps", "POST /v1/apps/app-1/pause"), backend.calls.map { "${it.method} ${it.path}" })
        // Something that is neither an id nor a listed URL never becomes part of a backend path.
        val unknown = Recorder { PublishReply(200, account()) }
        assertEquals(6, PublishCommand.run(listOf("pause", "../x/y"), environment(unknown)).exit)
        assertEquals(listOf("/v1/apps"), unknown.calls.map { it.path })
    }

    @Test fun helpAndMisusedOptions() = runBlocking {
        val none = environment(Recorder { fail("no call"); null })
        val help = PublishCommand.run(listOf("--help"), none)
        assertEquals(0, help.exit)
        assertTrue(help.help!!.contains("senko-publish deploy <folder>"))
        // What the system prompt leaves to the help.
        for (rule in listOf("20 MB", "1,000 files", "at most 1 MB", "ASSETS", "only as that single first line", "Server code cannot call other sites",
            "import { DurableObject } from \"cloudflare:workers\";", "senko-publish errors <app>", "--delete-class NAME", "not workspace itself")) {
            assertTrue(rule, help.help!!.contains(rule))
        }
        for (argv in listOf(
            listOf("deploy", folder, "--name"), listOf("deploy", folder, "--force"), listOf("deploy", folder, "extra"),
            listOf("list", "extra"), listOf("status"), listOf("delete", "a", "b"), listOf("list", "--name", "x"),
        )) assertEquals(argv.toString(), 2, PublishCommand.run(argv, none).exit)
    }
}
