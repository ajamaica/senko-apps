package com.usesenko.app.ui.sandbox

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** Senko's runtime home reads as "Senko", not "/ › var › senko", and its plumbing folders hide with hidden files. */
@OptIn(ExperimentalCoroutinesApi::class)
class FileBrowserBreadcrumbTest {
    @get:Rule val tmp = TemporaryFolder()
    private lateinit var root: File

    @Before fun setUp() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        root = tmp.newFolder("rootfs")
        listOf("workspace", "mcp-servers", "offloads", "mounts").forEach { File(root, "var/senko/$it").mkdirs() }
        File(root, "var/senko/workspace/inner").mkdirs()
    }

    @After fun tearDown() = Dispatchers.resetMain()

    private fun FileBrowserViewModel.settle(): FileBrowserUiState {
        repeat(200) { if (!uiState.value.isLoading) return uiState.value; Thread.sleep(10) }
        return uiState.value
    }

    @Test fun chatFilesStartAtSenkoHome() {
        val vm = FileBrowserViewModel(root, initialPath = File(root, "var/senko"), rootLabel = "/", linuxRootPath = "/")
        val state = vm.settle()
        assertEquals(listOf("Senko" to 2), state.breadcrumb)
        assertEquals(listOf("mounts", "workspace"), state.items.map { it.name }.sorted())
        vm.navigateTo(state.items.first { it.name == "workspace" })
        assertEquals(listOf("Senko" to 2, "workspace" to 3), vm.settle().breadcrumb)
    }

    @Test fun plumbingShowsWithHiddenFiles() {
        val vm = FileBrowserViewModel(root, initialPath = File(root, "var/senko"), rootLabel = "/", linuxRootPath = "/")
        vm.settle()
        vm.setShowHidden(true)
        assertEquals(listOf("mcp-servers", "mounts", "offloads", "workspace"), vm.settle().items.map { it.name }.sorted())
    }

    @Test fun rootStartKeepsAnEllipsisToGoUp() {
        val vm = FileBrowserViewModel(root, rootLabel = "/", linuxRootPath = "/")
        vm.settle()
        vm.navigateTo(vm.uiState.value.items.first { it.name == "var" })
        vm.settle()
        vm.navigateTo(vm.uiState.value.items.first { it.name == "senko" })
        assertEquals(listOf("…" to 0, "Senko" to 2), vm.settle().breadcrumb)
        vm.navigateToPathComponent(0)
        assertEquals(listOf("/" to 0), vm.settle().breadcrumb)
    }
}
