package com.usesenko.app.decks.office

import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/**
 * The galleries (spec §4.4) from the catalog's `galleries`: one tile per entry with its command's params. Drawn
 * natively (plan ruling 5); `drawn` false is a labelled placeholder tile. Pure; iOS twin SlideGallery.swift.
 */
enum class SlideGallery(val key: String, val command: String) {
    NEW_SLIDE("layouts", "slide.new"), SLIDE_LAYOUT("layouts", "slide.layout"), SHAPES("shapes", "shape.insert"),
    THEMES("themes", "design.theme"), COLORS("colorSchemes", "design.colors"), FONTS("fontSchemes", "design.fonts"),
    TRANSITIONS("transitions", "transition.set"), ANIMATIONS("animations", "animation.set"), TABLE_STYLES("tableStyles", "table.style"),
    /** The icons come from the `ui.icons` query ([iconTiles]), not from the catalog's galleries. */
    ICONS("icons", "insert.icon"), VARIANTS("variants", "design.variant");

    enum class Sketch { TITLE, TITLE_CONTENT, TWO_CONTENT, COMPARISON, TITLE_ONLY, BLANK, SECTION, PICTURE, CAPTION }

    data class Tile(
        val key: String, val label: String, val section: String?, val drawn: Boolean,
        val colors: List<String> = emptyList(), val font: String? = null, val sketch: Sketch? = null,
        /** The command's params: String values; a layout id is a Long or a String. The view adds a shape's placement rect. */
        val params: Map<String, Any>,
        /** An icon's outline, drawn as a stroke ([SlideIconPath]). */
        val icon: SlideIconPath? = null,
        /** The one in use now (the deck's variant): ringed, and read as selected. */
        val current: Boolean = false,
        /** Draws the colours alone, as a strip of swatches (a theme variant). */
        val strip: Boolean = false,
    )

