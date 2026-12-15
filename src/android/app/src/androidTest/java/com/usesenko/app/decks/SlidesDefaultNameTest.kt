package com.usesenko.app.decks

import android.app.LocaleManager
import android.os.LocaleList
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * S4 critique #8 (Android part; fix round 1 M5): New Presentation from the Office list is named in the language picked for
 * the app, the deck and its file both, whatever the device's language. Runs on emulator-5590.
 */
@RunWith(AndroidJUnit4::class)
class SlidesDefaultNameTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as android.app.Application
    private val model get() = DeckModel.get(app)
    private val created = mutableListOf<DeckModel.Project>()

    private fun language(tag: String?) {
        val manager = app.getSystemService(LocaleManager::class.java)
        instrumentation.runOnMainSync { manager.applicationLocales = if (tag == null) LocaleList.getEmptyLocaleList() else LocaleList.forLanguageTags(tag) }
        instrumentation.waitForIdleSync()
        Thread.sleep(800)
    }

    @After fun tearDown() {
        language(null)
        created.forEach { project -> runCatching { model.office { officeDelete(project) } } }
    }

    private fun create(): DeckModel.Project = model.office { officeCreate() }.also { created += it }

    @Test fun aNewPresentationIsNamedInTheAppsLanguage() {
        for ((tag, name) in listOf("de" to "Unbenannte Präsentation", "ja" to "無題のプレゼンテーション", "en" to "Untitled Presentation")) {
            language(tag)
            val project = create()
            assertTrue("$tag: ${project.title}", project.title == name || project.title.startsWith("$name "))
            assertEquals("$tag: the file takes the name", project.title, project.file.nameWithoutExtension)
        }
    }
}
