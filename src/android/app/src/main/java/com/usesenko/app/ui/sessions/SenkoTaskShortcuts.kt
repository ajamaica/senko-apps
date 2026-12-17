package com.usesenko.app.ui.sessions

import com.usesenko.app.ui.components.SenkoIconTone
import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.clickable
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.vectorResource
import androidx.compose.ui.unit.dp
import androidx.annotation.StringRes
import com.usesenko.app.R
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoChip
import com.usesenko.app.ui.components.SenkoCircleButton
import com.usesenko.app.ui.components.SenkoCircleTone
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoSpace

/** The tasks pinned on Senko Home, in order; the widget and launcher shortcuts show the same list. */
internal fun pinnedHomeTasks(context: android.content.Context): List<HomeTask> =
    context.getSharedPreferences("home_tasks", 0).getString("pins_v1", "event,contacts").orEmpty()
        .split(',').distinct().mapNotNull { id -> homeTasks.firstOrNull { it.id == id } }

internal data class HomeTask(val id: String, val category: String, @StringRes val title: Int, val icon: ImageVector, val prompt: String, @StringRes val hint: Int)
internal val homeTasks = listOf(
    HomeTask("flappy", "Games", R.string.tasks_build_a_flappy_style_game, Icons.Outlined.SportsEsports, "Build a playable Flappy Bird-style HTML game with original visuals, tap and keyboard controls, score, and restart. Save it in this chat workspace and open it in Senko's browser.", R.string.tasks_play_in_senko_s_browser),
    HomeTask("chess", "Games", R.string.tasks_build_chess, Icons.Outlined.SportsEsports, "Build a playable local two-player chess game in HTML with legal moves, turn indicators, check and checkmate detection, promotion, and restart. Save it in this chat workspace and open it in Senko's browser.", R.string.tasks_play_in_senko_s_browser),
    HomeTask("event", "Calendar", R.string.tasks_add_an_event, Icons.Outlined.CalendarMonth, "Add an event to my calendar. Ask me for the title, date, time, and time zone before creating it.", R.string.tasks_calendar_access),
    HomeTask("agenda", "Calendar", R.string.tasks_check_my_schedule, Icons.Outlined.CalendarMonth, "Show my upcoming calendar events for today.", R.string.tasks_calendar_access),
    HomeTask("reminder", "Reminders", R.string.tasks_set_a_reminder, Icons.Outlined.NotificationsNone, "Schedule a reminder notification. Ask me what to remember and when.", R.string.tasks_notification_access),
    HomeTask("location", "Places", R.string.tasks_find_my_location, Icons.Outlined.LocationOn, "Find my current location and explain where I am.", R.string.tasks_location_access),
    HomeTask("weather", "Places", R.string.tasks_check_the_weather, Icons.Outlined.Cloud, "Check the weather at my location.", R.string.tasks_location_access_or_a_city),
    HomeTask("research", "Research", R.string.tasks_research_a_topic, Icons.Outlined.Search, "Help me research a topic on the web. Ask what I want to learn, then include source links.", R.string.tasks_internet_required),
    HomeTask("web", "Research", R.string.tasks_summarize_a_link, Icons.Outlined.Language, "Ask me for a web link, then summarize the page and include its source.", R.string.tasks_internet_required),
    HomeTask("files", "Files", R.string.tasks_organize_files, Icons.Outlined.Folder, "Help organize files I share with you. Ask me to attach them, propose names and folders, and confirm before changing anything.", R.string.tasks_attach_files_in_chat),
    HomeTask("document", "Files", R.string.tasks_summarize_a_document, Icons.Outlined.Description, "Ask me to attach a document, then summarize it and highlight important dates and actions.", R.string.tasks_attach_a_document_in_chat),
    HomeTask("compare", "Files", R.string.tasks_compare_two_files, Icons.Outlined.FileCopy, "Ask me to attach two text files, then explain the differences.", R.string.tasks_attach_two_files_in_chat),
    HomeTask("csv", "Files", R.string.tasks_check_a_spreadsheet, Icons.Outlined.TableChart, "Ask me to attach a CSV, then check for missing values and duplicate rows. Do not modify the original.", R.string.tasks_attach_a_csv_in_chat),
    HomeTask("rewrite", "Text", R.string.tasks_rewrite_a_message, Icons.Outlined.Edit, "Ask me for a message and the tone I want, then prepare a revised draft.", R.string.tasks_paste_text_in_chat),
    HomeTask("translate", "Text", R.string.tasks_translate_text, Icons.Outlined.Translate, "Ask me for the text and target language, then translate it.", R.string.tasks_paste_text_in_chat),
    HomeTask("clipboard", "Clipboard", R.string.tasks_summarize_copied_text, Icons.Outlined.ContentPaste, "Read the text on my clipboard and summarize it.", R.string.tasks_clipboard_access),
    HomeTask("alarm", "Alarms", R.string.tasks_set_an_alarm, Icons.Outlined.Alarm, "Help me set an alarm. Ask me for the time and days first.", R.string.tasks_alarm_access),
    HomeTask("device", "Device", R.string.tasks_check_my_device, Icons.Outlined.PhoneAndroid, "Check available device information, including battery and storage if supported.", R.string.tasks_device_tools),
    HomeTask("json", "Developer tools", R.string.tasks_validate_json, Icons.Outlined.Code, "Ask me to share JSON, validate it, and explain any errors.", R.string.tasks_paste_text_or_attach_a_file),
    HomeTask("workflow", "Automations", R.string.tasks_create_a_workflow, Icons.Outlined.AccountTree, "Help me create a repeatable workflow using the tools available on this device. Ask me for the steps and explain what can be automated before making changes.", R.string.tasks_available_device_tools),
    HomeTask("contacts", "Contacts", R.string.tasks_find_a_contact, Icons.Outlined.PersonOutline, "Find someone in my phone contacts. Ask me who to look for.", R.string.tasks_contacts_access),
 )

