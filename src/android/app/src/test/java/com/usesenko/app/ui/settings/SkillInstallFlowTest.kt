package com.usesenko.app.ui.settings

import com.usesenko.app.R
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.Assert.*
import org.junit.Test
import java.io.IOException

class SkillInstallFlowTest {
    private val skill = CatalogSkill("fixture", "Fixture", "", "", "abc")
    private fun TestScope.flowScope() = CoroutineScope(StandardTestDispatcher(testScheduler) + Job())

    @Test fun successGoesBackToIdleAndReportsOnce() = runTest {
        var installed = 0
        val flow = SkillInstallFlow(flowScope()) {}
        flow.start(skill) { installed++ }
        assertEquals(CatalogInstall.Running, flow.state)
        advanceUntilIdle()
        assertEquals(CatalogInstall.Idle, flow.state)
        assertEquals(1, installed)
    }

    @Test fun changedHashFailsWithItsOwnMessageAndImportsNothing() = runTest {
        var imported = false
        var installed = 0
        val dispatcher = StandardTestDispatcher(testScheduler)
        val client = SkillCatalogClient(dispatcher, dispatcher) { _, _ -> "archive".toByteArray() }
        val flow = SkillInstallFlow(flowScope()) { client.install(it) { imported = true; true } }
        flow.start(skill) { installed++ }
        advanceUntilIdle()
        assertEquals(CatalogInstall.Failed(R.string.skill_settings_catalog_changed), flow.state)
        assertFalse(imported)
        assertEquals(0, installed)
    }

    @Test fun otherFailuresUseTheGeneralMessageAndCanBeCleared() = runTest {
        var installed = 0
        val flow = SkillInstallFlow(flowScope()) { throw IOException("Fixture") }
        flow.start(skill) { installed++ }
        advanceUntilIdle()
        assertEquals(CatalogInstall.Failed(R.string.skills_browser_install_failed), flow.state)
        assertEquals(0, installed)
        flow.clearFailure()
        assertEquals(CatalogInstall.Idle, flow.state)
    }

    @Test fun aSecondStartWhileRunningDoesNothing() = runTest {
        var attempts = 0
        var installed = 0
        val gate = CompletableDeferred<Unit>()
        val flow = SkillInstallFlow(flowScope()) { attempts++; gate.await() }
        flow.start(skill) { installed++ }
        flow.start(skill) { installed++ }
        advanceUntilIdle()
        flow.start(skill) { installed++ }
        flow.clearFailure()
        assertEquals(CatalogInstall.Running, flow.state)
        gate.complete(Unit)
        advanceUntilIdle()
        assertEquals(1, attempts)
        assertEquals(1, installed)
    }

    @Test fun aFailedInstallCanStartAgain() = runTest {
        var attempts = 0
        val flow = SkillInstallFlow(flowScope()) { if (attempts++ == 0) error("Fixture") }
        flow.start(skill) {}
        advanceUntilIdle()
        flow.start(skill) {}
        advanceUntilIdle()
        assertEquals(2, attempts)
        assertEquals(CatalogInstall.Idle, flow.state)
    }

    @Test fun cancellingTheScopeWritesNothingAndReportsNothing() = runTest {
        var installed = 0
        val gate = CompletableDeferred<Unit>()
        val scope = flowScope()
        val flow = SkillInstallFlow(scope) { gate.await() }
        flow.start(skill) { installed++ }
        advanceUntilIdle()
        scope.cancel()
        advanceUntilIdle()
        assertEquals(CatalogInstall.Running, flow.state)
        assertEquals(0, installed)
    }

    @Test fun cancellationThatIsNotTheScopesLeavesTheDialogUsable() = runTest {
        val flow = SkillInstallFlow(flowScope()) { throw CancellationException("Fixture") }
        flow.start(skill) {}
        advanceUntilIdle()
        assertEquals(CatalogInstall.Idle, flow.state)
    }
}
