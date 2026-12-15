package com.usesenko.app.ui.util

import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusEventModifierNode
import androidx.compose.ui.focus.FocusState
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.relocation.bringIntoView
import kotlinx.coroutines.launch

/**
 * Asks the nearest scroll parent to show the whole element once it gains focus, whether by touch
 * or by keyboard navigation.
 */
fun Modifier.bringIntoViewOnFocus(): Modifier = this then FocusRevealElement

private data object FocusRevealElement : ModifierNodeElement<FocusRevealNode>() {
    override fun create() = FocusRevealNode()
    override fun update(node: FocusRevealNode) = Unit
    override fun InspectorInfo.inspectableProperties() { name = "bringIntoViewOnFocus" }
}

private class FocusRevealNode : Modifier.Node(), FocusEventModifierNode {
    private var holdsFocus = false

    override fun onFocusEvent(focusState: FocusState) {
        val gained = focusState.hasFocus && !holdsFocus
        holdsFocus = focusState.hasFocus
        // Focus can move while the node detaches; its coroutine scope does not exist by then.
        if (gained && isAttached) coroutineScope.launch { bringIntoView() }
    }

    // A lazy list can reuse this node, and the next owner has not gained focus yet.
    override fun onDetach() { holdsFocus = false }
}