    companion object {
        /** Every preset the engine's Shapes gallery offers draws its glyph (S4 critique #1); any other is a placeholder. */
        val DRAWN_SHAPES: Set<String> get() = SLIDE_SHAPE_GLYPHS.keys
        val ANIMATION_CLASSES = mapOf("entr" to "entrance", "emph" to "emphasis", "exit" to "exit", "path" to "motionPath")

        /**
         * DeckCraft's `builtin_color_schemes()` beyond the themes (model/src/theme.rs, pinned 99f845c), lowercased name to
         * `#RRGGBB` in the engine's order: a scheme with no theme of the same name draws these. Same values as iOS.
         */
        val BUILTIN_SCHEME_COLORS: Map<String, List<String>> = mapOf(
            "grayscale" to "000000 FFFFFF 000000 F8F8F8 DDDDDD B2B2B2 969696 808080 5F5F5F 4D4D4D 5F5F5F 919191",
            "ocean" to "000000 FFFFFF 13293D E8F1F2 006494 247BA0 1B98E0 6CC1E8 13293D 0B3954 1B98E0 6CC1E8",
            "sunset" to "2B2118 FFFFFF 6F1A07 FFF3E6 FF9F1C FFBF69 CB997E E76F51 F4A261 2A9D8F E76F51 2A9D8F",
            "forest" to "1B1B1B FFFFFF 283618 FEFAE0 606C38 DDA15E BC6C25 283618 8A9A5B 4F772D 606C38 BC6C25",
            "berry" to "1F0A1D FFFFFF 4A1942 F7E8F3 893168 C6426E EB6A8F 4A1942 7D7ABC 56A3A6 893168 56A3A6",
        ).mapValues { (_, v) -> v.split(" ").map { "#$it" } }

        fun layoutSketch(name: String): Sketch? {
            val n = name.lowercase()
            return when {
                "comparison" in n -> Sketch.COMPARISON
                "two" in n -> Sketch.TWO_CONTENT
                "section" in n -> Sketch.SECTION
                "picture" in n -> Sketch.PICTURE
                "caption" in n -> Sketch.CAPTION
                "blank" in n -> Sketch.BLANK
                "title only" in n -> Sketch.TITLE_ONLY
                "title slide" in n -> Sketch.TITLE
                "content" in n -> Sketch.TITLE_CONTENT
                else -> null
            }
        }

        /** Strict typed read: a non-string (number, boolean, null) is "", never coerced. */
        private fun JSONObject.text(key: String): String = opt(key) as? String ?: ""
        private fun String.orNull(): String? = ifEmpty { null }

        /** Only well-formed "#RRGGBB" strings (uppercased); anything else in the list is dropped. */
        private fun JSONArray?.hexColors(): List<String> {
            if (this == null) return emptyList()
            return (0 until length()).mapNotNull { i ->
                val s = opt(i) as? String ?: return@mapNotNull null
                if (s.length != 7 || !s.startsWith("#")) return@mapNotNull null
                SlideSwatches.normalized(s)?.let { "#$it" }
            }
        }

        /**
         * [words] names the engine's shapes, transitions, animations and table styles and their categories (the
         * catalog-name table); layouts, themes, colours and fonts are the deck's own names and stay as they are.
         * Keys and params stay the engine's.
         */
        fun tiles(gallery: SlideGallery, catalog: JSONObject?, words: SlideCatalogWords = SlideCatalogWords.ENGLISH): List<Tile> {
            val galleries = catalog?.optJSONObject("galleries") ?: return emptyList()
            val entries = galleries.optJSONArray(gallery.key) ?: return emptyList()
            val themes = galleries.optJSONArray("themes")
            return (0 until entries.length()).mapNotNull { i ->
                when (gallery) {
                    SHAPES -> entries.optJSONObject(i)?.let { e ->
                        val name = e.text("name").ifEmpty { return@let null }
                        Tile(name, words.word(e.text("label").ifEmpty { name }), e.text("category").orNull()?.let(words::word), name in DRAWN_SHAPES, params = mapOf("preset" to name))
                    }
                    NEW_SLIDE, SLIDE_LAYOUT -> entries.optJSONObject(i)?.let { e ->
                        // A layout id is a whole number or a string; anything else can't be sent back to the engine.
                        val id: Any = when (val raw = e.opt("id")) {
                            is Number -> {
                                val d = raw.toDouble()
                                if (d != Math.rint(d) || Math.abs(d) >= 1e15) return@let null
                                d.toLong()
                            }
                            is String -> raw
                            else -> return@let null
                        }
                        val key = id.toString().ifEmpty { return@let null }
                        val name = e.text("name")
                        val sketch = layoutSketch(name)
                        Tile(key, e.text("label").ifEmpty { name }, null, sketch != null, sketch = sketch, params = mapOf("layout" to id))
                    }
                    THEMES -> entries.optJSONObject(i)?.let { e ->
                        val name = e.text("name").ifEmpty { return@let null }
                        val colors = e.optJSONArray("colors").hexColors()
                        Tile(name, name, null, colors.size >= 4, colors, e.text("major").orNull(), params = mapOf("name" to name))
                    }
                    COLORS -> (entries.opt(i) as? String)?.ifEmpty { null }?.let { name ->
                        val theme = (0 until (themes?.length() ?: 0)).mapNotNull { themes!!.optJSONObject(it) }.firstOrNull { it.text("name").equals(name, ignoreCase = true) }
                        val colors = if (theme != null) theme.optJSONArray("colors").hexColors() else BUILTIN_SCHEME_COLORS[name.lowercase(Locale.ROOT)].orEmpty()
                        Tile(name, name, null, colors.size >= 4, colors, params = mapOf("name" to name))
                    }
                    FONTS -> entries.optJSONObject(i)?.let { e ->
                        val name = e.text("name").ifEmpty { return@let null }
                        Tile(name, name, null, true, font = e.text("major").orNull(), params = mapOf("name" to name))
                    }
                    TRANSITIONS -> entries.optJSONObject(i)?.let { e ->
                        val id = e.text("id").ifEmpty { return@let null }
                        Tile(id, words.word(e.text("label").ifEmpty { id }, "transition"),e.text("category").orNull()?.let(words::word), true, params = mapOf("kind" to id))
                    }
                    ANIMATIONS -> entries.optJSONObject(i)?.let { e ->
                        val id = e.text("id").ifEmpty { return@let null }
                        val engineClass = e.text("class")
                        // Classes animation.set can't take (media calls, unknown) aren't offered.
                        val cls = ANIMATION_CLASSES[engineClass] ?: return@let null
                        Tile("$cls.$id", words.word(e.text("label").ifEmpty { id }), cls, true, params = mapOf("effect" to id, "class" to cls))
                    }
                    TABLE_STYLES -> entries.optJSONObject(i)?.let { e ->
                        val name = e.text("name").ifEmpty { return@let null }
                        Tile(name, words.word(e.text("label").ifEmpty { name }), null, false, params = mapOf("style" to name))
                    }
                    // A variant's `name` is its index, a whole number, which is what design.variant takes.
                    VARIANTS -> entries.optJSONObject(i)?.let { e ->
                        val index = e.index("name") ?: return@let null
                        val colors = e.optJSONArray("colors").hexColors()
                        Tile(index.toString(), e.text("label").ifEmpty { (index + 1).toString() }, null, colors.isNotEmpty(), colors,
                            params = mapOf("index" to index), current = e.opt("current") == true, strip = true)
                    }
                    ICONS -> null
                }
            }
        }

        /** A whole, non-negative number (an index the engine gave), or null: a string or a fraction is never coerced. */
        private fun JSONObject.index(key: String): Long? {
            val d = (opt(key) as? Number)?.toDouble() ?: return null
            return if (d != Math.rint(d) || d < 0 || d >= 1e15) null else d.toLong()
        }

        /**
         * The Icons gallery's tiles from `ui.icons` (`{name, label, category, stroke, path}`), in the engine's order under
         * their categories. A label is the catalog's option name for the icon (`option:<name>`), else the engine's label.
         * [search] keeps the icons whose shown label, English label, name or category holds it (case folded in the
         * user's locale, as More Tools). An icon with no name or no drawable path is left out.
         */
        fun iconTiles(icons: JSONArray?, words: SlideCatalogWords = SlideCatalogWords.ENGLISH, search: String = ""): List<Tile> {
            if (icons == null) return emptyList()
            val locale = Locale.getDefault()
            val query = search.trim().lowercase(locale)
            return (0 until icons.length()).mapNotNull { i ->
                val e = icons.optJSONObject(i) ?: return@mapNotNull null
                val name = e.text("name").ifEmpty { return@mapNotNull null }
                val path = SlideIconPath.parse(e.text("path"), (e.opt("stroke") as? Number)?.toFloat() ?: 2f) ?: return@mapNotNull null
                val english = e.text("label").ifEmpty { name }
                val label = words.lookup("option:$name") ?: english
                val category = e.text("category").orNull()
                val shownCategory = category?.let(words::word)
                if (query.isNotEmpty() && !"$label $english $name ${shownCategory.orEmpty()} ${category.orEmpty()}".lowercase(locale).contains(query)) return@mapNotNull null
                Tile(name, label, shownCategory, true, params = mapOf("name" to name), icon = path)
            }
        }
    }
}
