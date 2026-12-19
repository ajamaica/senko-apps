package com.usesenko.app.ui.chat.blocks

import com.usesenko.app.ui.chat.blocks.artifact.ArtifactBlock
import com.usesenko.app.ui.chat.blocks.artifact.ArtifactKind
import com.usesenko.app.ui.chat.blocks.chart.ChartBlock
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistBlock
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

    @Test fun promptEmbedsTheExamplesAndDoesNotAdvertiseIosOnlyCards() {
        val src = srcFile("android/app/src/main/java/com/usesenko/app/ui/chat/engine/context/SystemPromptText.kt").readText()
        for (name in listOf("choices", "chart", "checklist", "track", "countdown", "contact", "table", "recipe", "clock", "artifact", "receipt", "score", "stock", "trip")) {
            assertTrue("$name example missing from prompt", src.contains("```$name ${example(name)}```"))
        }
        val line = src.lines().first { it.startsWith("Rich blocks (interactive cards)") }
        assertFalse(line.contains("apple-"))
        assertFalse(line.contains("homekit"))
        assertFalse(line.contains("reminders"))
        assertFalse(src.contains("android-health"))
        assertFalse(src.contains("android-a11y-cli"))
    }

    @Test fun promptTeachesWeatherReportAndLabelCaveat() {
        val src = srcFile("android/app/src/main/java/com/usesenko/app/ui/chat/engine/context/SystemPromptText.kt").readText()
        assertFalse("legacy positional form still advertised", src.contains("android-weather <latitude> <longitude>"))
        assertTrue(src.lines().any { it.startsWith("- android-weather") && it.contains("report [--lat L --lon N]") })
        val line = src.lines().first { it.startsWith("Rich blocks (interactive cards)") }
        assertTrue(line.contains("`--label` only names the place at those coordinates"))
    }

    @Test fun promptExplainsTrackProvenanceFields() {
        val src = srcFile("android/app/src/main/java/com/usesenko/app/ui/chat/engine/context/SystemPromptText.kt").readText()
        val line = src.lines().first { it.startsWith("Rich blocks (interactive cards)") }
        assertTrue(line.contains("`checked_at` = the time you performed the lookup (now); `source_url` = the page you actually read"))
    }
    /** The senko-docs line is the iOS one (AgentPrompt), as this file's `- tool — …` bullet. */
    @Test fun promptTeachesSenkoDocs() {
        val src = srcFile("android/app/src/main/java/com/usesenko/app/ui/chat/engine/context/SystemPromptText.kt").readText()
        val line = "- senko-docs — Word documents in /var/senko/shared/Documents. list, create <name> [--template blank|letter|resume|report] " +
            "[--from-markdown <file>], read <name> (Markdown with <!-- b:ID --> block ids), outline, edit <name> --ops <file> " +
            "(JSON ops insert_after/replace/delete/set_style/set_run_props/set_para_props/set_list/set_table_props/insert_image by block id; re-read when it says the document changed), " +
            "append <name> --markdown <file>, export --to pdf|md, open. Write Markdown or ops to a file with file_write first; " +
            "stdin is not supported. Markdown: # ## ### headings, **bold**, *italic*, ~~strike~~, `code`, - / * / 1. lists (nested by indent, 2 or 4 spaces), - [ ] / - [x] checklists, | tables | with alignment, --- is a page break (use set_para_props border_bottom for a horizontal rule). " +
            "For a document longer than a few pages, outline it (ids with a short preview per block) and read --blocks <ids> for only the blocks you change; a long read stops after 12,000 characters and gives `next`: continue with read --from <next>. edit returns `changed`, the new ids of the blocks it touched; ids are positional, so outline again before editing other blocks after an insert or delete. " +
            "After create, edit or append, paste the `card` field from the output into your reply exactly as given."
        assertTrue("the senko-docs line is missing from the system prompt", src.lines().contains(line))
        val ios = srcFile("ios/Agent/Chat/AgentPrompt.swift").readText()
        assertTrue("the iOS prompt says the same", ios.contains(line.removePrefix("- senko-docs — ").let { "senko-docs: $it " }))
    }
}
