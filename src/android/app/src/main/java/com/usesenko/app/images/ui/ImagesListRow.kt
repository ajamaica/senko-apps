package com.usesenko.app.images.ui

import com.usesenko.app.ui.theme.SenkoRadius

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import org.json.JSONObject
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * One row of the panel's long lists (Effects, All adjustments, More, the no-tool pane's Image rows): a leading 24-dp icon,
 * the title, an optional reason under it, an optional trailing value, and an optional chevron, at least 48 dp high. It is a
 * button only with [onClick]; a value row (no [onClick], no chevron) is plain text. [inset]: side padding inside the row's
 * touch area. iOS twin: ImagesListRow.swift.
 */
@Composable
internal fun ImagesListRow(icon: ImageVector?, title: String, modifier: Modifier = Modifier, reason: String? = null,
                           chevron: Boolean = true, iconTint: Color = MaterialTheme.colorScheme.onSurfaceVariant, enabled: Boolean = true,
                           onClick: (() -> Unit)? = null, inset: androidx.compose.ui.unit.Dp = 0.dp, detail: @Composable RowScope.() -> Unit = {}) {
    val scheme = MaterialTheme.colorScheme
    Row(modifier.fillMaxWidth().heightIn(min = ImagesListRowRules.MIN_HEIGHT_DP.dp).clip(RoundedCornerShape(SenkoRadius.sm))
        .then(if (onClick != null) Modifier.clickable(enabled = enabled, role = Role.Button, onClick = onClick) else Modifier)
        .alpha(if (enabled) 1f else .45f).padding(horizontal = inset), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (icon != null) Icon(icon, null, Modifier.width(ImagesListRowRules.ICON_DP.dp), tint = iconTint)
        Column(Modifier.weight(1f).padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = scheme.onSurface, style = MaterialTheme.typography.bodyMedium)
            if (reason != null) Text(reason, color = scheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)
        }
        detail()
        if (chevron) Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(SenkoIconSize.control), tint = scheme.onSurfaceVariant)
    }
}

internal object ImagesListRowRules {
    const val MIN_HEIGHT_DP = 48f
    const val ICON_DP = 24f
}

/**
 * A panel action as iOS's ImagesActionButtonStyle draws it: a raised fill, the icon then the label, the full width of its
 * slot, at least 48 dp high. Channels, Select and All adjustments use it.
 */