@StringRes
private fun categoryLabel(category: String): Int = when (category) {
    "Games" -> R.string.tasks_games
    "Calendar" -> R.string.perm_tool_calendar
    "Reminders" -> R.string.home_reminders
    "Places" -> R.string.tasks_places
    "Research" -> R.string.tasks_research
    "Files" -> R.string.memory_section_files
    "Text" -> R.string.quicktest_kind_text
    "Clipboard" -> R.string.perm_tool_clipboard
    "Alarms" -> R.string.tasks_alarms
    "Device" -> R.string.tasks_device
    "Developer tools" -> R.string.tasks_developer_tools
    "Automations" -> R.string.tasks_automations
    "Contacts" -> R.string.perm_tool_contacts
    else -> error("Unknown task category: $category")
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
internal fun SenkoTaskShortcuts(ready: Boolean, start: (String) -> Unit, onUse: (HomeTask) -> Unit = {}) {
    val context = LocalContext.current
    val prefs = remember { context.getSharedPreferences("home_tasks", 0) }
    var saved by remember { mutableStateOf(prefs.getString("pins_v1", "event,contacts") ?: "event,contacts") }
    val pinned = saved.split(",").distinct().mapNotNull { id -> homeTasks.find { it.id == id } }.take(4)
    fun save(tasks: List<HomeTask>) {
        saved = tasks.distinctBy { it.id }.take(4).joinToString(",") { it.id }
        prefs.edit().putString("pins_v1", saved).apply()
        com.usesenko.app.widget.SenkoWidgetProvider.refresh(context)
        com.usesenko.app.system.AppShortcuts.refresh()
    }
    var exploring by rememberSaveable { mutableStateOf(false) }
    var search by rememberSaveable { mutableStateOf("") }
    var replacing by remember { mutableStateOf<HomeTask?>(null) }
    var editing by remember { mutableStateOf<HomeTask?>(null) }
    val shortcut: @Composable (HomeTask, Modifier) -> Unit = { task, modifier ->
        SenkoChip(context.getString(task.title), taskIcon(task), selected = null,
            onClick = { if (ready) { onUse(task); start(task.prompt) } },
            modifier = modifier.widthIn(max = 240.dp), compactIcon = true,
            onLongClick = { editing = task },
            onLongClickLabel = context.getString(R.string.tasks_edit_1_s_shortcut, context.getString(task.title)))
    }
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
        verticalArrangement = Arrangement.spacedBy(SenkoSpace.s6),
        itemVerticalAlignment = Alignment.CenterVertically,
    ) {
        pinned.dropLast(1).forEach { shortcut(it, Modifier) }
        // Wrap the last shortcut and Explore together so the + never occupies a row on its own.
        Row(horizontalArrangement = Arrangement.spacedBy(SenkoSpace.s6), verticalAlignment = Alignment.CenterVertically) {
            pinned.lastOrNull()?.let { shortcut(it, Modifier.weight(1f, fill = false)) }
            SenkoCircleButton(ImageVector.vectorResource(R.drawable.home_plus), context.getString(R.string.tasks_explore_tasks),
                onClick = { exploring = true }, tone = SenkoCircleTone.Ember)
        }
    }
    if (exploring) {
        ModalBottomSheet(onDismissRequest = { exploring = false }, containerColor = MaterialTheme.colorScheme.background, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
            Column(Modifier.fillMaxWidth().imePadding().padding(horizontal = 24.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(context.getString(R.string.tasks_explore_tasks), Modifier.weight(1f), style = MaterialTheme.typography.titleLarge)
                    com.usesenko.app.ui.components.SenkoCloseButton(onClick = { exploring = false },
                        description = context.getString(R.string.done))
                }
                SenkoSearchField(search, { search = it }, context.getString(R.string.tasks_search_tasks),
                    Modifier.padding(vertical = SenkoSpace.s16),
                    trailing = if (search.isEmpty()) null else ({
                        com.usesenko.app.ui.components.SenkoIconButton(Icons.Outlined.Close, context.getString(R.string.history_clear_search), { search = "" })
                    }))
                Row(Modifier.padding(bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Outlined.PushPin, null, Modifier.size(SenkoIconSize.inline), tint = MaterialTheme.colorScheme.primary)
                    Text(context.getString(R.string.tasks_home_1_d_of_4, pinned.size), Modifier.padding(start = 8.dp),
                        style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary)
                }
                val matching = homeTasks.filter { search.isBlank() || "${context.getString(it.title)} ${context.getString(categoryLabel(it.category))} ${context.getString(it.hint)}".contains(search.trim(), ignoreCase = true) }
                LazyColumn(Modifier.weight(1f, fill = false), contentPadding = PaddingValues(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    if (matching.isEmpty()) item { Text(context.getString(R.string.tasks_no_matching_tasks_try_another_search), Modifier.padding(vertical = 24.dp)) }
                    matching.groupBy { it.category }.forEach { (category, tasks) ->
                        item(key = "category-$category") {
                            Text(context.getString(categoryLabel(category)), Modifier.padding(top = 16.dp, bottom = 4.dp), style = MaterialTheme.typography.labelLarge,
                                color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        items(tasks, key = { it.id }) { task ->
                            val isPinned = pinned.any { it.id == task.id }
                            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                Row(Modifier.weight(1f).clickable(enabled = ready, onClickLabel = context.getString(R.string.tasks_use_now)) {
                                    exploring = false; onUse(task); start(task.prompt)
                                }.padding(vertical = 16.dp).padding(end = 12.dp).heightIn(min = 48.dp),
                                    verticalAlignment = Alignment.CenterVertically) {
                                    Icon(task.icon, null, Modifier.size(SenkoIconSize.large), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                    Column(Modifier.padding(start = 16.dp)) {
                                        Text(context.getString(task.title), style = MaterialTheme.typography.bodyLarge,
                                            fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onBackground)
                                        Text(context.getString(task.hint), Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodyMedium,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                                SenkoIconButton(Icons.Outlined.PushPin,
                                    context.getString(if (isPinned) R.string.tasks_remove_1_s_from_home else R.string.tasks_add_1_s_to_home, context.getString(task.title)),
                                    onClick = {
                                        if (isPinned) save(pinned.filter { it.id != task.id })
                                        else if (pinned.size < 4) save(pinned + task)
                                        else replacing = task
                                    }, selected = isPinned, selectedIcon = Icons.Filled.PushPin, toggle = true,
                                    tone = if (isPinned) SenkoIconTone.Ember else SenkoIconTone.Muted)
                            }
                            if (task != tasks.last()) HorizontalDivider(Modifier.padding(start = 40.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))

                        }
                    }
                }
            }
        }
    }
    replacing?.let { task ->
        SenkoDialog(
            title = context.getString(R.string.tasks_replace_a_home_shortcut),
            text = context.getString(R.string.tasks_home_has_four_shortcuts_choose_one_to_replace),
            actions = listOf(SenkoDialogAction(context.getString(R.string.logs_config_dialog_cancel), Icons.Outlined.Close) { replacing = null }),
            onDismiss = { replacing = null },
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                pinned.forEach { old ->
                    SenkoActionButton(context.getString(old.title), taskIcon(old), {
                        save(pinned.map { if (it.id == old.id) task else it }); replacing = null
                    }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
                }
            }
        }
    }
    editing?.let { task ->
        ModalBottomSheet(onDismissRequest = { editing = null }) {
            Column(Modifier.fillMaxWidth().padding(horizontal = SenkoSpace.s24, vertical = SenkoSpace.s16),
                verticalArrangement = Arrangement.spacedBy(SenkoSpace.s8)) {
                Text(context.getString(task.title), Modifier.padding(bottom = SenkoSpace.s8), style = MaterialTheme.typography.titleLarge)
                SenkoActionButton(context.getString(R.string.tasks_move_to_first), Icons.Outlined.VerticalAlignTop,
                    { save(listOf(task) + pinned.filter { it.id != task.id }); editing = null },
                    kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.fillMaxWidth())
                SenkoActionButton(context.getString(R.string.tasks_remove_from_home), Icons.Outlined.RemoveCircleOutline,
                    { save(pinned.filter { it.id != task.id }); editing = null },
                    kind = SenkoActionKind.Secondary, fillWidth = true, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

/** The task's glyph; the two default shortcuts use Home's own drawn calendar and contact glyphs. */
@Composable
private fun taskIcon(task: HomeTask): ImageVector = when (task.id) {
    "event" -> ImageVector.vectorResource(R.drawable.home_calendar)
    "contacts" -> ImageVector.vectorResource(R.drawable.home_contact)
    else -> task.icon
}
