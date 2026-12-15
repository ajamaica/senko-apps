package com.usesenko.app.ui.settings

import com.usesenko.app.R
import com.usesenko.app.agent.SoulFile
import com.usesenko.app.agent.SoulIcon
import com.usesenko.app.agent.SoulMDParser
import com.usesenko.app.agent.SoulMetadata
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.data.model.LLMModel
import com.usesenko.app.data.model.hasAudioInput
import com.usesenko.app.data.model.hasAudioOutput
import com.usesenko.app.data.repository.SkillRepository
import java.io.ByteArrayInputStream
import java.io.IOException
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract around the holes described in
 * docs/cleanroom/android/settings-skills-soul-holes.md.
 *
 * Every hole of this task is composable code, which a JVM test cannot run;
 * SettingsSkillsSoulHolesUiTest (instrumented) drives the holes themselves.
 * The tests here pin what the holes must fit into: the callable surface of
 * the six files, the resources the holes name, and the behaviour of the state
 * owners and helpers the holes call.
 */
class SettingsSkillsSoulHolesTest {

    // The callable surface of the six files, as the JVM sees it. A
    // composable's own parameters come before the composer the compiler adds;
    // a Dp is a float and a TextUnit is a long; a callback is a FunctionN.

    private fun surface(className: String): List<String> =
        Class.forName(className).declaredMethods
            .filter { Modifier.isPublic(it.modifiers) && Modifier.isStatic(it.modifiers) && !it.isSynthetic }
            .filterNot { it.name.contains("\$lambda") }
            .map(::describe)
            .sorted()

    private fun describe(method: Method): String {
        val own = method.parameterTypes.map { it.simpleName }.takeWhile { it != "Composer" }
        val composable = method.parameterTypes.any { it.simpleName == "Composer" }
        return (if (composable) "@Composable " else "") + method.name.substringBefore('-') +
            own.joinToString(", ", "(", ")") + ": " + method.returnType.simpleName
    }

