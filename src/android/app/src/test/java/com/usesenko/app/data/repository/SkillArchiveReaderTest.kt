package com.usesenko.app.data.repository

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

class SkillArchiveReaderTest {
    private fun archive(vararg files: Pair<String, ByteArray>): ByteArrayInputStream {
        val bytes = ByteArrayOutputStream()
        ZipOutputStream(bytes).use { zip ->
            files.forEach { (name, data) ->
                zip.putNextEntry(ZipEntry(name)); zip.write(data); zip.closeEntry()
            }
        }
        return ByteArrayInputStream(bytes.toByteArray())
    }

    @Test fun preservesNestedFiles() {
        val result = SkillArchiveReader.read(archive(
            "sample/SKILL.md" to "---\nname: sample\n---\nInstructions".toByteArray(),
            "sample/scripts/run.py" to "print('hello')".toByteArray(),
        ))
        assertEquals(listOf("sample/SKILL.md", "sample/scripts/run.py"), result.map { it.name })
        assertEquals("print('hello')", String(result[1].data))
    }

    @Test fun rejectsUnsafePathsBeforeImport() {
        listOf("../escape", "/absolute", "scripts/../../escape", "scripts\\escape", "C:/escape").forEach { path ->
            assertThrows(IllegalArgumentException::class.java) {
                SkillArchiveReader.read(archive("SKILL.md" to byteArrayOf(1), path to byteArrayOf(2)))
            }
        }
    }


    /** Marks the entry [name] of a ZIP as a symbolic link, the way a Unix archiver records one (mode 0120777). */
    private fun asSymbolicLink(zip: ByteArray, name: String): ByteArray {
        val bytes = zip.copyOf()
        val raw = name.toByteArray()
        for (at in 0..bytes.size - 46) {
            val isDirectoryRecord = bytes[at] == 0x50.toByte() && bytes[at + 1] == 0x4b.toByte() && bytes[at + 2] == 1.toByte() && bytes[at + 3] == 2.toByte()
            if (!isDirectoryRecord) continue
            val nameLength = (bytes[at + 28].toInt() and 0xff) or ((bytes[at + 29].toInt() and 0xff) shl 8)
            if (!bytes.copyOfRange(at + 46, at + 46 + nameLength).contentEquals(raw)) continue
            bytes[at + 5] = 3 // made on Unix, so the attributes below are a file mode
            val attributes = 0xA1FF shl 16
            for (index in 0..3) bytes[at + 38 + index] = (attributes ushr (8 * index)).toByte()
            return bytes
        }
        error("no entry $name")
    }

    @Test fun rejectsAnEntryThatIsASymbolicLink() {
        val plain = archive("SKILL.md" to "---\nname: made-up\n---\nText".toByteArray(), "link" to "../../made-up-outside".toByteArray()).readBytes()
        assertEquals(listOf("SKILL.md", "link"), SkillArchiveReader.read(ByteArrayInputStream(plain)).map { it.name })
        assertThrows(IllegalArgumentException::class.java) {
            SkillArchiveReader.read(ByteArrayInputStream(asSymbolicLink(plain, "link")))
        }
    }

    @Test fun rejectsMoreEntriesThanTheLimitAndAcceptsExactlyTheLimit() {
        fun entries(count: Int) = Array(count) { index -> (if (index == 0) "SKILL.md" else "files/$index.txt") to byteArrayOf(1) }
        assertEquals(2048, SkillArchiveReader.read(archive(*entries(2048))).size)
        assertThrows(IllegalArgumentException::class.java) { SkillArchiveReader.read(archive(*entries(2049))) }
    }

    @Test fun rejectsAnArchiveFileLargerThanAPickedFileMayBe() {
        // Stored without compression, so the archive itself passes 20 MiB.
        val bytes = ByteArrayOutputStream()
        ZipOutputStream(bytes).use { zip ->
            zip.setLevel(0)
            zip.putNextEntry(ZipEntry("SKILL.md")); zip.write(ByteArray(SkillArchiveReader.ARCHIVE_LIMIT + 1)); zip.closeEntry()
        }
        assertThrows(IllegalArgumentException::class.java) { SkillArchiveReader.read(ByteArrayInputStream(bytes.toByteArray())) }
    }

    @Test fun rejectsOversizedExpandedArchive() {
        assertThrows(IllegalArgumentException::class.java) {
            SkillArchiveReader.read(archive("SKILL.md" to ByteArray(40 * 1024 * 1024 + 1)))
        }
    }
}
