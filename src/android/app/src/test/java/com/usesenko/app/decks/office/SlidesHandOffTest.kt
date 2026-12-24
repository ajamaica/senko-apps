package com.usesenko.app.decks.office

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Test

/** The Aa sheet's and the + grid's router: every hand-off waits for the sheet to close (handOffFirst); only the grid closes on a pick. */
class SlidesHandOffTest {
    private val events = mutableListOf<String>()
    private val screen = SlidesRouter(
        form = { events += "form:${it.optString("id")}" }, moreTools = { events += "moreTools:$it" },
        importer = { id, _ -> events += "importer:$id" }, review = { events += "review:$it" }, dismiss = { events += "dismiss" },
        edit = { begin -> events += "edit"; begin() }, sheet = { events += "sheet:$it" },
    )
    /** A sheet's close: it has gone, then the hand-off runs. */
    private val close: (() -> Unit) -> Unit = { then -> events += "closed"; then() }

    private fun check(expected: List<String>, action: () -> Unit) {
        events.clear()
        action()
        assertEquals(expected, events)
    }

    @Test fun everyHandOffComesAfterTheSheetHasGone() {
        for (closeOnPick in listOf(true, false)) {
            val routed = handOffFirst(screen, close, closeOnPick)
            check(listOf("closed", "form:insert.chart")) { routed.form(JSONObject().put("id", "insert.chart")) }
            check(listOf("closed", "moreTools:Insert")) { routed.moreTools("Insert") }
            check(listOf("closed", "importer:design.background")) { routed.importer("design.background", null) }
            check(listOf("closed", "review:review.spelling")) { routed.review("review.spelling") }
            check(listOf("closed", "edit", "begin")) { routed.edit { events += "begin" } }
            check(listOf("closed", "sheet:FIND")) { routed.sheet(SlidesSheet.FIND) }
        }
    }

    @Test fun onlyTheGridClosesOnAPick() {
        check(listOf("closed", "dismiss")) { handOffFirst(screen, close, closeOnPick = true).dismiss() }
        check(emptyList()) { handOffFirst(screen, close, closeOnPick = false).dismiss() }
    }
}