@Composable
internal fun ImagesPanelAction(label: String, icon: ImageVector, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val scheme = MaterialTheme.colorScheme
    val shape = RoundedCornerShape(SenkoRadius.md)
    Row(modifier.fillMaxWidth().heightIn(min = 48.dp).clip(shape).background(scheme.surfaceContainerHigh, shape)
        .clickable(enabled = enabled, role = Role.Button, onClick = onClick).alpha(if (enabled) 1f else .4f)
        .padding(horizontal = 12.dp, vertical = 6.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, Modifier.size(SenkoIconSize.control), tint = scheme.onSurface)
        Spacer(Modifier.width(8.dp))
        Text(label, color = scheme.onSurface, style = MaterialTheme.typography.labelLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * The leading icon of a command row, by the group the catalog lists it under (src/shared/images/ui/command-icons.json,
 * which iOS reads too). Keys are each group's full menu path joined with " › " (More shows that as the heading; Effects and
 * Adjust drop what their panel already says). An unknown group takes its family's icon. iOS twin: ImagesCommandIcons.
 */
internal object ImagesCommandIcons {
    const val FALLBACK_FILTER = "FilterVintage"
    const val FALLBACK_ADJUSTMENT = "Tune"
    const val FALLBACK_OTHER = "AutoFixHigh"

    // BEGIN generated from command-icons.json (android)
    val categories: Map<String, String> = mapOf(
        "Edit" to "Edit",
        "Edit › Paste Special" to "ContentPaste",
        "Edit › Preferences" to "Settings",
        "Edit › Presets" to "GridView",
        "Edit › Purge" to "DeleteSweep",
        "Edit › Transform" to "Transform",
        "File" to "Description",
        "File › Automate" to "SettingsSuggest",
        "File › Export" to "IosShare",
        "File › Generate" to "NoteAdd",
        "File › Import" to "Download",
        "File › Scripts" to "Code",
        "Filter" to "FilterVintage",
        "Filter › Blur" to "BlurOn",
        "Filter › Blur Gallery" to "BlurCircular",
        "Filter › Distort" to "Waves",
        "Filter › Noise" to "Grain",
        "Filter › Other" to "MoreHoriz",
        "Filter › Pixelate" to "GridOn",
        "Filter › Plug-ins" to "Extension",
        "Filter › Render" to "WbSunny",
        "Filter › Sharpen" to "Details",
        "Filter › Stylize" to "Palette",
        "Filter › Video" to "Movie",
        "Image" to "Image",
        "Image › Adjustments" to "Tune",
        "Image › Analysis" to "BarChart",
        "Image › Image Rotation" to "RotateRight",
        "Image › Mode" to "Contrast",
        "Image › Variables" to "DataObject",
        "Layer" to "Layers",
        "Layer › Align" to "AlignHorizontalLeft",
        "Layer › Arrange" to "FlipToFront",
        "Layer › Delete" to "Delete",
        "Layer › Distribute" to "HorizontalDistribute",
        "Layer › Layer Mask" to "TheaterComedy",
        "Layer › Layer Style" to "Style",
        "Layer › Matting" to "ContentCut",
        "Layer › New" to "AddBox",
        "Layer › New Adjustment Layer" to "Equalizer",
        "Layer › New Fill Layer" to "FormatColorFill",
        "Layer › Rasterize" to "ViewModule",
        "Layer › Smart Filter" to "PhotoFilter",
        "Layer › Smart Objects" to "Inventory2",
        "Layer › Smart Objects › Stack Mode" to "AutoAwesomeMotion",
        "Layer › Vector Mask" to "Gesture",
        "Layer › Video Layers" to "VideoLibrary",
        "Select" to "HighlightAlt",
        "Select › Modify" to "SelectAll",
        "Type" to "TextFields",
        "Type › Anti-Alias" to "FontDownload",
        "Type › OpenType" to "Abc",
        "Type › Orientation" to "TextRotateVertical",
        "View" to "Visibility",
        "View › Proof Setup" to "Print",
    )
    // END generated

    fun key(menu: List<String>): String = menu.joinToString(" › ")

    fun name(menu: List<String>, id: String): String = categories[key(menu)] ?: when {
        id.startsWith("filter.") -> FALLBACK_FILTER
        id.startsWith("image.adjustments") -> FALLBACK_ADJUSTMENT
        else -> FALLBACK_OTHER
    }

    fun icon(menu: List<String>, id: String): ImageVector = vector(name(menu, id)) ?: Icons.Outlined.AutoFixHigh

    /** The Material icon for a table name; null for a name the app doesn't draw. */
    fun vector(name: String): ImageVector? = when (name) {
        "Abc" -> Icons.Outlined.Abc
        "AddBox" -> Icons.Outlined.AddBox
        "AlignHorizontalLeft" -> Icons.Outlined.AlignHorizontalLeft
        "AutoAwesomeMotion" -> Icons.Outlined.AutoAwesomeMotion
        "AutoFixHigh" -> Icons.Outlined.AutoFixHigh
        "BarChart" -> Icons.Outlined.BarChart
        "BlurCircular" -> Icons.Outlined.BlurCircular
        "BlurOn" -> Icons.Outlined.BlurOn
        "Code" -> Icons.Outlined.Code
        "ContentCut" -> Icons.Outlined.ContentCut
        "ContentPaste" -> Icons.Outlined.ContentPaste
        "Contrast" -> Icons.Outlined.Contrast
        "DataObject" -> Icons.Outlined.DataObject
        "Delete" -> Icons.Outlined.Delete
        "DeleteSweep" -> Icons.Outlined.DeleteSweep
        "Description" -> Icons.Outlined.Description
        "Details" -> Icons.Outlined.Details
        "Download" -> Icons.Outlined.Download
        "Edit" -> Icons.Outlined.Edit
        "Equalizer" -> Icons.Outlined.Equalizer
        "Extension" -> Icons.Outlined.Extension
        "FilterVintage" -> Icons.Outlined.FilterVintage
        "FlipToFront" -> Icons.Outlined.FlipToFront
        "FontDownload" -> Icons.Outlined.FontDownload
        "FormatColorFill" -> Icons.Outlined.FormatColorFill
        "Gesture" -> Icons.Outlined.Gesture
        "Grain" -> Icons.Outlined.Grain
        "GridOn" -> Icons.Outlined.GridOn
        "GridView" -> Icons.Outlined.GridView
        "HighlightAlt" -> Icons.Outlined.HighlightAlt
        "HorizontalDistribute" -> Icons.Outlined.HorizontalDistribute
        "Image" -> Icons.Outlined.Image
        "Inventory2" -> Icons.Outlined.Inventory2
        "IosShare" -> Icons.Outlined.IosShare
        "Layers" -> Icons.Outlined.Layers
        "MoreHoriz" -> Icons.Outlined.MoreHoriz
        "Movie" -> Icons.Outlined.Movie
        "NoteAdd" -> Icons.Outlined.NoteAdd
        "Palette" -> Icons.Outlined.Palette
        "PhotoFilter" -> Icons.Outlined.PhotoFilter
        "Print" -> Icons.Outlined.Print
        "RotateRight" -> Icons.Outlined.RotateRight
        "SelectAll" -> Icons.Outlined.SelectAll
        "Settings" -> Icons.Outlined.Settings
        "SettingsSuggest" -> Icons.Outlined.SettingsSuggest
        "Style" -> Icons.Outlined.Style
        "TextFields" -> Icons.Outlined.TextFields
        "TextRotateVertical" -> Icons.Outlined.TextRotateVertical
        "TheaterComedy" -> Icons.Outlined.TheaterComedy
        "Transform" -> Icons.Outlined.Transform
        "Tune" -> Icons.Outlined.Tune
        "VideoLibrary" -> Icons.Outlined.VideoLibrary
        "ViewModule" -> Icons.Outlined.ViewModule
        "Visibility" -> Icons.Outlined.Visibility
        "Waves" -> Icons.Outlined.Waves
        "WbSunny" -> Icons.Outlined.WbSunny
        else -> null
    }
}

/**
 * The panel's command lists: the engine's commands under a prefix, grouped by the part of their menu path the panel doesn't
 * already say ("Blur" under Effects; "Layer › Arrange" under More), in the registry's order. iOS twin: ImagesCommandCatalog.
 */
internal object ImagesCommandCatalogRules {
    data class Group(val heading: String, val items: List<JSONObject>)

    /** Whether the editor can ever run this here (as iOS's `listable`): the engine's internal refusals (commands that need a
     *  desktop file system) aren't something a person can fix, so they aren't listed. */
    fun listable(command: JSONObject): Boolean {
        val reason = command.optString("disabledReason").takeUnless { command.isNull("disabledReason") }?.lowercase() ?: return true
        return "invalid or unsupported input" !in reason && "automation command" !in reason
    }

    /** The engine's short reason as a sentence ("no selection" reads "No selection"), as iOS's `displayReason`. */
    fun displayReason(command: JSONObject): String? =
        command.optString("disabledReason").takeUnless { command.isNull("disabledReason") }?.trim()?.takeIf { it.isNotEmpty() }
            ?.replaceFirstChar { it.uppercase() }

    fun menu(command: JSONObject): List<String> = command.optJSONArray("menu")?.let { array -> (0 until array.length()).map { array.getString(it) } } ?: emptyList()

    fun groups(items: List<JSONObject>, prefix: String): List<Group> {
        val implied = prefix.split('.').count { it.isNotEmpty() }
        val groups = LinkedHashMap<String, MutableList<JSONObject>>()
        items.forEach { item -> groups.getOrPut(menu(item).drop(implied).joinToString(" › ")) { mutableListOf() }.add(item) }
        return groups.map { (heading, list) -> Group(heading, list) }
    }
}
