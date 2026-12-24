package com.usesenko.app.office.docs.editor

import androidx.annotation.StringRes
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.FormatIndentDecrease
import androidx.compose.material.icons.automirrored.outlined.FormatIndentIncrease
import androidx.compose.material.icons.automirrored.outlined.FormatListBulleted
import androidx.compose.material.icons.automirrored.outlined.Label
import androidx.compose.material.icons.outlined.*
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.R
import org.json.JSONArray
import org.json.JSONObject

/** One WordCraft command of a tool. */
class DocsToolStep(val id: String, val params: JSONObject = JSONObject())

/** A tool's or a field's name: a string resource (with one argument at most), or the document's own text. */
class DocsToolTitle(@StringRes val res: Int = 0, val arg: Any? = null, val text: String? = null)

class DocsToolChoice(val value: String, val title: DocsToolTitle)

/** A small form a tool opens before it runs (a title, a list's entries, a date). iOS: DocsToolForm. */
class DocsToolForm(
    val id: String,
    val title: DocsToolTitle,
    val fields: List<Field>,
    /** What the form says when [steps] can't use what was typed. */
    @StringRes val problem: Int = 0,
    /** The commands for the values typed, by field key; null when they can't be used. */
    val steps: (Map<String, String>) -> List<DocsToolStep>?,
) {
    enum class Kind { TEXT, LINES, CHOICE, DATE }

    class Field(
        val key: String, val label: DocsToolTitle, val kind: Kind = Kind.TEXT, val value: String = "",
        /** A line under the field saying what to type. */
        @StringRes val hint: Int = 0,
        val choices: List<DocsToolChoice> = emptyList(),
        /** The field's first value when it is the app's own words ([value] is empty then). */
        @StringRes val valueRes: Int = 0,
    )
}

/**
 * A tool of the editor's Review, Layout, View and contextual tabs, and the extra ones of Home and Insert: a button, a
 * switch, a menu or a form over WordCraft commands. The ribbon and the format sheet draw the same list. iOS: DocsEditorTool.
 */
class DocsEditorTool(
    /** Its test tag is `office.tool.<id>`. */
    val id: String,
    val title: DocsToolTitle,
    val icon: ImageVector,
    /** On or off, for a switch or a menu's current entry; null for a plain action. */
    val on: Boolean? = null,
    /** It changes the document (refused while Ask Senko holds it); false for the view's own settings and moves. */
    val edits: Boolean = true,
    val destructive: Boolean = false,
    val steps: List<DocsToolStep> = emptyList(),
    val menu: List<DocsEditorTool> = emptyList(),
    val form: DocsToolForm? = null,
)

/** The tools' sections. */
enum class DocsToolGroup { HOME, INSERT, TABLE, REVIEW, LAYOUT, VIEW, CONTEXT }

object DocsTools {
    /** What the tools are built from: the editor's context and whether text is selected. */
    data class Input(val context: DocsEditorContext = DocsEditorContext(), val hasSelection: Boolean = false, val inTable: Boolean = false)

    fun tools(group: DocsToolGroup, input: Input): List<DocsEditorTool> = when (group) {
        DocsToolGroup.HOME -> home
        DocsToolGroup.INSERT -> insert
        DocsToolGroup.TABLE -> if (input.inTable) table else emptyList()
        DocsToolGroup.REVIEW -> review(input.context)
        DocsToolGroup.LAYOUT -> layout(input)
        DocsToolGroup.VIEW -> view(input.context)
        DocsToolGroup.CONTEXT -> context(input.context)
    }

    /** The contextual tab's title; 0 when nothing contextual is at the caret. */
    @StringRes fun contextTitle(context: DocsEditorContext): Int = when {
        context.chart != null -> R.string.office_tool_chart
        context.diagram != null -> R.string.office_tool_diagram
        context.control != null -> R.string.office_tool_form_field
        context.story == DocsEditorContext.Story.HEADER || context.story == DocsEditorContext.Story.FOOTER -> R.string.office_tool_header_footer
        context.story == DocsEditorContext.Story.TEXT_BOX -> R.string.office_tool_wordart
        else -> 0
    }

