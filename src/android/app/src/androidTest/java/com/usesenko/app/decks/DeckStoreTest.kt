package com.usesenko.app.decks

import android.app.Application
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.office.OfficeEnvironment
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/** Documents › Slides: presentations are `.deckcraft` files in the Office Documents folder, and a rename keeps the id. */
@RunWith(AndroidJUnit4::class)
class DeckStoreTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val documents = OfficeEnvironment.documentsDir(context)
    private val model = DeckModel.get(context.applicationContext as Application)
    private lateinit var before: Set<String>

    @Before fun setUp() {
        documents.mkdirs()
        before = documents.list().orEmpty().toSet()
    }

    @After fun tearDown() {
        // Only what this test made; the user's documents stay.
        documents.listFiles().orEmpty().filter { it.name !in before }.forEach { it.delete() }
    }

    @Test fun presentationsLiveInDocumentsAndKeepTheirIdAcrossRenames() {
        val created = model.office { officeCreate() }
        assertEquals(documents.canonicalFile, created.file.parentFile!!.canonicalFile)
        assertEquals("deckcraft", created.file.extension)
        assertTrue(created.title.startsWith("Untitled Presentation"))
        assertTrue(model.office { officeList() }.any { it.id == created.id })

        val name = "Slides store ${created.id.take(8)}"
        model.office { officeRename(created, name) }
        val renamed = model.office { officeList() }.first { it.id == created.id }
        assertEquals("$name.deckcraft", renamed.file.name)
        assertFalse(created.file.exists())

        val copy = model.office { officeDuplicate(renamed) }
        assertNotEquals("a duplicate is its own presentation", created.id, copy.id)
        assertEquals("$name copy", copy.title)

        model.office { officeDelete(copy); officeDelete(renamed) }
        assertTrue(model.office { officeList() }.none { it.id == created.id || it.id == copy.id })
        assertFalse(File(documents, "$name.deckcraft").exists())
    }
}
