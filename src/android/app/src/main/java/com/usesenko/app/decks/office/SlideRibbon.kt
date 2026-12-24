package com.usesenko.app.decks.office

import com.usesenko.app.office.core.OfficeRibbonFit

/**
 * The wide ribbon (spec §4.2; plan rulings 2, 3, 6, 11): tabs, groups, tools with declared widths, catalog command
 * ids, native ids and how each is drawn; the Aa sheet's rows, the + grid and the tab rules. Pure; pinned by
 * src/shared/decks/ui/ribbon-cases.json. iOS twin: SlideRibbon.swift.
 */
object SlideRibbon {
    const val BUTTON = 44.0
    const val MENU = 48.0
    const val SWATCH = 56.0
    const val LABELLED = 72.0
    const val FONT_FIELD = 100.0
    const val SIZE_FIELD = 72.0
    const val ROW_PADDING = 2 * OfficeRibbonFit.ROW_PADDING

    enum class Tab(val tag: String) {
        HOME("home"), INSERT("insert"), DESIGN("design"), ANIMATE("animate"), SLIDE_SHOW("slideshow"), REVIEW("review"), VIEW("view"),
        SHAPE("shape"), PICTURE("picture"), TABLE("table"), CHART("chart");

        val isContext: Boolean get() = this == SHAPE || this == PICTURE || this == TABLE || this == CHART
        val testTag: String get() = "slides.ribbon.tab.$tag"

        companion object {
            /** The ribbon tab that takes over an open Aa tab when the window turns wide (iOS: Tab(carrying:)). */
            fun carrying(format: SlidesFormatTab): Tab = when (format) {
                SlidesFormatTab.TEXT, SlidesFormatTab.ARRANGE, SlidesFormatTab.SLIDE -> HOME
                SlidesFormatTab.SHAPE -> SHAPE
                SlidesFormatTab.TABLE -> TABLE
                SlidesFormatTab.PICTURE -> PICTURE
                SlidesFormatTab.CHART -> CHART
                SlidesFormatTab.DESIGN -> DESIGN
                SlidesFormatTab.ANIMATE -> ANIMATE
            }

            fun of(context: SlideSelectionFormat.Context): Tab = when (context) {
                SlideSelectionFormat.Context.SHAPE -> SHAPE
                SlideSelectionFormat.Context.PICTURE -> PICTURE
                SlideSelectionFormat.Context.TABLE -> TABLE
                SlideSelectionFormat.Context.CHART -> CHART
            }
        }
    }

    enum class Group(val tag: String) {
        FONT("font"), CHARACTER("character"), PARAGRAPH("paragraph"), CLIPBOARD("clipboard"), SLIDES("slides"), ARRANGE("arrange"),
        TOOLS("tools"), INSERT("insert"), GRAPHICS("graphics"), MEDIA("media"), SYMBOLS("symbols"), THEMES("themes"), CUSTOMIZE("customize"),
        MASTER("master"), TRANSITION("transition"), ANIMATION("animation"), START("start"), SETUP("setup"), COMMENTS("comments"),
        PROOFING("proofing"), VIEWS("views"), SHOW("show"), TEXT("text"), STYLE("style"), SIZE("size"), ACCESSIBILITY("accessibility"),
        ADJUST("adjust"), CELLS("cells"), ROWS_COLUMNS("rowscolumns"), MERGE("merge"), DISTRIBUTE("distribute"), CHART("chart"),
        EDITING("editing"), COMPARE("compare"), GUIDES("guides"), DIAGRAM("diagram"), LINKS("links"), PICTURE_STYLES("picturestyles"),
        ALIGNMENT("alignment"),
    }

    /**
     * How a tool is drawn and what a tap does; see the iOS twin's Action for each case. FIND, REUSE, ALBUM and COMPARE open
     * their own sheets ([SlidesSheet]); ENTRIES lists the catalog entries of all the tool's commands.
     */
    enum class Action { FIELD, RUN, MENU, ENTRIES, FORM, INSERT_TEXT, PICKER, IMPORTER, POPOVER, REVIEW, SHOW, VIEW, MORE_TOOLS, EDIT, SWATCH, GALLERY, FIND, REUSE, ALBUM, COMPARE }

