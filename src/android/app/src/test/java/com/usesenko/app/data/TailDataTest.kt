package com.usesenko.app.data

import android.database.Cursor
import com.usesenko.app.backup.BackupCategory
import com.usesenko.app.backup.BackupCompressionProbe
import com.usesenko.app.backup.BackupException
import com.usesenko.app.backup.BackupFormat
import com.usesenko.app.backup.BackupImporter
import com.usesenko.app.backup.BackupManifest
import com.usesenko.app.backup.BackupPackageReader
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.data.db.toProviderConfig
import com.usesenko.app.data.db.toSnapshot
import com.usesenko.app.data.model.withInferredVoiceModality
import com.usesenko.app.data.model.LLMError
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.LLMUsage
import com.usesenko.app.data.model.ModelEntry
import com.usesenko.app.data.model.ModelOverrides
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.model.SystemVoiceEntries
import com.usesenko.app.data.model.SystemVoiceIds
import com.usesenko.app.data.model.ThinkingLevel
import com.usesenko.app.data.repository.ChatRepository
import com.usesenko.app.data.repository.SkillDocumentCodec
import com.usesenko.app.data.repository.SkillRegistryLoader
import com.usesenko.app.data.repository.SkillRepository
import java.io.File
import java.lang.reflect.Proxy
import java.nio.file.Files
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

/**
 * Contract for the data, backup and storage holes of `docs/cleanroom/android/tail-data.md`.
 * Made-up records only; no database, network or configuration from the build machine.
 */
class TailDataTest {

    // --- Hole: signatures that mark already-compressed content ---------------------------------

    private fun padded(head: ByteArray, size: Int = 4096): ByteArray = ByteArray(size).also { head.copyInto(it) }
    private fun bytes(vararg values: Int) = ByteArray(values.size) { values[it].toByte() }

    private val storedSignatures = mapOf(
        "jpeg" to bytes(0xFF, 0xD8, 0xFF),
        "png" to bytes(0x89, 0x50, 0x4E, 0x47),
        "gif" to bytes(0x47, 0x49, 0x46, 0x38),
        "riff" to bytes(0x52, 0x49, 0x46, 0x46),
        "zip" to bytes(0x50, 0x4B, 0x03, 0x04),
        "pdf" to bytes(0x25, 0x50, 0x44, 0x46),
        "mp3 tag" to bytes(0x49, 0x44, 0x33),
        "mp3 frame" to bytes(0xFF, 0xFB),
        "ogg" to bytes(0x4F, 0x67, 0x67, 0x53),
        "flac" to bytes(0x66, 0x4C, 0x61, 0x43),
        "matroska" to bytes(0x1A, 0x45, 0xDF, 0xA3),
        "bzip2" to bytes(0x42, 0x5A, 0x68),
        "gzip" to bytes(0x1F, 0x8B),
        "xz" to bytes(0xFD, 0x37, 0x7A, 0x58, 0x5A),
        "7z" to bytes(0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C),
        "rar" to bytes(0x52, 0x61, 0x72, 0x21),
    )

    @Test fun compressedFormatsAreStoredEvenWhenTheRestWouldDeflate() {
        BackupCompressionProbe().use { probe ->
            for ((name, head) in storedSignatures) {
                val data = padded(head)
                assertTrue(name, probe.shouldStore(data, data.size))
            }
        }
    }

    @Test fun aSignatureNeedsEveryByteAndOnlyCountsAtTheStart() {
        BackupCompressionProbe().use { probe ->
            for ((name, head) in storedSignatures) {
                val nearMiss = padded(head).also { it[head.size - 1] = (it[head.size - 1] + 1).toByte() }
                assertFalse("$name with its last byte changed", probe.shouldStore(nearMiss, nearMiss.size))
                val shifted = ByteArray(4096).also { head.copyInto(it, 16) }
                assertFalse("$name not at offset 0", probe.shouldStore(shifted, shifted.size))
            }
        }
    }

    @Test fun plainCompressibleDataIsDeflatedAndEmptyDataIsStored() {
        BackupCompressionProbe().use { probe ->
            val text = "made-up text that repeats. ".repeat(200).toByteArray()
            assertFalse(probe.shouldStore(text, text.size))
            assertTrue(probe.shouldStore(ByteArray(8), 0))
            val ftyp = padded(bytes(0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70))
            assertTrue(probe.shouldStore(ftyp, ftyp.size))
        }
    }

