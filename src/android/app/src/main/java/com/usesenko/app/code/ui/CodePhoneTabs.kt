package com.usesenko.app.code.ui

import kotlinx.coroutines.launch
import com.usesenko.app.code.core.CodePhoneTab
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.PlayArrow
import androidx.compose.material3.MaterialTheme
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.remember
import com.usesenko.app.code.senko.cards.CodeApprovalBanner
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Density
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeCommandID
import com.usesenko.app.code.core.CodePos
import com.usesenko.app.code.core.CodeSel
import com.usesenko.app.code.senko.CodeSenkoLoading
import com.usesenko.app.code.senko.CodeSenkoScreen
import com.usesenko.app.ui.components.SuiteMode
import com.usesenko.app.ui.components.SenkoModeControl

/**
 * The phone layout: one tab at a time, Files · Code · Senko · Git · Run, chosen in the bottom tab bar (`code.tab.<name>`);
 * a project opens on Senko. While the keyboard is up ([imeUp]) the tab bar and the breadcrumb step aside, so the editor
 * keeps usable room even on a folded foldable with the find bar open. Search shows in place of the tabs (the tab bar
 * marks Files). iOS twin: Code/UI/CodePhoneTabs.swift.
 */
@Composable
fun CodePhoneTabs(model: CodeWorkspaceModel, commands: CodeCommands, imeUp: Boolean, onOpenTerminal: () -> Unit,
                  modifier: Modifier = Modifier) {
    val search = commands.search
    Column(modifier.fillMaxSize()) {
        if (search.shown) {
            val plan = search.plan
            if (plan != null) CodeReplacePreview(search, plan, Modifier.weight(1f))
            else CodeSearchPane(search, onOpen = { match ->
                model.scope.launch {
                    model.show(match.path, CodeSel(CodePos(match.line, match.start), CodePos(match.line, match.end)))
                    if (model.active?.path == match.path) {
                        search.hide()
                        model.phoneTab = CodePhoneTab.CODE
                    }
                }
            }, onClose = { search.hide() }, Modifier.weight(1f))
        } else {
            when (model.phoneTab) {
                CodePhoneTab.FILES -> CodeFileTree(model, onSearch = { commands.run(CodeCommandID.PROJECT_SEARCH) },
                    onOpened = { model.phoneTab = CodePhoneTab.CODE }, Modifier.weight(1f))
                CodePhoneTab.CODE -> Column(Modifier.weight(1f)) {
                    if (model.tabs.isNotEmpty() || model.peek != null) CodeTabStrip(model)
                    if (!imeUp && !model.peekShown) model.active?.let { tab ->
                        CodeBreadcrumb(tab.path, onReveal = { path ->
                            model.tree.reveal(path)
                            model.phoneTab = CodePhoneTab.FILES
                        })
                    }
                    CodeEditorPane(model, Modifier.weight(1f), find = commands.find, onServer = { commands.run(CodeCommandID.LANGUAGE_SERVER) })
                }
                CodePhoneTab.SENKO -> model.senko?.let { CodeSenkoScreen(it, Modifier.weight(1f)) } ?: CodeSenkoLoading(Modifier.weight(1f))
                CodePhoneTab.GIT -> model.git?.let { com.usesenko.app.code.git.CodeGitTab(it, Modifier.weight(1f)) } ?: CodeGitPane(model.gitBranch, Modifier.weight(1f))
                CodePhoneTab.RUN -> model.run?.let { com.usesenko.app.code.run.CodeRunTab(it, onOpenTerminal, Modifier.weight(1f)) } ?: CodeRunPane(onOpenTerminal, Modifier.weight(1f))
            }
        }
        // Senko waits for an answer while another tab shows: a bar that takes the person to the request's card.
        val senko = model.senko
        val request = senko?.agentTools?.broker?.current?.collectAsState()?.value
        if (senko != null && request != null && (search.shown || model.phoneTab != CodePhoneTab.SENKO)) {
            CodeApprovalBanner(request, onReview = {
                search.hide()
                model.phoneTab = CodePhoneTab.SENKO
                senko.reviewApproval()
            })
        }
        if (!imeUp) {
            val modes = codePhoneModes()
            // Five one-word labels across a phone: the bar's text grows with the person's font size only as far as the
            // longest label still fits its tab whole (German "Ausführen" would break mid-word). TalkBack
            // reads every tab's name; the rest of the screen keeps the person's size. iOS shrinks the same labels to fit.
            BoxWithConstraints(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                val density = LocalDensity.current
                val measurer = rememberTextMeasurer()
                val style = MaterialTheme.typography.labelSmall
                // The room a label has, less a little for rounding (text that measures exactly the room still wraps).
                val tab = with(density) { ((maxWidth - TAB_BAR_CHROME) / modes.size - TAB_PADDING).toPx() } * 0.95f
                val widest = remember(modes, style, density.density) {
                    modes.maxOf { measurer.measure(it.label, style, density = Density(density.density, 1f)).size.width }.toFloat()
                }
                // (A long label shrinks below the standard size too, to no less than 60 %, as iOS's minimumScaleFactor.)
                val fits = if (widest > 0f) tab / widest else density.fontScale
                val scale = minOf(density.fontScale, fits).coerceAtLeast(MIN_TAB_LABEL_SCALE)
                CompositionLocalProvider(LocalDensity provides Density(density.density, scale)) {
                    SenkoModeControl(
                        modes = modes,
                        selection = if (search.shown) CodePhoneTab.FILES else model.phoneTab, onSelect = { search.hide(); model.phoneTab = it },
                    )
                }
            }
        }
    }
}

/** SenkoModeControl's own padding and gaps across its width (5 dp each side, 4 dp between five tabs). */
private val TAB_BAR_CHROME = 26.dp
/** The smallest a tab label shrinks to, against the standard size. */
private const val MIN_TAB_LABEL_SCALE = 0.6f
/** A tab's padding around its label (4 dp each side). */
private val TAB_PADDING = 8.dp

/** The tab bar's modes, in order, each with its icon and label. */
@Composable
private fun codePhoneModes(): List<SuiteMode<CodePhoneTab>> = listOf(
    SuiteMode(CodePhoneTab.FILES, stringResource(R.string.code_tab_files), Icons.Outlined.Folder, "code.tab.files"),
    SuiteMode(CodePhoneTab.CODE, stringResource(R.string.code_title), Icons.Outlined.Code, "code.tab.code"),
    SuiteMode(CodePhoneTab.SENKO, stringResource(R.string.code_tab_senko), ImageVector.vectorResource(R.drawable.senko_mark), "code.tab.senko",
        iconTint = MaterialTheme.colorScheme.primary),
    SuiteMode(CodePhoneTab.GIT, stringResource(R.string.code_tab_git), ImageVector.vectorResource(R.drawable.ic_code_branch), "code.tab.git"),
    SuiteMode(CodePhoneTab.RUN, stringResource(R.string.code_tab_run), Icons.Outlined.PlayArrow, "code.tab.run"),
)
