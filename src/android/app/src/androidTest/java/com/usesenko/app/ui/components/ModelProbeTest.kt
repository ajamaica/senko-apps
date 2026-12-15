package com.usesenko.app.ui.components

import androidx.activity.ComponentActivity
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.data.db.ProviderDatabase
import com.usesenko.app.data.model.*
import com.usesenko.app.data.repository.ProviderRepository
import com.usesenko.app.ui.theme.SenkoTheme
import java.net.ServerSocket
import java.net.InetAddress
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ModelProbeTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()

    @Test fun resultCardsAutoStartRerunAndCancelOnDismiss() {
        var starts = 0
        var cancellations = 0
        var visible by mutableStateOf(true)
        compose.setContent {
            SenkoTheme {
                if (visible) ModelProbeSheet("Fixture", "test", listOf(QuickTestKind.TEXT, QuickTestKind.IMAGE_GEN), { visible = false }) { kind ->
                    starts++
                    try { delay(600) } catch (e: CancellationException) { cancellations++; throw e }
                    if (kind == QuickTestKind.TEXT) QuickTestState.TextReply("Fixture reply") else QuickTestState.ImageReply(byteArrayOf(1, 2, 3))
                }
            }
        }
        compose.onNodeWithTag("probe.rerun").assertIsNotEnabled()
        compose.waitUntil(5000) { starts == 2 }
        compose.waitUntil(5000) { compose.onAllNodesWithText("Fixture reply").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("probe.rerun").assertIsEnabled().performClick()
        compose.waitUntil(5000) { starts == 4 }
        compose.onNodeWithTag("probe.rerun").assertIsNotEnabled()
        compose.onNodeWithText("Done").performClick()
        compose.waitUntil(5000) { cancellations == 2 }
        compose.onNodeWithTag("probe.rerun").assertDoesNotExist()
    }

    @Test fun aRecreationKeepsTheResultAndSendsNothingAgain() {
        var starts = 0
        val restoration = androidx.compose.ui.test.junit4.StateRestorationTester(compose)
        restoration.setContent {
            SenkoTheme {
                ModelProbeSheet("Fixture", "made-up-model", listOf(QuickTestKind.TEXT), {}) {
                    starts++
                    QuickTestState.TextReply("Fixture reply")
                }
            }
        }
        compose.waitUntil(5000) { compose.onAllNodesWithText("Fixture reply").fetchSemanticsNodes().isNotEmpty() }
        restoration.emulateSavedInstanceStateRestore()
        compose.waitUntil(5000) { compose.onAllNodesWithText("Fixture reply").fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
        assertEquals("the probe is not sent again", 1, starts)
    }

    @Test fun aSheetItsParentRemovesStopsItsRun() {
        var cancellations = 0
        var started = 0
        var visible by mutableStateOf(true)
        compose.setContent {
            SenkoTheme {
                if (visible) ModelProbeSheet("Fixture", "made-up-model", listOf(QuickTestKind.IMAGE_GEN), {}, key = "provider-a/made-up-model") {
                    started++
                    try { delay(60_000) } catch (e: CancellationException) { cancellations++; throw e }
                    QuickTestState.TextReply("never")
                }
            }
        }
        compose.waitUntil(5000) { started == 1 }
        // Not a recreation: the parent drops the sheet (the picker closed, the page left).
        compose.runOnIdle { visible = false }
        compose.waitUntil(5000) { cancellations == 1 }
    }

    @Test fun providerContractsUseLoopbackOnlyAndAllowKeylessEndpoints() = runBlocking {
        val context = compose.activity
        val db = Room.inMemoryDatabaseBuilder(context, ProviderDatabase::class.java).build()
        val prefsName = "probe-contract-" + System.nanoTime()
        val prefs = context.getSharedPreferences(prefsName, 0)
        val repo = ProviderRepository(context, prefs, db.providerConfigDao(), false)
        val server = ProbeServer()
        try {
            repo.addInstance(ProviderInstance("fixture", "Fixture", ProviderType.openAI, ProviderCredential.apiKey,
                customBaseURL = "http://127.0.0.1:${server.port}", imageEndpointMode = ImageEndpointMode.imagesGenerations))
            val entry = ModelEntry("fixture", LLMModel("whisper-1", "Fixture", "Fixture"))
            server.responses.put("data: {\"choices\":[{\"delta\":{\"content\":\" hello \"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".toByteArray())
            assertEquals(QuickTestState.TextReply("hello"), performTest(QuickTestKind.TEXT, entry, repo, context))
            val text = server.request()
            assertTrue(text.first.contains("/chat/completions"))
            val json = JSONObject(text.second)
            assertEquals(128, json.getInt("max_completion_tokens"));assertFalse(json.has("temperature"))
            assertEquals("whisper-1", json.getString("model"))
            assertEquals(1, json.getJSONArray("messages").length())
            assertEquals(ProbeRequestText.greeting, json.getJSONArray("messages").getJSONObject(0).getString("content"))
            server.responses.put("""{"data":[{"b64_json":"AQID"}]}""".toByteArray())
            val image = performTest(QuickTestKind.IMAGE_GEN, entry, repo, context) as QuickTestState.ImageReply
            assertArrayEquals(byteArrayOf(1, 2, 3), image.data)
            val imageRequest = server.request();assertTrue(imageRequest.first.contains("/images/generations"))
            val imageJson = JSONObject(imageRequest.second)
            assertEquals(ProbeRequestText.picture, imageJson.getString("prompt"));assertEquals(1, imageJson.getInt("n"))
            assertEquals("1024x1024", imageJson.getString("size"));assertFalse(imageJson.has("quality"))
            server.responses.put(byteArrayOf(1, 2, 3, 4))
            assertArrayEquals(byteArrayOf(1, 2, 3, 4), (performTest(QuickTestKind.SPEECH_OUT, entry, repo, context) as QuickTestState.AudioReply).data)
            val speech = server.request();assertTrue(speech.first.contains("/audio/speech"))
            val speechJson = JSONObject(speech.second)
            assertEquals("whisper-1", speechJson.getString("voice"));assertEquals("whisper-1", speechJson.getString("model"))
            assertEquals(ProbeRequestText.speech, speechJson.getString("input"))
            server.responses.put("""{"text":" recognized "}""".toByteArray())
            val transcript = performTest(QuickTestKind.TRANSCRIPTION, entry, repo, context, clip = { byteArrayOf(1, 2, 3) }) as QuickTestState.TextReply
            assertTrue(transcript.text.contains("recognized"))
            val asr = server.request();assertTrue(asr.first.contains("/audio/transcriptions"))
            fun field(name: String): String = asr.second.split("\r\n--")
                .single { it.substringBefore("\r\n\r\n").contains("name=\"$name\"") }
                .substringAfter("\r\n\r\n").trimEnd('\r', '\n')
            assertEquals("whisper-1", field("model"))
            assertEquals("en", field("language"))
            val noClip = performTest(QuickTestKind.TRANSCRIPTION, entry, repo, context, clip = { null })
            assertTrue(noClip is QuickTestState.Failure)
            assertTrue(performTest(QuickTestKind.TEXT, entry.copy(providerInstanceId = "missing"), repo, context) is QuickTestState.Failure)
        } finally { server.close();db.close();context.deleteSharedPreferences(prefsName) }
    }

    @Test fun nativeAudioOwnersReleaseFilesAndCancelledSynthesis() = runBlocking {
        val context = compose.activity
        fun files() = context.cacheDir.listFiles().orEmpty().filter { it.name.startsWith("senko-probe-") }.map { it.name }.toSet()
        val before = files()
        val bytes = java.io.ByteArrayOutputStream().apply {
            fun word(value: Int, size: Int) { repeat(size) { write(value shr (it * 8) and 255) } }
            write("RIFF".toByteArray());word(356,4);write("WAVEfmt ".toByteArray());word(16,4);word(1,2);word(1,2)
            word(16000,4);word(32000,4);word(2,2);word(16,2);write("data".toByteArray());word(320,4);write(ByteArray(320))
        }.toByteArray()
        withContext(Dispatchers.Main) { val player = ProbePlayback(context, bytes);assertTrue(player.play {});player.close() }
        val job = launch { ModelProbeAudio.synthesize(context, "Synthetic offline test") }
        delay(50);job.cancelAndJoin()
        assertEquals(before, files())
    }
}

/** Tiny loopback HTTP fixture; no provider account, external network or dependency. */
private class ProbeServer : AutoCloseable {
    private val socket = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
    val port get() = socket.localPort
    val responses = LinkedBlockingQueue<ByteArray>()
    private val requests = LinkedBlockingQueue<Pair<String, String>>()
    private val worker = Thread {
        try { while (!socket.isClosed) socket.accept().use { client ->
            client.soTimeout = 5000
            val input = client.getInputStream()
            val header = StringBuilder()
            while (!header.endsWith("\r\n\r\n")) { val byte = input.read();check(byte >= 0);header.append(byte.toChar()) }
            val size = header.lines().firstOrNull { it.startsWith("Content-Length:", true) }?.substringAfter(':')?.trim()?.toInt() ?: 0
            val body = ByteArray(size);var offset = 0
            while (offset < size) { val n = input.read(body, offset, size - offset);check(n > 0);offset += n }
            requests.put(header.lineSequence().first() to body.toString(Charsets.UTF_8))
            val response = responses.poll(5, TimeUnit.SECONDS) ?: error("Missing fixture response")
            val contentType = if (response.toString(Charsets.UTF_8).startsWith("data:")) "text/event-stream" else "application/json"
            client.getOutputStream().apply {
                write("HTTP/1.1 200 OK\r\nContent-Type: $contentType\r\nContent-Length: ${response.size}\r\nConnection: close\r\n\r\n".toByteArray());write(response);flush()
            }
        } } catch (_: java.net.SocketException) { }
    }.apply { isDaemon = true;start() }
    fun request(): Pair<String, String> = requests.poll(5, TimeUnit.SECONDS) ?: error("No loopback request")
    override fun close() { socket.close();worker.join(1000) }
}