    // --- Hole: report totals --------------------------------------------------------------------

    @Test fun reportTotalsSumEveryCategoryAndFollowLaterChanges() {
        val first = BackupImporter.CategoryReport("chats", imported = 2, updated = 1, skipped = 3, missingBlobs = 1, unreadable = 9)
        val second = BackupImporter.CategoryReport("skills", imported = 5, missingBlobs = 2, credentialsRestored = 4)
        val report = BackupImporter.Report("made-up", null, null, categories = mutableListOf(first, second))
        assertEquals(7, report.totalImported)
        assertEquals(1, report.totalUpdated)
        assertEquals(3, report.totalSkipped)
        assertEquals(3, report.totalMissingBlobs)
        second.updated = 6; first.skipped = 0
        report.categories += BackupImporter.CategoryReport("memory", imported = 1)
        assertEquals(8, report.totalImported)
        assertEquals(7, report.totalUpdated)
        assertEquals(0, report.totalSkipped)
        val empty = BackupImporter.Report("made-up", null, null)
        assertEquals(listOf(0, 0, 0, 0), listOf(empty.totalImported, empty.totalUpdated, empty.totalSkipped, empty.totalMissingBlobs))
    }

    // --- Hole: the manifest's bytes ---------------------------------------------------------------

    private fun tempDir(): File = Files.createTempDirectory("tail-data").toFile().also { it.deleteOnExit() }

    @Test fun aPackageWithoutAManifestIsRefusedWithThisMessage() {
        val root = tempDir()
        try {
            for (read in listOf<(BackupPackageReader) -> Any>({ it.manifestBytes() }, { it.readManifest() })) {
                try {
                    read(BackupPackageReader(root)); fail("expected a refusal")
                } catch (error: BackupException) {
                    assertEquals("Package has no manifest.json", error.message)
                    assertNull(error.cause)
                }
            }
            assertFalse(BackupPackageReader(root).isEncrypted)
        } finally { root.deleteRecursively() }
    }

    @Test fun manifestBytesAreTheFileExactlyAndAreReadAgainEachTime() {
        val root = tempDir()
        try {
            val file = File(root, "manifest.json")
            val first = "{\"format\":\"${BackupFormat.CURRENT}\",\"backup_id\":\"made-up\"}\n".toByteArray()
            file.writeBytes(first)
            val reader = BackupPackageReader(root)
            assertArrayEquals(first, reader.manifestBytes())
            val second = "{\"format\":\"${BackupFormat.CURRENT}\",\"backup_id\":\"changed\"}".toByteArray()
            file.writeBytes(second)
            assertArrayEquals(second, reader.manifestBytes())
            assertEquals("changed", reader.readManifest().backupId)
        } finally { root.deleteRecursively() }
    }

    @Test fun aManifestAnExistingInstallWroteStillLoads() {
        val stored = """{"format":"${BackupFormat.CURRENT}","created_at":"2026-01-02T03:04:05Z","app":{"platform":"ios","version":"2.0","build":"1"},
            "device_name":"Made-up phone","backup_id":"b-1","categories":{"chats":{"entries":3,"bytes":10,"messages":7}},
            "limits":{"max_file_bytes":5,"skipped_files":1,"skipped_bytes":2},"integrity":{"chats/a.jsonl":"00"},"extra_key":true}"""
        val manifest = BackupFormat.json.decodeFromString(BackupManifest.serializer(), stored)
        assertEquals("b-1", manifest.backupId)
        assertEquals("Made-up phone", manifest.deviceName)
        assertEquals(7, manifest.categories.getValue("chats").messages)
        assertEquals(BackupManifest.Limits(5, 1, 2), manifest.limits)
        val defaults = BackupFormat.json.decodeFromString(BackupManifest.serializer(), "{}")
        assertEquals("Unknown device", defaults.deviceName)
        assertEquals(BackupFormat.CURRENT, defaults.format)
        assertEquals("chats", BackupCategory.CHATS.key)
    }

    // --- Hole: refreshing a session's preview ----------------------------------------------------

    private class DaoCall(val name: String, val args: List<Any?>)