    /** A tool by id, wherever it is (a menu's entries included). */
    fun tool(id: String, input: Input): DocsEditorTool? {
        fun find(tools: List<DocsEditorTool>): DocsEditorTool? {
            for (tool in tools) {
                if (tool.id == id) return tool
                find(tool.menu)?.let { return it }
            }
            return null
        }
        return DocsToolGroup.entries.firstNotNullOfOrNull { find(tools(it, input)) }
    }

    // Builders

    private fun params(vararg pairs: Pair<String, Any?>): JSONObject = JSONObject().apply { for ((key, value) in pairs) put(key, value ?: JSONObject.NULL) }

    private fun title(@StringRes res: Int, arg: Any? = null) = DocsToolTitle(res, arg)

    private fun run(id: String, title: DocsToolTitle, icon: ImageVector, command: String, params: JSONObject = JSONObject(),
        on: Boolean? = null, edits: Boolean = true, destructive: Boolean = false) =
        DocsEditorTool(id, title, icon, on, edits, destructive, steps = listOf(DocsToolStep(command, params)))

    private fun run(id: String, @StringRes title: Int, icon: ImageVector, command: String, params: JSONObject = JSONObject(),
        on: Boolean? = null, edits: Boolean = true, destructive: Boolean = false) = run(id, title(title), icon, command, params, on, edits, destructive)

    private fun menu(id: String, @StringRes title: Int, icon: ImageVector, entries: List<DocsEditorTool>, edits: Boolean = true) =
        DocsEditorTool(id, title(title), icon, edits = edits, menu = entries)

    /** A menu whose entries run [command] with [key] set to each value. */
    private fun pick(id: String, @StringRes title: Int, icon: ImageVector, command: String, key: String, values: List<Pair<Any, DocsToolTitle>>,
        current: String? = null, edits: Boolean = true) =
        menu(id, title, icon, values.map { (value, name) ->
            run("$id.$value", name, icon, command, params(key to value), on = current?.let { it == "$value" }, edits = edits)
        }, edits)

    private fun form(id: String, @StringRes title: Int, icon: ImageVector, fields: List<DocsToolForm.Field>, @StringRes problem: Int = 0,
        steps: (Map<String, String>) -> List<DocsToolStep>?) =
        DocsEditorTool(id, title(title), icon, form = DocsToolForm(id, title(title), fields, problem, steps))

    private fun field(key: String, @StringRes label: Int, kind: DocsToolForm.Kind = DocsToolForm.Kind.TEXT, value: String = "", @StringRes hint: Int = 0,
        choices: List<DocsToolChoice> = emptyList()) = DocsToolForm.Field(key, title(label), kind, value, hint, choices)

    /** The palette's colours (hex) and names, without Automatic. */
    val COLORS: List<Pair<Any, DocsToolTitle>> = listOf(
        "000000" to R.string.office_color_black, "595959" to R.string.office_color_gray, "C00000" to R.string.office_color_red,
        "ED7D31" to R.string.office_color_orange, "FFC000" to R.string.office_color_gold, "70AD47" to R.string.office_color_green,
        "4472C4" to R.string.office_color_blue, "1F3864" to R.string.office_color_navy, "7030A0" to R.string.office_color_purple,
    ).map { (hex, name) -> (hex as Any) to title(name) }

    val EFFECT_STYLES: List<DocsToolChoice> = listOf(
        "solid" to R.string.office_tool_solid, "outlined" to R.string.office_tool_outlined, "hollow" to R.string.office_tool_hollow,
        "gradient" to R.string.office_tool_gradient, "shadowed" to R.string.office_tool_shadowed, "glowing" to R.string.office_tool_glowing,
        "reflected" to R.string.office_tool_reflected, "sunset" to R.string.office_tool_sunset,
    ).map { DocsToolChoice(it.first, title(it.second)) }

