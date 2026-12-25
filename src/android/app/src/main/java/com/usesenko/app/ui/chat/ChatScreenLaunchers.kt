package com.usesenko.app.ui.chat

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.MediaStore
import android.provider.Settings
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Info
import com.usesenko.app.ui.components.LocalSenkoPassingNotes
import com.usesenko.app.ui.components.SenkoPassingNoteState
import androidx.activity.compose.ManagedActivityResultLauncher
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.ActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.core.content.ContextCompat
import com.usesenko.app.R
import com.usesenko.app.deeplink.DeepLinkCoordinator
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.AndroidPermissionResult
import com.usesenko.app.service.SessionActivityTracker
import com.usesenko.app.ui.chat.screen.ChatScreenGates
import com.usesenko.app.ui.chat.screen.DraftIntake
import com.usesenko.app.ui.chat.screen.MicPermissionFlow
import com.usesenko.app.ui.chat.screen.MicPermissionSteps
import java.io.File

/** The composer's attachment sources: Photos & Videos, Files and the camera (with its permission). */
internal class ChatPickers(
    val media: ManagedActivityResultLauncher<PickVisualMediaRequest, List<Uri>>,
    val files: ManagedActivityResultLauncher<Array<String>, List<Uri>>,
    val cameraPermission: ManagedActivityResultLauncher<String, Boolean>,
    val launchCamera: () -> Unit,
)

private fun Context.granted(permission: String) = ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

/** Adds up to [DraftIntake.PICK_LIMIT] picks and says so when more were chosen. */
private fun addPicked(context: Context, notes: SenkoPassingNoteState, add: (InputAttachment) -> Unit, uris: List<Uri>, toastPlural: Int, describe: (Uri) -> DraftIntake.Picked) {
    if (uris.isEmpty()) return
    for (uri in uris.take(DraftIntake.PICK_LIMIT)) {
        val picked = describe(uri)
        add(InputAttachment(fileName = picked.fileName, uri = uri, mimeType = picked.mimeType, kind = picked.kind))
    }
    if (DraftIntake.overLimit(uris.size)) {
        notes.show(context.resources.getQuantityString(toastPlural, DraftIntake.PICK_LIMIT, DraftIntake.PICK_LIMIT), Icons.Outlined.Info)
    }
}

@Composable
internal fun rememberChatPickers(viewModel: ChatViewModel, sessionId: String): ChatPickers {
    val context = LocalContext.current
    val pickers = rememberAttachmentPickers(viewModel::addAttachment)
    // The app icon's "camera chat" quick action opens the camera once, on entering the chat.
    // The app lock can hold this until after the first composition.
    val pendingChatAction by DeepLinkCoordinator.pendingChatAction.collectAsState()
    LaunchedEffect(sessionId, pendingChatAction) {
        if (pendingChatAction != DeepLinkCoordinator.PendingChatAction(DeepLinkCoordinator.ChatAction.OPEN_CAMERA, sessionId)) return@LaunchedEffect
        DeepLinkCoordinator.consumePendingChatAction()
        if (context.granted(Manifest.permission.CAMERA)) pickers.launchCamera() else pickers.cameraPermission.launch(Manifest.permission.CAMERA)
    }
    return pickers
}

