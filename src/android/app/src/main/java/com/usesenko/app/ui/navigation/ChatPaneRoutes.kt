package com.usesenko.app.ui.navigation

import com.usesenko.app.ui.components.SenkoIconButton
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Menu
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.key
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.navigation.NavHostController
import com.usesenko.app.R
import com.usesenko.app.data.model.ProviderCredential
import com.usesenko.app.data.model.ProviderInstance
import com.usesenko.app.data.model.ProviderType
import com.usesenko.app.data.repository.*
import com.usesenko.app.ui.chat.ChatScreen
import com.usesenko.app.ui.peoplechat.PeopleChatPane
import com.usesenko.app.ui.peoplechat.PeopleChatPaneScreen
import com.usesenko.app.ui.sandbox.FileItem
import com.usesenko.app.ui.sessions.SessionListScreen
import com.usesenko.app.ui.voice.SenkoVoiceScreen
import com.usesenko.app.ui.voice.VoiceSession

internal class ChatOuterActions(private val navigate: (String) -> Unit, private val providers: () -> List<ProviderInstance>) {
    fun settings() = navigate(Routes.SETTINGS)
    fun addProvider() = navigate(Routes.ADD_PROVIDER)
    fun selectModels() = navigate(Routes.ONBOARDING_MODELS)
    fun rootfs() = navigate(Routes.ROOTFS_MANAGEMENT)
    fun scheduled() = navigate(Routes.SCHEDULED_TASKS)
    fun publishedApps() = navigate(Routes.PUBLISHED_APPS)
    fun groups() = navigate(Routes.MODEL_GROUPS)
    fun files(session: String? = null) = navigate(Routes.chatFiles(session))
    fun terminal(session: String? = null, command: String? = null) = navigate(Routes.terminal(initCommand = command, sessionId = session))
    fun connectOpenAI() {
        val existing = providers().firstOrNull { it.providerType == ProviderType.openAI && it.credentialType == ProviderCredential.oauth }
        navigate(existing?.let { Routes.providerDetail(it.id) } ?: Routes.CONNECT_OPENAI)
    }
    fun preview(item: FileItem) {
        FilePreviewHolder.currentItem = item
        navigate(Routes.FILE_PREVIEW)
    }
}

@Composable
fun ChatSplitScaffoldRoute(
    initialSessionId: String?, navController: NavHostController,
    chatRepository: ChatRepository, providerRepository: ProviderRepository,
    memoryRepository: MemoryRepository?, skillRepository: SkillRepository?, mcpRepository: MCPRepository?,
) {
    val actions = remember(navController, providerRepository) {
        ChatOuterActions({ navController.safeNavigate(it) }, { providerRepository.instances })
    }
    val twoPanes = chatUsesTwoPanes()
    // The sidebar and Home can both be mounted. Voice has a single session and dialog.
    if (VoiceSession.open) SenkoVoiceScreen { VoiceSession.close() }
    ChatSplitScaffold(initialSessionId,
        listPane = { selected, draft, select, toggle ->
            SessionListScreen(chatRepository, providerRepository, onSessionClick = select, onNewChat = select,
                onSettingsClick = actions::settings, onAddProviderClick = actions::addProvider,
                onOpenAIConnection = actions::connectOpenAI, onSelectModelsClick = actions::selectModels,
                onTerminalClick = { actions.terminal() }, onFilesClick = { actions.files() },
                onRootfsClick = actions::rootfs, onScheduledTasksClick = actions::scheduled,
                onPublishedAppsClick = actions::publishedApps,
                sidebar = twoPanes, onHome = { select(HOME_PANE_ID) }, onToggleSidebar = toggle,
                selectedSessionId = selected?.takeUnless { it == HOME_PANE_ID || PeopleChatPane.chatId(it) != null }, draftPlaceholderId = draft)
        },
        detailPane = { id, back, newChat, move, toggle, collapsed ->
            if (id == HOME_PANE_ID) {
                Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))) {
                    if (toggle != null && collapsed) SenkoIconButton(Icons.Default.Menu, stringResource(R.string.navigation_toggle_sidebar), toggle, selected = null)
                    SessionListScreen(chatRepository, providerRepository, onSessionClick = move, onNewChat = move,
                        onSettingsClick = actions::settings, onOpenAIConnection = actions::connectOpenAI,
                        onTerminalClick = { actions.terminal() }, onFilesClick = { actions.files() },
                        onPublishedAppsClick = actions::publishedApps, showsHistoryDrawer = !twoPanes)
                }
            } else if (PeopleChatPane.chatId(id) != null) {
                val chat = PeopleChatPane.chatId(id).orEmpty()
                key(chat) { PeopleChatPaneScreen(chat, back, twoPanes, toggle, collapsed) }
            } else {
                // The pane stays while its chat changes: a fresh composition keeps one chat's dialogs,
                // scroll flags and last collected messages from applying to the next.
                key(id) {
                    DisposableEffect(id) {
                        val shown = ShownChat.show(id)
                        onDispose { ShownChat.hide(shown) }
                    }
                    ChatScreen(sessionId = id, chatRepository = chatRepository, providerRepository = providerRepository,
                        memoryRepository = memoryRepository, skillRepository = skillRepository, mcpRepository = mcpRepository,
                        onBack = back, isTwoPane = twoPanes, onToggleSidebar = toggle, sidebarCollapsed = collapsed,
                        onNewChat = newChat, onMoveToSession = move,
                        onOpenTerminal = { actions.terminal(id) }, onOpenTerminalWithCommand = { actions.terminal(id, it) },
                        onBrowseChatFiles = { actions.files(id) }, onPreviewAttachment = actions::preview, onModelGroupsClick = actions::groups)
                }
            }
        })
}