    val CHART_TYPES: List<Pair<Any, DocsToolTitle>> = listOf(
        "column" to R.string.office_tool_column, "columnStacked" to R.string.office_tool_stacked_column, "bar" to R.string.office_tool_bar,
        "barStacked" to R.string.office_tool_stacked_bar, "line" to R.string.office_tool_line, "area" to R.string.office_tool_area,
        "pie" to R.string.office_tool_pie, "doughnut" to R.string.office_tool_doughnut, "scatter" to R.string.office_tool_scatter,
    ).map { (it.first as Any) to title(it.second) }

    val DIAGRAM_LAYOUTS: List<Pair<Any, DocsToolTitle>> = listOf(
        "basicList" to R.string.office_tool_list, "process" to R.string.office_tool_process, "cycle" to R.string.office_tool_cycle,
        "hierarchy" to R.string.office_tool_hierarchy, "pyramid" to R.string.office_tool_pyramid, "radial" to R.string.office_tool_radial,
        "matrix" to R.string.office_tool_matrix, "venn" to R.string.office_tool_venn,
    ).map { (it.first as Any) to title(it.second) }

    // Home and Insert

    private val home: List<DocsEditorTool> get() = listOf(
        menu("effects", R.string.office_tool_text_effects, Icons.Outlined.Gradient,
            listOf(run("effects.none", R.string.office_color_none, Icons.Outlined.Block, "format.textEffects", params("clear" to true))) +
                EFFECT_STYLES.map { run("effects.${it.value}", it.title, Icons.Outlined.Gradient, "format.textEffects", params("style" to it.value)) }),
        pick("underlineColor", R.string.office_tool_underline_color, Icons.Outlined.FormatUnderlined, "format.underlineColor", "color",
            listOf<Pair<Any, DocsToolTitle>>("auto" to title(R.string.office_color_automatic)) + COLORS),
        pick("emphasis", R.string.office_tool_emphasis_mark, Icons.Outlined.Adjust, "format.emphasisMark", "mark", listOf(
            "none" to title(R.string.office_color_none), "dot" to title(R.string.office_tool_dot), "comma" to title(R.string.office_tool_comma),
            "circle" to title(R.string.office_tool_circle), "underDot" to title(R.string.office_tool_dot_below),
        )),
    )

    private val insert: List<DocsEditorTool> get() = listOf(
        run("header", R.string.office_tool_edit_header, Icons.Outlined.VerticalAlignTop, "insert.createHeader"),
        run("footer", R.string.office_tool_edit_footer, Icons.Outlined.VerticalAlignBottom, "insert.createFooter"),
        pick("pageNumber", R.string.office_tool_page_number, Icons.Outlined.Tag, "insert.pageNumber", "position", listOf(
            "top" to title(R.string.office_tool_top_of_page), "bottom" to title(R.string.office_tool_bottom_of_page),
            "current" to title(R.string.office_tool_at_caret),
        )),
        pick("chart", R.string.office_tool_chart, Icons.Outlined.BarChart, "insert.chart", "type", CHART_TYPES),
        pick("diagram", R.string.office_tool_diagram, Icons.Outlined.AccountTree, "insert.smartArt", "layout", DIAGRAM_LAYOUTS),
        form("wordArt", R.string.office_tool_wordart, Icons.Outlined.Title, listOf(
            field("text", R.string.office_tool_text, valueRes = R.string.office_tool_your_text_here),
            field("style", R.string.office_tool_style, DocsToolForm.Kind.CHOICE, "gradient", choices = EFFECT_STYLES),
        ), R.string.office_tool_type_text_first) { values ->
            val text = values["text"].orEmpty().trim()
            if (text.isEmpty()) null else listOf(DocsToolStep("insert.wordArt", params("text" to text, "style" to (values["style"] ?: "gradient"))))
        },
        menu("field", R.string.office_tool_form_field, Icons.Outlined.DynamicForm, listOf(
            insertField("plainText", R.string.office_tool_text_field, Icons.Outlined.TextFields, "developer.plainText", list = false),
            insertField("checkBox", R.string.office_tool_check_box, Icons.Outlined.CheckBox, "developer.checkBox", list = false),
            insertField("dropDown", R.string.office_tool_drop_down, Icons.Outlined.ArrowDropDownCircle, "developer.dropDown", list = true),
            insertField("comboBox", R.string.office_tool_combo_box, Icons.Outlined.EditNote, "developer.comboBox", list = true),
            insertField("datePicker", R.string.office_tool_date, Icons.Outlined.CalendarMonth, "developer.datePicker", list = false),
        )),
    )