    @Test fun contract_theSkillsFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable SkillDetailScreen(String, SkillRepository, Function0, Function2): void",
                "@Composable SkillFileViewerScreen(String, String, SkillRepository, Function0): void",
                "@Composable SkillImportSheet(SkillRepository, Function0, SkillImportActions): void",
                "@Composable SkillsManagementScreen(SkillRepository, Function0, Function1, Function0): void",
                "projectSkills(List, String, boolean, boolean): List",
                "readSkillBytes(InputStream, int): byte[]",
                "shareSkillZip(Context, File, Function0, Function1): boolean",
            ),
            surface("com.usesenko.app.ui.settings.SkillsManagementScreenKt"),
        )
    }

    @Test fun contract_theCatalogFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable SenkoSkillsBrowserScreen(SkillRepository, Function0): void",
                "@Composable SkillCatalogContent(SkillRepository, Function0, SkillCatalogClient): void",
                "decodeCatalog(byte[]): List",
                "isIosOnly(String): boolean",
            ),
            surface("com.usesenko.app.ui.settings.SenkoSkillsBrowserScreenKt"),
        )
    }

    @Test fun contract_theIdentityFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable SoulIconGlyph(String, float, long): void",
                "@Composable SoulSettingsScreen(Function0): void",
            ),
            surface("com.usesenko.app.ui.settings.SoulSettingsScreenKt"),
        )
    }

    @Test fun contract_theMemoryFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable MemoryFileEditScreen(String, boolean, MemoryRepository, Function0): void",
                "@Composable MemoryManagementScreen(MemoryRepository, Function0, Function2): void",
                "@Composable MemorySettingsContent(MemorySettingsState, Function0, Function2): void",
                "@Composable MemorySettingsEditorContent(String, boolean, MemorySettingsEditor, Function0, Function0): void",
            ),
            surface("com.usesenko.app.ui.settings.MemoryManagementScreenKt"),
        )
    }

    @Test fun contract_theAddSheetsFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable AddAgentLoopGroupsScreen(ProviderRepository, Function0): void",
                "@Composable AddAgentLoopModelsScreen(ProviderRepository, Function0): void",
            ),
            surface("com.usesenko.app.ui.settings.AgentLoopAddSheetsKt"),
        )
    }

    @Test fun contract_theVoiceServiceFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable ShadowVoiceDetailScreen(String, ProviderRepository, Function0): void",
                "voiceEndpointLabel(ProviderInstance): String",
            ),
            surface("com.usesenko.app.ui.settings.ShadowVoiceDetailScreenKt"),
        )
    }

    // The resources the hole entries name.

    @Test fun contract_theStringsTheHolesNameExist() {
        val ids = listOf(
            // hole 1
            R.string.filebrowser_sort_by, R.string.filebrowser_sort_name, R.string.filebrowser_sort_modified,
            R.string.filebrowser_sort_ascending, R.string.filebrowser_sort_descending,
            // hole 2
            R.string.skill_import_modal_title, R.string.skill_import_tab_url, R.string.skill_import_tab_paste,
            R.string.skill_import_tab_file, R.string.skill_import_url_instruction,
            R.string.skill_import_url_placeholder, R.string.skill_import_paste_instruction,
            R.string.skill_import_file_instruction, R.string.skill_import_file_button,
            R.string.skill_import_error_no_url, R.string.skill_import_error_invalid,
            R.string.skill_import_error_generic, R.string.skill_error_unknown,
            R.string.skill_import_error_format, R.string.skill_import_in_progress,
            R.string.skill_import_submit, R.string.common_cancel,
            // hole 3
            R.string.skill_detail_status_reading,
            // hole 4
            R.string.skill_detail_label_name, R.string.skill_detail_edit_name_cd,
            // hole 5
            R.string.skill_detail_section_description,
            // hole 8
            R.string.soul_icon_emoji_title, R.string.soul_icon_emoji_field, R.string.soul_cancel,
            R.string.soul_icon_set,
            // hole 9
            R.string.agent_loop_section_no_available_models, R.string.add_models_to_group_no_match,
            R.string.add_models_to_group_search_models, R.string.add_models_to_group_clear,
        )
        assertEquals(ids.size, ids.toSet().size)
        assertTrue(ids.all { it != 0 })
    }

    // Hole 1: the order the sort menu chooses between.

    private fun skill(name: String, updatedAt: Long, description: String = "") = SkillRepository.Skill(
        id = name, name = name, description = description, body = "", updatedAt = updatedAt,
    )

    @Test fun hole1_theFourOrdersTheSortMenuChoosesBetween() {
        val older = skill("zeta", updatedAt = 100)
        val newer = skill("Alpha", updatedAt = 200)
        val all = listOf(older, newer)
        assertEquals(listOf(newer, older), projectSkills(all, "", byModified = false, ascending = true))
        assertEquals(listOf(older, newer), projectSkills(all, "", byModified = false, ascending = false))
        assertEquals(listOf(older, newer), projectSkills(all, "", byModified = true, ascending = true))
        assertEquals(listOf(newer, older), projectSkills(all, "", byModified = true, ascending = false))
    }

    @Test fun hole1_aLongListKeepsEverySkillAndAnEmptyOneStaysEmpty() {
        val many = List(500) { skill("skill-%03d".format(499 - it), updatedAt = it.toLong()) }
        val sorted = projectSkills(many, "", byModified = false, ascending = true)
        assertEquals(500, sorted.size)
        assertEquals("skill-000", sorted.first().name)
        assertEquals("skill-499", sorted.last().name)
        assertEquals(500, sorted.map { it.id }.toSet().size)
        assertTrue(projectSkills(emptyList(), "anything", byModified = true, ascending = false).isEmpty())
    }

    // Hole 2: what the import sheet relies on in the helpers that remain.

    @Test fun hole2_theBoundedReaderFailsWithItsOwnIoError() {
        assertEquals(3, ByteArrayInputStream(ByteArray(3)).readSkillBytes(3).size)
        val failure = runCatching { ByteArrayInputStream(ByteArray(4)).readSkillBytes(3) }.exceptionOrNull()
        assertTrue(failure is SkillInputTooLarge)
        assertTrue(failure is IOException)
    }

    @Test fun hole2_theThreeImportSourcesAHoleCanRecordExist() {
        assertEquals(
            listOf("URL", "FILE", "BUNDLED", "SESSION"),
            SkillRepository.ImportSource.entries.map { it.name },
        )
    }

    // Hole 2 and the catalog screen: one install at a time (Review Focus 3).

    @Test fun contract_aSecondInstallTapWhileOneRunsStartsNothing() = runBlocking {
        var installs = 0
        val gate = kotlinx.coroutines.CompletableDeferred<Unit>()
        val flow = SkillInstallFlow(CoroutineScope(Dispatchers.Unconfined)) { installs++; gate.await() }
        val fixture = CatalogSkill("fixture", "Fixture", "", "", "00")
        var finished = 0
        flow.start(fixture) { finished++ }
        assertTrue(flow.isRunning)
        flow.start(fixture) { finished++ }
        assertEquals(1, installs)
        gate.complete(Unit)
        assertFalse(flow.isRunning)
        assertEquals(1, installs)
        assertEquals(1, finished)
    }

    // Hole 6: what the load shows when the stored file cannot be read.

    @Test fun hole6_theFallbackIdentityIsTheParsedDefaultTextAndLoadingItIsNotAnEdit() {
        val fallback = SoulMDParser.parse(SoulStore.DEFAULT_CONTENT)
        assertEquals(SoulMetadata.DEFAULT.name, fallback.metadata.name)
        assertEquals(SoulMetadata.DEFAULT.lang, fallback.metadata.lang)
        assertTrue(fallback.body.isNotBlank())
        assertFalse(SoulStore.isOverLimit(fallback.body).isOverLimit)
        val editor = SoulIdentityDraft(SoulFile(SoulMetadata.DEFAULT, ""))
        assertFalse(editor.isDirty)
        editor.load(fallback)
        assertEquals(fallback, editor.draft)
        assertFalse(editor.isDirty)
    }

    // Holes 7 and 8: the icon values and the emoji rules they draw from.

    @Test fun hole7_theIconConstantsTheGlyphUses() {
        assertEquals("✨", SoulMetadata.DISPLAY_EMOJI)
        assertEquals(0.22f, SoulIcon.CORNER_RADIUS_FRACTION)
        assertTrue(SoulIcon.isDataUri(SoulIcon.DATA_URI_PREFIX + "AAAA"))
        assertFalse(SoulIcon.isDataUri("🐱"))
    }

    @Test fun hole8_theSuggestionsAreSixteenDifferentEmojiInThisOrder() {
        assertEquals(
            listOf("✨", "🤖", "🐱", "🦊", "🐧", "🦉", "🌟", "⚡", "🧠", "💡", "🔮", "🚀", "🌊", "🍀", "🎯", "🐳"),
            SoulIcon.SUGGESTED_EMOJI,
        )
        assertEquals(16, SoulIcon.SUGGESTED_EMOJI.toSet().size)
        assertTrue(SoulIcon.SUGGESTED_EMOJI.all { SoulIcon.normalizeEmojiInput(it) == it })
    }

    @Test fun hole8_typedTextKeepsOnlyTheLastEmoji() {
        assertEquals("", SoulIcon.normalizeEmojiInput(""))
        assertEquals("", SoulIcon.normalizeEmojiInput("abc"))
        assertEquals("🦊", SoulIcon.normalizeEmojiInput("🐱🦊"))
        assertEquals("🐱", SoulIcon.normalizeEmojiInput("🐱x"))
        assertNotEquals("", SoulIcon.normalizeEmojiInput("x🐧"))
    }

    // Hole 10: which models each voice list takes.

    private fun model(id: String, input: List<String>?, output: List<String>?) =
        LLMModel(id = id, displayName = id, provider = "fixture", inputModalities = input, outputModalities = output)

    @Test fun hole10_aModelIsListedByItsAudioInputAndItsAudioOutputSeparately() {
        val listens = model("listens", listOf("audio"), listOf("text"))
        val speaks = model("speaks", listOf("text"), listOf("audio"))
        val both = model("both", listOf("text", "audio"), listOf("audio", "text"))
        val neither = model("neither", listOf("text"), null)
        val all = listOf(listens, speaks, both, neither)
        assertEquals(listOf(listens, both), all.filter { it.hasAudioInput })
        assertEquals(listOf(speaks, both), all.filter { it.hasAudioOutput })
        assertNull(all.firstOrNull { it === neither && (it.hasAudioInput || it.hasAudioOutput) })
    }

    @Test fun fix16_aHiddenModelIsNotOfferedOnTheVoicePage() {
        val shown = com.usesenko.app.data.model.ModelEntry("p", model("shown", listOf("audio"), listOf("audio")))
        val hidden = com.usesenko.app.data.model.ModelEntry("p", model("hidden", listOf("audio"), listOf("audio")), isHidden = true)
        val elsewhere = com.usesenko.app.data.model.ModelEntry("q", model("elsewhere", listOf("audio"), listOf("audio")))
        assertEquals(listOf(shown), voiceProviderEntries(listOf(shown, hidden, elsewhere), "p"))
    }

    // Fixed after the rewrite: every reason "Update from URL" can show is worded in every language.

    @Test fun updateFromUrlReasonsAreWordedInEveryLanguage() {
        val keys = listOf("skill_update_error_gone", "skill_update_error_no_address", "skill_update_error_bad_address",
            "skill_update_error_network", "skill_update_error_refused", "skill_update_error_unknown",
            "skill_import_error_format", "skill_detail_error_update_failed")
        val files = java.io.File("src/main/res").listFiles()!!.map { java.io.File(it, "strings.xml") }.filter { it.isFile }
        assertTrue(files.size > 20)
        for (file in files) {
            val text = file.readText()
            for (key in keys) assertTrue("${file.parentFile.name} lacks $key", text.contains("name=\"$key\""))
        }
        // Every reason has its wording.
        assertEquals(7, SkillRepository.UpdateFailure.entries.size)
    }
}
