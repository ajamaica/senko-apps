package com.usesenko.app.publish

import android.content.Context
import com.usesenko.app.managed.SenkoApiClient
import com.usesenko.app.sandbox.ExecutionCoordinator
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.io.File

/**
 * Publishing from the web preview's menu: the person publishes the folder that holds the page
 * they are looking at. It runs the same [PublishFlow] as the agent's command, so the first
 * publish of a folder still shows the sheet and an update does not.
 *
 * [folder] null means the page's folder cannot be one app (it sits directly in a root, or is
 * reached through a link); the menu then shows nothing about publishing.
 */
internal class PublishFromPreview(private val folder: String?, private val environment: PublishEnvironment) {
    sealed interface State {
        data object Hidden : State
        data object CanPublish : State
        /** This device has an app for the folder. [url] is null until it is known. */
        data class Published(val url: String?) : State
        data class Working(val updating: Boolean) : State
        /** [updated] true when the folder already had an app and this put a new version at the same address. */
        data class Done(val url: String?, val updated: Boolean = false) : State
        /** [published] says which menu to go back to. */
        data class Failed(val message: String, val published: Boolean) : State
    }

    private val current = MutableStateFlow(resting())
    val state: StateFlow<State> = current

    private fun linkedApp(): String? = folder?.let { environment.links.appId(environment.chat, it) }

    private fun resting(): State {
        if (folder == null) return State.Hidden
        val app = linkedApp() ?: return State.CanPublish
        return State.Published(environment.links.url(app))
    }

    /** Publishes or updates. A second call while one runs does nothing: one tap, one publish. */
    suspend fun publish() {
        val path = folder ?: return
        val before = current.value
        if (before is State.Working || before is State.Hidden) return
        val updating = linkedApp() != null
        if (!current.compareAndSet(before, State.Working(updating))) return
        try {
            val data = PublishFlow.deploy(PublishFlow.Deploy(path), environment)
            // A linked app that was deleted somewhere else is published anew, sheet and all.
            current.value = State.Done(
                if (data.isNull("url")) null else data.optString("url"),
                updated = updating && !data.optBoolean("created"),
            )
        } catch (e: PublishException) {
            // Cancel is the person's own answer; there is nothing to tell them.
            current.value = if (e.exit == PublishException.EXIT_CANCELLED) resting()
                else State.Failed(e.message.orEmpty(), published = linkedApp() != null)
        } catch (e: CancellationException) {
            current.value = resting()
            throw e
        } catch (e: Exception) {
            current.value = State.Failed(PublishException.failed().message.orEmpty(), published = linkedApp() != null)
        }
    }

    /** Sets the state outright. For the debug playground and tests, which show a state without living through it. */
    @androidx.annotation.VisibleForTesting
    internal fun park(state: State) { current.value = state }

    /** Puts a finished result away and shows the menu's everyday state again. */
    fun dismissResult() {
        val shown = current.value
        if (shown is State.Done || shown is State.Failed) current.compareAndSet(shown, resting())
    }

    /** The app's address, asked from the backend when this device never saw it. */
    suspend fun link(): String? {
        (current.value as? State.Done)?.url?.let { return it }
        val app = linkedApp() ?: return null
        environment.links.url(app)?.let { return it }
        val found = PublishFlow.url(environment.backend.list().find(app) ?: return null) ?: return null
        environment.links.set(app, environment.chat, folder!!, found)
        return found
    }

    companion object {
        /**
         * The guest folder that holds [hostFile], when it may be published. [mounts] are guest
         * target → host source for the chat; the file must sit inside one of them, below the level
         * the contract allows as an app folder.
         */
        fun guestFolder(mounts: List<Pair<String, String>>, hostFile: String): String? {
            val (target, source) = mounts.filter { (_, source) -> hostFile.startsWith(source.trimEnd('/') + "/") }
                .maxByOrNull { it.second.length } ?: return null
            val guestFile = target + hostFile.removePrefix(source.trimEnd('/'))
            return PublishFlow.guestFolder(guestFile.substringBeforeLast('/'), "/")
        }

        private val open = HashMap<String, PublishFromPreview>()

        /**
         * The holder for the page at [url] in chat [session]. One per chat and folder for as long
         * as the app runs, so a publish started in the sheet is still the one shown after the
         * preview goes full screen or is opened again. Does file work: call off the main thread.
         */
        fun forPreview(context: Context, session: String?, url: String): PublishFromPreview? {
            if (session == null) return null
            val uri = android.net.Uri.parse(url)
            if (!uri.scheme.equals("file", ignoreCase = true)) return null
            val file = File(uri.path ?: return null)
            val mounts = runCatching { ExecutionCoordinator.fileMounts(context, session).map { it.target to it.source } }.getOrNull() ?: return null
            // The real path, so a page reached through a link is taken for the folder it really is in;
            // and the folder must open with no link on the way, as it will have to when it is packed.
            val folder = runCatching { file.canonicalPath }.getOrNull()?.let { guestFolder(mounts, it) }?.takeIf { path ->
                PublishFolders.open(mounts, path, DescriptorPublishDirectory::open)?.also { it.close() } != null
            }
            val key = "$session\n${folder ?: file.absolutePath}"
            return synchronized(open) {
                open.getOrPut(key) { PublishFromPreview(folder, PublishUi.environment(context.applicationContext, session)) }
            }
        }
    }
}

/** The environment for publishing that the person starts themselves, from a screen. */
internal object PublishUi {
    /**
     * Their tap is them being there, so nothing here asks whether anyone is. The sheet is still
     * shown where the flow calls for one, and it still asks for the device's unlock where that applies.
     */
    fun environment(context: Context, session: String?): PublishEnvironment {
        val app = context.applicationContext
        return PublishEnvironment(
            chat = session.orEmpty(),
            backend = PublishBackend.live(SenkoApiClient.get(app)),
            links = PublishedAppLinks.get(app),
            folder = { path ->
                val mounts = ExecutionCoordinator.fileMounts(app, session).map { it.target to it.source }
                PublishFolders.open(mounts, path, DescriptorPublishDirectory::open)
            },
            ask = { PublishConsent.ask(it, app) },
            changed = { PublishedAppsHomeStore.get(app).appsChanged() },
        )
    }
}
