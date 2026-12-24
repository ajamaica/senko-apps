import Foundation

/// Each warning code's summary in the user's language (src/shared/sheets/warnings.md: hosts
/// localize by `code`; Android: SheetWarningText.kt). A code missing here, such as one a GridCraft
/// upgrade adds, shows the engine's English `summary`. `SheetWarningTextTests` keeps this table
/// equal to warnings.md: every code listed, each English string its summary.
enum SheetWarningText {
    /// The code's summary in the app's language, or nil for a code warnings.md doesn't list.
    static func summary(code: String) -> String? {
        switch code {
        case "slicers":
            AppLocalized("Slicers")
        case "timelines":
            AppLocalized("Timelines")
        case "data_model", "data_model_kept", "data_model_dropped":
            AppLocalized("The data model")
        case "charts":
            AppLocalized("Chart formatting")
        case "macros_left_out", "macros_kept", "macros_missing", "macros_unreadable":
            AppLocalized("Macros")
        case "csv_other_sheets":
            AppLocalized("Other sheets")
        case "csv_formulas_as_values":
            AppLocalized("Formulas (saved as their values)")
        case "xls_saved_as_xlsx":
            AppLocalized("The file format (.xls becomes .xlsx)")
        case "missing_part", "chart_part_missing", "chart_missing":
            AppLocalized("References to missing parts of the file")
        case "part_unreadable", "python_scripts_damaged", "python_scripts_limit", "chart_points_limit", "xlsb_invalid_columns", "table_part_repeats", "table_columns_limit":
            AppLocalized("Parts of the file that couldn't be read")
        case "cell_pictures_unreadable", "value_metadata", "cell_picture_external", "cell_picture_conflict", "cell_picture_part_missing", "cell_picture_part_invalid", "cell_picture_count", "cell_picture_types", "cell_picture_data_rel", "cell_picture_structure_rels", "cell_picture_values", "cell_picture_metadata", "cell_picture_image_rel", "cell_picture_image_missing", "cell_picture_image_format", "cell_picture_total":
            AppLocalized("Pictures in cells")
        case "no_styles":
            AppLocalized("Formatting (the file has none)")
        case "shared_strings_damaged", "missing_shared_strings", "xls_missing_strings", "phonetic_readings_dropped", "phonetic_runs_dropped":
            AppLocalized("Text that couldn't be read")
        case "sheet_no_part":
            AppLocalized("Sheets with no content")
        case "sheet_skipped", "xlsb_other_sheets", "chart_sheet_skipped":
            AppLocalized("Chart sheets and other non-worksheet sheets")
        case "sheet_unreadable":
            AppLocalized("Sheets that couldn't be read")
        case "pivots_unreadable", "pivot_cache_fields_limit", "pivot_field_list_limit":
            AppLocalized("PivotTables that couldn't be read")
        case "no_worksheets":
            AppLocalized("An empty sheet, added to a workbook with none")
        case "sheet_damaged", "sheet_cell_limit", "sheet_merge_limit":
            AppLocalized("Damaged rows")
        case "outside_grid", "xls_outside_grid":
            AppLocalized("Cells outside Excel's grid")
        case "protection_password":
            AppLocalized("Sheet protection passwords")
        case "unreadable_dates", "csv_dates_ambiguous", "csv_dates_mixed":
            AppLocalized("Dates that couldn't be read")
        case "unreadable_numbers":
            AppLocalized("Numbers that couldn't be read")
        case "cell_picture_formulas":
            AppLocalized("Formulas that make pictures in cells (kept as pictures)")
        case "shared_formula_master":
            AppLocalized("Formulas with a missing source (kept as values)")
        case "data_tables", "xls_data_tables":
            AppLocalized("What-if data tables (kept as values)")
        case "conditional_format_type", "conditional_format_extensions", "conditional_format_limit", "conditional_format_extension_partial":
            AppLocalized("Some conditional formatting")
        case "date_filters":
            AppLocalized("Date filters")
        case "linked_picture":
            AppLocalized("Linked pictures")
        case "missing_picture":
            AppLocalized("Missing pictures")
        case "chart_unsupported":
            AppLocalized("Unsupported charts")
        case "chartex_skipped":
            AppLocalized("Histogram, waterfall and treemap charts")
        case "embedded_object_skipped":
            AppLocalized("SmartArt and embedded objects")
        case "grouped_shapes":
            AppLocalized("Grouped shapes")
        case "pivot_cache_invalid", "pivot_source_type", "pivot_source_invalid", "pivot_no_worksheet_source", "pivot_no_fields", "pivot_no_cache", "pivot_no_location", "xls_pivots", "pivot_cache_missing", "pivot_cache_too_large", "pivot_cache_unreadable", "pivot_connection_missing", "pivot_external_unnamed", "pivot_caches_without_connections", "pivot_caches_without_model":
            AppLocalized("PivotTables (kept as plain cells)")
        case "pivot_external_source":
            AppLocalized("PivotTables based on other workbooks")
        case "pivot_not_definition", "pivot_cache_unlisted", "pivot_cache_dropped", "pivots_not_kept":
            AppLocalized("PivotTables")
        case "pivot_calculated_fields":
            AppLocalized("Calculated PivotTable fields")
        case "pivot_grouping":
            AppLocalized("PivotTable grouping")
        case "pivot_grouped_items":
            AppLocalized("Grouped PivotTable items")
        case "pivot_values_on_rows", "pivot_sort_scope":
            AppLocalized("PivotTable layout (values on rows)")
        case "pivot_calculated_items":
            AppLocalized("PivotTable calculated items and filters")
        case "pivot_function", "pivot_custom_subtotals":
            AppLocalized("PivotTable summaries (changed to Sum)")
        case "pivot_show_values_as":
            AppLocalized("PivotTable “Show Values As” settings")
        case "strict_content":
            AppLocalized("Custom XML, links and controls")
        case "sheet_relationships_unreadable":
            AppLocalized("Controls and other content that couldn't be read")
        case "controls_unreadable", "controls_dropped", "objects_kept", "header_pictures_kept":
            AppLocalized("Form controls and embedded objects")
        case "printer_settings_dropped":
            AppLocalized("Printer settings")
        case "sheet_objects_dropped":
            AppLocalized("Background pictures, embedded objects or controls")
        case "sheet_content_dropped":
            AppLocalized("Data queries")
        case "external_links_kept", "external_links_dropped", "xlsb_links_unresolved", "xlsb_link_unreadable", "xlsb_links_unmatched", "xlsb_link_relationship_missing":
            AppLocalized("Links to other workbooks")
        case "workbook_part_dropped":
            AppLocalized("Custom XML or data connections")
        case "package_content_dropped":
            AppLocalized("Custom properties, ribbon customizations or add-ins")
        case "xlsb_import", "ods_import":
            AppLocalized("Formulas, formatting, charts and pictures (read as values only)")
        case "xlsb_module_sheets", "xls_macro_sheets":
            AppLocalized("Macro sheets")
        case "xlsb_future_records", "extensions_dropped":
            AppLocalized("Content from newer versions of Excel")
        case "xlsb_invalid_merges":
            AppLocalized("Invalid merged cells")
        case "ods_sheet_names":
            AppLocalized("Sheet names (made valid for Excel)")
        case "ods_unsupported_values":
            AppLocalized("Values that couldn't be read (kept as text)")
        case "xls_import", "xls_short_formatting", "xls_short_number_format":
            AppLocalized("Fonts, fills, borders, charts and pictures")
        case "xls_chart_sheets":
            AppLocalized("Chart sheets")
        case "xls_other_sheets":
            AppLocalized("Macros and other non-worksheet sheets")
        case "xls_dialog_sheets":
            AppLocalized("Dialog sheets and sheets that couldn't be read")
        case "xls_formulas_as_values", "python_part_too_large", "python_part_damaged", "python_part_root", "shared_formula_too_long", "shared_formulas_limit", "xlsb_formulas_unresolved_links", "xlsb_sheet_links_unreadable", "xlsb_formulas_as_values":
            AppLocalized("Some formulas (kept as values)")
        case "xls_comments", "note_drawing_unreadable":
            AppLocalized("Notes")
        case "xls_drawings", "xls_charts", "xls_pictures_skipped":
            AppLocalized("Pictures, charts and shapes")
        case "xls_conditional_formats":
            AppLocalized("Conditional formatting")
        case "xls_validation", "xls_validation_ignored":
            AppLocalized("Data validation")
        case "xls_hyperlinks", "hyperlink_too_long", "hyperlink_copies_limit", "hyperlink_cell_limit", "hyperlink_bytes_limit":
            AppLocalized("Links")
        case "xls_names", "xlsb_names_left_out":
            AppLocalized("Some defined names")
        case "xls_macro_names":
            AppLocalized("Macro names")
        case "other":
            AppLocalized("Content Senko can't keep")
        default:
            nil
        }
    }
}
