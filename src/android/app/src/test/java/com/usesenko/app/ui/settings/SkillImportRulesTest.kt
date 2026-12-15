package com.usesenko.app.ui.settings

import com.usesenko.app.data.repository.SkillArchiveReader
import kotlinx.coroutines.async
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The size rule a pasted skill shares with a picked file and a download. Made-up text only. */
class SkillImportRulesTest {
    @Test fun thePasteLimitIsThePickedFileLimit() {
        assertEquals(20 * 1024 * 1024, MAX_SKILL_BYTES)
        assertEquals(SkillArchiveReader.ARCHIVE_LIMIT, MAX_SKILL_BYTES)
        assertEquals(20, MAX_SKILL_MEGABYTES)
    }

    @Test fun aPastedDocumentHasTheDownloadedDocumentsLimitAndAMessageNamesWholeMegabytes() {
        assertEquals(1024 * 1024, MAX_SKILL_DOCUMENT_BYTES)
        assertEquals(MAX_SKILL_DOCUMENT_BYTES, SkillImportActions({ _, _ -> null }, { null }).maxBytes)
        assertEquals(1, megabytes(MAX_SKILL_DOCUMENT_BYTES)); assertEquals(20, megabytes(MAX_SKILL_BYTES)); assertEquals(1, megabytes(64))
    }

    @Test fun pastedTextIsMeasuredInTheBytesItWouldBeStoredAs() {
        assertFalse(skillTextTooLarge("", 0))
        assertFalse(skillTextTooLarge("abcd", 4))
        assertTrue(skillTextTooLarge("abcde", 4))
        // Two bytes, three bytes, and a pair of surrogates that is four.
        assertFalse(skillTextTooLarge("é", 2)); assertTrue(skillTextTooLarge("é", 1))
        assertFalse(skillTextTooLarge("雪", 3)); assertTrue(skillTextTooLarge("雪", 2))
        assertFalse(skillTextTooLarge("🙂", 4)); assertTrue(skillTextTooLarge("🙂", 3))
        // A lone surrogate is stored as one replacement byte.
        assertFalse(skillTextTooLarge("\uD83D", 1))
    }

    @Test fun aPasteJustOverTheRealLimitIsRefusedAndOneAtTheLimitIsNot() {
        val atLimit = "x".repeat(MAX_SKILL_BYTES)
        assertFalse(skillTextTooLarge(atLimit))
        assertTrue(skillTextTooLarge(atLimit + "x"))
    }

    @Test fun theReplaceQuestionWaitsForItsAnswerAndThenCloses() = kotlinx.coroutines.runBlocking {
        val question = SkillReplaceQuestion()
        assertEquals(null, question.asking)
        val answer = async(start = kotlinx.coroutines.CoroutineStart.UNDISPATCHED) { question.ask("Notes") }
        assertEquals("Notes", question.asking)
        question.answer(false)
        assertFalse(answer.await())
        assertEquals(null, question.asking)
        val second = async(start = kotlinx.coroutines.CoroutineStart.UNDISPATCHED) { question.ask("Notes") }
        question.answer(true)
        assertTrue(second.await())
        assertEquals(null, question.asking)
    }

    /** Stand-ins for the repository: a user's skill "notes" exists; what was imported is recorded. */
    private class FakeSkills(private val userSkill: String = "notes") {
        val imported = mutableListOf<String>()
        private fun nameOf(document: String) = Regex("name: (\\S+)").find(document)?.groupValues?.get(1)
        val files = SkillFileImport(
            archiveDocument = { bytes -> String(bytes, Charsets.ISO_8859_1).substringAfter("DOC:", "").ifEmpty { null } },
            isReserved = { nameOf(it) == "skill-creator" },
            replaces = { nameOf(it)?.takeIf { name -> name == userSkill } },
            importArchive = { _, replaceAllowed -> imported += "archive(replace=$replaceAllowed)"; true },
            importDocument = { _, replaceAllowed -> imported += "document(replace=$replaceAllowed)"; true },
        )
    }

