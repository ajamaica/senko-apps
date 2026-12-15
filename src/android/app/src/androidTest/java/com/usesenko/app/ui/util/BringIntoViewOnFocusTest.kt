package com.usesenko.app.ui.util

import androidx.activity.ComponentActivity
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class BringIntoViewOnFocusTest {
    @get:Rule val ui = createAndroidComposeRule<ComponentActivity>()
    private val focus = FocusRequester()

    private fun assertFieldFullyInside() {
        ui.waitForIdle()
        val field = ui.onNodeWithTag("field").fetchSemanticsNode()
        val viewport = ui.onNodeWithTag("viewport").fetchSemanticsNode()
        val top = field.positionInRoot.y
        assertTrue(top >= viewport.positionInRoot.y)
        assertTrue(top + field.size.height <= viewport.positionInRoot.y + viewport.size.height)
    }

    @Composable
    private fun Field() {
        val value = remember { mutableStateOf("") }
        BasicTextField(value.value, { value.value = it },
            Modifier.fillMaxWidth().bringIntoViewOnFocus().focusRequester(focus).testTag("field"))
    }

    @Test fun verticalScrollColumnRevealsTheFocusedField() {
        ui.setContent {
            Column(Modifier.height(200.dp).testTag("viewport").verticalScroll(rememberScrollState())) {
                Spacer(Modifier.height(800.dp))
                Field()
            }
        }
        ui.runOnIdle { focus.requestFocus() }
        assertFieldFullyInside()
    }

    @Test fun lazyColumnRevealsThePartlyVisibleFocusedField() {
        ui.setContent {
            LazyColumn(Modifier.height(200.dp).testTag("viewport")) {
                item { Spacer(Modifier.height(190.dp)) }
                item { Field() }
                item { Spacer(Modifier.height(800.dp)) }
            }
        }
        ui.runOnIdle { focus.requestFocus() }
        assertFieldFullyInside()
    }
}