    /** A text field that starts with the app's own words. */
    private fun field(key: String, @StringRes label: Int, @StringRes valueRes: Int) =
        DocsToolForm.Field(key, title(label), valueRes = valueRes)

    /** Insert › Form Field: asks for the field's name, and a list's entries. */
    private fun insertField(id: String, @StringRes title: Int, icon: ImageVector, command: String, list: Boolean): DocsEditorTool {
        val fields = listOfNotNull(
            field("title", R.string.office_tool_name),
            if (list) field("items", R.string.office_tool_choices, DocsToolForm.Kind.LINES, hint = R.string.office_tool_one_choice_per_line) else null,
        )
        return form("field.$id", title, icon, fields, if (list) R.string.office_tool_add_a_choice else 0) { values ->
            val params = params("title" to values["title"].orEmpty().trim())
            if (list) {
                val items = DocsToolText.lines(values["items"].orEmpty())
                if (items.isEmpty()) return@form null
                params.put("items", JSONArray(items))
            }
            listOf(DocsToolStep(command, params))
        }
    }

    private val table: List<DocsEditorTool> get() = listOf(
        run("table.selectColumn", R.string.office_tool_select_column, Icons.Outlined.ViewWeek, "table.selectColumn", edits = false),
        form("table.altText", R.string.office_tool_alt_text, Icons.Outlined.Description, listOf(
            field("title", R.string.office_tool_title), field("text", R.string.office_tool_description, DocsToolForm.Kind.LINES),
        )) { listOf(DocsToolStep("table.altText", params("title" to it["title"].orEmpty(), "text" to it["text"].orEmpty()))) },
    )

    // Review, Layout and View

    private fun review(context: DocsEditorContext): List<DocsEditorTool> = listOf(
        run("track", R.string.office_tool_track_changes, Icons.Outlined.RateReview, "review.trackChanges", params("value" to !context.trackChanges),
            on = context.trackChanges),
        run("previousChange", R.string.office_tool_previous_change, Icons.Outlined.KeyboardArrowUp, "review.previousChange", edits = false),
        run("nextChange", R.string.office_tool_next_change, Icons.Outlined.KeyboardArrowDown, "review.nextChange", edits = false),
        run("acceptNext", R.string.office_tool_accept_next, Icons.Outlined.Check, "review.acceptAndNext"),
        run("rejectNext", R.string.office_tool_reject_next, Icons.Outlined.Close, "review.rejectAndNext"),
        run("acceptAll", R.string.office_tool_accept_all, Icons.Outlined.DoneAll, "review.acceptAll"),
        run("rejectAll", R.string.office_tool_reject_all, Icons.Outlined.Cancel, "review.rejectAll", destructive = true),
    )