    /** A chat store that records what it is asked and answers from [answers] by method name. */
    private fun recordingDao(calls: MutableList<DaoCall>, answers: Map<String, Any?> = emptyMap()): ChatDao =
        Proxy.newProxyInstance(ChatDao::class.java.classLoader, arrayOf(ChatDao::class.java)) { _, method, args ->
            val values = args.orEmpty().filterNot { it is kotlin.coroutines.Continuation<*> }
            calls += DaoCall(method.name, values)
            when {
                method.name in answers -> answers[method.name]
                method.name == "toString" -> "recording dao"
                else -> Unit
            }
        } as ChatDao

    @Test fun aPreviewIsWrittenWithTheTimeOfTheCall() = runBlocking {
        val calls = mutableListOf<DaoCall>()
        val repository = ChatRepository(recordingDao(calls))
        val before = System.currentTimeMillis()
        repository.updateSessionPreview("s-1", """[{"type":"text","value":"Made-up reply text"}]""")
        val after = System.currentTimeMillis()
        val call = calls.single()
        assertEquals("updateLastMessage", call.name)
        assertEquals("s-1", call.args[0])
        assertEquals("Made-up reply text", call.args[1])
        val stamp = call.args[2] as Long
        assertTrue(stamp in before..after)
    }

    @Test fun nothingToPreviewLeavesTheSessionUntouched() = runBlocking {
        val calls = mutableListOf<DaoCall>()
        val repository = ChatRepository(recordingDao(calls))
        repository.updateSessionPreview("s-1", "[]")
        repository.updateSessionPreview("s-1", """[{"type":"toolResult","value":{"toolUseId":"t","output":"x","success":true}}]""")
        repository.updateSessionPreview("s-1", """[{"type":"text","value":"   "}]""")
        assertTrue(calls.map { it.name }.toString(), calls.isEmpty())
    }

    @Test fun aPreviewUsesTheSameRuleAsAnAppendedRow() = runBlocking {
        val calls = mutableListOf<DaoCall>()
        val repository = ChatRepository(recordingDao(calls))
        val parts = """[{"type":"mediaRef","value":{"id":"m","relativePath":"a/b.png","mimeType":"image/png"}}]"""
        repository.updateSessionPreview("s-2", parts)
        assertEquals(ChatRepository.extractTextPreview(parts), calls.single().args[1])
        assertEquals("[Image]", calls.single().args[1])
    }

    // --- Hole: a model entry's effective model ----------------------------------------------------

    private val base = LLMModel(
        "made-up-model", "Made Up", "Lab", contextWindow = 1000, maxOutputTokens = 100, supportsReasoning = false,
        interleavedReasoningField = "reasoning", reasoningEffortValues = listOf("low", "high"), declaresNoEffortTiers = true,
        inputModalities = listOf("text"), outputModalities = listOf("text"),
    )

    @Test fun anEntryWithoutOverridesUsesItsBaseModel() {
        val entry = ModelEntry("p", base)
        assertEquals(base, entry.model)
        val onlyThinkingCap = ModelEntry("p", base, ModelOverrides(maxThinkingLevel = ThinkingLevel.LOW))
        assertEquals(base, onlyThinkingCap.model)
    }

    @Test fun everySetOverrideReplacesItsFieldAndNothingElseChanges() {
        val overrides = ModelOverrides(
            displayName = "Renamed", maxOutputTokens = 7, contextWindow = 9, supportsReasoning = true,
            inputModalities = listOf("text", "image"), outputModalities = listOf("audio"), maxThinkingLevel = ThinkingLevel.HIGH,
        )
        val model = ModelEntry("p", base, overrides).model
        assertEquals(
            base.copy(displayName = "Renamed", maxOutputTokens = 7, contextWindow = 9, supportsReasoning = true,
                inputModalities = listOf("text", "image"), outputModalities = listOf("audio")),
            model,
        )
        for ((partial, expected) in listOf(
            ModelOverrides(displayName = "Only name") to base.copy(displayName = "Only name"),
            ModelOverrides(maxOutputTokens = 1) to base.copy(maxOutputTokens = 1),
            ModelOverrides(contextWindow = 2) to base.copy(contextWindow = 2),
            ModelOverrides(supportsReasoning = true) to base.copy(supportsReasoning = true),
            ModelOverrides(inputModalities = emptyList()) to base.copy(inputModalities = emptyList()),
            ModelOverrides(outputModalities = listOf("image")) to base.copy(outputModalities = listOf("image")),
        )) assertEquals(partial.toString(), expected, ModelEntry("p", base, partial).model)
    }

