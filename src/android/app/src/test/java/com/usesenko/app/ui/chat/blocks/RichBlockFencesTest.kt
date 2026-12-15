package com.usesenko.app.ui.chat.blocks

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Shared fixtures: src/shared/blocks/fixtures/fence_repair_cases.json (iOS: RichBlockFencesTests). */
class RichBlockFencesTest {
    private fun fixture(): JSONObject {
        val path = "shared/blocks/fixtures/fence_repair_cases.json"
        return JSONObject(File("../../$path").takeIf { it.exists() }?.readText() ?: File("../../../$path").readText())
    }

    @Test fun repairCases() {
        val f = fixture()
        val languages = f.getJSONArray("languages").let { a -> (0 until a.length()).map { a.getString(it) }.toSet() }
        val cases = f.getJSONArray("cases")
        for (i in 0 until cases.length()) {
            val c = cases.getJSONArray(i)
            val repaired = RichBlockFences.repair(c.getString(0), languages)
            assertEquals("case $i", c.getString(1), repaired)
            assertEquals("case $i is idempotent", repaired, RichBlockFences.repair(repaired, languages))
        }
    }

    @Test fun registryRepairsEveryRegisteredCard() {
        assertTrue("score" in RichBlockRegistry.languages)
        assertEquals("```score\n{\"a\":1}\n```", RichBlockRegistry.repairFences("```score {\"a\":1}```"))
    }
}
