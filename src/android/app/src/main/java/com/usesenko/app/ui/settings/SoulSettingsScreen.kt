package com.usesenko.app.ui.settings

import android.graphics.BitmapFactory
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import android.content.Context
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.EmojiEmotions
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import com.usesenko.app.ui.components.SenkoMenu
import com.usesenko.app.R
import com.usesenko.app.agent.SoulBodyLimitCheck
import com.usesenko.app.agent.SoulFile
import com.usesenko.app.agent.SoulIcon
import com.usesenko.app.agent.SoulMDParser
import com.usesenko.app.agent.SoulMetadata
import com.usesenko.app.agent.SoulStore
import com.usesenko.app.ui.settings.kit.ChoiceRow
import com.usesenko.app.ui.settings.kit.DestructiveRow
import com.usesenko.app.ui.settings.kit.SettingsGroup
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import com.usesenko.app.ui.settings.kit.SettingsPage
import com.usesenko.app.ui.settings.kit.TextFieldRow
import com.usesenko.app.ui.settings.kit.noSettingsDivider
import com.usesenko.app.ui.theme.SenkoIconSize
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.theme.SenkoSpace
import androidx.compose.material.icons.outlined.Tune
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.components.SenkoMenuItem

/** Tone presets: localized chip label to the value written into SOUL.md. */
private val TONE_PRESETS = listOf(
    R.string.soul_tone_warm to "Warm and clear",
    R.string.soul_tone_direct to "Direct and brief",
    R.string.soul_tone_detailed to "Detailed and patient",
)

/** Reply-language options: SOUL.md `lang` value to its label. */
private val LANG_OPTIONS = listOf(
    "auto" to R.string.soul_lang_auto,
    "zh" to R.string.soul_lang_zh,
    "en" to R.string.soul_lang_en,
)

/** A single editable file; only a successful write advances its baseline. */
internal class SoulIdentityDraft(file: SoulFile) {
    var draft by mutableStateOf(file)
    private var baseline by mutableStateOf(normalized(file))
    val saveValue: SoulFile get() = normalized(draft)
    val isDirty: Boolean get() = saveValue != baseline

    /** Whether the stored identity has been read into this editor. */
    var loaded by mutableStateOf(false)
        private set

    fun load(file: SoulFile) {
        draft = file
        baseline = normalized(file)
        loaded = true
    }

    /** Whether [stored], the identity on disk now, differs from the one this editor loaded or last saved. */
    fun storedChangedSinceLoad(stored: SoulFile): Boolean = normalized(stored) != baseline

    /** Takes [stored] as the identity to edit, dropping the edits made so far. */
    fun adoptStored(stored: SoulFile) = load(stored)

    suspend fun save(write: suspend (SoulFile) -> Unit) {
        val snapshot = saveValue
        write(snapshot)
        baseline = snapshot
    }

    private fun normalized(file: SoulFile) = file.copy(
        metadata = file.metadata.copy(
            name = file.metadata.name.ifBlank { SoulMetadata.DEFAULT.name },
            emoji = file.metadata.emoji.ifBlank { SoulMetadata.DEFAULT.emoji },
            lang = file.metadata.lang.ifBlank { SoulMetadata.DEFAULT.lang },
        ),
    )
}

/** Keeps the identity editor across recreation; after the process has died the page reads the stored file again. */
internal class SoulIdentityHolder : ViewModel() {
    val editor = SoulIdentityDraft(SoulFile(SoulMetadata.DEFAULT, ""))
}

private enum class IdentityStatus { Loading, Ready, Saving, Saved }

/**
 * Editor for SOUL.md, the assistant's identity: icon, name, tone, reply
 * language and instructions. Save sits in the top bar and is enabled only when
 * something changed and the instructions are within the length limit. Leaving
 * with unsaved edits asks first. Mirrors iOS `SoulSettingsView`.
 */
