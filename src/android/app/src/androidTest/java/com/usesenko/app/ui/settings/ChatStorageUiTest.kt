package com.usesenko.app.ui.settings

import android.content.ContextWrapper
import android.os.SystemClock
import android.text.format.Formatter
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.navigation.NavBackStackEntry
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.room.Room
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.usesenko.app.R
import com.usesenko.app.data.db.AppDatabase
import com.usesenko.app.data.db.ChatDao
import com.usesenko.app.data.db.ChatSessionEntity
import com.usesenko.app.ui.navigation.Routes
import com.usesenko.app.ui.theme.SenkoTheme
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** All files and records belong to this fixture; the installed app's data is never modified. */
@RunWith(AndroidJUnit4::class)
class ChatStorageUiTest {
    @get:Rule val compose = createAndroidComposeRule<ComponentActivity>()
    private lateinit var root: File
    private lateinit var database: AppDatabase
    private lateinit var context: ContextWrapper
    private lateinit var dao: ChatDao
    private val visits = AtomicInteger()
    private val denyMeasurement = AtomicBoolean()
    private val events = CopyOnWriteArrayList<String>()
    private lateinit var navigation: NavHostController
    private var browsePath: String? = null

    @Before fun prepare() {
        root = Files.createTempDirectory("storage-ui").toFile()
        context = object : ContextWrapper(compose.activity) {
            override fun getFilesDir() = root
            override fun getDatabasePath(name: String) = File(root, "database/$name")
        }
        database = Room.inMemoryDatabaseBuilder(compose.activity, AppDatabase::class.java).build()
        dao = database.chatDao()
        runBlocking {
            dao.insertSession(ChatSessionEntity("A", "Fixture Alpha", "fixture", 1, 1))
            dao.insertSession(ChatSessionEntity("B", "Fixture Beta", "fixture", 2, 2))
        }
        put("senko-sessions/A/file", 100)
        put("senko-sessions/B/file", 70)
    }

    @After fun clean() {
        // Restore fixture permissions before removing only its temporary root.
        File(root, "senko-sessions/A").setWritable(true, true)
        database.close()
        root.deleteRecursively()
    }

    private fun put(path: String, count: Int) = File(root, path).apply {
        parentFile.mkdirs()
        writeBytes(ByteArray(count) { 3 })
    }
    private fun text(id: Int) = context.getString(id)
    private fun row(id: Int) = compose.onNodeWithText(text(id))
    private fun click(id: Int) = row(id).performScrollTo().performClick()
    private fun size(count: Long) = Formatter.formatFileSize(context, count)

    private fun record(message: String) {
        val event = "${SystemClock.uptimeMillis()} $message"
        events += event
        Log.i("StorageUiTrace", event)
    }

    private fun withTrace(block: () -> Unit) {
        try { block() }
        catch (failure: Throwable) {
            throw AssertionError("Storage visits=${visits.get()}\n${events.joinToString("\n")}", failure)
        }
    }

    @Composable
    private fun TraceEntry(entry: NavBackStackEntry) {
        DisposableEffect(entry) {
            val route = entry.destination.route
            record("compose $route entry=${entry.id} state=${entry.lifecycle.currentState}")
            val observer = LifecycleEventObserver { _, event ->
                record("lifecycle $route entry=${entry.id} $event state=${entry.lifecycle.currentState}")
            }
            entry.lifecycle.addObserver(observer)
            onDispose {
                record("dispose $route entry=${entry.id} state=${entry.lifecycle.currentState}")
                entry.lifecycle.removeObserver(observer)
            }
        }
    }

    private fun settleBackToStorage() {
        compose.onNodeWithContentDescription("Back").performClick()
        compose.waitForIdle()
        compose.runOnIdle {
            val entry = navigation.currentBackStackEntry
            record("Back settled route=${entry?.destination?.route} state=${entry?.lifecycle?.currentState} visits=${visits.get()}")
            assertEquals(Routes.STORAGE, entry?.destination?.route)
            assertEquals(Lifecycle.State.RESUMED, entry?.lifecycle?.currentState)
        }
    }

    private fun chatText(id: String, value: String) =
        hasText(value) and hasAnyAncestor(hasTestTag("storage.chat.$id"))

    private fun assertChat(id: String, title: String, bytes: Long) {
        compose.onNodeWithTag("storage.chat.$id", useUnmergedTree = true).performScrollTo().assertIsDisplayed()
        compose.onNode(chatText(id, title), useUnmergedTree = true).assertIsDisplayed()
        compose.onNode(chatText(id, size(bytes)), useUnmergedTree = true).assertIsDisplayed()
    }

    private fun show(firstLoad: CompletableDeferred<Unit>? = null, detailLoad: CompletableDeferred<Unit>? = null) {
        val observed = object : ChatDao by dao {
            override suspend fun listSessions(): List<ChatSessionEntity> {
                val visit = visits.incrementAndGet()
                record("load $visit started")
                try {
                    firstLoad?.await()
                    if (denyMeasurement.get()) throw SecurityException("Fixture measurement denied")
                    return dao.listSessions().also { record("load $visit returned ${it.map { row -> row.id }}") }
                } catch (failure: Exception) {
                    record("load $visit failed ${failure.javaClass.simpleName}")
                    throw failure
                }
            }
            override suspend fun getSession(id: String): ChatSessionEntity? {
                detailLoad?.await()
                return dao.getSession(id)
            }
        }
        compose.setContent {
            CompositionLocalProvider(LocalContext provides context) {
                SenkoTheme {
                    val nav = rememberNavController()
                    DisposableEffect(nav) {
                        navigation = nav
                        val listener = androidx.navigation.NavController.OnDestinationChangedListener { _, destination, _ ->
                            record("destination ${destination.route}")
                        }
                        nav.addOnDestinationChangedListener(listener)
                        onDispose { nav.removeOnDestinationChangedListener(listener) }
                    }
                    NavHost(nav, startDestination = Routes.STORAGE) {
                        composable(Routes.STORAGE) { entry ->
                            TraceEntry(entry)
                            StorageManagementScreen(observed, {}, {}, { nav.navigate(Routes.sessionStorageDetail(it)) })
                        }
                        composable(Routes.SESSION_STORAGE_DETAIL) { entry ->
                            TraceEntry(entry)
                            SessionStorageDetailScreen(entry.arguments!!.getString("sessionId")!!,
                                observed, { nav.popBackStack() }, { browsePath = it })
                        }
                    }
                }
            }
        }
    }