    enum class Tool(
        val tag: String, val width: Double, val commands: List<String>, val action: Action,
        val swatch: SlideSwatches.Kind? = null, val gallery: SlideGallery? = null, val native: List<String> = emptyList(),
    ) {
        FONT("font", FONT_FIELD, listOf("format.font"), Action.FIELD),
        SIZE("size", SIZE_FIELD, listOf("format.size"), Action.FIELD),
        GROW("grow", BUTTON, listOf("format.grow"), Action.RUN),
        SHRINK("shrink", BUTTON, listOf("format.shrink"), Action.RUN),
        BOLD("bold", BUTTON, listOf("format.bold"), Action.RUN),
        ITALIC("italic", BUTTON, listOf("format.italic"), Action.RUN),
        UNDERLINE("underline", BUTTON, listOf("format.underline"), Action.RUN),
        STRIKE("strike", BUTTON, listOf("format.strikethrough"), Action.RUN),
        COLOR("color", SWATCH, listOf("format.color"), Action.SWATCH, swatch = SlideSwatches.Kind.TEXT),
        HIGHLIGHT("highlight", SWATCH, listOf("format.highlight"), Action.SWATCH, swatch = SlideSwatches.Kind.HIGHLIGHT),
        CLEAR_FORMAT("clearformat", BUTTON, listOf("format.clear"), Action.RUN),
        BULLETS("bullets", BUTTON, listOf("format.bullets"), Action.RUN),
        NUMBERING("numbering", BUTTON, listOf("format.numbering"), Action.RUN),
        OUTDENT("outdent", BUTTON, listOf("format.outdent"), Action.RUN),
        INDENT("indent", BUTTON, listOf("format.indent"), Action.RUN),
        ALIGN_LEFT("alignleft", BUTTON, listOf("format.alignLeft"), Action.RUN),
        ALIGN_CENTER("aligncenter", BUTTON, listOf("format.alignCenter"), Action.RUN),
        ALIGN_RIGHT("alignright", BUTTON, listOf("format.alignRight"), Action.RUN),
        JUSTIFY("justify", BUTTON, listOf("format.justify"), Action.RUN),
        LINE_SPACING("linespacing", MENU, listOf("format.lineSpacing"), Action.MENU),
        CUT("cut", BUTTON, listOf("edit.cut"), Action.RUN),
        COPY("copy", BUTTON, listOf("edit.copy"), Action.RUN),
        PASTE("paste", MENU, listOf("edit.paste", "edit.pasteText"), Action.MENU),
        PAINTER("painter", MENU, listOf("format.painter", "format.painterApply"), Action.MENU),
        NEW_SLIDE("newslide", LABELLED, listOf("slide.new"), Action.GALLERY, gallery = SlideGallery.NEW_SLIDE),
        LAYOUT("layout", LABELLED, listOf("slide.layout"), Action.GALLERY, gallery = SlideGallery.SLIDE_LAYOUT),
        DUPLICATE_SLIDE("duplicateslide", BUTTON, listOf("slide.duplicate"), Action.RUN),
        DELETE_SLIDE("deleteslide", BUTTON, listOf("slide.delete"), Action.RUN),
        HIDE_SLIDE("hideslide", LABELLED, listOf("slide.hide"), Action.RUN),
        ARRANGE("arrange", MENU, listOf("arrange.bringToFront", "arrange.bringForward", "arrange.sendBackward", "arrange.sendToBack", "arrange.group", "arrange.ungroup", "arrange.regroup", "arrange.rotateLeft", "arrange.rotateRight", "arrange.flipHorizontal", "arrange.flipVertical", "arrange.align", "arrange.distribute"), Action.MENU),
        MORE_TOOLS("moretools", LABELLED, listOf(), Action.MORE_TOOLS),
        TEXT_BOX("textbox", LABELLED, listOf("insert.textBox"), Action.INSERT_TEXT),
        SHAPE("shape", LABELLED, listOf("shape.insert"), Action.GALLERY, gallery = SlideGallery.SHAPES),
        PICTURE("picture", LABELLED, listOf(), Action.IMPORTER, native = listOf("insert.picture")),
        TABLE("table", LABELLED, listOf("insert.table"), Action.PICKER),
        CHART("chart", LABELLED, listOf("insert.chart"), Action.FORM),
        SMART_ART("smartart", LABELLED, listOf("insert.smartArt"), Action.FORM),
        WORD_ART("wordart", LABELLED, listOf("insert.wordArt"), Action.FORM),
        MEDIA("media", LABELLED, listOf(), Action.IMPORTER, native = listOf("insert.audio", "insert.video")),
        LINK("link", LABELLED, listOf("insert.hyperlink"), Action.FORM),
        SYMBOL("symbol", LABELLED, listOf("insert.symbol"), Action.FORM),
        DATE_TIME("datetime", LABELLED, listOf("insert.dateTime"), Action.FORM),
        SLIDE_NUMBER("slidenumber", LABELLED, listOf("insert.slideNumber"), Action.RUN),
        THEME("theme", LABELLED, listOf("design.theme"), Action.GALLERY, gallery = SlideGallery.THEMES),
        COLORS("colors", LABELLED, listOf("design.colors"), Action.GALLERY, gallery = SlideGallery.COLORS),
        FONTS("fonts", LABELLED, listOf("design.fonts"), Action.GALLERY, gallery = SlideGallery.FONTS),
        BACKGROUND("background", LABELLED, listOf("design.background", "design.hideBackgroundGraphics"), Action.MENU),
        SLIDE_SIZE("slidesize", LABELLED, listOf("design.slideSize"), Action.ENTRIES),
        HEADER_FOOTER("headerfooter", LABELLED, listOf("design.headerFooter"), Action.FORM),
        SLIDE_MASTER("slidemaster", LABELLED, listOf("view.slideMaster", "view.closeMaster"), Action.MENU),
        TRANSITION("transition", LABELLED, listOf("transition.set"), Action.GALLERY, gallery = SlideGallery.TRANSITIONS),
        TRANSITION_OPTIONS("transitionoptions", LABELLED, listOf("transition.options"), Action.FORM),
        TRANSITION_TIMING("transitiontiming", LABELLED, listOf("transition.timing"), Action.FORM),
        APPLY_ALL("applyall", LABELLED, listOf("transition.applyAll"), Action.RUN),
        ANIMATION("animation", LABELLED, listOf("animation.set", "animation.add"), Action.GALLERY, gallery = SlideGallery.ANIMATIONS),
        ANIMATION_OPTIONS("animationoptions", LABELLED, listOf("animation.options"), Action.FORM),
        ANIMATION_TIMING("animationtiming", LABELLED, listOf("animation.timing"), Action.FORM),
        ANIMATION_PAINTER("animationpainter", LABELLED, listOf("animation.painter", "animation.painterApply"), Action.MENU),
        ANIMATION_ORDER("animationorder", LABELLED, listOf("animation.move"), Action.FORM),
        PLAY_START("playstart", LABELLED, listOf(), Action.SHOW),
        PLAY_CURRENT("playcurrent", LABELLED, listOf(), Action.SHOW),
        REHEARSE("rehearse", LABELLED, listOf(), Action.SHOW),
        CUSTOM_SHOWS("customshows", LABELLED, listOf("show.customShow"), Action.MENU),
        SETUP_SHOW("setupshow", LABELLED, listOf("show.setup"), Action.FORM),
        NEW_COMMENT("newcomment", LABELLED, listOf("comment.add"), Action.FORM),
        SHOW_COMMENTS("showcomments", LABELLED, listOf(), Action.REVIEW, native = listOf("comment.list")),
        REPLY("reply", LABELLED, listOf("comment.reply"), Action.FORM),
        RESOLVE("resolve", LABELLED, listOf("comment.resolve"), Action.FORM),
        DELETE_COMMENT("deletecomment", LABELLED, listOf("comment.delete"), Action.FORM),
        SPELLING("spelling", LABELLED, listOf(), Action.REVIEW, native = listOf("review.spelling")),
        ACCESSIBILITY("accessibility", LABELLED, listOf(), Action.REVIEW, native = listOf("review.accessibility")),
        NORMAL("normal", LABELLED, listOf(), Action.VIEW),
        OUTLINE("outline", LABELLED, listOf(), Action.VIEW),
        SORTER("sorter", LABELLED, listOf(), Action.VIEW),
        NOTES_PAGE("notespage", LABELLED, listOf(), Action.VIEW),
        READING("reading", LABELLED, listOf(), Action.VIEW),
        RULER("ruler", BUTTON, listOf(), Action.VIEW),
        GRIDLINES("gridlines", BUTTON, listOf(), Action.VIEW),
        GUIDES("guides", BUTTON, listOf(), Action.VIEW),
        NOTES("notes", BUTTON, listOf(), Action.VIEW),
        GRAYSCALE("grayscale", BUTTON, listOf(), Action.VIEW),
        OBJECTS("objects", BUTTON, listOf(), Action.VIEW),
        EDIT_TEXT("edittext", LABELLED, listOf(), Action.EDIT, native = listOf("ui.textDraft")),
        FILL("fill", SWATCH, listOf("shape.fill"), Action.SWATCH, swatch = SlideSwatches.Kind.FILL),
        LINE("line", SWATCH, listOf("shape.line"), Action.SWATCH, swatch = SlideSwatches.Kind.LINE),
        EFFECTS("effects", MENU, listOf("shape.effects"), Action.ENTRIES),
        QUICK_STYLE("quickstyle", MENU, listOf("shape.quickStyle"), Action.FORM),
        POSITION("position", LABELLED, listOf("shape.setBounds"), Action.FORM),
        ALT_TEXT("alttext", LABELLED, listOf("shape.altText"), Action.FORM),
        CROP("crop", LABELLED, listOf("picture.crop"), Action.FORM),
        CORRECTIONS("corrections", LABELLED, listOf("picture.adjust"), Action.FORM),
        RESET_PICTURE("resetpicture", LABELLED, listOf("picture.reset"), Action.RUN),
        REPLACE_PICTURE("replacepicture", LABELLED, listOf(), Action.IMPORTER, native = listOf("picture.change")),
        PLAYBACK("playback", LABELLED, listOf("media.options", "media.posterFrame"), Action.POPOVER, native = listOf("media.gifPlay", "media.relink")),
        EDIT_CELLS("editcells", LABELLED, listOf(), Action.EDIT, native = listOf("ui.table")),
        INSERT_ABOVE("insertabove", LABELLED, listOf("table.insertRowAbove"), Action.RUN),
        INSERT_BELOW("insertbelow", LABELLED, listOf("table.insertRowBelow"), Action.RUN),
        INSERT_LEFT("insertleft", LABELLED, listOf("table.insertColumnLeft"), Action.RUN),
        INSERT_RIGHT("insertright", LABELLED, listOf("table.insertColumnRight"), Action.RUN),
        DELETE_ROWS("deleterows", LABELLED, listOf("table.deleteRow"), Action.RUN),
        DELETE_COLUMNS("deletecolumns", LABELLED, listOf("table.deleteColumn"), Action.RUN),
        MERGE("merge", LABELLED, listOf("table.merge"), Action.FORM),
        SPLIT("split", LABELLED, listOf("table.split"), Action.FORM),
        TABLE_STYLE("tablestyle", LABELLED, listOf("table.style"), Action.GALLERY, gallery = SlideGallery.TABLE_STYLES),
        SHADING("shading", SWATCH, listOf("table.cellFill"), Action.SWATCH, swatch = SlideSwatches.Kind.SHADING),
        TABLE_OPTIONS("tableoptions", LABELLED, listOf("table.options"), Action.FORM),
        DISTRIBUTE_ROWS("distributerows", LABELLED, listOf("table.distributeRows"), Action.RUN),
        DISTRIBUTE_COLUMNS("distributecolumns", LABELLED, listOf("table.distributeColumns"), Action.RUN),
        CHART_TYPE("charttype", LABELLED, listOf("chart.type"), Action.FORM),
        CHART_DATA("chartdata", LABELLED, listOf("chart.data"), Action.FORM),
        CHART_OPTIONS("chartoptions", LABELLED, listOf("chart.options"), Action.FORM),
        FIND("find", LABELLED, listOf("text.replace"), Action.FIND, native = listOf("ui.find")),
        REUSE_SLIDES("reuseslides", LABELLED, listOf(), Action.REUSE, native = listOf("slide.reuseList", "slide.reuse")),
        ICONS("icons", LABELLED, listOf("insert.icon"), Action.GALLERY, gallery = SlideGallery.ICONS, native = listOf("ui.icons")),
        PHOTO_ALBUM("photoalbum", LABELLED, listOf(), Action.ALBUM, native = listOf("insert.photoAlbum")),
        ZOOM("zoom", LABELLED, listOf("insert.zoom"), Action.ENTRIES),
        ACTION("action", LABELLED, listOf("shape.action"), Action.FORM),
        VARIANTS("variants", LABELLED, listOf("design.variant"), Action.GALLERY, gallery = SlideGallery.VARIANTS),
        THEME_EFFECTS("themeeffects", LABELLED, listOf("design.effects"), Action.FORM),
        DESIGN_IDEAS("designideas", LABELLED, listOf("design.applyIdea"), Action.FORM),
        BROWSE_THEME("browsetheme", LABELLED, listOf(), Action.IMPORTER, native = listOf("design.browseTheme")),
        TRANSITION_SOUND("transitionsound", LABELLED, listOf("transition.sound"), Action.ENTRIES),
        PREVIOUS_COMMENT("previouscomment", LABELLED, listOf("comment.prev"), Action.RUN),
        NEXT_COMMENT("nextcomment", LABELLED, listOf("comment.next"), Action.RUN),
        COMPARE("compare", LABELLED, listOf(), Action.COMPARE, native = listOf("review.compare", "review.revisions", "review.accept", "review.reject", "review.endCompare")),
        GUIDELINES("guidelines", LABELLED, listOf("guide.add", "guide.move", "guide.delete"), Action.ENTRIES),
        TEXT_TRANSFORM("texttransform", LABELLED, listOf("format.textWarp"), Action.FORM),
        DIAGRAM("diagram", LABELLED, listOf("smartArt.setNodes", "smartArt.addNode", "smartArt.removeNode", "smartArt.promote", "smartArt.demote", "smartArt.layout", "smartArt.style", "smartArt.colors", "smartArt.fromText", "smartArt.toText", "smartArt.toShapes"), Action.ENTRIES),
        PICTURE_STYLE("picturestyle", LABELLED, listOf("picture.style"), Action.FORM),
        RECOLOR("recolor", LABELLED, listOf("picture.recolor"), Action.FORM),
        ARTISTIC("artistic", LABELLED, listOf("picture.artisticEffect"), Action.FORM),
        REMOVE_BACKGROUND("removebackground", LABELLED, listOf("picture.removeBackground"), Action.FORM),
        TRANSPARENT_COLOR("transparentcolor", LABELLED, listOf("picture.transparentColor"), Action.ENTRIES),
        COMPRESS("compress", LABELLED, listOf("picture.compress"), Action.FORM),
        BORDERS("borders", LABELLED, listOf("table.borders"), Action.ENTRIES),
        CELL_ALIGN("cellalign", LABELLED, listOf("table.cellAlign"), Action.FORM),
        CELL_MARGINS("cellmargins", LABELLED, listOf("table.cellMargins"), Action.ENTRIES),
        ;

        val testTag: String get() = "slides.ribbon.$tag"
    }

