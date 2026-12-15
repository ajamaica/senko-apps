package com.usesenko.app.office

import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.usesenko.app.SenkoApp
import com.usesenko.app.office.core.DocsCard
import com.usesenko.app.office.docs.core.DocsEngineCore
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File

/**
 * Walkthrough hook, not a check: seeds a chat whose assistant reply pastes the `card` of a
 * document that `senko-docs create` made, so the card can be seen (and opened) without a model.
 * Runs only with `-e senkoSeedCard "<document name>"`; it logs the new chat's id ("OfficeWalkthrough").
 */
@RunWith(AndroidJUnit4::class)
class OfficeWalkthroughSeed {
    @Test fun seedADocumentCardInAChat() {
        val name = InstrumentationRegistry.getArguments().getString("senkoSeedCard")
        assumeTrue("walkthrough only", name != null)
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val file = File(OfficeEnvironment.documentsDir(context), "$name.docx")
        // The body's plain text as WordCraft gives it (WD_OUTLINE), as `senko-docs create` writes the card.
        val plainText = runBlocking {
            val core = DocsEngineCore.open(file.name, file.readBytes())
            try { JSONObject(core.outline()).getString("plainText") } finally { core.close() }
        }
        val card = DocsCard.fence(DocsCard.FOLDER + file.name, name!!, plainText)
        val repository = (context.applicationContext as SenkoApp).chatRepository
        val id = runBlocking {
            val session = repository.createSession(modelId = "walkthrough", title = "Garden proposal")
            fun parts(text: String) = JSONArray().put(JSONObject().put("type", "text").put("value", text)).toString()
            repository.appendMessage(session.id, "user", parts("Write a short garden proposal as a Word document."))
            repository.appendMessage(session.id, "assistant", parts("Here is your proposal:\n\n$card\n\nOpen it to keep editing."))
            session.id
        }
        Log.i("OfficeWalkthrough", "session=$id")
    }
}
