package com.usesenko.app.ui.settings

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

/**
 * What a service form put into the encrypted store before the service was
 * saved. "Authorize" has to store the client secret under the typed name (the
 * sign-in reads it from there) and a finished sign-in stores its tokens under
 * the same name. A form that is then left without saving must not leave them
 * behind under a name no service has.
 *
 * A name that a saved service has is never purged: those credentials belong
 * to that service, also when a new form reused its name.
 *
 * @param isSaved Whether a saved service has this name, asked when the form is left.
 * @param purge Removes the client secret and the tokens stored under a name.
 */
internal class UnsavedServiceCredentials(
    private val isSaved: (String) -> Boolean,
    private val purge: (String) -> Unit,
) {
    private val names = linkedSetOf<String>()
    private var left = false

    /** The secret writer "Authorize" uses, remembering every name it writes under. */
    fun tracking(write: (String, String?) -> Unit): (String, String?) -> Unit = { name, secret ->
        names += name
        write(name, secret)
    }

    /** The service was saved under [name]; what is stored for it is now its own. */
    fun saved(name: String) {
        names -= name
    }

    /** The form is left: purges every remembered name that no saved service has. */
    fun discard() {
        left = true
        val leftBehind = names.filterNot(isSaved)
        names.clear()
        leftBehind.forEach(purge)
    }

    /**
     * A sign-in for [name] has ended or was cancelled. When the form was left before that, the sign-in may have
     * stored tokens after [discard] purged: purge again, unless a saved service has the name.
     */
    fun signInEnded(name: String) {
        if (left && !isSaved(name)) purge(name)
    }
}

/**
 * Deletes a service and then what the encrypted store holds for it: its client secret and its tokens.
 * When the delete is refused (its file could not be read), nothing is purged and false is returned.
 */
internal fun deleteServiceWithCredentials(id: String, delete: (String) -> Boolean, purge: (String) -> Unit): Boolean {
    if (!delete(id)) return false
    purge(id)
    return true
}

/**
 * Whose sign-in a service form shows and may sign out. An edit form owns its stored service's id ([savedId]); a new
 * form owns only the name it signed in under itself. A typed name never borrows another service's sign-in: a new
 * form whose name is a saved service's shows no "Authorized" and no Sign out, and neither does a form that signed in
 * under one name and was then typed over with another.
 */
internal class FormSignIn(private val savedId: String?, storedAuthorized: Boolean) {
    private var authorizedName by mutableStateOf(savedId?.takeIf { storedAuthorized })

    /** Whether the service this form is about, with the name now typed, is signed in by this form or its store. */
    fun isAuthorized(typedName: String): Boolean = authorizedName != null && authorizedName == (savedId ?: typedName.trim())

    /** A sign-in under [id] finished. */
    fun authorized(id: String) {
        authorizedName = id
    }

    /** The name Sign out may remove tokens under, or null when this form owns no sign-in for what is typed. */
    fun signOutTarget(typedName: String): String? = authorizedName?.takeIf { isAuthorized(typedName) }

    fun signedOut() {
        authorizedName = null
    }
}
