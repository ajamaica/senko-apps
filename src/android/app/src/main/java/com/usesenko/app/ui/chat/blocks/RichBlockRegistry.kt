package com.usesenko.app.ui.chat.blocks

import androidx.compose.runtime.Composable
import com.usesenko.app.maps.MapBlock
import com.usesenko.app.ui.chat.blocks.agenda.AgendaBlockRenderer
import com.usesenko.app.ui.chat.blocks.artifact.ArtifactBlockRenderer
import com.usesenko.app.ui.chat.blocks.chart.ChartBlockRenderer
import com.usesenko.app.ui.chat.blocks.checklist.ChecklistBlockRenderer
import com.usesenko.app.ui.chat.blocks.checkout.CheckoutBlockRenderer
import com.usesenko.app.ui.chat.blocks.choices.ChoicesBlockRenderer
import com.usesenko.app.ui.chat.blocks.clock.ClockBlockRenderer
import com.usesenko.app.ui.chat.blocks.contact.ContactBlockRenderer
import com.usesenko.app.ui.chat.blocks.countdown.CountdownBlockRenderer
import com.usesenko.app.ui.chat.blocks.receipt.ReceiptBlockRenderer
import com.usesenko.app.ui.chat.blocks.recipe.RecipeBlockRenderer
import com.usesenko.app.ui.chat.blocks.score.ScoreBlockRenderer
import com.usesenko.app.ui.chat.blocks.sense.SenseBlockRenderer
import com.usesenko.app.ui.chat.blocks.stock.StockBlockRenderer
import com.usesenko.app.ui.chat.blocks.table.TableBlockRenderer
import com.usesenko.app.ui.chat.blocks.track.TrackBlockRenderer
import com.usesenko.app.ui.chat.blocks.trip.TripBlockRenderer
import com.usesenko.app.ui.chat.blocks.weather.WeatherBlockRenderer
import com.usesenko.app.ui.chat.maps.ChatMapCard

/** Renders one fence language as a native card. Contract: src/shared/blocks/README.md. */
interface RichBlockRenderer {
    /** Lower-case fence language. */
    val language: String
    /** Largest accepted body in UTF-8 bytes; bigger bodies render as a code block. */
    val maxBytes: Int
    /** Returns false when [body] is not (yet) a valid block, so the caller renders a code block. */
    @Composable fun Render(body: String): Boolean
}

object RichBlockRegistry {
    /** Registered renderers. Mutable so tests can register probes; restore it afterwards. */
    internal val renderers = defaultRenderers(com.usesenko.app.code.core.CodeFeature.isEnabled).toMutableList()

    /** Every renderer, with Code's `code-project` card (`code`, after the Slides card) or exactly today's list (pure, for tests). */
    fun defaultRenderers(code: Boolean): List<RichBlockRenderer> = TODAY.toMutableList().apply {
        if (code) add(indexOfFirst { it.language == "slide-project" } + 1, com.usesenko.app.ui.chat.blocks.code.CodeProjectRenderer)
    }

    private val TODAY: List<RichBlockRenderer> get() = listOf(MapBlockRenderer, ChoicesBlockRenderer, ChartBlockRenderer, WeatherBlockRenderer, AgendaBlockRenderer, ChecklistBlockRenderer, TrackBlockRenderer, com.usesenko.app.ui.chat.blocks.document.DocumentBlockRenderer, com.usesenko.app.ui.chat.blocks.images.ImagesProjectRenderer, com.usesenko.app.ui.chat.blocks.decks.DeckProjectRenderer, com.usesenko.app.ui.chat.blocks.spreadsheet.SpreadsheetBlockRenderer, SenseBlockRenderer,
        CountdownBlockRenderer, ContactBlockRenderer, TableBlockRenderer, RecipeBlockRenderer, ClockBlockRenderer, ArtifactBlockRenderer, ReceiptBlockRenderer, CheckoutBlockRenderer, ScoreBlockRenderer, StockBlockRenderer, TripBlockRenderer,
    )

    /** Registered fence languages (lower case), for [RichBlockFences.repair]. */
    val languages: Set<String> get() = renderers.mapTo(HashSet()) { it.language }

    /** [RichBlockFences.repair] with the registered languages. */
    fun repairFences(text: String): String = RichBlockFences.repair(text, languages)

    fun renderer(language: String?): RichBlockRenderer? {
        val lang = language?.lowercase()?.takeIf { it.isNotEmpty() } ?: return null
        return renderers.firstOrNull { it.language == lang }
    }

    fun accepts(renderer: RichBlockRenderer, body: String): Boolean =
        body.toByteArray(Charsets.UTF_8).size <= renderer.maxBytes
}

object MapBlockRenderer : RichBlockRenderer {
    override val language = "map"
    override val maxBytes = MapBlock.MAX_BYTES
    @Composable override fun Render(body: String): Boolean = ChatMapCard(body)
}
