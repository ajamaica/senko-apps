package com.usesenko.app.code.ui

import android.content.Context
import android.content.Intent
import android.net.Uri
import com.usesenko.app.SenkoApp
import com.usesenko.app.code.core.CodeProjectId
import com.usesenko.app.data.SafMountHelper

/**
 * The persisted read and write grants of folders picked in Code (Open folder). A grant is taken with the picker's
 * result ([SafMountHelper.handlePickerResult], as Settings' mounted folders do), recorded against the project it
 * became, and given back when that project leaves the recents or a picked folder was only copied in. A grant another
 * Code project or a mounted folder still uses is kept.
 */
internal class CodeTreeGrants(context: Context) {
    private val app = context.applicationContext
    private val prefs = app.getSharedPreferences("code_tree_grants", Context.MODE_PRIVATE)

    /** Persists read and write on a picked tree; false when the provider refuses. */
    fun take(tree: Uri): Boolean = SafMountHelper.handlePickerResult(app, tree)

    /** The tree [project] was opened from, so removing the project releases its grant. */
    fun record(project: CodeProjectId, tree: Uri) {
        prefs.edit().putString(project.raw, tree.toString()).apply()
    }

    /** [project] left the recents: its tree's grant goes unless something else still uses it. */
    fun releaseFor(project: CodeProjectId) {
        val tree = prefs.getString(project.raw, null) ?: return
        prefs.edit().remove(project.raw).apply()
        release(Uri.parse(tree))
    }

    /** Gives [tree]'s grant back unless a Code project or a mounted folder still uses it. */
    fun release(tree: Uri) {
        val text = tree.toString()
        val mounted = (app as? SenkoApp)?.mountedFoldersStore?.entries?.value?.map { it.treeUri }.orEmpty()
        if (!shouldRelease(text, prefs.all.values.filterIsInstance<String>(), mounted)) return
        runCatching {
            app.contentResolver.releasePersistableUriPermission(tree,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        }
    }

    /** How a folder pick ended: opened in place, offered for Copy into Code, or refused. */
    internal enum class PickOutcome { OPENED, COPY_NEEDED, FAILED }

    companion object {
        /**
         * The trees whose grants a pick of [picked] leaves unused, given the copy offer showing before it
         * ([previousOffer]): the old offer's tree when a new result replaces it (never when it is the same tree, whose
         * grant was just taken again), and [picked] itself when the open failed (unless the still-showing offer is that
         * tree). Each still goes through [shouldRelease].
         */
        internal fun afterPick(picked: String, previousOffer: String?, outcome: PickOutcome): List<String> = when (outcome) {
            PickOutcome.OPENED, PickOutcome.COPY_NEEDED -> listOfNotNull(previousOffer?.takeIf { it != picked })
            PickOutcome.FAILED -> if (picked == previousOffer) emptyList() else listOf(picked)
        }

        /** A grant goes only when no Code project ([codeTrees]) and no mounted folder ([mountedTrees]) uses [tree]. */
        internal fun shouldRelease(tree: String, codeTrees: Collection<String>, mountedTrees: Collection<String>): Boolean =
            tree !in codeTrees && tree !in mountedTrees
    }
}