/** The same sources for any composer: what is picked goes to [add] (a chat's draft, a group chat's message). */
@Composable
internal fun rememberAttachmentPickers(add: (InputAttachment) -> Unit): ChatPickers {
    val add by androidx.compose.runtime.rememberUpdatedState(add)
    val context = LocalContext.current
    val notes = LocalSenkoPassingNotes.current
    // Android 13+ photo picker, ACTION_OPEN_DOCUMENT before (iOS PHPicker, 50 items).
    val media = rememberLauncherForActivityResult(ActivityResultContracts.PickMultipleVisualMedia(maxItems = DraftIntake.PICK_LIMIT)) { uris ->
        addPicked(context, notes, { add(it) }, uris, R.plurals.chat_attach_pick_limit_items) { uri ->
            DraftIntake.media(context.contentResolver.getType(uri), null).let { p -> p.copy(fileName = getFileName(context, uri) ?: p.fileName) }
        }
    }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        addPicked(context, notes, { add(it) }, uris, R.plurals.chat_attach_pick_limit_files) { uri ->
            DraftIntake.file(context.contentResolver.getType(uri), getFileName(context, uri))
        }
    }
    // The capture target survives an activity recreate (rotating mid-capture), or the photo is lost.
    var pendingUri by rememberSaveable { mutableStateOf<Uri?>(null) }
    var pendingPath by rememberSaveable { mutableStateOf<String?>(null) }
    // StartActivityForResult, not TakePicture: some cameras misreport the result code, so the file decides.
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result: ActivityResult ->
        // The floating overlay may show again now that the camera is gone.
        SessionActivityTracker.setCameraSuppressActive(false)
        val uri = pendingUri
        val file = pendingPath?.let(::File)
        pendingUri = null
        pendingPath = null
        when (DraftIntake.camera(uri != null, file != null, file?.exists() == true, file?.length() ?: 0L)) {
            DraftIntake.CameraOutcome.NOTHING_PENDING -> Unit
            DraftIntake.CameraOutcome.KEEP -> add(
                InputAttachment(fileName = getFileName(context, uri!!) ?: file!!.name, uri = uri, mimeType = "image/jpeg", kind = InputAttachment.Kind.IMAGE),
            )
            DraftIntake.CameraOutcome.DISCARD -> {
                AppLogger.warning("Camera", "capture failed: rc=${result.resultCode}, file=${file!!.name} len=${file.length()}")
                file.delete()
            }
        }
    }
    val launchCamera: () -> Unit = {
        val (uri, file) = createCameraOutputUri(context)
        pendingUri = uri
        pendingPath = file.absolutePath
        val capture = Intent(MediaStore.ACTION_IMAGE_CAPTURE).apply {
            putExtra(MediaStore.EXTRA_OUTPUT, uri)
            addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        // Keep the floating overlay off the viewfinder while the camera is in front.
        SessionActivityTracker.setCameraSuppressActive(true)
        runCatching { camera.launch(capture) }.onFailure {
            AppLogger.warning("Camera", "launch failed: ${it.message}")
            SessionActivityTracker.setCameraSuppressActive(false)
            pendingUri = null
            pendingPath = null
            file.delete()
        }
    }
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted -> if (granted) launchCamera() }
    return ChatPickers(media, files, cameraPermission, launchCamera)
}

/**
 * Android permissions an agent tool asks for (location…). The launcher's result map is unreliable
 * for permissions that were already granted, so the live state decides.
 */
@Composable
internal fun AgentPermissionRequests() {
    val context = LocalContext.current
    val asked = remember { mutableStateOf<List<String>>(emptyList()) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        OffloadPermissionManager.respondToAndroidPermission(ChatScreenGates.alreadyGranted(asked.value, context::granted))
    }
    val pending by OffloadPermissionManager.pendingAndroidPermission.collectAsState()
    LaunchedEffect(pending) {
        val request = pending ?: return@LaunchedEffect
        // Some OEM builds flash a no-op dialog otherwise.
        if (ChatScreenGates.alreadyGranted(request.permissions, context::granted)) {
            OffloadPermissionManager.respondToAndroidPermission(true)
            return@LaunchedEffect
        }
        asked.value = request.permissions
        launcher.launch(request.permissions.toTypedArray())
    }
}

/** RECORD_AUDIO the way the voice panel needs it: the dialog, a late-grant poll, then Settings. */
@Composable
internal fun rememberMicPermission(): suspend () -> Boolean {
    val context = LocalContext.current
    return remember(context) {
        {
            val permission = Manifest.permission.RECORD_AUDIO
            val check = { context.granted(permission) }
            MicPermissionFlow.ensure(object : MicPermissionSteps {
                override fun granted() = check()
                override suspend fun requestSystem(): Boolean? = when (OffloadPermissionManager.requestAndroidPermission(listOf(permission))) {
                    AndroidPermissionResult.GRANTED -> true
                    AndroidPermissionResult.DENIED -> false
                    AndroidPermissionResult.TIMEOUT -> null
                }
                override suspend fun pollGranted() = OffloadPermissionManager.pollForPermissionGrant(check)
                override suspend fun settingsGate(): Boolean = OffloadPermissionManager.requestSettingsGate(
                    OffloadPermissionManager.SettingsGateRequest(
                        id = permission,
                        title = context.getString(R.string.mic_permission_title),
                        message = context.getString(R.string.mic_permission_message),
                        settingsAction = Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        requiresPackageUri = true,
                        positiveLabel = context.getString(R.string.mic_permission_open_settings),
                        negativeLabel = context.getString(R.string.mic_permission_cancel),
                    ),
                    check = check,
                ) == AndroidPermissionResult.GRANTED
            })
        }
    }
}