    @Test fun loadingNeverFlashesEmptyAndBackResumesMeasurement() = withTrace {
        val initial = CompletableDeferred<Unit>()
        val detail = CompletableDeferred<Unit>()
        show(initial, detail)
        compose.waitUntil { visits.get() == 1 }
        row(R.string.storage_no_sessions).assertDoesNotExist()
        compose.onNodeWithText(size(0)).assertDoesNotExist()
        initial.complete(Unit)
        compose.waitUntil { compose.onAllNodesWithText("Fixture Alpha").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Fixture Alpha").performScrollTo().performClick()
        row(R.string.storage_no_senko_files).assertDoesNotExist()
        row(R.string.storage_no_media_files).assertDoesNotExist()
        detail.complete(Unit)
        compose.waitUntil { compose.onAllNodesWithText(text(R.string.storage_browse_files)).fetchSemanticsNodes().isNotEmpty() }
        click(R.string.storage_browse_files)
        assertEquals(File(root, "senko-sessions/A").absolutePath, browsePath)
        click(R.string.storage_clear_session_button)
        row(R.string.common_cancel).performClick()
        assertEquals(100L, File(root, "senko-sessions/A/file").length())
        click(R.string.storage_clear_session_button)
        compose.onNode(hasText(text(R.string.storage_clear_confirm_button)) and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil { !File(root, "senko-sessions/A").exists() }
        row(R.string.storage_no_senko_files).assertIsDisplayed()
        assertEquals("Overview must not reload while detail is active", 1, visits.get())
        settleBackToStorage()
        compose.waitUntil {
            compose.onAllNodes(chatText("A", size(0)), useUnmergedTree = true).fetchSemanticsNodes().isNotEmpty()
        }
        assertChat("A", "Fixture Alpha", 0)
        assertEquals("Exactly one load per resumed visit", 2, visits.get())
        runBlocking {
            assertNotNull(dao.getSession("A"))
            assertNotNull(dao.getSession("B"))
        }
        assertEquals(70L, File(root, "senko-sessions/B/file").length())
    }

    @Test fun deniedCleanupShowsRemainingBytesAndQualification() = withTrace {
        show()
        compose.waitUntil { compose.onAllNodesWithText("Fixture Alpha").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Fixture Alpha").performScrollTo().performClick()
        compose.waitUntil { compose.onAllNodesWithText(text(R.string.storage_browse_files)).fetchSemanticsNodes().isNotEmpty() }
        assertTrue(File(root, "senko-sessions/A").setWritable(false, false))
        click(R.string.storage_clear_session_button)
        compose.onNode(hasText(text(R.string.storage_clear_confirm_button)) and hasAnyAncestor(isDialog())).performClick()
        compose.waitUntil { compose.onAllNodesWithText(text(R.string.storage_incomplete)).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag("storage.cleanup.incomplete", useUnmergedTree = true).performScrollTo().assertIsDisplayed()
        compose.onNode(
            hasText(text(R.string.storage_incomplete)) and hasAnyAncestor(hasTestTag("storage.cleanup.incomplete")),
            useUnmergedTree = true,
        ).assertIsDisplayed()
        assertEquals(100L, File(root, "senko-sessions/A/file").length())
        compose.onAllNodesWithText(size(100)).onFirst().assertExists()
    }

    @Test fun deniedInitialMeasurementShowsQualificationInsteadOfEmptyOrZero() = withTrace {
        denyMeasurement.set(true)
        show()
        compose.waitUntil { compose.onAllNodesWithText(text(R.string.storage_incomplete)).fetchSemanticsNodes().isNotEmpty() }
        row(R.string.storage_no_sessions).assertDoesNotExist()
        compose.onNodeWithText(size(0)).assertDoesNotExist()
    }

    @Test fun deniedResumeRetainsPreviousLegitimateMeasurement() = withTrace {
        // The screen's own waits get five seconds, not the rule's one: the device run timed out drawing the first
        // list after its load had returned. What is measured is the load count, not the drawing time.
        show()
        compose.waitUntil(UI_WAIT_MS) { compose.onAllNodesWithText("Fixture Alpha").fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText("Fixture Alpha").performScrollTo().performClick()
        compose.waitUntil(UI_WAIT_MS) { compose.onAllNodesWithText(text(R.string.storage_browse_files)).fetchSemanticsNodes().isNotEmpty() }
        assertEquals("Overview must not reload while detail is active", 1, visits.get())
        denyMeasurement.set(true)
        settleBackToStorage()
        compose.waitUntil(UI_WAIT_MS) { compose.onAllNodesWithText(text(R.string.storage_incomplete)).fetchSemanticsNodes().isNotEmpty() }
        assertChat("A", "Fixture Alpha", 100)
        assertEquals("Exactly one load per resumed visit, including a denied load", 2, visits.get())
    }
}

private const val UI_WAIT_MS = 5_000L
