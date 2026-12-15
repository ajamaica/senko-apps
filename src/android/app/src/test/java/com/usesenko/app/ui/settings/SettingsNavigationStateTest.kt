package com.usesenko.app.ui.settings

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SettingsNavigationStateTest {
    @Test
    fun advancedBackReturnsToRoot() {
        val root = SettingsNavigationState()

        assertEquals(SettingsRootPage.Basic, root.page)
        assertEquals(SettingsRootPage.Advanced, root.showAdvanced().page)
        assertEquals(root, root.showAdvanced().back())
        assertNull(root.back())
    }

    @Test
    fun accessBackPreservesUnderlyingAdvancedState() {
        val advanced = SettingsNavigationState(advanced = true)
        val access = advanced.showAccess()

        assertEquals(SettingsRootPage.Access, access.page)
        assertEquals(advanced, access.back())
        assertEquals(SettingsNavigationState(), SettingsNavigationState().showAccess().back())
    }

    @Test
    fun savedFieldsRestoreEveryExistingCombination() {
        for (advanced in listOf(false, true)) {
            for (accessDetails in listOf(false, true)) {
                val original = SettingsNavigationState(advanced, accessDetails)

                assertEquals(original, SettingsNavigationState.restore(original.savedFields()))
                assertEquals(
                    when {
                        accessDetails -> SettingsRootPage.Access
                        advanced -> SettingsRootPage.Advanced
                        else -> SettingsRootPage.Basic
                    },
                    original.page,
                )
            }
        }
    }
}
