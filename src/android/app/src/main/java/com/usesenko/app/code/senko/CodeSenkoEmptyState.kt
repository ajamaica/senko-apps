package com.usesenko.app.code.senko

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.code.core.CodeFileKind
import com.usesenko.app.code.core.CodeTab
import com.usesenko.app.ui.theme.SenkoIconSize

/** What the empty state's examples are built from (plain code, for the tests). */
object CodeSenkoEmptyStateModel {
    /**
     * The name in "Find where <name> is handled": the source file in view (its name without the extension), else another
     * open source file's, else the project's. Plain and markdown files don't count.
     */
    fun subject(project: String, tabs: List<CodeTab>, activeTab: Long?): String {
        val source = { tab: CodeTab -> tab.kind == CodeFileKind.TEXT && tab.language != "plain" && tab.language != "markdown" }
        val tab = tabs.firstOrNull { it.id == activeTab }?.takeIf(source) ?: tabs.firstOrNull(source)
        return tab?.name?.substringBeforeLast('.')?.ifEmpty { null } ?: project
    }
}

/**
 * What the Senko tab shows while the project's chat has no messages (the shared panel's empty-state slot): the ember
 * Senko mark, "Tell Senko what you want to change in <project>." and three examples built from the project, each an
 * icon and a label (`code.senko.empty.example.<n>`). A tap puts the example in the composer, to send or change. iOS
 * twin: Code/Senko/CodeSenkoEmptyState.swift.
 */
@Composable
fun CodeSenkoEmptyState(host: CodeEditorHost, modifier: Modifier = Modifier) {
    val workspace = host.workspace
    val subject = CodeSenkoEmptyStateModel.subject(host.project.title, workspace?.tabs.orEmpty(), workspace?.activeTab)
    val examples = listOf(
        Icons.AutoMirrored.Outlined.MenuBook to stringResource(R.string.code_senko_example_explain),
        Icons.Outlined.Search to stringResource(R.string.code_senko_example_find, subject),
        Icons.Outlined.CheckCircle to stringResource(R.string.code_senko_example_tests),
    )
    BoxWithConstraints(modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        Column(
            Modifier.widthIn(max = 472.dp).fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(24.dp)
                .testTag("code.senko.empty"),
            horizontalAlignment = Alignment.Start, verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically),
        ) {
            Icon(ImageVector.vectorResource(R.drawable.senko_mark), null, Modifier.size(SenkoIconSize.display).testTag("code.senko.empty.mark"),
                tint = MaterialTheme.colorScheme.primary)
            Text(stringResource(R.string.code_senko_empty_title, host.project.title),
                Modifier.semantics { heading() }.testTag("code.senko.empty.title"),
                style = SenkoType.title, color = MaterialTheme.colorScheme.onSurface)
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                for ((index, example) in examples.withIndex()) {
                    val (icon, text) = example
                    SenkoActionButton(text, icon, { host.chat.vm.value?.setInputText(text) }, kind = SenkoActionKind.Secondary,
                        modifier = Modifier.testTag("code.senko.empty.example.$index"))
                }
            }
        }
    }
}