    private fun layout(input: Input): List<DocsEditorTool> {
        fun clean(id: String, @StringRes title: Int) = run("clean.$id", title, Icons.Outlined.CleaningServices, "para.$id",
            params("scope" to if (input.hasSelection) "selection" else "all"))
        return listOf(
            run("fitOnePage", R.string.office_tool_fit_one_page, Icons.Outlined.CloseFullscreen, "layout.fitOnePage"),
            pick("textDirection", R.string.office_tool_text_direction, Icons.Outlined.TextRotateVertical, "layout.textDirection", "value", listOf(
                "horizontal" to title(R.string.office_tool_horizontal), "down" to title(R.string.office_tool_rotate_down),
                "up" to title(R.string.office_tool_rotate_up),
            )),
            run("fontsLarger", R.string.office_tool_larger_text, Icons.Outlined.TextIncrease, "design.scaleFontSizes", params("percent" to 10)),
            run("fontsSmaller", R.string.office_tool_smaller_text, Icons.Outlined.TextDecrease, "design.scaleFontSizes", params("percent" to -10)),
            pick("headingNumbers", R.string.office_tool_heading_numbers, Icons.Outlined.FormatListNumbered, "list.multilevelPreset", "preset", listOf(
                "headings" to DocsToolTitle(text = "1 / 1.1 / 1.1.1"), "article" to title(R.string.office_tool_article_section),
                "outlineHeadings" to DocsToolTitle(text = "I. / A. / 1."), "chapter" to title(R.string.office_tool_chapter_1),
            )),
            menu("clean", R.string.office_tool_clean_up, Icons.Outlined.CleaningServices, listOf(
                clean("removeBlank", R.string.office_tool_delete_blank_paragraphs),
                clean("removeExtraSpaces", R.string.office_tool_remove_extra_spaces),
                clean("trimLeadingSpaces", R.string.office_tool_remove_leading_spaces),
                clean("removeLineBreaks", R.string.office_tool_remove_line_breaks),
                clean("convertBreaks", R.string.office_tool_breaks_to_paragraphs),
                clean("separateParagraphs", R.string.office_tool_separate_paragraphs),
                clean("blankBetween", R.string.office_tool_blank_between),
                clean("spacesToIndent", R.string.office_tool_spaces_to_indents),
                clean("indentToSpaces", R.string.office_tool_indents_to_spaces),
            )),
        )
    }

    private fun view(context: DocsEditorContext): List<DocsEditorTool> {
        val tools = mutableListOf(
            run("reading", R.string.office_tool_reading_view, Icons.Outlined.LocalLibrary, if (context.readMode) "view.printLayout" else "view.readMode",
                on = context.readMode, edits = false),
            run("outline", R.string.office_tool_outline, Icons.Outlined.Reorder, if (context.outline != null) "outline.close" else "view.outline",
                on = context.outline != null, edits = false),
        )
        if (context.readMode) {
            tools += pick("readSize", R.string.office_tool_text_size, Icons.Outlined.FormatSize, "view.readTextSize", "value",
                listOf(75, 90, 100, 115, 130, 150).map { (it as Any) to DocsToolTitle(text = "$it%") }, current = "${context.readTextSize}", edits = false)
            tools += menu("readSpacing", R.string.office_tool_line_spacing, Icons.Outlined.FormatLineSpacing,
                listOf(run("readSpacing.document", R.string.office_tool_as_in_document, Icons.Outlined.Description, "view.readLineSpacing",
                    params("value" to "document"), on = context.readLineSpacing == null, edits = false)) +
                    listOf(1.0, 1.25, 1.5, 2.0).map {
                        run("readSpacing.$it", DocsToolTitle(text = "$it"), Icons.Outlined.FormatLineSpacing, "view.readLineSpacing", params("value" to it),
                            on = context.readLineSpacing == it, edits = false)
                    }, edits = false)
            tools += pick("readColor", R.string.office_tool_page_color, Icons.Outlined.InvertColors, "view.readPageColor", "value", listOf(
                "none" to title(R.string.office_color_none), "sepia" to title(R.string.office_tool_sepia), "inverse" to title(R.string.office_tool_dark),
            ), current = context.readPageColor, edits = false)
        }
        context.outline?.let { outline ->
            tools += run("promote", R.string.office_tool_promote, Icons.AutoMirrored.Outlined.FormatIndentDecrease, "outline.promote")
            tools += run("demote", R.string.office_tool_demote, Icons.AutoMirrored.Outlined.FormatIndentIncrease, "outline.demote")
            tools += menu("outlineLevel", R.string.office_tool_level, Icons.Outlined.FormatListNumbered,
                (1..6).map { run("outlineLevel.$it", title(R.string.office_tool_level_n, it), Icons.Outlined.FormatListNumbered, "outline.level", params("level" to it)) } +
                    run("outlineLevel.body", R.string.office_tool_body_text, Icons.Outlined.TextFields, "outline.level", params("level" to "body")))
            tools += run("moveUp", R.string.office_tool_move_up, Icons.Outlined.ArrowUpward, "outline.moveUp")
            tools += run("moveDown", R.string.office_tool_move_down, Icons.Outlined.ArrowDownward, "outline.moveDown")
            tools += run("expand", R.string.office_tool_expand_heading, Icons.Outlined.AddBox, "outline.expand", edits = false)
            tools += run("collapse", R.string.office_tool_collapse_heading, Icons.Outlined.IndeterminateCheckBox, "outline.collapse", edits = false)
            tools += menu("showLevel", R.string.office_tool_show_level, Icons.Outlined.FilterList,
                listOf(run("showLevel.all", R.string.office_tool_all_levels, Icons.Outlined.Reorder, "outline.showAll", on = outline.showLevel == null, edits = false)) +
                    (1..6).map {
                        run("showLevel.$it", title(R.string.office_tool_level_n, it), Icons.Outlined.FilterList, "outline.showLevel", params("level" to it),
                            on = outline.showLevel == it, edits = false)
                    }, edits = false)
            tools += run("firstLine", R.string.office_tool_first_line_only, Icons.Outlined.HorizontalRule, "outline.firstLineOnly",
                params("value" to !outline.firstLineOnly), on = outline.firstLineOnly, edits = false)
        }
        return tools
    }

