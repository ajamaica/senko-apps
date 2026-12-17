package com.usesenko.app.ui.sandbox

import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoPreviewTitle
import androidx.compose.material.icons.filled.MoreHoriz
import com.usesenko.app.ui.components.SenkoMenuItem
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.ui.components.SenkoNavigationBar
import com.usesenko.app.ui.components.SenkoCircleButton
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.OpenInNew
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Print
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.vector.ImageVector
import com.usesenko.app.ui.components.SenkoPassingNoteHost
import com.usesenko.app.ui.components.SenkoPassingNoteState
import com.usesenko.app.ui.theme.SenkoMotion
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import com.usesenko.app.R
import com.usesenko.app.ui.components.ImageGalleryItem
import com.usesenko.app.ui.components.ImageGalleryViewer
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
fun FilePreviewScreen(item: FileItem, onBack: () -> Unit) {
    key(item.file, item.guestPath) {
        NativeFilePreview(item, onBack, rememberPreviewActions(item))
    }
}

/** Call inside a key on the file, so a new file gets its own printer and scope. */
@Composable
private fun rememberPreviewActions(item: FileItem): PreviewActions {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val printer = remember { PreviewPrinter(context) }
    DisposableEffect(printer) { onDispose { printer.close() } }
    val notes = remember { SenkoPassingNoteState() }

    fun notify(id: Int, error: Exception? = null, icon: ImageVector = Icons.Outlined.ErrorOutline) {
        notes.show(context.getString(id, error?.localizedMessage.orEmpty()), icon)
    }
    fun action(errorId: Int, block: suspend () -> Unit) {
        scope.launch {
            try {
                block()
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (error: Exception) {
                notify(errorId, error)
            }
        }
    }

    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument(PreviewTransfer.mime(item.file))) { uri ->
        if (uri != null) {
            action(R.string.file_save_failed_toast) {
                PreviewTransfer.save(context, item.file, uri)
                notify(R.string.file_saved_toast, icon = Icons.Default.Download)
            }
        }
    }
    // An import can take a moment: a second tap while it runs would import the file twice.
    var opening by remember { mutableStateOf(false) }
    val openInApp: (PreviewApp) -> Unit = { app ->
        if (!opening) {
            opening = true
            scope.launch {
                try {
                    PreviewOpenInApp.open(context, item, app)
                } catch (cancel: CancellationException) {
                    throw cancel
                } catch (error: Exception) {
                    notes.show(context.getString(R.string.filepreview_open_in_app_failed, context.getString(app.label)), Icons.Outlined.ErrorOutline,
                        SenkoMotion.TOAST_LONG.toLong())
                } finally {
                    opening = false
                }
            }
        }
    }
    return PreviewActions(
        openInApp = openInApp,
        share = { action(R.string.file_share_failed_toast) { PreviewTransfer.launch(context, item, true) } },
        save = { save.launch(item.name) },
        print = { action(R.string.file_print_failed_toast) { printer.print(item) { notify(R.string.file_print_failed_toast, it) } } },
        open = { action(R.string.filepreview_no_app_to_open) { PreviewTransfer.launch(context, item, false) } },
        notes = notes,
    )
}

@Composable
internal fun NativeFilePreview(item: FileItem, onBack: () -> Unit, actions: PreviewActions) {
    key(item.file, item.guestPath) {
        val kind = PreviewKind.of(item)
        if (kind == PreviewKind.GALLERY) {
            PreviewLoaded(item, { PreviewDocument.gallery(item) }) { gallery ->
                ImageGalleryViewer(gallery.first.map { ImageGalleryItem(model = it, caption = it.name) }, gallery.second, onBack)
            }
        } else {
            // A file one of Senko's editors takes also offers "Open in Docs / Sheets / Slides".
            val app = if (actions.openInApp == null) null else PreviewOpenInApp.app(item)
            val openInApp: (() -> Unit)? = if (app == null) null else ({ actions.openInApp?.invoke(app); Unit })
            Scaffold(topBar = { PreviewTopBar(item, kind.printable, onBack, actions, app, openInApp) }) { padding ->
                Box(Modifier.fillMaxSize().padding(padding)) {
                    Box(Modifier.fillMaxSize().testTag("preview.body")) {
                        PreviewContent(item, kind, actions.open, app, openInApp, actions.notes)
                    }
                    actions.notes?.let { SenkoPassingNoteHost(it, Modifier.align(Alignment.BottomCenter).padding(bottom = SenkoSpace.s24)) }
                }
            }
        }
    }
}

/** The title is the file name; tapping it swaps to the full path and back. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PreviewTopBar(item: FileItem, printable: Boolean, onBack: () -> Unit, actions: PreviewActions,
    app: PreviewApp? = null, openInApp: (() -> Unit)? = null) {
    var showPath by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    SenkoNavigationBar(
        title = {
            val name = if (showPath) item.guestPath ?: item.file.absolutePath else item.name
            Box(Modifier.testTag("preview.title").clickable { showPath = !showPath }.padding(vertical = SenkoSpace.s4)) {
                if (item.isHtmlFile) SenkoPreviewTitle(name, local = true)
                else Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = SenkoType.headline)
            }
        },
        navigationIcon = {
            SenkoCircleButton(Icons.AutoMirrored.Filled.ArrowBack, stringResource(R.string.common_back), onBack, modifier = Modifier.testTag("preview.back"))
        },
        actions = {
            SenkoCircleButton(Icons.Default.Share, stringResource(R.string.filepreview_share), actions.share, Modifier.testTag("preview.share"))
            Box {
                SenkoCircleButton(Icons.Default.MoreHoriz, stringResource(R.string.webpreview_more), { menu = true }, Modifier.testTag("preview.more"))
                SenkoMenu(menu, { menu = false }, alignEnd = true) {
                    if (app != null && openInApp != null) {
                        SenkoMenuItem(stringResource(R.string.filepreview_open_in_app, stringResource(app.label)), { menu = false; openInApp() },
                            Modifier.testTag("preview.openInApp"), icon = Icons.AutoMirrored.Filled.OpenInNew)
                    }
                    if (printable) {
                        SenkoMenuItem(stringResource(R.string.action_print), { menu = false; actions.print() },
                            Modifier.testTag("preview.print"), icon = Icons.Default.Print)
                    }
                    SenkoMenuItem(stringResource(R.string.filepreview_save_as), { menu = false; actions.save() },
                        Modifier.testTag("preview.save"), icon = Icons.Default.Download)
                }
            }
        },
    )
}