@Composable
fun SoulSettingsScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val focusManager = LocalFocusManager.current
    // Held by a view model: a rotation keeps unsaved edits instead of reading the file over them, and nothing of
    // the identity (an icon of up to 64K characters, instructions of any length) goes into the saved state.
    val editor = viewModel<SoulIdentityHolder>().editor
    var status by remember { mutableStateOf(if (editor.loaded) IdentityStatus.Ready else IdentityStatus.Loading) }

    var showIconMenu by remember { mutableStateOf(false) }
    var showEmojiSheet by remember { mutableStateOf(false) }
    var showRestoreDialog by remember { mutableStateOf(false) }
    var showDiscardDialog by remember { mutableStateOf(false) }
    var saveError by remember { mutableStateOf<String?>(null) }
    // The identity found on disk at Save when it had changed since the load; its question is open while set.
    var newerStored by remember { mutableStateOf<SoulFile?>(null) }
    var overwriteConfirmed by remember { mutableStateOf(false) }
    var iconError by remember { mutableStateOf<String?>(null) }

    // Image import runs off the main thread: decode, crop, 96px PNG, data URI.
    val unreadableIconMessage = stringResource(R.string.soul_icon_error_unreadable)
    val oversizedIconMessage = stringResource(R.string.soul_icon_error_too_large)
    val imagePicker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            when (val result = withContext(Dispatchers.IO) { encodeIcon(context, uri) }) {
                is SoulIcon.EncodeResult.Success -> editor.draft = editor.draft.copy(
                    metadata = editor.draft.metadata.copy(icon = result.dataUri),
                )
                is SoulIcon.EncodeResult.Failure -> iconError = when (result.reason) {
                    SoulIcon.Rejection.TOO_LARGE -> oversizedIconMessage
                    SoulIcon.Rejection.UNREADABLE -> unreadableIconMessage
                }
            }
        }
    }

    // Read the stored identity once; a first visit writes the default file first. Until it is read the
    // fields cannot be typed in, so nothing typed is replaced by the load.
    LaunchedEffect(Unit) {
        if (editor.loaded) return@LaunchedEffect
        val stored = withContext(Dispatchers.IO) {
            SoulStore.ensureExists(context)
            SoulStore.load(context) ?: SoulMDParser.parse(SoulStore.DEFAULT_CONTENT)
        }
        editor.load(stored)
        status = IdentityStatus.Ready
    }

    val bodyLimitCheck = remember(editor.draft.body) { SoulStore.isOverLimit(editor.draft.body) }
    val isDirty = status != IdentityStatus.Loading && editor.isDirty
    val save: () -> Unit = {
        if (status != IdentityStatus.Loading && status != IdentityStatus.Saving &&
            editor.isDirty && !SoulStore.isOverLimit(editor.draft.body).isOverLimit
        ) {
            status = IdentityStatus.Saving
            focusManager.clearFocus()
            scope.launch {
                try {
                    // Read the stored identity again: if it changed since this page loaded it (the assistant can
                    // rewrite it meanwhile), ask instead of writing over that change.
                    val stored = withContext(Dispatchers.IO) { SoulStore.load(context) }
                    if (!overwriteConfirmed && stored != null && editor.storedChangedSinceLoad(stored)) {
                        newerStored = stored
                        return@launch
                    }
                    overwriteConfirmed = false
                    editor.save { snapshot -> withContext(Dispatchers.IO) { SoulStore.save(context, snapshot) } }
                    status = IdentityStatus.Saved
                    saveError = null
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (t: Throwable) {
                    saveError = t.message ?: context.getString(R.string.soul_save_error_generic)
                } finally {
                    if (status == IdentityStatus.Saving) status = IdentityStatus.Ready
                }
            }
        }
    }

    // One guard for the top-bar arrow and the system back gesture.
    val attemptBack: () -> Unit = {
        if (status != IdentityStatus.Saving) { if (isDirty) showDiscardDialog = true else onBack() }
    }
    BackHandler(enabled = isDirty || status == IdentityStatus.Saving) {
        if (status != IdentityStatus.Saving) showDiscardDialog = true
    }

    SettingsPage(
        title = stringResource(R.string.soul_settings_title),
        onBack = attemptBack,
        actions = {
            SenkoActionButton(stringResource(
                        when {
                            status == IdentityStatus.Saving -> R.string.soul_saving
                            status == IdentityStatus.Saved && !isDirty -> R.string.soul_saved
                            else -> R.string.soul_save
                        },
                    ), Icons.Outlined.Check, onClick = save, size = SenkoActionSize.Compact, enabled = isDirty && !bodyLimitCheck.isOverLimit && status != IdentityStatus.Saving)
        },
    ) {
        SettingsGroup {
            IdentityHeader(
                icon = editor.draft.metadata.icon,
                name = editor.draft.metadata.name,
                style = editor.draft.metadata.style,
                showIconMenu = showIconMenu,
                onOpenIconMenu = { if (editor.loaded) { focusManager.clearFocus(); showIconMenu = true } },
                onDismissIconMenu = { showIconMenu = false },
                onChooseEmoji = { showIconMenu = false; showEmojiSheet = true },
                onChooseImage = {
                    showIconMenu = false
                    imagePicker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                },
                onUseDefault = {
                    showIconMenu = false
                    editor.draft = editor.draft.copy(metadata = editor.draft.metadata.copy(icon = ""))
                },
            )
        }

        SettingsGroup(header = stringResource(R.string.soul_section_name_tone)) {
            TextFieldRow(
                value = editor.draft.metadata.name,
                onValueChange = { editor.draft = editor.draft.copy(metadata = editor.draft.metadata.copy(name = it)) },
                label = stringResource(R.string.soul_field_name),
                enabled = editor.loaded,
            )
            TonePresets(
                style = editor.draft.metadata.style,
                onSelect = { if (editor.loaded) editor.draft = editor.draft.copy(metadata = editor.draft.metadata.copy(style = it)) },
                modifier = Modifier.noSettingsDivider(),
            )
            TextFieldRow(
                value = editor.draft.metadata.style,
                onValueChange = { editor.draft = editor.draft.copy(metadata = editor.draft.metadata.copy(style = it)) },
                label = stringResource(R.string.soul_field_tone),
                enabled = editor.loaded,
                singleLine = false,
                maxLines = 3,
                modifier = Modifier.noSettingsDivider(),
            )
        }

        SettingsGroup(
            header = stringResource(R.string.soul_field_lang),
            modifier = Modifier.selectableGroup(),
        ) {
            if (LANG_OPTIONS.none { it.first == editor.draft.metadata.lang }) {
                ChoiceRow(userContent = true, title = editor.draft.metadata.lang, selected = true, onSelect = {})
            }
            LANG_OPTIONS.forEach { (key, label) ->
                ChoiceRow(
                    title = stringResource(label),
                    selected = key == editor.draft.metadata.lang,
                    onSelect = { if (editor.loaded) editor.draft = editor.draft.copy(metadata = editor.draft.metadata.copy(lang = key)) },
                )
            }
        }

        SettingsGroup(header = stringResource(R.string.soul_section_instructions)) {
            TextFieldRow(
                value = editor.draft.body,
                onValueChange = { editor.draft = editor.draft.copy(body = it) },
                label = stringResource(R.string.soul_section_instructions),
                placeholder = stringResource(R.string.soul_body_placeholder),
                enabled = editor.loaded,
                singleLine = false,
                isError = bodyLimitCheck.isOverLimit,
                supportingText = bodyLimitText(bodyLimitCheck),
                modifier = Modifier.heightIn(min = 240.dp, max = 360.dp),
            )
        }

        SettingsGroup {
            DestructiveRow(
                title = stringResource(R.string.soul_restore_default),
                icon = Icons.Outlined.RestartAlt,
                enabled = status != IdentityStatus.Loading && status != IdentityStatus.Saving,
                onClick = { showRestoreDialog = true },
            )
        }
    }

    // Tapping outside keeps the edits, the conservative reading.
    if (showDiscardDialog) {
        SenkoDialog(
            title = stringResource(R.string.soul_discard_confirm_title),
            text = stringResource(R.string.soul_discard_confirm_body),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.soul_discard_cancel), Icons.Outlined.Close, onClick = { showDiscardDialog = false }),
                SenkoDialogAction(stringResource(R.string.soul_discard_confirm), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = { showDiscardDialog = false; onBack() }),
            ),
            onDismiss = { showDiscardDialog = false },
        )
    }

    // Restoring only fills the fields; Save writes them.
    if (showRestoreDialog) {
        SenkoDialog(
            title = stringResource(R.string.soul_restore_confirm_title),
            text = stringResource(R.string.soul_restore_confirm_body),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.soul_cancel), Icons.Outlined.Close, onClick = { showRestoreDialog = false }),
                SenkoDialogAction(stringResource(R.string.soul_restore_default), Icons.Outlined.Check, SenkoActionKind.Destructive, onClick = {
                    editor.draft = SoulMDParser.parse(SoulStore.DEFAULT_CONTENT)
                    showRestoreDialog = false
                }),
            ),
            onDismiss = { showRestoreDialog = false },
        )
    }

    newerStored?.let { stored ->
        SenkoDialog(
            title = stringResource(R.string.soul_conflict_title),
            text = stringResource(R.string.soul_conflict_message),
            actions = listOf(
                SenkoDialogAction(stringResource(R.string.soul_conflict_use_newer), Icons.Outlined.Refresh, onClick = {
                    newerStored = null
                    editor.adoptStored(stored)
                }),
                SenkoDialogAction(stringResource(R.string.soul_conflict_keep_mine), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = {
                    newerStored = null
                    overwriteConfirmed = true
                    save()
                }),
            ),
            onDismiss = { newerStored = null },
        )
    }

    saveError?.let { err ->
        SoulAlert(title = stringResource(R.string.soul_save_error_title), text = err, onDismiss = { saveError = null })
    }

    iconError?.let { err ->
        SoulAlert(title = stringResource(R.string.soul_icon_error_title), text = err, onDismiss = { iconError = null })
    }

    if (showEmojiSheet) {
        SoulEmojiPickerSheet(
            current = if (SoulIcon.isDataUri(editor.draft.metadata.icon)) "" else editor.draft.metadata.icon,
            onDismiss = { showEmojiSheet = false },
            onPick = { chosen ->
                editor.draft = editor.draft.copy(metadata = editor.draft.metadata.copy(icon = chosen))
                showEmojiSheet = false
            },
        )
    }
}