    // The contextual tab

    private fun context(context: DocsEditorContext): List<DocsEditorTool> {
        context.chart?.let { return chartTools(it, context.objectAlt) }
        context.diagram?.let { return diagramTools(it, context.objectAlt) }
        context.control?.let { return controlTools(it) }
        return when (context.story) {
            DocsEditorContext.Story.HEADER, DocsEditorContext.Story.FOOTER -> listOf(
                run("hf.pageNumber", R.string.office_tool_page_number, Icons.Outlined.Tag, "insert.pageNumber", params("position" to "current")),
                DocsEditorTool("hf.close", title(R.string.office_tool_close_header_footer), Icons.Outlined.DisabledByDefault,
                    steps = listOf(DocsToolStep("insert.closeHeader"), DocsToolStep("insert.removeEmptyHeaders"))),
            )
            DocsEditorContext.Story.TEXT_BOX -> listOf(
                pick("art.style", R.string.office_tool_style, Icons.Outlined.Gradient, "wordArt.style", "style", EFFECT_STYLES.map { (it.value as Any) to it.title }),
                pick("art.fill", R.string.office_tool_text_fill, Icons.Outlined.FormatColorFill, "wordArt.textFill", "fill", COLORS),
                menu("art.outline", R.string.office_tool_letter_outline, Icons.Outlined.BorderColor,
                    listOf(run("art.outline.none", R.string.office_color_none, Icons.Outlined.Block, "wordArt.textOutline", params("outline" to "none"))) +
                        COLORS.map { (hex, name) -> run("art.outline.$hex", name, Icons.Outlined.BorderColor, "wordArt.textOutline", params("color" to hex, "width" to 1)) }),
                pick("art.transform", R.string.office_tool_transform, Icons.Outlined.Transform, "wordArt.transform", "preset", listOf(
                    "none" to title(R.string.office_color_none), "textArchUp" to title(R.string.office_tool_arch_up),
                    "textArchDown" to title(R.string.office_tool_arch_down), "textCircle" to title(R.string.office_tool_circle),
                    "textWave1" to title(R.string.office_tool_wave), "textSlantUp" to title(R.string.office_tool_slant_up),
                    "textSlantDown" to title(R.string.office_tool_slant_down), "textInflate" to title(R.string.office_tool_inflate),
                    "textDeflate" to title(R.string.office_tool_deflate), "textChevron" to title(R.string.office_tool_chevron),
                    "textTriangle" to title(R.string.office_tool_triangle),
                )),
            )
            DocsEditorContext.Story.BODY -> emptyList()
        }
    }

