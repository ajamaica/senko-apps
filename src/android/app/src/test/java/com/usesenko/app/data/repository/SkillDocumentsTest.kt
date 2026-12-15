package com.usesenko.app.data.repository

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import com.usesenko.app.data.repository.SkillMutationsTest.Companion.skill
import com.usesenko.app.data.repository.SkillRepository.ParsedSkill

class SkillDocumentsTest {
    @get:Rule val temporary = TemporaryFolder()
    private fun root() = File(temporary.root, "skills").apply { mkdir() }
    private fun link(link: File, target: File) { Files.createSymbolicLink(link.toPath(), target.toPath()) }

    @Test fun writeCreatesDirectoriesAndUsesTheSharedDocumentEncoding() {
        val root = root(); val skill = skill("雪 技能").copy(name = "Name: value", description = "line\nnext")
        SkillDocuments { root }.write(skill)
        assertEquals(SkillDocumentCodec.encode(ParsedSkill(skill.name, skill.description, skill.version, skill.body)),
            File(root, "${skill.id}/SKILL.md").readText())
    }

    @Test fun writeReplacesOnlyTheRootDocument() {
        val root = root(); val dir = File(root, "id").apply { mkdir() }
        File(dir, "extra.txt").writeText("keep"); File(dir, "SKILL.md").writeText("old")
        SkillDocuments { root }.write(skill())
        assertEquals("keep", File(dir, "extra.txt").readText())
        assertTrue(File(dir, "SKILL.md").readText().contains("Body"))
    }

    @Test fun removeDeletesNestedFilesAndMissingIdsAreHarmless() {
        val root = root(); val child = File(root, "id/nested").apply { mkdirs() }
        File(child, "file").writeText("remove"); val files = SkillDocuments { root }
        files.remove("id"); files.remove("absent")
        assertFalse(File(root, "id").exists()); assertTrue(root.exists())
    }

    @Test fun deleteDoesNotFollowNestedDirectoryLinks() {
        val root = root(); val external = temporary.newFolder("external")
        val kept = File(external, "keep").apply { writeText("keep") }
        val dir = File(root, "id").apply { mkdir() }; link(File(dir, "linked"), external)
        SkillDocuments { root }.remove("id")
        assertEquals("keep", kept.readText()); assertFalse(dir.exists())
    }

    @Test fun deleteUnlinksTheSkillDirectoryWithoutFollowingItsTarget() {
        val root = root(); val external = temporary.newFolder("external")
        val kept = File(external, "keep").apply { writeText("keep") }
        link(File(root, "id"), external)
        SkillDocuments { root }.remove("id")
        assertEquals("keep", kept.readText()); assertFalse(Files.isSymbolicLink(File(root, "id").toPath()))
    }

    @Test fun deleteRemovesDanglingLinksAndCyclesWithoutTraversingThem() {
        val root = root(); val dir = File(root, "id").apply { mkdir() }
        link(File(dir, "cycle"), dir); link(File(dir, "dangling"), File(temporary.root, "missing"))
        SkillDocuments { root }.remove("id"); assertFalse(dir.exists())
    }

    @Test fun writesRejectAnExternalDirectoryLink() {
        val root = root(); val external = temporary.newFolder("external")
        link(File(root, "id"), external)
        assertThrows(IllegalArgumentException::class.java) { SkillDocuments { root }.write(skill()) }
        assertFalse(File(external, "SKILL.md").exists())
    }

    @Test fun writesRejectAnExternalDocumentLinkWithoutModifyingItsTarget() {
        val root = root(); val dir = File(root, "id").apply { mkdir() }
        val external = temporary.newFile("external").apply { writeText("keep") }
        link(File(dir, "SKILL.md"), external)
        assertThrows(IllegalArgumentException::class.java) { SkillDocuments { root }.write(skill()) }
        assertEquals("keep", external.readText())
    }

    @Test fun writeRejectsADocumentLinkToAnotherSkillsDocument() {
        val root = root(); val a = File(root, "id").apply { mkdir() }; val b = File(root, "other").apply { mkdir() }
        val kept = File(b, "SKILL.md").apply { writeText("keep") }; link(File(a, "SKILL.md"), kept)
        assertThrows(IllegalArgumentException::class.java) { SkillDocuments { root }.write(skill()) }
        assertEquals("keep", kept.readText())
    }

    @Test fun internalDirectoryAliasesAndAnAliasedRegistryRootStillWork() {
        val root = root(); val actual = File(root, "actual").apply { mkdir() }
        link(File(root, "id"), actual)
        val alias = File(temporary.root, "alias"); link(alias, root)
        SkillDocuments { alias }.write(skill())
        assertTrue(File(actual, "SKILL.md").readText().contains("Body"))
    }

    @Test fun invalidIdsCannotDeleteTheRegistryOrWriteOutsideIt() {
        val root = root(); val keep = File(root, "keep").apply { writeText("keep") }
        for (id in listOf("", ".", "..", "../external", "a/b", "/absolute")) {
            val files = SkillDocuments { root }
            assertThrows(id, IllegalArgumentException::class.java) { files.remove(id) }
            assertThrows(id, IllegalArgumentException::class.java) { files.write(skill(id)) }
            assertEquals("keep", keep.readText())
        }
    }

    @Test fun ordinaryIoWriteFailuresPropagate() {
        val root = root(); File(root, "id").writeText("not a directory")
        assertThrows(java.io.IOException::class.java) { SkillDocuments { root }.write(skill()) }
    }
}