/** Decodes a picked image and encodes it as an icon data URI. Call off the main thread. */
private fun encodeIcon(context: Context, uri: android.net.Uri): SoulIcon.EncodeResult {
    val bmp = runCatching {
        context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) }
    }.getOrNull()
    return if (bmp == null) SoulIcon.EncodeResult.Failure(SoulIcon.Rejection.UNREADABLE) else SoulIcon.encode(bmp)
}

/** Preview card: tappable icon (opens the icon menu), name and tone. */
@Composable
private fun IdentityHeader(
    icon: String,
    name: String,
    style: String,
    showIconMenu: Boolean,
    onOpenIconMenu: () -> Unit,
    onDismissIconMenu: () -> Unit,
    onChooseEmoji: () -> Unit,
    onChooseImage: () -> Unit,
    onUseDefault: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = SettingsMetrics.RowVerticalPadding),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(modifier = Modifier.width(76.dp), contentAlignment = Alignment.Center) {
            val changeIconDescription = stringResource(R.string.soul_change_icon_cd)
            Column(
                modifier = Modifier
                    .clickable(onClick = onOpenIconMenu)
                    .semantics { contentDescription = changeIconDescription }
                    .padding(vertical = 8.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (icon.isBlank()) {
                    Icon(
                        painterResource(R.drawable.senko_mark),
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(SenkoIconSize.hero),
                    )
                } else {
                    SoulIconGlyph(icon = icon, sizeDp = 48.dp, emojiSp = SenkoType.display.fontSize)
                }
                Text(
                    stringResource(R.string.soul_edit_icon),
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
            SoulIconChoices(
                expanded = showIconMenu,
                hasIcon = icon.isNotEmpty(),
                onDismiss = onDismissIconMenu,
                onChooseEmoji = onChooseEmoji,
                onChooseImage = onChooseImage,
                onUseDefault = onUseDefault,
            )
        }
        Column(
            modifier = Modifier.weight(1f).padding(start = 12.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = name.ifBlank { "Senko" },
                style = MaterialTheme.typography.headlineSmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                color = MaterialTheme.colorScheme.onSurface,
            )
            Text(
                text = style.ifBlank { stringResource(R.string.soul_default_tagline) },
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/** One-tap tone presets; the chosen value fills the tone field. */
@Composable
private fun TonePresets(style: String, onSelect: (String) -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .padding(horizontal = SettingsMetrics.RowHorizontalPadding),
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s8),
    ) {
        TONE_PRESETS.forEach { (label, value) ->
            SenkoChip(
                label = stringResource(label),
                icon = if (style == value) Icons.Outlined.Check else Icons.Outlined.Tune,
                selected = style == value,
                onClick = { onSelect(value) },
            )
        }
    }
}

/** Native validation result under the instructions. */
@Composable
private fun bodyLimitText(check: SoulBodyLimitCheck): String = when (check) {
    is SoulBodyLimitCheck.Ok -> stringResource(R.string.soul_within_limit)
    is SoulBodyLimitCheck.OverLimitChinese -> stringResource(
        R.string.soul_over_limit_chinese, check.chars, check.cap, SoulStore.ENGLISH_WORD_LIMIT,
    )
    is SoulBodyLimitCheck.OverLimitEnglish -> stringResource(
        R.string.soul_over_limit_english, check.words, check.cap, SoulStore.CHINESE_CHAR_LIMIT,
    )
}

/** An error explained after the fact, with a single OK. */
@Composable
private fun SoulAlert(title: String, text: String, onDismiss: () -> Unit) {
    SenkoDialog(
        title = title,
        text = text,
        actions = listOf(SenkoDialogAction(stringResource(R.string.soul_ok), Icons.Outlined.Check, SenkoActionKind.Primary, onClick = onDismiss)),
        onDismiss = onDismiss,
    )
}

/**
 * The identity icon as drawn everywhere: a decoded bitmap, an emoji, or the
 * default emoji. The decode is remembered per icon string because chat headers
 * recompose on every stream tick.
 */
@Composable
internal fun SoulIconGlyph(icon: String, sizeDp: Dp, emojiSp: TextUnit) {
    val picture = remember(icon) { SoulIcon.decode(icon) }
    if (picture != null) {
        Image(
            bitmap = picture.asImageBitmap(),
            contentDescription = null,
            modifier = Modifier
                .size(sizeDp)
                .clip(RoundedCornerShape(sizeDp * SoulIcon.CORNER_RADIUS_FRACTION)),
        )
    } else if (icon.isEmpty()) {
        SoulDefaultMark(sizeDp * 0.7f)
    } else {
        Text(icon, fontSize = emojiSp)
    }
}

/** No icon chosen: the ember Senko mark, never sparkles (docs/design/senko-interface.md). */
@Composable
private fun SoulDefaultMark(size: Dp) {
    Icon(painterResource(R.drawable.senko_mark), null, Modifier.size(size).testTag(SOUL_DEFAULT_MARK_TAG), tint = MaterialTheme.colorScheme.primary)
}

internal const val SOUL_DEFAULT_MARK_TAG = "soul.icon.default"

/** Identity icon choices, anchored to the header icon. */
@Composable
private fun SoulIconChoices(
    expanded: Boolean,
    hasIcon: Boolean,
    onDismiss: () -> Unit,
    onChooseEmoji: () -> Unit,
    onChooseImage: () -> Unit,
    onUseDefault: () -> Unit,
) {
    SenkoMenu(expanded = expanded, onDismissRequest = onDismiss) {
        SenkoMenuItem(
            stringResource(R.string.soul_icon_choose_emoji),
            onClick = onChooseEmoji,
            icon = Icons.Outlined.EmojiEmotions,
        )
        SenkoMenuItem(
            stringResource(R.string.soul_icon_choose_image),
            onClick = onChooseImage,
            icon = Icons.Outlined.Image,
            // Stated up front so the square crop isn't a surprise.
            detail = stringResource(R.string.soul_icon_image_hint),
        )
        if (hasIcon) {
            SenkoMenuItem(
                stringResource(R.string.soul_icon_use_default),
                onClick = onUseDefault,
                icon = Icons.Outlined.RestartAlt,
            )
        }
    }
}

/**
 * Suggested emoji, a live preview, and a free-form field normalised per
 * keystroke (a second emoji replaces the first; other input is dropped).
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
private fun SoulEmojiPickerSheet(
    current: String,
    onDismiss: () -> Unit,
    onPick: (String) -> Unit,
) {
    var choice by remember { mutableStateOf(current) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(start = 20.dp, end = 20.dp, bottom = 28.dp),
        ) {
            Text(
                stringResource(R.string.soul_icon_emoji_title),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.onSurface,
            )
            Spacer(Modifier.height(16.dp))

            Box(
                modifier = Modifier
                    .align(Alignment.CenterHorizontally)
                    .size(56.dp)
                    .background(MaterialTheme.colorScheme.surfaceVariant, CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                if (choice.isEmpty()) SoulDefaultMark(30.dp) else Text(choice, fontSize = SenkoType.display.fontSize)
            }
            Spacer(Modifier.height(20.dp))

            FlowRow(
                modifier = Modifier.fillMaxWidth().selectableGroup(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SoulIcon.SUGGESTED_EMOJI.forEach { emoji ->
                    val chosen = emoji == choice
                    Box(
                        modifier = Modifier
                            .size(48.dp)
                            .clip(CircleShape)
                            .background(
                                if (chosen) MaterialTheme.colorScheme.primaryContainer
                                else MaterialTheme.colorScheme.surfaceVariant,
                            )
                            .selectable(selected = chosen, role = Role.RadioButton, onClick = { choice = emoji }),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(emoji, fontSize = SenkoType.title.fontSize)
                    }
                }
            }
            Spacer(Modifier.height(12.dp))

            SenkoField(
                label = stringResource(R.string.soul_icon_emoji_field),
                value = choice,
                onValueChange = { choice = SoulIcon.normalizeEmojiInput(it) },
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(20.dp))

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                SenkoActionButton(stringResource(R.string.soul_cancel), Icons.Outlined.Close, onClick = onDismiss, kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.weight(1f))
                SenkoActionButton(stringResource(R.string.soul_icon_set), Icons.Outlined.Check, onClick = { onPick(choice) }, enabled = choice.isNotEmpty(), fillWidth = true, modifier = Modifier.weight(1f))
            }
        }
    }
}