    private fun altTool(id: String, alt: String) = form(id, R.string.office_tool_alt_text, Icons.Outlined.Description,
        listOf(field("text", R.string.office_tool_description, DocsToolForm.Kind.LINES, alt))) {
        listOf(DocsToolStep("object.altText", params("text" to it["text"].orEmpty())))
    }

    private fun chartTools(chart: DocsEditorContext.Chart, alt: String): List<DocsEditorTool> = listOf(
        pick("chart.type", R.string.office_tool_chart_type, Icons.Outlined.BarChart, "chart.type", "type", CHART_TYPES, current = chart.type),
        form("chart.title", R.string.office_tool_chart_title, Icons.Outlined.Title, listOf(field("text", R.string.office_tool_title, value = chart.title))) {
            listOf(DocsToolStep("chart.title", params("text" to it["text"].orEmpty())))
        },
        pick("chart.legend", R.string.office_tool_legend, Icons.Outlined.LegendToggle, "chart.legend", "pos", listOf(
            "none" to title(R.string.office_color_none), "right" to title(R.string.office_tool_right), "left" to title(R.string.office_tool_left),
            "top" to title(R.string.office_tool_top), "bottom" to title(R.string.office_tool_bottom),
        ), current = chart.legend ?: "none"),
        run("chart.labels", R.string.office_tool_data_labels, Icons.AutoMirrored.Outlined.Label, "chart.dataLabels", params("on" to !chart.dataLabels), on = chart.dataLabels),
        form("chart.data", R.string.office_tool_edit_data, Icons.Outlined.TableChart, listOf(
            field("data", R.string.office_tool_data, DocsToolForm.Kind.LINES, DocsToolText.chartData(chart), R.string.office_tool_chart_data_hint),
        ), R.string.office_tool_chart_data_problem) { values ->
            DocsToolText.parseChartData(values["data"].orEmpty())?.let { listOf(DocsToolStep("chart.editData", params("data" to it))) }
        },
        altTool("chart.alt", alt),
    )

    private fun diagramTools(diagram: DocsEditorContext.Diagram, alt: String): List<DocsEditorTool> = listOf(
        pick("diagram.layout", R.string.office_tool_layout, Icons.Outlined.AccountTree, "smartArt.layout", "layout", DIAGRAM_LAYOUTS, current = diagram.layout),
        pick("diagram.colors", R.string.office_tool_colors, Icons.Outlined.Palette, "smartArt.colors", "variant",
            (1..6).map { ("accent$it" as Any) to title(R.string.office_tool_accent_n, it) } + (("colorful" as Any) to title(R.string.office_tool_colorful)),
            current = diagram.colors),
        form("diagram.items", R.string.office_tool_edit_items, Icons.AutoMirrored.Outlined.FormatListBulleted, listOf(
            field("items", R.string.office_tool_items, DocsToolForm.Kind.LINES, DocsToolText.diagramItems(diagram.items), R.string.office_tool_items_hint),
        ), R.string.office_tool_add_an_item) { values ->
            DocsToolText.parseDiagramItems(values["items"].orEmpty())?.let { items ->
                listOf(DocsToolStep("smartArt.items", params("items" to JSONArray(items.map { JSONObject().put("text", it.text).put("level", it.level) }))))
            }
        },
        form("diagram.add", R.string.office_tool_add_shape, Icons.Outlined.Add, listOf(field("text", R.string.office_tool_text))) {
            listOf(DocsToolStep("smartArt.addShape", params("text" to it["text"].orEmpty())))
        },
        run("diagram.reset", R.string.office_tool_reset, Icons.Outlined.RestartAlt, "smartArt.reset"),
        altTool("diagram.alt", alt),
    )

