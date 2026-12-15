package com.usesenko.app.ui.sandbox

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.lang.reflect.Proxy

/**
 * Contract for the view-model hole of `docs/cleanroom/android/sandbox-screens-holes.md`
 * (hole 3: `FileBrowserViewModel.setShowHidden` and `FileBrowserViewModel.navigateTo`). Test names
 * carry the rule number of that entry.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SandboxScreensHolesTest {
    @get:Rule val tmp = TemporaryFolder()
    private lateinit var root: File

    @Before fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        root = tmp.newFolder("files")
        File(root, "docs/reports/2026").mkdirs()
        File(root, "docs/notes.txt").writeText("n")
        File(root, "docs/reports/q1.csv").writeText("a,b")
        File(root, "music").mkdirs()
        File(root, "readme.md").writeText("hello")
        File(root, ".profile").writeText("x")
        File(root, ".cache").mkdirs()
    }

    @After fun tearDown() = Dispatchers.resetMain()

    private fun browser(initial: File? = null, linux: String? = null, display: String? = null) =
        FileBrowserViewModel(root, initialPath = initial, rootLabel = "Files", linuxRootPath = linux, displayLinuxPrefix = display)
            .also { it.settle() }

    private fun FileBrowserViewModel.settle(): FileBrowserUiState {
        repeat(500) { if (!uiState.value.isLoading) return uiState.value; Thread.sleep(10) }
        error("the listing never finished")
    }

    private fun FileBrowserViewModel.item(name: String) = uiState.value.items.first { it.name == name }

    private fun folder(name: String, file: File = File(root, name), symlink: Boolean = false) =
        FileItem(file = file, name = name, isDirectory = true, isSymlink = symlink, size = 0)

    /** Preferences kept in memory. [log] records every call a view model makes, in order. */
    private class Store : ContextWrapper(null) {
        val log = mutableListOf<String>()
        val values = mutableMapOf<String, Boolean>()
        var onWrite: () -> Unit = {}

        private val editor: SharedPreferences.Editor = Proxy.newProxyInstance(
            SharedPreferences.Editor::class.java.classLoader, arrayOf(SharedPreferences.Editor::class.java),
        ) { self, method, arguments ->
            when (method.name) {
                "putBoolean" -> {
                    onWrite()
                    log += "put ${arguments[0]}=${arguments[1]}"
                    values[arguments[0] as String] = arguments[1] as Boolean
                    self
                }
                "apply" -> { log += "apply"; Unit }
                else -> error("unexpected editor call ${method.name}")
            }
        } as SharedPreferences.Editor

        private val preferences: SharedPreferences = Proxy.newProxyInstance(
            SharedPreferences::class.java.classLoader, arrayOf(SharedPreferences::class.java),
        ) { _, method, arguments ->
            when (method.name) {
                "getBoolean" -> { log += "get ${arguments[0]}"; values[arguments[0] as String] ?: arguments[1] }
                "edit" -> editor
                else -> error("unexpected preferences call ${method.name}")
            }
        } as SharedPreferences

        override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences {
            log += "open $name mode=$mode"
            return preferences
        }
        override fun getApplicationContext(): Context = this
    }

    private fun stored(store: Store) = FileBrowserViewModel(root, rootLabel = "Files", appContext = store).also { it.settle() }

    private fun FileBrowserViewModel.names() = uiState.value.items.map { it.name }

    // Hidden files, rule 1

    @Test fun hole3_hidden1_theFlagIsPublishedBeforeTheCallReturns() {
        val vm = browser()
        assertFalse(vm.uiState.value.showHidden)
        vm.setShowHidden(true)
        assertTrue(vm.uiState.value.showHidden)
        vm.settle()
        vm.setShowHidden(false)
        assertFalse(vm.uiState.value.showHidden)
        vm.settle()
    }

    // Hidden files, rule 2

    @Test fun hole3_hidden2_theChoiceIsSavedUnderThePublicNames() {
        val store = Store()
        val vm = stored(store)
        store.log.clear()
        vm.setShowHidden(true)
        assertEquals(listOf("open file_browser_prefs mode=${Context.MODE_PRIVATE}", "put file_browser_show_hidden=true", "apply"), store.log)
        assertEquals("file_browser_prefs", FileBrowserViewModel.PREFS_NAME)
        assertEquals("file_browser_show_hidden", FileBrowserViewModel.PREF_KEY_SHOW_HIDDEN)
        vm.settle()
    }

    @Test fun hole3_hidden2_anUnchangedValueIsSavedAgain() {
        val store = Store()
        val vm = stored(store)
        store.log.clear()
        vm.setShowHidden(false); vm.settle()
        vm.setShowHidden(false); vm.settle()
        assertEquals(2, store.log.count { it == "put file_browser_show_hidden=false" })
        assertEquals(2, store.log.count { it == "apply" })
    }

    @Test fun hole3_hidden2_theFlagIsAlreadyPublishedWhenTheChoiceIsSaved() {
        val store = Store()
        val vm = stored(store)
        var seen: Boolean? = null
        store.onWrite = { seen = vm.uiState.value.showHidden }
        vm.setShowHidden(true)
        assertEquals(true, seen)
        vm.settle()
    }

    @Test fun hole3_hidden2_aLaterBrowserStartsFromTheSavedChoice() {
        val store = Store()
        val first = stored(store)
        first.setShowHidden(true); first.settle()
        val second = stored(store)
        assertTrue(second.uiState.value.showHidden)
        assertTrue(".profile" in second.names())
    }

    @Test fun hole3_hidden2_withoutAContextNothingIsSavedAndNothingFails() {
        val vm = browser()
        vm.setShowHidden(true)
        assertTrue(vm.settle().showHidden)
        assertFalse(browser().uiState.value.showHidden)
    }

    // Hidden files, rule 3

    @Test fun hole3_hidden3_theFolderIsListedAgainWithTheNewFilter() {
        val vm = browser()
        assertEquals(listOf("docs", "music", "readme.md"), vm.names())
        vm.setShowHidden(true)
        assertEquals(listOf(".cache", "docs", "music", ".profile", "readme.md"), vm.settle().items.map { it.name })
        vm.setShowHidden(false)
        assertEquals(listOf("docs", "music", "readme.md"), vm.settle().items.map { it.name })
    }

    @Test fun hole3_hidden3_anUnchangedValueStillReadsTheFolderAgain() {
        val vm = browser()
        File(root, "added.txt").writeText("new")
        assertFalse("added.txt" in vm.names())
        vm.setShowHidden(false)
        assertTrue("added.txt" in vm.settle().items.map { it.name })
    }

    // Hidden files, rule 4

    @Test fun hole3_hidden4_thePlaceAndTheRestOfTheStateAreKept() {
        val vm = browser()
        vm.navigateTo(vm.item("docs")); vm.settle()
        val picked = listOf(vm.item("notes.txt"))
        vm.prepareTransfer(picked, move = false)
        vm.setSort(key = FileSortKey.KIND, ascending = false, foldersFirst = false)
        vm.setShowHidden(true)
        val state = vm.settle()
        assertEquals(File(root, "docs").absolutePath, state.currentPath)
        assertEquals(listOf("Files", "docs"), state.pathComponents)
        assertEquals(picked, state.pendingTransfer)
        assertEquals(FileSortKey.KIND, state.sortKey)
        assertFalse(state.sortAscending)
        assertFalse(state.foldersFirst)
        assertNull(state.errorMessage)
    }

    // Opening a folder, rule 1

    @Test fun hole3_open1_aFileIsIgnoredAndNothingIsPublished() {
        val vm = browser()
        val before = vm.uiState.value
        vm.navigateTo(vm.item("readme.md"))
        assertSame(before, vm.uiState.value)
        assertFalse(vm.uiState.value.isLoading)
        assertEquals(root.absolutePath, vm.uiState.value.currentPath)
    }

    @Test fun hole3_open1_onlyTheDirectoryFlagIsRead() {
        val vm = browser()
        val before = vm.uiState.value
        // A real folder on disk, described by an item that says it is a file: still ignored.
        vm.navigateTo(FileItem(File(root, "docs"), "docs", isDirectory = false, isSymlink = false, size = 0))
        assertSame(before, vm.uiState.value)
        // A plain file on disk, described by an item that says it is a folder: entered, and it lists as empty.
        vm.navigateTo(folder("readme.md"))
        val state = vm.settle()
        assertEquals(File(root, "readme.md").absolutePath, state.currentPath)
        assertTrue(state.isEmpty)
        assertNull(state.errorMessage)
    }

    // Opening a folder, rule 2

    @Test fun hole3_open2_aFolderAtTheRootBecomesThePath() {
        val vm = browser()
        vm.navigateTo(vm.item("docs"))
        val state = vm.settle()
        assertEquals(File(root, "docs").absolutePath, state.currentPath)
        assertEquals(listOf("Files", "docs"), state.pathComponents)
        assertEquals(listOf("Files" to 0, "docs" to 1), state.breadcrumb)
        assertEquals(listOf("reports", "notes.txt"), state.items.map { it.name })
        assertTrue(state.canGoBack)
    }

    @Test fun hole3_open2_aFolderBelowTheRootIsAppendedWithOneSlash() {
        val vm = browser()
        vm.navigateTo(vm.item("docs")); vm.settle()
        vm.navigateTo(vm.item("reports")); vm.settle()
        vm.navigateTo(vm.item("2026"))
        val state = vm.settle()
        assertEquals(File(root, "docs/reports/2026").absolutePath, state.currentPath)
        assertEquals(listOf("Files", "docs", "reports", "2026"), state.pathComponents)
        assertTrue(state.isEmpty)
    }

    @Test fun hole3_open2_appendsBelowAStartFolder() {
        val vm = browser(initial = File(root, "docs"))
        assertFalse(vm.uiState.value.canGoBack)
        vm.navigateTo(vm.item("reports"))
        val state = vm.settle()
        assertEquals(File(root, "docs/reports").absolutePath, state.currentPath)
        assertEquals(listOf("Files", "docs", "reports"), state.pathComponents)
        assertTrue(state.canGoBack)
    }

    @Test fun hole3_open2_theGuestPathFollows() {
        val vm = browser(linux = "/")
        assertEquals("/", vm.uiState.value.currentLinuxPath)
        vm.navigateTo(vm.item("docs")); vm.settle()
        vm.navigateTo(vm.item("reports"))
        assertEquals("/docs/reports", vm.settle().currentLinuxPath)

        val shown = browser(linux = "/", display = "/var/senko/files")
        shown.navigateTo(shown.item("music"))
        assertEquals("/var/senko/files/music", shown.settle().currentLinuxPath)
    }

    // Opening a folder, rule 3

    @Test fun hole3_open3_theNameIsUsedNotTheItemsFile() {
        val vm = browser()
        vm.navigateTo(folder("docs", file = File(tmp.root, "somewhere/else")))
        val state = vm.settle()
        assertEquals(File(root, "docs").absolutePath, state.currentPath)
        assertEquals(listOf("reports", "notes.txt"), state.items.map { it.name })
    }

    @Test fun hole3_open3_theNameIsAppendedAsIs() {
        val vm = browser()
        vm.navigateTo(folder("docs/reports"))
        val state = vm.settle()
        assertEquals(File(root, "docs/reports").absolutePath, state.currentPath)
        assertEquals(listOf("Files", "docs", "reports"), state.pathComponents)
        assertEquals(listOf("2026", "q1.csv"), state.items.map { it.name })
    }

    @Test fun hole3_open3_aMissingFolderIsEnteredAndListsAsEmpty() {
        val vm = browser()
        vm.navigateTo(folder("gone"))
        val state = vm.settle()
        assertEquals(File(root, "gone").absolutePath, state.currentPath)
        assertEquals(listOf("Files", "gone"), state.pathComponents)
        assertTrue(state.items.isEmpty())
        assertTrue(state.isEmpty)
        assertNull(state.errorMessage)
        assertTrue(state.canGoBack)
    }

    @Test fun hole3_open3_aLinkedFolderIsEnteredLikeAnyFolder() {
        val vm = browser()
        vm.navigateTo(folder("docs", symlink = true))
        assertEquals(File(root, "docs").absolutePath, vm.settle().currentPath)
    }

    // Opening a folder, rule 4

    @Test fun hole3_open4_theNewPathIsPublishedBeforeTheCallReturns() {
        val vm = browser()
        vm.navigateTo(vm.item("docs"))
        val now = vm.uiState.value
        assertEquals(File(root, "docs").absolutePath, now.currentPath)
        assertEquals(listOf("Files", "docs"), now.pathComponents)
        assertTrue(now.canGoBack)
        vm.settle()
    }

    @Test fun hole3_open4_twoCallsInARowStack() {
        val vm = browser()
        vm.navigateTo(vm.item("docs"))
        vm.navigateTo(folder("reports"))
        assertEquals(File(root, "docs/reports").absolutePath, vm.uiState.value.currentPath)
        val state = vm.settle()
        assertEquals(listOf("Files", "docs", "reports"), state.pathComponents)
        assertEquals(listOf("2026", "q1.csv"), state.items.map { it.name })
    }

    @Test fun hole3_open4_backUndoesOneStep() {
        val vm = browser()
        vm.navigateTo(vm.item("docs")); vm.settle()
        vm.navigateTo(vm.item("reports")); vm.settle()
        assertTrue(vm.goBack())
        assertEquals(File(root, "docs").absolutePath, vm.settle().currentPath)
        assertTrue(vm.goBack())
        assertEquals(root.absolutePath, vm.settle().currentPath)
        assertFalse(vm.goBack())
    }

    // Opening a folder, rule 5

    @Test fun hole3_open5_aWaitingTransferAndTheSortSurvive() {
        val vm = browser()
        val picked = listOf(vm.item("readme.md"))
        vm.prepareTransfer(picked, move = true)
        vm.setSort(key = FileSortKey.SIZE, ascending = false, foldersFirst = false)
        vm.navigateTo(vm.item("docs"))
        val state = vm.settle()
        assertEquals(picked, state.pendingTransfer)
        assertTrue(state.pendingMove)
        assertEquals(FileSortKey.SIZE, state.sortKey)
        assertFalse(state.sortAscending)
        assertFalse(state.foldersFirst)
        assertFalse(state.isTransferring)
        assertNull(state.errorMessage)
    }
}
