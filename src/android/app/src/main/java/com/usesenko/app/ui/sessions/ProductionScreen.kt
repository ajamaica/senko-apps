package com.usesenko.app.ui.sessions

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.R
import com.usesenko.app.code.core.CodeFeature
import com.usesenko.app.code.ui.CodeLibraryScreen
import com.usesenko.app.images.ImagesModel
import com.usesenko.app.images.ui.ImagesScreen
import com.usesenko.app.videos.VideosModel
import com.usesenko.app.videos.VideosScreen

internal enum class ProductionTab { VIDEOS, IMAGES, CODE, TERMINAL }

/** The tabs in order; Code only while [CodeFeature] is on. iOS twin: `ProductionScreen.modes(code:)`. */
internal fun productionTabs(code: Boolean): List<ProductionTab> =
    if (code) listOf(ProductionTab.VIDEOS, ProductionTab.IMAGES, ProductionTab.CODE, ProductionTab.TERMINAL)
    else listOf(ProductionTab.VIDEOS, ProductionTab.IMAGES, ProductionTab.TERMINAL)

/** The saved tab, or Videos when it is not shown (Code with the flag off). */
internal fun productionTab(saved: ProductionTab, code: Boolean): ProductionTab =
    if (saved in productionTabs(code)) saved else ProductionTab.VIDEOS

/** Videos | Images | Code | Terminal in one full-screen overlay, like Office's Docs | Sheets | Slides. */
@Composable
fun ProductionScreen(onTerminal: () -> Unit, onClose: () -> Unit) {
    var saved by rememberSaveable { mutableStateOf(ProductionTab.VIDEOS) }
    val tab = productionTab(saved, CodeFeature.isEnabled)
    val application = LocalContext.current.applicationContext as android.app.Application
    val videos = androidx.lifecycle.viewmodel.compose.viewModel<VideosModel>()
    val images = remember { ImagesModel.get(application) }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Column(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
            // Each list places the switch itself, under its Done / + bar and large title, like Office and iOS;
            // an open project hides it behind its own bar.
            val switcher: @Composable () -> Unit = { KindSwitch(tab) { saved = it } }
            Box(Modifier.weight(1f)) {
                when (tab) {
                    ProductionTab.VIDEOS -> VideosScreen(onClose = onClose, model = videos, switcher = switcher, folds = com.usesenko.app.images.ui.rememberImagesFolds().map { it.fold })
                    ProductionTab.IMAGES -> ImagesScreen(images, emptyList(), com.usesenko.app.images.ui.rememberImagesFolds().map { it.fold }, switcher = switcher, onClose = onClose)
                    ProductionTab.CODE -> CodeLibraryScreen(switcher = switcher, onClose = onClose)
                    ProductionTab.TERMINAL -> TerminalList(onTerminal = { onClose(); onTerminal() }, onClose = onClose, switcher = switcher)
                }
            }
        }
    }
}

@Composable
private fun KindSwitch(tab: ProductionTab, modifier: Modifier = Modifier, onChoose: (ProductionTab) -> Unit) {
    com.usesenko.app.ui.components.SenkoModeControl(
        modes = productionTabs(CodeFeature.isEnabled).map { entry -> com.usesenko.app.ui.components.SuiteMode(entry,
            stringResource(when(entry) { ProductionTab.VIDEOS -> R.string.home_videos_title; ProductionTab.IMAGES -> R.string.home_images_title
                ProductionTab.CODE -> R.string.code_title; ProductionTab.TERMINAL -> R.string.home_terminal_title }),
            when(entry) { ProductionTab.VIDEOS -> Icons.Outlined.Movie; ProductionTab.IMAGES -> Icons.Outlined.Image
                ProductionTab.CODE -> Icons.Outlined.Code; ProductionTab.TERMINAL -> Icons.Outlined.Terminal },
            "production.tab.${entry.name.lowercase()}") }, selection = tab, onSelect = onChoose,
        modifier = modifier.padding(horizontal = 18.dp, vertical = 8.dp).testTag("production.kind"),
    )
}

/** The Terminal segment. There is one terminal, so there is no + menu and nothing to delete. */
@Composable
private fun TerminalList(onTerminal: () -> Unit, onClose: () -> Unit, switcher: @Composable () -> Unit) {
    Column(Modifier.fillMaxSize().statusBarsPadding()) {
        CompositionLocalProvider(LocalContentColor provides MaterialTheme.colorScheme.onBackground) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                com.usesenko.app.ui.components.SenkoCloseButton(onClose, Modifier.padding(start = 12.dp).testTag("production.close"))
                Text(stringResource(R.string.home_terminal_title), Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center, style = MaterialTheme.typography.titleMedium)
                androidx.compose.foundation.layout.Spacer(Modifier.size(60.dp))
            }
            switcher()
            // One terminal, so the library empty-state layout with a single Open action instead of a one-row list.
            com.usesenko.app.ui.components.SenkoEmptyState(stringResource(R.string.home_terminal_title),
                stringResource(R.string.production_terminal_message), Icons.Outlined.Terminal) {
                com.usesenko.app.ui.components.SenkoActionButton(stringResource(R.string.production_open_terminal), Icons.Outlined.Terminal,
                    onTerminal, modifier = Modifier.testTag("production.terminal"))
            }
        }
    }
}