    /** Bytes that start like a ZIP; the stand-in reads the document after "DOC:". */
    private fun archiveNamed(name: String) = byteArrayOf(0x50, 0x4B, 0x03, 0x04) + "DOC:---\nname: $name\n---\nbody".toByteArray()

    @Test fun anArchiveThatWouldReplaceTheUsersSkillAsksFirstAndADeclineImportsNothing() = kotlinx.coroutines.runBlocking {
        val skills = FakeSkills()
        val asked = mutableListOf<String>()
        val declined = runCatching { skills.files.import(archiveNamed("notes")) { asked += it; false } }.exceptionOrNull()
        assertTrue(declined is com.usesenko.app.data.repository.SkillImportDeclined)
        assertEquals(listOf("notes"), asked)
        assertEquals(emptyList<String>(), skills.imported)

        // A yes imports the archive, allowed to replace the skill it was asked about.
        assertTrue(skills.files.import(archiveNamed("notes")) { true })
        assertEquals(listOf("archive(replace=true)"), skills.imported)
    }

    @Test fun anArchiveOfANewSkillAsksNothingAndMayNotReplaceASkillThatAppearsMeanwhile() = kotlinx.coroutines.runBlocking {
        val skills = FakeSkills()
        assertTrue(skills.files.import(archiveNamed("fresh")) { throw AssertionError("asked about a new skill") })
        assertEquals(listOf("archive(replace=false)"), skills.imported)
    }

    @Test fun anArchiveNamingABundledSkillIsRefusedBeforeAnyQuestion() = kotlinx.coroutines.runBlocking {
        val skills = FakeSkills()
        val refused = runCatching { skills.files.import(archiveNamed("skill-creator")) { throw AssertionError("asked") } }.exceptionOrNull()
        assertTrue(refused is com.usesenko.app.data.repository.SkillNameReserved)
        assertEquals(emptyList<String>(), skills.imported)
    }

    @Test fun aDocumentFileStillAsksAndImportsAsADocument() = kotlinx.coroutines.runBlocking {
        val skills = FakeSkills()
        val asked = mutableListOf<String>()
        assertTrue(skills.files.import("---\nname: notes\n---\nbody".toByteArray()) { asked += it; true })
        assertEquals(listOf("notes"), asked)
        // Like an archive, a document imported without a yes may not replace a skill that appears meanwhile.
        assertTrue(skills.files.import("---\nname: fresh\n---\nbody".toByteArray()) { throw AssertionError("asked") })
        assertEquals(listOf("document(replace=true)", "document(replace=false)"), skills.imported)
    }

    @Test fun fix5_pastedTextLosesTheWhiteSpaceAroundItBeforeItIsImported() {
        assertEquals("---\nname: notes\n---\nbody", pastedSkillDocument("\n \n---\nname: notes\n---\nbody\n\n "))
        assertEquals("a\n\n  b", pastedSkillDocument("a\n\n  b"))
    }

    @Test fun aSkillThatAppearsDuringTheImportIsNamedAsTheReason() = kotlinx.coroutines.runBlocking {
        var checks = 0
        val files = SkillFileImport(
            archiveDocument = { "---\nname: notes\n---\nbody" },
            isReserved = { false },
            // Not there when asked; there when the refused import is explained.
            replaces = { if (checks++ == 0) null else "notes" },
            importArchive = { _, _ -> false },
            importDocument = { _, _ -> false },
        )
        val refused = runCatching { files.import(byteArrayOf(0x50, 0x4B, 0x03, 0x04)) { throw AssertionError("asked") } }
        assertTrue(refused.exceptionOrNull() is SkillNameTakenMeanwhile)
        assertEquals("notes", (refused.exceptionOrNull() as SkillNameTakenMeanwhile).name)
        // A refusal for any other reason stays a plain "not imported".
        val plain = SkillFileImport({ "---\nname: other\n---\nbody" }, { false }, { null }, { _, _ -> false }, { _, _ -> false })
        assertFalse(plain.import(byteArrayOf(0x50, 0x4B, 0x03, 0x04)) { true })
    }
}
