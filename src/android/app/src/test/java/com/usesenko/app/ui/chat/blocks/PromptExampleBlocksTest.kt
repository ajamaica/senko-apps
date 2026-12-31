package com.usesenko.app.ui.chat.blocks

import com.usesenko.app.ui.chat.blocks.artifact.ArtifactBlock
import com.usesenko.app.ui.chat.blocks.artifact.ArtifactKind
import com.usesenko.app.ui.chat.blocks.chart.ChartBlock
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistBlock
import com.usesenko.app.ui.chat.blocks.checkout.CheckoutBlock
import com.usesenko.app.ui.chat.blocks.choices.ChoicesBlock
import com.usesenko.app.ui.chat.blocks.clock.ClockBlock
import com.usesenko.app.ui.chat.blocks.contact.ContactBlock
import com.usesenko.app.ui.chat.blocks.countdown.CountdownBlock
import com.usesenko.app.ui.chat.blocks.countdown.CountdownKind
import com.usesenko.app.ui.chat.blocks.receipt.ReceiptBlock
import com.usesenko.app.ui.chat.blocks.receipt.ReceiptMath
import com.usesenko.app.ui.chat.blocks.recipe.RecipeBlock
import com.usesenko.app.ui.chat.blocks.score.ScoreBlock
import com.usesenko.app.ui.chat.blocks.stock.StockBlock
import com.usesenko.app.ui.chat.blocks.stock.StockDirection
import com.usesenko.app.ui.chat.blocks.trip.TripBlock
import com.usesenko.app.ui.chat.blocks.score.ScoreStatus
import com.usesenko.app.ui.chat.blocks.table.TableBlock
import com.usesenko.app.ui.chat.blocks.track.TrackBlock
import com.usesenko.app.ui.chat.blocks.track.TrackStatus
import com.usesenko.app.ui.chat.engine.context.SystemPromptText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The example blocks the system prompt teaches (src/shared/blocks/prompt_examples; iOS:
 * PromptExampleBlocksTests) must parse under the current contracts and be the text the prompt embeds.
 */
class PromptExampleBlocksTest {
    private fun srcFile(path: String): File =
        File("../../$path").takeIf { it.exists() } ?: File("../../../$path")

    private fun example(name: String) = srcFile("shared/blocks/prompt_examples/$name.json").readText()

    @Test fun choicesExampleParses() {
        val b = ChoicesBlock.parse(example("choices"))!!
        assertEquals(2, b.options.size)
    }

    @Test fun chartExampleParses() {
        val spec = ChartBlock.parse(example("chart"))!!
        assertEquals(1, spec.series.size)
        assertEquals(2, spec.series[0].points.size)
    }

    @Test fun checklistExampleParses() {
        val b = ChecklistBlock.parse(example("checklist"))!!
        assertEquals(listOf("Charger", "Passport"), b.items.map { it.title })
        assertEquals(listOf(true, false), b.items.map { it.done })
    }

    @Test fun trackExampleParses() {
        val b = TrackBlock.parse(example("track"))!!
        assertEquals(TrackStatus.IN_TRANSIT, b.status)
        assertEquals(1, b.events.size)
        assertNotNull(b.sourceUrl)
    }

    @Test fun countdownExampleParses() {
        val b = CountdownBlock.parse(example("countdown"))!!
        assertEquals(CountdownKind.EVENT, b.kind)
        assertNotNull(b.note)
    }

    @Test fun contactExampleParses() {
        val b = ContactBlock.parse(example("contact"))!!
        assertNotNull(b.dialUrl)
        assertNotNull(b.mapsUrl)
        assertNotNull(b.url)
    }

    @Test fun tableExampleParses() {
        val b = TableBlock.parse(example("table"))!!
        assertEquals(3, b.columns.size)
        assertEquals(2, b.rows.size)
        assertEquals(0, b.highlight)
    }

    @Test fun recipeExampleParses() {
        val b = RecipeBlock.parse(example("recipe"))!!
        assertEquals(2, b.ingredients.size)
        assertEquals(2, b.steps.size)
    }

    @Test fun clockExampleParses() {
        val b = ClockBlock.parse(example("clock"))!!
        assertEquals(3, b.places.size)
        assertEquals(null, b.places[0].zoneId)
    }

    @Test fun artifactExampleParses() {
        val b = ArtifactBlock.parse(example("artifact"))!!
        assertEquals(ArtifactKind.WEB, b.kind)
        assertEquals("senko://workspace/trip/index.html", b.openUrl)
    }

    @Test fun receiptExampleParses() {
        val b = ReceiptBlock.parse(example("receipt"))!!
        assertEquals(2, b.items.size)
        assertEquals(6100L, ReceiptMath.totals(b).subtotal)
    }

    @Test fun checkoutExampleParses() {
        val b = CheckoutBlock.parse(example("checkout"))!!
        assertEquals("shop.example.com", b.host)
        assertEquals(5150L, b.totalMinor)
    }

    @Test fun scoreExampleParses() {
        val b = ScoreBlock.parse(example("score"))!!
        assertEquals(ScoreStatus.LIVE, b.status)
        assertEquals(2, b.home.score)
        assertNotNull(b.checkedAt)
    }

    @Test fun stockExampleParses() {
        val b = StockBlock.parse(example("stock"))!!
        assertEquals(StockDirection.DOWN, b.direction)
        assertEquals(2, b.points.size)
    }

    @Test fun tripExampleParses() {
        val b = TripBlock.parse(example("trip"))!!
        assertEquals(1, b.days.size)
        assertNotNull(b.days[0].items[1].mapsUrl)
    }