    @Test fun anEntryAsAnExistingInstallStoredItDecodesToTheSameModel() {
        val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }
        val stored = """{"providerInstanceId":"p","model":{"id":"m","displayName":"M","provider":"Lab","contextWindow":10},
            "overrides":{"displayName":"Mine"},"uuid":"u-1","userModifiedAt":"2026-01-02T03:04:05Z"}"""
        val entry = json.decodeFromString(ModelEntry.serializer(), stored)
        assertEquals("u-1", entry.id)
        assertEquals("Mine", entry.model.displayName)
        assertEquals(10, entry.model.contextWindow)
    }

    // --- Holes: three error messages ---------------------------------------------------------------

    @Test fun decodingCancelledAndUnknownErrorsSayThis() {
        val cause = IllegalStateException("made-up cause")
        val decoding = LLMError.DecodingError(cause)
        assertEquals("Decoding error: made-up cause", decoding.message)
        assertSame(cause, decoding.cause)
        assertEquals("Request was cancelled", LLMError.Cancelled().message)
        assertNull(LLMError.Cancelled().cause)
        val unknown = LLMError.Unknown(cause)
        assertEquals("Unknown error: made-up cause", unknown.message)
        assertSame(cause, unknown.cause)
        // A cause without a message is named by its kind, never by the word null.
        assertEquals("Unknown error", LLMError.Unknown(null).message)
        assertNull(LLMError.Unknown(null).cause)
        assertEquals("Unknown error: IllegalStateException", LLMError.Unknown(IllegalStateException()).message)
        assertEquals("Decoding error: RuntimeException", LLMError.DecodingError(RuntimeException()).message)
        assertEquals("Network error: SocketTimeoutException", LLMError.NetworkError(java.net.SocketTimeoutException()).message)
        assertEquals("Network error: offline", LLMError.NetworkError(java.io.IOException("offline")).message)
        assertEquals("Unknown error: Throwable", LLMError.Unknown(Throwable("")).message)
        for (error in listOf(decoding, LLMError.Cancelled(), unknown)) {
            assertFalse(error.isRetryable); assertFalse(error.isFallbackable); assertFalse(error.isNetworkError)
        }
        assertEquals(listOf("Decoding error", "Cancelled", "Unknown error"), listOf(decoding, LLMError.Cancelled(), unknown).map { it.fallbackReason })
    }

    // --- Hole: the provider that groups the system voice entries --------------------------------

    @Test fun theSystemVoiceGroupIsAnApiKeyInstanceUnderTheBuiltInId() {
        val before = System.currentTimeMillis()
        val instance = SystemVoiceEntries.syntheticInstance()
        val after = System.currentTimeMillis()
        assertTrue(instance.createdAt in before..after)
        assertEquals(
            ProviderInstance(SystemVoiceIds.BUILTIN_PROVIDER_ID, "System", ProviderType.openAI, ProviderCredential.apiKey, createdAt = instance.createdAt),
            instance,
        )
        assertEquals("Made-up label", SystemVoiceEntries.syntheticInstance("Made-up label").label)
        assertTrue(SystemVoiceEntries.isSystemEntryId(SystemVoiceEntries.syntheticInstance().id))
    }

    // --- Hole: a skill found on disk ---------------------------------------------------------------

    private fun emptyRows(): Cursor = Proxy.newProxyInstance(Cursor::class.java.classLoader, arrayOf(Cursor::class.java)) { _, method, _ ->
        when (method.name) { "moveToNext" -> false; "getCount" -> 0; "isClosed" -> true; else -> null }
    } as Cursor

    @Test fun aSkillFolderOnDiskBecomesASessionSkillWithTheLoadersClock() {
        val root = tempDir()
        try {
            File(root, "made-up-skill").mkdirs()
            File(root, "made-up-skill/SKILL.md").writeText("---\nname: Made Up\ndescription: Does made-up things\nversion: 9.9.9\n---\nBody line one\nBody line two\n")
            val inserted = mutableListOf<SkillRepository.Skill>()
            val infos = mutableListOf<String>()
            val document = File(root, "made-up-skill/SKILL.md").readText()
            val loaded = SkillRegistryLoader(root, { emptyRows() }, { _, _ -> }, { inserted += it }, clock = { 42L }, info = { infos += it }).load()
            val skill = loaded.single()
            assertEquals(listOf(skill), inserted)
            val parsed = SkillRepository.Skill(id = "made-up-skill", name = "Made Up", description = "Does made-up things",
                version = "9.9.9", importSource = SkillRepository.ImportSource.SESSION, body = SkillDocumentCodec.decode(document)!!.body,
                installedAt = 42, updatedAt = 42)
            assertEquals(parsed, skill)
            // Fixed after the rewrite (known bug 3): the version the document declares, not 1.0.0.
            assertEquals("9.9.9", skill.version)
            assertTrue(skill.isEnabled)
            assertNull(skill.sourceURL)
            assertEquals(0.0, skill.useCount, 0.0)
            assertTrue(skill.body, skill.body.contains("Body line one"))
            assertEquals(listOf("Auto-discovered skill: made-up-skill"), infos)
        } finally { root.deleteRecursively() }
    }

    // --- Hole: duplicating a session that is gone -------------------------------------------------

    @Test fun duplicatingAMissingSessionReturnsNullAndReadsNothingMore() = runBlocking {
        val calls = mutableListOf<DaoCall>()
        val manager = SessionForkManager(ChatRepository(recordingDao(calls, mapOf("getSession" to null))), filesDir = tempDir())
        assertNull(manager.duplicateSession("gone"))
        assertEquals(listOf("getSession"), calls.map { it.name })
        assertEquals(listOf<Any?>("gone"), calls.single().args)
    }

    @Test fun duplicatingAnEmptySessionReadsItsMessagesOnceThenCopies() = runBlocking {
        val calls = mutableListOf<DaoCall>()
        val source = ChatSessionEntity("src", "Made up", "model-a", 1, 2)
        val dao = recordingDao(calls, mapOf("getSession" to source, "messageCountForSession" to 0, "listCompactMarkers" to emptyList<Any>()))
        val copy = SessionForkManager(ChatRepository(dao), filesDir = tempDir()).duplicateSession("src")
        val names = calls.map { it.name }
        assertEquals("getSession", names.first())
        assertEquals(1, names.count { it == "messageCountForSession" })
        assertTrue(names.indexOf("messageCountForSession") < names.indexOf("insertSession"))
        val inserted = calls.first { it.name == "insertSession" }.args.single() as ChatSessionEntity
        assertEquals(copy, inserted.id)
        assertEquals("Made up (Copy)", inserted.title)
    }

    // --- Second pass: holes on names and contents the audit judged authored ---------------------

    @Test fun eachProviderTypeOffersItsVendorsBuiltInModels() {
        val expected = mapOf(
            com.usesenko.app.data.model.ProviderType.anthropic to LLMModel.allAnthropic,
            com.usesenko.app.data.model.ProviderType.gemini to LLMModel.allGemini,
            com.usesenko.app.data.model.ProviderType.openAI to LLMModel.allOpenAI,
            com.usesenko.app.data.model.ProviderType.openRouter to LLMModel.allOpenRouter,
            com.usesenko.app.data.model.ProviderType.xAI to LLMModel.allXAI,
            com.usesenko.app.data.model.ProviderType.kimiCode to LLMModel.allKimi,
        )
        for (type in com.usesenko.app.data.model.ProviderType.entries) {
            assertEquals(type.name, expected[type] ?: emptyList<LLMModel>(), type.builtInModels)
        }
        assertTrue(expected.values.all { it.isNotEmpty() })
    }

    @Test fun defaultGroupsAreStoredUnderTheseMetaKeys() {
        val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }
        val config = com.usesenko.app.data.model.ProviderConfig(
            defaultPrimaryGroupId = "g1", defaultSubGroupId = "g2", voiceInputGroupId = "g3",
            voiceOutputGroupId = "g4", visionGroupId = "g5",
        )
        val meta = config.toSnapshot(json, "hash").meta.associate { it.key to it.value }
        assertEquals(
            mapOf("default_primary_group_id" to "g1", "default_sub_group_id" to "g2", "voice_input_group_id" to "g3",
                "voice_output_group_id" to "g4", "vision_group_id" to "g5", "json_sync_hash" to "hash"),
            meta,
        )
        val unset = com.usesenko.app.data.model.ProviderConfig(visionGroupId = "only").toSnapshot(json)
        assertEquals(listOf("vision_group_id" to "only"), unset.meta.map { it.key to it.value })
    }

    @Test fun storedMetaRowsLoadIntoTheDefaultGroups() {
        val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }
        val rows = listOf("default_primary_group_id" to "p", "default_sub_group_id" to "s", "voice_input_group_id" to "vi",
            "voice_output_group_id" to "vo", "vision_group_id" to "v", "json_sync_hash" to "h", "unknown_key" to "x")
            .map { (k, v) -> com.usesenko.app.data.db.ProviderConfigMetaEntity(k, v) }
        val snapshot = com.usesenko.app.data.db.ProviderConfigSnapshot(emptyList(), emptyList(), emptyList(), emptyList(), rows)
        val config = snapshot.toProviderConfig(json)
        assertEquals(listOf("p", "s", "vi", "vo", "v"),
            listOf(config.defaultPrimaryGroupId, config.defaultSubGroupId, config.voiceInputGroupId, config.voiceOutputGroupId, config.visionGroupId))
    }

    @Test fun dedicatedVoiceModelsAreRecognisedByTheirNames() {
        fun inferred(id: String, name: String = id) = LLMModel(id, name, "p").withInferredVoiceModality()
        val recognition = listOf("audio") to listOf("text")
        val speech = listOf("text") to listOf("audio")
        for (id in listOf("whisper-1", "gpt-4o-transcribe", "x-speech-to-text", "speech2text", "asr-v1", "big-asr", "asr_v1", "big_asr",
            "stt-1", "grok-stt", "stt_1", "my_stt", "voice-input-1", "voice_input")) {
            val m = inferred(id); assertEquals(id, recognition, m.inputModalities to m.outputModalities)
        }
        for (id in listOf("gpt-4o-mini-tts", "x-text-to-speech", "text2speech", "audio-gen-1", "voice-output-1", "voice_output")) {
            val m = inferred(id); assertEquals(id, speech, m.inputModalities to m.outputModalities)
        }
        val byName = inferred("model-a", "Whisper Large"); assertEquals(recognition, byName.inputModalities to byName.outputModalities)
        assertEquals("recognition wins when both match", recognition, inferred("whisper-tts").let { it.inputModalities to it.outputModalities })
        val plain = LLMModel("plain-chat", "Plain", "p")
        assertSame(plain, plain.withInferredVoiceModality())
        val declared = LLMModel("whisper-1", "W", "p", inputModalities = listOf("text"))
        assertSame(declared, declared.withInferredVoiceModality())
    }

    @Test fun aDuplicateCanBeMadeWithPositionalRepositories() = runBlocking {
        val calls = mutableListOf<DaoCall>()
        val manager = SessionForkManager(ChatRepository(recordingDao(calls, mapOf("getSession" to null))), null, tempDir())
        assertNull(manager.duplicateSession("gone"))
    }

    // --- Stored formats the holes sit beside -------------------------------------------------------

    @Test fun storedUsageKeepsItsShape() {
        val json = kotlinx.serialization.json.Json { ignoreUnknownKeys = true }
        val usage = json.decodeFromString(LLMUsage.serializer(), """{"inputTokens":1,"outputTokens":2}""")
        assertEquals(LLMUsage(1, 2), usage)
    }

    // --- Hole: the file index's default scope ----------------------------------------------------

    /** The scope is a private constructor value with no accessor, so this test reads it by reflection. */
    @Test fun theFileIndexDefaultScopeRunsOnIOAndSurvivesAFailedChild() = runBlocking {
        val dir = Files.createTempDirectory("tail-data-mentions").toFile().also { it.deleteOnExit() }
        val index = FileMentionIndex(dir)
        val scope = FileMentionIndex::class.java.getDeclaredField("scope").apply { isAccessible = true }
            .get(index) as kotlinx.coroutines.CoroutineScope
        assertSame(kotlinx.coroutines.Dispatchers.IO, scope.coroutineContext[kotlin.coroutines.ContinuationInterceptor])
        val caught = mutableListOf<Throwable>()
        val handler = kotlinx.coroutines.CoroutineExceptionHandler { _, error -> synchronized(caught) { caught += error } }
        scope.launch(handler) { throw IllegalStateException("made-up scan failure") }.join()
        assertEquals(1, caught.size)
        assertTrue(scope.coroutineContext[kotlinx.coroutines.Job]!!.isActive)
        assertEquals("later", scope.async { "later" }.await())
    }
}
