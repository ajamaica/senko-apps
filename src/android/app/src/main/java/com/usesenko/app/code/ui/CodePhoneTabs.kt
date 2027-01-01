package com.usesenko.app.code.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodePhoneTab
import com.usesenko.app.code.core.CodeSearchMatch
import com.usesenko.app.code.git.CodeGitBar
import com.usesenko.app.code.git.CodeGitModel
import com.usesenko.app.code.git.CodeGitTab
import com.usesenko.app.code.run.CodeRunBar
import com.usesenko.app.code.run.CodeRunTab
import com.usesenko.app.code.senko.CodeSenkoLoading
import com.usesenko.app.code.senko.CodeSenkoScreen
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.components.SenkoStageBar
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoType

// The stage of the studio shell and its bar, on phones and on wide (docs/design/senko-style.md, "Studio app shell"): one mode
// at a time, with Senko's panel, project search or the replace preview in its place ([CodeStage]). A wide window's pane has
// Files and project search from here too. iOS twin: Code/UI/CodePhoneTabs.swift.

/** What [stage] shows. The editor's text, caret and scroll place are the model's, so it comes back as it was. */
@Composable
internal fun CodeStageView(commands: CodeCommands, stage: CodeStage, onOpenMatch: (CodeSearchMatch) -> Unit, onOpenTerminal: () -> Unit) {
    val model = commands.model
    val search = commands.search
    Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
        when (stage) {
            CodeStage.SENKO -> model.senko?.let { CodeSenkoScreen(it, onMinimize = commands::toggleSenko) } ?: CodeSenkoLoading()
            CodeStage.SEARCH -> CodeSearchPane(search, onOpen = onOpenMatch, onClose = search::hide)
            CodeStage.REPLACE_PREVIEW -> search.plan?.let { CodeReplacePreview(search, it) }
            CodeStage.FILES -> CodeFileTree(model, onOpened = { model.choose(CodePhoneTab.CODE) })
            CodeStage.CODE -> CodeEditorPane(model, find = commands.find, onServer = { commands.run(CodeCommandID.LANGUAGE_SERVER) })
            CodeStage.GIT -> model.git?.let { CodeGitTab(it) } ?: CodeGitPane(model.gitBranch)
            CodeStage.RUN -> model.run?.let { CodeRunTab(it) } ?: CodeRunPane(onOpenTerminal)
        }
    }
}

/** Whether [stage] has a bar: none under Senko's panel, and none for Git or Run with nothing to act on yet. */
internal fun CodeCommands.hasStageBar(stage: CodeStage): Boolean = when (stage) {
    CodeStage.SENKO -> false
    CodeStage.GIT -> model.git?.phase == CodeGitModel.Phase.Ready
    CodeStage.RUN -> model.run != null
    else -> true
}

/** The bar over [stage]: the open files and Go to file, or the top actions of Files, Git or Run. */
@Composable
internal fun CodeStageBar(commands: CodeCommands, stage: CodeStage, onOpenTerminal: () -> Unit) {
    val model = commands.model
    val search = commands.search
    when (stage) {
        CodeStage.SENKO -> Unit
        CodeStage.CODE -> CodeTabStrip(model, onGoToFile = { commands.run(CodeCommandID.QUICK_OPEN) })
        CodeStage.FILES -> SenkoStageBar(lineBelow = true) { CodeFileActions(model) { commands.run(CodeCommandID.PROJECT_SEARCH) } }
        CodeStage.SEARCH -> SenkoStageBar(lineBelow = true) {
            StageHeading(stringResource(R.string.code_search_title), Modifier.padding(start = SenkoSpace.s16))
            SenkoIconButton(Icons.Outlined.Close, stringResource(R.string.code_search_close), search::hide, modifier = Modifier.testTag("code.search.close"))
        }
        CodeStage.REPLACE_PREVIEW -> SenkoStageBar(lineBelow = true) {
            SenkoIconButton(Icons.AutoMirrored.Outlined.ArrowBack, stringResource(R.string.code_replace_back), search::cancelPreview,
                enabled = !search.applying, modifier = Modifier.testTag("code.replace.back"))
            StageHeading(stringResource(R.string.code_replace_preview))
        }
        CodeStage.GIT -> model.git?.let { CodeGitBar(it) }
        CodeStage.RUN -> model.run?.let { CodeRunBar(it, onOpenTerminal) }
    }
}

@Composable
private fun RowScope.StageHeading(title: String, modifier: Modifier = Modifier) = Text(title, modifier.weight(1f).semantics { heading() },
    style = SenkoType.headline, color = MaterialTheme.colorScheme.onSurface, maxLines = 1, overflow = TextOverflow.Ellipsis)