    private val promptSource = "android/app/src/main/java/com/usesenko/app/ui/chat/engine/context/SystemPromptText.kt"
    private val cardNames = listOf("choices", "chart", "checklist", "track", "countdown", "contact", "table", "recipe", "clock", "artifact", "receipt", "checkout", "score", "stock", "trip")

    private fun shape(name: String) = example(name).trim()

    /** The prompt names every card and when to write it; `senko-cards` holds each shape, with the shared example. */
    @Test fun promptNamesEveryCardAndSenkoCardsHoldsTheExamples() {
        val src = srcFile(promptSource).readText()
        val line = src.lines().first { it.startsWith("Rich blocks (interactive cards)") }
        assertEquals(cardNames, com.usesenko.app.sandbox.offload.CardReference.names)
        for (name in cardNames) {
            val card = com.usesenko.app.sandbox.offload.CardReference.cards.first { it.name == name }
            assertEquals(name, shape(name), card.example)
            assertTrue("$name is missing from the prompt's card list", line.contains("$name ("))
            assertTrue(name, com.usesenko.app.sandbox.offload.CardReference.help.contains("  $name"))
        }
        assertTrue(line.contains("`senko-cards <name>...` prints a card's exact JSON shape"))
        // The two cards written most often keep their shape in the prompt.
        for (name in listOf("choices", "artifact")) assertTrue(name, line.contains("```$name ${shape(name)}```"))
        assertFalse(line.contains("apple-"))
        assertFalse(line.contains("homekit"))
        assertFalse(line.contains("reminders"))
        assertFalse(src.contains("android-health"))
        assertFalse(src.contains("android-a11y-cli"))
    }

    /** Senko fills the cart and stops: the person pays on the shop's page. */
    @Test fun promptStopsBeforePayment() {
        for (memory in listOf(true, false)) {
            val prompt = SystemPromptText.base(memory)
            assertTrue(prompt.contains("stop before a payment method is chosen"))
            assertTrue(prompt.contains("leave the browser alone until the user answers"))
        }
    }

    @Test fun senkoCardsPrintsACardAsARealFencedBlock() {
        val reference = com.usesenko.app.sandbox.offload.CardReference
        val text = reference.textFor(listOf("track", "clock"))!!
        assertTrue(text.contains("```track\n${shape("track")}\n```\n"))
        assertTrue(text.contains("`checked_at` = the time you performed the lookup (now); `source_url` = the page you actually read"))
        assertTrue(text.contains("```clock\n"))
        assertFalse(text.contains("```chart"))
        val all = reference.textFor(listOf("all"))!!
        for (name in cardNames) assertTrue(name, all.contains("```$name\n"))
        assertEquals(null, reference.textFor(listOf("chart", "poster")))
        assertEquals(listOf("poster"), reference.unknown(listOf("chart", "poster")))
        val handler = com.usesenko.app.sandbox.offload.CardsOffloadHandler()
        fun run(vararg args: String) = handler.handle(com.usesenko.app.sandbox.NativeOffloadRequest(1, listOf("senko-cards") + args, emptyMap(), "/"))
        assertEquals(0, run().exitCode)
        assertTrue(run().output.startsWith("senko-cards - "))
        assertEquals(text + "\n", run("track", "clock").output)
        assertEquals(2, run("poster").exitCode)
    }

    /** The iOS twin prints the same reference: its card data is this one's, character for character. */
    @Test fun senkoCardsIsTheSameOnIos() {
        val ios = srcFile("ios/NativeOffloads/CardsTool.swift").readText()
        for (card in com.usesenko.app.sandbox.offload.CardReference.cards) {
            assertTrue(card.name, ios.contains("example: #\"${card.example}\"#"))
            assertTrue(card.name, ios.contains("when: \"${card.`when`}\""))
            assertTrue(card.name, ios.contains("rules: \"${card.rules.replace("\\", "\\\\").replace("\"", "\\\"")}\""))
        }
    }

    @Test fun promptTeachesWeatherReportAndLabelCaveat() {
        val src = srcFile(promptSource).readText()
        assertFalse("legacy positional form still advertised", src.contains("android-weather <latitude> <longitude>"))
        assertTrue(src.lines().any { it.startsWith("- android-weather") })
        val line = src.lines().first { it.startsWith("Rich blocks (interactive cards)") }
        assertTrue(line.contains("`android-weather report --block --lat L --lon N --label NAME`"))
        assertTrue(line.contains("`--label` only names the place at those coordinates"))
    }

    /** The senko-docs line is the iOS one (AgentPrompt), as this file's `- tool — …` bullet. */
    @Test fun promptTeachesSenkoDocs() {
        val src = srcFile(promptSource).readText()
        val line = "- senko-docs — Word documents in /var/senko/shared/Documents. Run senko-docs --help. list, create (from a template or a Markdown file), " +
            "read, outline, edit (ops by block id), append, export to pdf or md, open. Write Markdown or ops to a file with file_write first; " +
            "stdin is not supported. For a document longer than a few pages, outline it and read only the blocks you change; " +
            "ids are positional, so outline again before editing other blocks after an insert or delete. " +
            "After create, edit or append, paste the `card` field from the output into your reply exactly as given."
        assertTrue("the senko-docs line is missing from the system prompt", src.lines().contains(line))
        val ios = srcFile("ios/Agent/Chat/AgentPrompt.swift").readText()
        assertTrue("the iOS prompt says the same", ios.contains(line.removePrefix("- senko-docs — ").let { "senko-docs: $it " }))
    }
}
