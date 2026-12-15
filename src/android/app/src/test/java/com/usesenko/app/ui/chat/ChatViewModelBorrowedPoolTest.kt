package com.usesenko.app.ui.chat

import com.usesenko.app.browser.BrowserAction
import com.usesenko.app.browser.BrowserActionInput
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.BrowserUseManager
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Home browser lends its pool to the Browser chat (iOS twin: BorrowedBrowserPoolTests): the chat's tools use it
 * while borrowed, but the chat never re-keys or releases it. Also the visible-tab routing the Home browser turns on.
 *
 * Pools and tabs are allocated without their constructors (no Context or WebView on the JVM); only the state each
 * check reads is installed.
 */
@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class ChatViewModelBorrowedPoolTest {
    @org.junit.Before fun setUp() = kotlinx.coroutines.Dispatchers.setMain(kotlinx.coroutines.test.UnconfinedTestDispatcher())
    @org.junit.After fun tearDown() = kotlinx.coroutines.Dispatchers.resetMain()

    private fun pool(vararg tabs: BrowserTabPool.Tab, selected: Int = 0): BrowserTabPool {
        val pool = ChatVmHarness.allocate(BrowserTabPool::class.java)
        val state = MutableStateFlow(tabs.toList())
        ChatVmHarness.set(pool, "tabState", state)
        ChatVmHarness.set(pool, "tabs", state)
        ChatVmHarness.set(pool, "selection", MutableStateFlow(selected))
        return pool
    }

    private fun tab(id: Int, inUse: Boolean = false) =
        BrowserTabPool.Tab(id, ChatVmHarness.allocate(BrowserUseManager::class.java), inUse = inUse)

    private fun session(pool: BrowserTabPool): String? {
        val f = BrowserTabPool::class.java.getDeclaredField("session")
        f.isAccessible = true
        return f.get(pool) as String?
    }

    /** A VM whose own pool already exists, as after its lazy first use. */
    private fun vm(own: BrowserTabPool): ChatViewModel {
        val vm = ChatVmHarness.allocate(ChatViewModel::class.java)
        ChatVmHarness.set(vm, "ownBrowserTabPool\$delegate", lazyOf(own))
        ChatVmHarness.set(vm, "_browserTabPoolRef", own)
        return vm
    }

    @Test fun borrowedPoolIsUsedAndUntouched() {
        val own = pool()
        val borrowed = pool(tab(0, inUse = true))
        val vm = vm(own)

        vm.borrowBrowserPool(borrowed)
        assertSame(borrowed, vm.browserTabPool)
        assertSame(borrowed, vm.borrowedBrowserTabPool)
        assertSame("the rename / clear handle only points at the own pool", own, vm._browserTabPoolRef)

        // Teardown paths: a draft promoted to a stored session, and Clear chat.
        vm.rekeyOwnBrowserPool("s1")
        vm.releaseOwnBrowserTabs()

        assertNull("a borrowed pool isn't re-keyed by the chat's session", session(borrowed))
        assertEquals("s1", session(own))
        assertEquals(1, borrowed.tabs.value.size)
        assertTrue("the chat's teardown doesn't release the borrowed tabs", borrowed.tabs.value[0].inUse)
    }

    @Test fun returnedPoolFallsBackToOwn() {
        val own = pool()
        val borrowed = pool()
        val vm = vm(own)
        vm.borrowBrowserPool(borrowed)
        assertSame(borrowed, vm.browserTabPool)
        vm.returnBrowserPool(borrowed)
        assertNull(vm.borrowedBrowserTabPool)
        assertSame(own, vm.browserTabPool)
    }

    /** Two Home pools (windows), one Browser chat: the newer borrow wins, and the older pool's return is a no-op. */
    @Test fun returnOnlyReturnsItsOwnPool() {
        val own = pool()
        val a = pool()
        val b = pool()
        val vm = vm(own)
        vm.borrowBrowserPool(a)
        vm.borrowBrowserPool(b)
        assertSame("the newer borrow wins", b, vm.browserTabPool)
        vm.returnBrowserPool(a)
        assertSame("the older pool's return is a no-op", b, vm.browserTabPool)
        vm.returnBrowserPool(b)
        assertSame(own, vm.browserTabPool)
    }

    /**
     * C2: the tabs this chat's browser_use took on the borrowed pool are given back at the run's end (no 15 s grace), so
     * the Home browser doesn't stay "Senko is browsing"; a tab held before (another run's) is left as it was.
     */
    @Test fun runEndClearsHeldBorrowedTabs() {
        val run = tab(1)
        val other = tab(2, inUse = true)
        val borrowed = pool(run, other)
        val vm = vm(pool())
        ChatVmHarness.set(vm, "runTrackingSkipped", true)
        vm.borrowBrowserPool(borrowed)

        val before = vm.borrowedTabsInUse()
        assertEquals(setOf(2), before?.ids)
        // The call acquires tab 1 and leaves it in its grace period.
        run.inUse = true
        vm.noteBorrowedTabs(before)
        assertTrue(borrowed.tabs.value.first { it.id == 1 }.inUse)

        vm.markRunInactive()
        assertFalse("the run's tab is given back at once", borrowed.tabs.value.first { it.id == 1 }.inUse)
        assertTrue("a tab the run never held is left alone", borrowed.tabs.value.first { it.id == 2 }.inUse)
        assertSame("the run's end keeps the pool borrowed", borrowed, vm.browserTabPool)
    }

    /** C2: returning the pool mid-run gives back the tabs the run held there. */
    @Test fun returnClearsHeldBorrowedTabs() {
        val run = tab(1)
        val borrowed = pool(run)
        val vm = vm(pool())
        vm.borrowBrowserPool(borrowed)
        val before = vm.borrowedTabsInUse()
        run.inUse = true
        vm.noteBorrowedTabs(before)
        vm.returnBrowserPool(borrowed)
        assertFalse(borrowed.tabs.value.first { it.id == 1 }.inUse)
        assertNull("own pool: nothing to track", vm.borrowedTabsInUse())
    }

    /** Fix round 1: a borrow that changed during the call claims nothing on the new pool. */
    @Test fun noteOnlyClaimsTabsOnTheSnapshotsPool() {
        val a = pool(tab(1))
        val other = tab(1)
        val b = pool(other)
        val vm = vm(pool())
        vm.borrowBrowserPool(a)
        val before = vm.borrowedTabsInUse()
        assertSame(a, before?.pool)
        vm.borrowBrowserPool(b)
        other.inUse = true
        vm.noteBorrowedTabs(before)
        vm.releaseBorrowedTabs()
        assertTrue("B's tab wasn't this call's to claim", b.tabs.value.first { it.id == 1 }.inUse)
    }

    /**
     * Fix round 1: a run ends on IO, but the release writes the tabs on the main thread (as every structural pool change
     * does), so it can't race a tab the user opens or closes. Main is held busy here: nothing changes until it runs.
     */
    @Test fun releaseTabsWritesOnMain() {
        val main = java.util.concurrent.Executors.newSingleThreadExecutor { Thread(it, "test-main") }
        kotlinx.coroutines.Dispatchers.setMain(main.asCoroutineDispatcher())
        try {
            val run = tab(1, inUse = true)
            val p = pool(run)
            val gate = java.util.concurrent.CountDownLatch(1)
            main.execute { gate.await() }
            kotlinx.coroutines.runBlocking(kotlinx.coroutines.Dispatchers.IO) { p.releaseTabs(setOf(1)) }
            assertTrue("not written off the main thread", p.tabs.value.first { it.id == 1 }.inUse)
            gate.countDown()
            main.submit {}.get()
            assertFalse("written once main ran", p.tabs.value.first { it.id == 1 }.inUse)
        } finally {
            main.shutdown()
        }
    }

    /** C2: a newer borrow gives back what the chat held on the older pool first. */
    @Test fun newerBorrowGivesBackTheOlderPoolsTabs() {
        val run = tab(1)
        val a = pool(run)
        val vm = vm(pool())
        vm.borrowBrowserPool(a)
        val before = vm.borrowedTabsInUse()
        run.inUse = true
        vm.noteBorrowedTabs(before)
        vm.borrowBrowserPool(pool())
        assertFalse(a.tabs.value.first { it.id == 1 }.inUse)
    }

    @Test fun followsVisibleTabTargetsSelection() {
        val p = pool(tab(1), tab(2), selected = 2)
        val navigate = BrowserActionInput(BrowserAction.NAVIGATE, url = "https://example.com/next")

        // Agent mode: an implicit navigate acquires a free (or new) tab.
        assertNull(p.followedTab(navigate, singleTab = false))

        p.followsVisibleTab = true
        assertEquals(2, p.followedTab(navigate, singleTab = false)?.id)
        assertEquals("an explicit tab_id still wins", 1, p.followedTab(navigate.copy(tabId = 1), singleTab = false)?.id)
        assertEquals("no tab is created", listOf(1, 2), p.tabs.value.map { it.id })
    }
}
