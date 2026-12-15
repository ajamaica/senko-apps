package com.usesenko.app.data.repository

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlin.concurrent.thread
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Imports from several threads at once through the app's real skill
 * repository: text imports from two "screens" and archive imports beside them.
 * None may be lost, in the published list or in the registry a fresh
 * repository reads. Made-up skills, removed again.
 */
@RunWith(AndroidJUnit4::class)
class SkillRepositoryConcurrencyTest {
    private val context = ApplicationProvider.getApplicationContext<Context>()
    private val repository = SkillRepository(context)
    private val tag = UUID.randomUUID().toString().take(8)
    private val made = mutableListOf<String>()

    @After fun cleanUp() { made.forEach(repository::delete) }

    private fun name(group: String, index: Int) = "concurrent-$tag-$group-$index"
    private fun document(name: String) = "---\nname: $name\ndescription: inert fixture\n---\nNo commands."
    private fun archive(name: String): ByteArrayInputStream {
        val bytes = ByteArrayOutputStream()
        ZipOutputStream(bytes).use { zip ->
            zip.putNextEntry(ZipEntry("SKILL.md")); zip.write(document(name).toByteArray()); zip.closeEntry()
            zip.putNextEntry(ZipEntry("scripts/run.sh")); zip.write("echo made-up".toByteArray()); zip.closeEntry()
        }
        return ByteArrayInputStream(bytes.toByteArray())
    }

    @Test fun importsFromSeveralThreadsAtOnceAreAllKept() {
        val perGroup = 40
        val archives = 12
        val expected = (0 until perGroup).flatMap { listOf(name("a", it), name("b", it)) } + (0 until archives).map { name("z", it) }
        made += expected
        val start = CountDownLatch(1)
        val failure = AtomicReference<Throwable?>(null)
        fun worker(work: () -> Unit) = thread {
            try { start.await(); work() } catch (error: Throwable) { failure.compareAndSet(null, error) }
        }
        val workers = listOf(
            worker { repeat(perGroup) { checkNotNull(repository.importFromContent(document(name("a", it)))) } },
            worker { repeat(perGroup) { checkNotNull(repository.importFromContent(document(name("b", it)), SkillRepository.ImportSource.URL, "https://made-up.invalid/$it")) } },
            worker { repeat(archives) { checkNotNull(repository.importFromArchive(archive(name("z", it)), replaceAllowed = true)) } },
            // A reader of the list and a writer of another kind beside them, as the screens are.
            worker { repeat(200) { repository.userSkills.size; repository.setEnabled(name("a", it % perGroup), it % 2 == 0) } },
        )
        start.countDown()
        workers.forEach { it.join(TimeUnit.SECONDS.toMillis(60)) }
        assertNull(failure.get()?.let { "a worker failed: $it" }, failure.get())

        val published = repository.skills.value.map { it.id }.toSet()
        assertEquals("every import is in the published list", emptyList<String>(), expected.filterNot { it in published })
        // What a fresh repository reads from the registry and the disk.
        val stored = SkillRepository(context).skills.value.map { it.id }.toSet()
        assertEquals("every import is in the registry", emptyList<String>(), expected.filterNot { it in stored })
        assertTrue(repository.listSkillFiles(name("z", 0)).containsAll(listOf("SKILL.md", "scripts/run.sh")))
    }

    @Test fun aToggleAndAReloadDoNotWaitForAnArchiveThatIsStillBeingRead() {
        val toggled = name("t", 0)
        val slow = name("s", 0)
        made += listOf(toggled, slow)
        checkNotNull(repository.importFromContent(document(toggled)))
        // An archive whose reading stops until the test lets it go on, as a large archive takes its time.
        val reading = CountDownLatch(1)
        val goOn = CountDownLatch(1)
        val bytes = archive(slow).readBytes()
        val input = object : java.io.InputStream() {
            private var at = 0
            override fun read(): Int {
                if (at == 0) { reading.countDown(); goOn.await(60, TimeUnit.SECONDS) }
                return if (at < bytes.size) bytes[at++].toInt() and 0xff else -1
            }
        }
        val imported = AtomicReference<SkillRepository.Skill?>(null)
        val importer = thread { imported.set(repository.importFromArchive(input, replaceAllowed = true)) }
        try {
            assertTrue(reading.await(10, TimeUnit.SECONDS))
            val started = System.nanoTime()
            val other = thread { repository.setEnabled(toggled, false); repository.reloadFromDisk() }
            other.join(TimeUnit.SECONDS.toMillis(5))
            assertTrue("a toggle and a reload waited for the archive's reading", !other.isAlive)
            assertTrue(TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - started) < 5_000)
            assertEquals(false, repository.skills.value.first { it.id == toggled }.isEnabled)
        } finally {
            goOn.countDown()
            importer.join(TimeUnit.SECONDS.toMillis(60))
        }
        assertEquals(slow, imported.get()?.id)
        assertTrue(repository.listSkillFiles(slow).containsAll(listOf("SKILL.md", "scripts/run.sh")))
    }
}