    val TABS: Map<Tab, List<Pair<Group, List<Tool>>>> = linkedMapOf(
        Tab.HOME to listOf(
            Group.FONT to listOf(Tool.FONT, Tool.SIZE, Tool.GROW, Tool.SHRINK),
            Group.CHARACTER to listOf(Tool.BOLD, Tool.ITALIC, Tool.UNDERLINE, Tool.STRIKE, Tool.COLOR, Tool.HIGHLIGHT, Tool.CLEAR_FORMAT),
            Group.PARAGRAPH to listOf(Tool.BULLETS, Tool.NUMBERING, Tool.OUTDENT, Tool.INDENT, Tool.ALIGN_LEFT, Tool.ALIGN_CENTER, Tool.ALIGN_RIGHT, Tool.JUSTIFY, Tool.LINE_SPACING),
            Group.CLIPBOARD to listOf(Tool.CUT, Tool.COPY, Tool.PASTE, Tool.PAINTER),
            Group.SLIDES to listOf(Tool.NEW_SLIDE, Tool.LAYOUT, Tool.DUPLICATE_SLIDE, Tool.DELETE_SLIDE, Tool.REUSE_SLIDES),
            Group.ARRANGE to listOf(Tool.ARRANGE),
            Group.EDITING to listOf(Tool.FIND),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.INSERT to listOf(
            Group.INSERT to listOf(Tool.TEXT_BOX, Tool.SHAPE, Tool.PICTURE, Tool.TABLE, Tool.CHART),
            Group.GRAPHICS to listOf(Tool.SMART_ART, Tool.WORD_ART, Tool.ICONS),
            Group.MEDIA to listOf(Tool.MEDIA, Tool.PHOTO_ALBUM),
            Group.SYMBOLS to listOf(Tool.LINK, Tool.ACTION, Tool.ZOOM, Tool.SYMBOL, Tool.DATE_TIME, Tool.SLIDE_NUMBER),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.DESIGN to listOf(
            Group.THEMES to listOf(Tool.THEME, Tool.VARIANTS, Tool.COLORS, Tool.FONTS, Tool.THEME_EFFECTS, Tool.BROWSE_THEME),
            Group.CUSTOMIZE to listOf(Tool.DESIGN_IDEAS, Tool.BACKGROUND, Tool.SLIDE_SIZE, Tool.HEADER_FOOTER),
            Group.MASTER to listOf(Tool.SLIDE_MASTER),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.ANIMATE to listOf(
            Group.TRANSITION to listOf(Tool.TRANSITION, Tool.TRANSITION_OPTIONS, Tool.TRANSITION_TIMING, Tool.TRANSITION_SOUND, Tool.APPLY_ALL),
            Group.ANIMATION to listOf(Tool.ANIMATION, Tool.ANIMATION_OPTIONS, Tool.ANIMATION_TIMING, Tool.ANIMATION_PAINTER, Tool.ANIMATION_ORDER),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.SLIDE_SHOW to listOf(
            Group.START to listOf(Tool.PLAY_START, Tool.PLAY_CURRENT),
            Group.SETUP to listOf(Tool.REHEARSE, Tool.CUSTOM_SHOWS, Tool.SETUP_SHOW),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.REVIEW to listOf(
            Group.COMMENTS to listOf(Tool.NEW_COMMENT, Tool.SHOW_COMMENTS, Tool.PREVIOUS_COMMENT, Tool.NEXT_COMMENT, Tool.REPLY, Tool.RESOLVE, Tool.DELETE_COMMENT),
            Group.PROOFING to listOf(Tool.SPELLING, Tool.ACCESSIBILITY, Tool.FIND),
            Group.COMPARE to listOf(Tool.COMPARE),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.VIEW to listOf(
            Group.VIEWS to listOf(Tool.NORMAL, Tool.OUTLINE, Tool.SORTER, Tool.NOTES_PAGE, Tool.READING),
            Group.SHOW to listOf(Tool.RULER, Tool.GRIDLINES, Tool.GUIDES, Tool.NOTES, Tool.GRAYSCALE, Tool.OBJECTS),
            Group.GUIDES to listOf(Tool.GUIDELINES),
            Group.MASTER to listOf(Tool.SLIDE_MASTER),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.SHAPE to listOf(
            Group.TEXT to listOf(Tool.EDIT_TEXT, Tool.TEXT_TRANSFORM),
            Group.STYLE to listOf(Tool.FILL, Tool.LINE, Tool.EFFECTS, Tool.QUICK_STYLE),
            Group.ARRANGE to listOf(Tool.ARRANGE),
            Group.SIZE to listOf(Tool.POSITION),
            Group.DIAGRAM to listOf(Tool.DIAGRAM),
            Group.LINKS to listOf(Tool.ACTION),
            Group.ACCESSIBILITY to listOf(Tool.ALT_TEXT),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.PICTURE to listOf(
            Group.ADJUST to listOf(Tool.CROP, Tool.CORRECTIONS, Tool.RECOLOR, Tool.ARTISTIC, Tool.REMOVE_BACKGROUND, Tool.TRANSPARENT_COLOR, Tool.RESET_PICTURE, Tool.REPLACE_PICTURE),
            Group.PICTURE_STYLES to listOf(Tool.PICTURE_STYLE),
            Group.SIZE to listOf(Tool.COMPRESS),
            Group.MEDIA to listOf(Tool.PLAYBACK),
            Group.ACCESSIBILITY to listOf(Tool.ALT_TEXT),
            Group.ARRANGE to listOf(Tool.ARRANGE),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.TABLE to listOf(
            Group.CELLS to listOf(Tool.EDIT_CELLS),
            Group.ROWS_COLUMNS to listOf(Tool.INSERT_ABOVE, Tool.INSERT_BELOW, Tool.INSERT_LEFT, Tool.INSERT_RIGHT, Tool.DELETE_ROWS, Tool.DELETE_COLUMNS),
            Group.MERGE to listOf(Tool.MERGE, Tool.SPLIT),
            Group.STYLE to listOf(Tool.TABLE_STYLE, Tool.SHADING, Tool.BORDERS, Tool.TABLE_OPTIONS),
            Group.ALIGNMENT to listOf(Tool.CELL_ALIGN, Tool.CELL_MARGINS),
            Group.DISTRIBUTE to listOf(Tool.DISTRIBUTE_ROWS, Tool.DISTRIBUTE_COLUMNS),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
        Tab.CHART to listOf(
            Group.CHART to listOf(Tool.CHART_TYPE, Tool.CHART_DATA, Tool.CHART_OPTIONS),
            Group.ARRANGE to listOf(Tool.ARRANGE),
            Group.ACCESSIBILITY to listOf(Tool.ALT_TEXT),
            Group.TOOLS to listOf(Tool.MORE_TOOLS),
        ),
    )

    val MAIN_TABS = listOf(Tab.HOME, Tab.INSERT, Tab.DESIGN, Tab.ANIMATE, Tab.SLIDE_SHOW, Tab.REVIEW, Tab.VIEW)

    fun groups(tab: Tab): List<List<Tool>> = TABS[tab]?.map { it.second } ?: emptyList()

    fun widths(tab: Tab): List<List<Double>> = groups(tab).map { group -> group.map { it.width } }

    fun tabs(context: SlideSelectionFormat.Context?): List<Tab> = MAIN_TABS + listOfNotNull(context?.let(Tab::of))

    /** Docs' Table-tab rule: a new kind of selection opens its tab; losing it on its tab selects Home. */
    fun nextTab(current: Tab, old: SlideSelectionFormat.Context?, new: SlideSelectionFormat.Context?): Tab {
        if (new != null && new != old) return Tab.of(new)
        if (current.isContext && current != new?.let(Tab::of)) return Tab.HOME
        return current
    }

    /**
     * How a phone row lays out in the Aa sheet: a swatch grid wraps across the sheet's width (each control on a line of its
     * own); a row with two or more labelled controls goes two to a line so their words keep room at large text sizes; a
     * row with one labelled control keeps it beside its icon buttons (Duplicate · Hide Slide · Delete, as iOS: S4 critique #6).
     * In a row of three or more, a labelled drop-down takes a line of its own: half a phone's width cannot hold its
     * name beside the arrow ("Set Transparent Color").
     */
    fun sheetLines(row: List<Tool>): List<List<Tool>> = when {
        row.any { it.action == Action.SWATCH } -> row.map { listOf(it) }
        row.count { it.width > MENU } > 2 && row.any { it.action == Action.ENTRIES && it.width > MENU } -> {
            val lines = mutableListOf<MutableList<Tool>>()
            for (tool in row) {
                val alone = tool.action == Action.ENTRIES && tool.width > MENU
                val last = lines.lastOrNull()
                if (alone || last == null || last.size == 2 || last.any { it.action == Action.ENTRIES && it.width > MENU }) lines += mutableListOf(tool)
                else last += tool
            }
            lines
        }
        row.count { it.width > MENU } > 1 -> row.chunked(2)
        else -> listOf(row)
    }

    fun phoneRows(tab: SlidesFormatTab): List<List<Tool>> = when (tab) {
        SlidesFormatTab.TEXT -> listOf(listOf(Tool.FONT, Tool.SIZE), listOf(Tool.BOLD, Tool.ITALIC, Tool.UNDERLINE, Tool.STRIKE), listOf(Tool.COLOR, Tool.HIGHLIGHT, Tool.CLEAR_FORMAT), listOf(Tool.ALIGN_LEFT, Tool.ALIGN_CENTER, Tool.ALIGN_RIGHT, Tool.JUSTIFY), listOf(Tool.BULLETS, Tool.NUMBERING, Tool.OUTDENT, Tool.INDENT), listOf(Tool.GROW, Tool.SHRINK, Tool.LINE_SPACING), listOf(Tool.EDIT_TEXT))
        SlidesFormatTab.SHAPE -> listOf(listOf(Tool.FILL), listOf(Tool.LINE), listOf(Tool.EFFECTS, Tool.QUICK_STYLE), listOf(Tool.TEXT_TRANSFORM, Tool.DIAGRAM), listOf(Tool.ACTION, Tool.ALT_TEXT))
        SlidesFormatTab.ARRANGE -> listOf(listOf(Tool.ARRANGE), listOf(Tool.POSITION))
        SlidesFormatTab.TABLE -> listOf(listOf(Tool.EDIT_CELLS), listOf(Tool.INSERT_ABOVE, Tool.INSERT_BELOW, Tool.INSERT_LEFT, Tool.INSERT_RIGHT), listOf(Tool.DELETE_ROWS, Tool.DELETE_COLUMNS), listOf(Tool.MERGE, Tool.SPLIT), listOf(Tool.TABLE_STYLE, Tool.SHADING, Tool.TABLE_OPTIONS), listOf(Tool.BORDERS, Tool.CELL_ALIGN, Tool.CELL_MARGINS), listOf(Tool.DISTRIBUTE_ROWS, Tool.DISTRIBUTE_COLUMNS))
        SlidesFormatTab.PICTURE -> listOf(listOf(Tool.CROP, Tool.CORRECTIONS, Tool.RESET_PICTURE, Tool.REPLACE_PICTURE), listOf(Tool.PICTURE_STYLE, Tool.RECOLOR, Tool.ARTISTIC), listOf(Tool.REMOVE_BACKGROUND, Tool.TRANSPARENT_COLOR, Tool.COMPRESS), listOf(Tool.PLAYBACK), listOf(Tool.ALT_TEXT))
        SlidesFormatTab.CHART -> listOf(listOf(Tool.CHART_TYPE, Tool.CHART_DATA, Tool.CHART_OPTIONS))
        SlidesFormatTab.SLIDE -> listOf(listOf(Tool.NEW_SLIDE, Tool.LAYOUT), listOf(Tool.DUPLICATE_SLIDE, Tool.HIDE_SLIDE, Tool.DELETE_SLIDE), listOf(Tool.REUSE_SLIDES), listOf(Tool.BACKGROUND))
        SlidesFormatTab.DESIGN -> listOf(listOf(Tool.THEME, Tool.VARIANTS, Tool.COLORS, Tool.FONTS), listOf(Tool.THEME_EFFECTS, Tool.DESIGN_IDEAS, Tool.BROWSE_THEME), listOf(Tool.SLIDE_SIZE, Tool.HEADER_FOOTER))
        SlidesFormatTab.ANIMATE -> listOf(listOf(Tool.TRANSITION, Tool.TRANSITION_OPTIONS, Tool.TRANSITION_TIMING, Tool.APPLY_ALL), listOf(Tool.TRANSITION_SOUND), listOf(Tool.ANIMATION, Tool.ANIMATION_OPTIONS, Tool.ANIMATION_TIMING))
    }

    /**
     * The phone ⋯ menu's Review items (no ribbon on a phone): Find and Replace, then Show Comments, Check Spelling and
     * Check Accessibility (each opening the review dialog on its native query), then Compare. Pinned by ribbon-cases.json
     * `phoneMenu`. iOS twin: SlideRibbon.phoneMenu.
     */
    val PHONE_MENU: List<Tool> = listOf(Tool.FIND, Tool.SHOW_COMMENTS, Tool.SPELLING, Tool.ACCESSIBILITY, Tool.COMPARE)

    val INSERT_GRID: List<Tool> = listOf(Tool.TEXT_BOX, Tool.SHAPE, Tool.PICTURE, Tool.TABLE, Tool.CHART, Tool.SMART_ART, Tool.WORD_ART, Tool.MEDIA, Tool.LINK, Tool.SYMBOL, Tool.DATE_TIME, Tool.SLIDE_NUMBER, Tool.ICONS, Tool.PHOTO_ALBUM, Tool.ACTION, Tool.ZOOM, Tool.MORE_TOOLS)

    val ARRANGE_ITEMS: List<Pair<String, String>> = listOf(
        "front" to "arrange.bringToFront", "forward" to "arrange.bringForward", "backward" to "arrange.sendBackward",
        "back" to "arrange.sendToBack", "group" to "arrange.group", "ungroup" to "arrange.ungroup", "regroup" to "arrange.regroup",
        "rotateleft" to "arrange.rotateLeft", "rotateright" to "arrange.rotateRight", "fliph" to "arrange.flipHorizontal",
        "flipv" to "arrange.flipVertical", "align" to "arrange.align", "distribute" to "arrange.distribute",
    )

    val NATIVE_IDS: Set<String> = setOf(
        "insert.picture", "insert.audio", "insert.video", "picture.change", "media.relink", "media.gifPlay",
        "comment.list", "review.spelling", "review.accessibility", "ui.textDraft", "ui.table", "ui.find", "ui.icons",
        "slide.reuseList", "slide.reuse", "insert.photoAlbum", "design.browseTheme", "review.compare", "review.revisions",
        "review.accept", "review.reject", "review.endCompare",
    )

    /** The sheet a tool of [action] opens (Find and Replace, Reuse Slides, Photo Album, Compare), or null. */
    fun sheet(action: Action): SlidesSheet? = when (action) {
        Action.FIND -> SlidesSheet.FIND
        Action.REUSE -> SlidesSheet.REUSE
        Action.ALBUM -> SlidesSheet.ALBUM
        Action.COMPARE -> SlidesSheet.COMPARE
        else -> null
    }

    fun isOn(tool: Tool, format: SlideSelectionFormat): Boolean? = when (tool) {
        Tool.BOLD -> format.bold
        Tool.ITALIC -> format.italic
        Tool.UNDERLINE -> format.underline
        Tool.STRIKE -> format.strike
        Tool.BULLETS -> format.bullets
        Tool.NUMBERING -> format.numbering
        Tool.ALIGN_LEFT -> format.align == SlideSelectionFormat.Align.LEFT
        Tool.ALIGN_CENTER -> format.align == SlideSelectionFormat.Align.CENTER
        Tool.ALIGN_RIGHT -> format.align == SlideSelectionFormat.Align.RIGHT
        Tool.JUSTIFY -> format.align == SlideSelectionFormat.Align.JUSTIFY
        else -> null
    }

    fun params(tool: Tool, format: SlideSelectionFormat): Map<String, Any> = when (tool) {
        Tool.BOLD, Tool.ITALIC, Tool.UNDERLINE, Tool.STRIKE, Tool.BULLETS, Tool.NUMBERING -> mapOf("on" to (isOn(tool, format) != true))
        else -> emptyMap()
    }

    fun enabled(tool: Tool, busy: Boolean, command: (String) -> Boolean): Boolean =
        if (tool.commands.isEmpty()) !busy else tool.commands.any(command)

    /** A video or audio selection (`kind == MEDIA`) opens the catalog's Media group from the Picture tab. */
    fun moreToolsGroup(tab: Tab, kind: SlideSelectionFormat.Kind? = null): String {
        if (kind == SlideSelectionFormat.Kind.MEDIA && tab == Tab.PICTURE) return "Media"
        return when (tab) {
            Tab.HOME -> "Text"
            Tab.INSERT -> "Insert"
            Tab.DESIGN -> "Design"
            Tab.ANIMATE -> "Transitions"
            Tab.SLIDE_SHOW -> "Slide show"
            Tab.REVIEW -> "Review"
            Tab.VIEW -> "Masters"
            Tab.SHAPE -> "Fill and line"
            Tab.PICTURE -> "Pictures"
            Tab.TABLE -> "Table"
            Tab.CHART -> "Chart"
        }
    }

    fun moreToolsGroup(tab: SlidesFormatTab, kind: SlideSelectionFormat.Kind? = null): String {
        if (kind == SlideSelectionFormat.Kind.MEDIA && tab == SlidesFormatTab.PICTURE) return "Media"
        return when (tab) {
            SlidesFormatTab.TEXT -> "Text"
            SlidesFormatTab.SHAPE -> "Fill and line"
            SlidesFormatTab.ARRANGE -> "Arrange"
            SlidesFormatTab.TABLE -> "Table"
            SlidesFormatTab.PICTURE -> "Pictures"
            SlidesFormatTab.CHART -> "Chart"
            SlidesFormatTab.SLIDE -> "Slides"
            SlidesFormatTab.DESIGN -> "Design"
            SlidesFormatTab.ANIMATE -> "Transitions"
        }
    }
}

/** The sheets the ribbon's own tools open, presented by the screen's router one at a time. iOS twin: SlidesSheet. */
enum class SlidesSheet { FIND, REUSE, ALBUM, COMPARE }
