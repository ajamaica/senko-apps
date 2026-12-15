package com.usesenko.app.ui.navigation

import androidx.lifecycle.Lifecycle
import androidx.navigation.NavController
import androidx.navigation.NavOptionsBuilder

/** Forward actions are accepted only after the current destination resumes. */
fun NavController.safeNavigate(
    route: String,
    options: (NavOptionsBuilder.() -> Unit)? = null,
) {
    if (currentBackStackEntry?.lifecycle?.currentState != Lifecycle.State.RESUMED) return
    navigate(route) { options?.invoke(this) }
}

/** Back remains available while a visible destination is STARTED. */
fun NavController.safePopBackStack(): Boolean {
    val state = currentBackStackEntry?.lifecycle?.currentState ?: return false
    return state.isAtLeast(Lifecycle.State.STARTED) && popBackStack()
}