    private fun at(control: DocsEditorContext.Control, vararg more: Pair<String, Any?>): JSONObject =
        params(*more).apply { control.at?.let { put("at", it.json()) } }

    fun controlTools(control: DocsEditorContext.Control): List<DocsEditorTool> {
        val tools = mutableListOf<DocsEditorTool>()
        when (control.type) {
            "checkBox" -> tools += run("field.checked", R.string.office_tool_checked, Icons.Outlined.CheckBox, "developer.toggleCheckBox",
                at(control, "value" to !control.checked), on = control.checked)
            "dropDown", "comboBox" -> tools += menu("field.choose", R.string.office_tool_choose, Icons.Outlined.ArrowDropDownCircle,
                control.items.mapIndexed { index, item ->
                    run("field.choose.$index", DocsToolTitle(text = item), Icons.Outlined.ArrowDropDownCircle, "developer.chooseItem", at(control, "index" to index),
                        on = control.text == item)
                })
            "date" -> tools += dateForm(control)
        }
        val fields = listOfNotNull(
            field("title", R.string.office_tool_name, value = control.title),
            if (control.isList) field("items", R.string.office_tool_choices, DocsToolForm.Kind.LINES, control.items.joinToString("\n"),
                R.string.office_tool_one_choice_per_line) else null,
        )
        tools += form("field.properties", R.string.office_tool_properties, Icons.Outlined.Tune, fields,
            if (control.isList) R.string.office_tool_add_a_choice else 0) { values ->
            // The control is found by its position: `developer.properties` takes the caret's.
            val params = params("title" to values["title"].orEmpty().trim())
            if (control.isList) {
                val items = DocsToolText.lines(values["items"].orEmpty())
                if (items.isEmpty()) return@form null
                params.put("items", JSONArray(items))
            }
            listOfNotNull(control.at?.let { DocsToolStep("caret.set", params("pos" to it.json())) }, DocsToolStep("developer.properties", params))
        }
        tools += run("field.remove", R.string.office_tool_remove_field, Icons.Outlined.Delete, "developer.removeControl", at(control), destructive = true)
        return tools
    }

    /** A date control's Set Date form (the contextual tool, and a tap on the control). */
    fun dateForm(control: DocsEditorContext.Control): DocsEditorTool {
        val label = if (control.title.isEmpty()) title(R.string.office_tool_date) else DocsToolTitle(text = control.title)
        return DocsEditorTool("field.date", title(R.string.office_tool_set_date), Icons.Outlined.CalendarMonth, form = DocsToolForm("field.date",
            title(R.string.office_tool_set_date), listOf(DocsToolForm.Field("date", label, DocsToolForm.Kind.DATE, control.date))) {
            listOf(DocsToolStep("developer.setDate", at(control, "date" to it["date"].orEmpty())))
        })
    }

    /** A drop-down list's Choose form, for a tap on the control. */
    fun chooseForm(control: DocsEditorContext.Control): DocsToolForm {
        val label = if (control.title.isEmpty()) title(R.string.office_tool_choose) else DocsToolTitle(text = control.title)
        return DocsToolForm("field.choose", label, listOf(DocsToolForm.Field("index", title(R.string.office_tool_choices), DocsToolForm.Kind.CHOICE,
            control.items.indexOf(control.text).takeIf { it >= 0 }?.toString().orEmpty(),
            choices = control.items.mapIndexed { index, item -> DocsToolChoice("$index", DocsToolTitle(text = item)) }))) { values ->
            values["index"]?.toIntOrNull()?.let { listOf(DocsToolStep("developer.chooseItem", at(control, "index" to it))) }
        }
    }
}
