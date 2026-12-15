package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.theme.SenkoIconSize

/**
 * The active tab's path as folder segments and the file. A segment shows the tree at that folder (the file's segment at
 * the file). iOS twin: Code/UI/CodeBreadcrumb.swift.
 */
@Composable
fun CodeBreadcrumb(path: String, onReveal: (String) -> Unit, modifier: Modifier = Modifier) {
    val parts = path.split('/').filter { it.isNotEmpty() }
    val label = stringResource(R.string.code_breadcrumb)
    Column(modifier.fillMaxWidth().background(MaterialTheme.colorScheme.background)) {
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 10.dp)
            .semantics { contentDescription = label }.testTag("code.breadcrumb"),
            verticalAlignment = Alignment.CenterVertically) {
            parts.forEachIndexed { index, part ->
                if (index > 0) {
                    Icon(Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.size(SenkoIconSize.inline),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                val last = index == parts.lastIndex
                Row(Modifier.heightIn(min = 48.dp).clickable { onReveal(parts.take(index + 1).joinToString("/")) }
                    .testTag("code.breadcrumb.$index").padding(horizontal = 6.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    // The file's own icon, as its tab shows it (an image, Markdown, code), not a generic page.
                    Icon(if (last) com.usesenko.app.ui.editor.SuiteFileIcon.icon(part, directory = false) else Icons.Outlined.Folder, null, Modifier.size(SenkoIconSize.inline),
                        tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(part, style = MaterialTheme.typography.bodySmall,
                        color = if (last) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                        fontWeight = if (last) FontWeight.Medium else FontWeight.Normal, maxLines = 1)
                }
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    }
}
