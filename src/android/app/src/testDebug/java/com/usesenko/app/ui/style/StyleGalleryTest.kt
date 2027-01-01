package com.usesenko.app.ui.style

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The debug Style gallery shows every token of the shared file and every component with an Android entry. */
class StyleGalleryTest {
    private val tokens: JSONObject = JSONObject(
        checkNotNull(javaClass.getResourceAsStream("/tokens.json")) { "tokens.json is not on the test classpath" }
            .bufferedReader().use { it.readText() },
    )

    /** org.json does not keep file order, so the lists are compared as sets of names. */
    private fun keys(group: String): List<String> = tokens.getJSONObject(group).keys().asSequence().toList()

    /** Keys the Android gallery must show: a token whose only entry is `{"ios": n}` has no Android value. */
    private fun androidKeys(group: String): List<String> {
        val items = tokens.getJSONObject(group)
        return items.keys().asSequence().filter { key ->
            val value = items.get(key)
            !(value is JSONObject && value.length() == 1 && value.has("ios"))
        }.toList()
    }

    /** Paths under `control` with an Android value: a `{"ios", "android"}` pair counts, an iOS-only value does not. */
    private fun controlPaths(node: JSONObject, prefix: String = ""): List<String> =
        node.keys().asSequence().flatMap { key ->
            val path = if (prefix.isEmpty()) key else "$prefix.$key"
            when (val value = node.get(key)) {
                is JSONObject -> when {
                    value.has("android") -> sequenceOf(path)
                    value.has("ios") -> emptySequence()
                    else -> controlPaths(value, path).asSequence()
                }
                else -> sequenceOf(path)
            }
        }.toList()

    @Test
    fun galleryListsEveryToken() {
        assertEquals(keys("color").sorted(), StyleGalleryContent.colourNames.sorted())
        assertEquals(keys("type").sorted(), StyleGalleryContent.typeRoles.sorted())
        assertEquals(androidKeys("space").sorted(), StyleGalleryContent.spaces.keys.sorted())
        assertEquals(androidKeys("radius").sorted(), StyleGalleryContent.radii.keys.sorted())
        assertEquals(androidKeys("border").sorted(), StyleGalleryContent.borders.keys.sorted())
        assertEquals(androidKeys("icon").sorted(), StyleGalleryContent.icons.keys.sorted())
        assertEquals(controlPaths(tokens.getJSONObject("control")).sorted(), StyleGalleryContent.controls.keys.sorted())
        // A row is a token or one value of a token group, written `press.scale`.
        assertEquals(keys("motion").sorted(), StyleGalleryContent.motion.keys.map { it.substringBefore('.') }.sorted())
        for (name in listOf("press.scale", "swap.scale", "rise", "stagger", "drag.resistance", "loop")) {
            assertTrue(name, name in StyleGalleryContent.motion)
        }
        // The token sections are drawn from this map, so a section cannot be listed without being drawn.
        assertEquals(StyleGalleryContent.tokenSectionNames, tokenSections.keys.toList())
        assertEquals(
            listOf("Colours", "Type", "Space", "Radius and border", "Icon sizes", "Elevation", "Control", "Motion"),
            StyleGalleryContent.tokenSectionNames,
        )
        // The screen draws the sections from this map, so a component cannot be listed without being drawn.
        assertEquals(StyleGalleryContent.componentNames, componentSections.keys.toList())
        assertEquals(
            listOf(
                "SenkoActionButton", "SenkoCircleButton", "SenkoCloseButton", "SenkoIconButton", "SenkoChip",
                "SenkoModeControl", "SenkoSegmented", "SenkoMenu", "SenkoSliderRow", "SenkoFitText", "SenkoAdjustRuler", "SenkoField", "SenkoSearchField",
                "SenkoSheetHeader", "SenkoSheetScaffold", "SenkoDialog", "SenkoDialogCard", "SenkoEmptyState", "SenkoSectionEmpty", "SenkoSpinner",
                "SenkoProgressBar", "SenkoBanner", "SenkoPassingNote", "SenkoBadge", "senkoCard", "SenkoChoiceRow", "SenkoCheckbox",
                "SenkoMark", "SenkoEditorTitleButton", "SenkoKeyboardBar", "SenkoToolButton", "SenkoPanelHeader", "SenkoFindBar",
                "SenkoActionTile", "SenkoToolDock", "ShellBar", "SenkoToolStrip", "SenkoStageBar", "StudioShell",
            ),
            StyleGalleryContent.componentNames,
        )
    }

    /** The Motion section draws its rows from this map, so a pattern cannot be listed without being drawn. */
    @Test
    fun galleryListsEveryMicroAnimation() {
        assertEquals(
            listOf(
                "Press", "Icon toggle", "Check mark draws", "Confirm in place", "Glyph replace", "Count rolls", "Disclosure opens", "Row leaves",
                "Staggered entrance", "Settle",
            ),
            StyleGalleryContent.microAnimationNames,
        )
    }
}
