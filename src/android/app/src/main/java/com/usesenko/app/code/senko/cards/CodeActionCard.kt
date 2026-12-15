package com.usesenko.app.code.senko.cards

import com.usesenko.app.code.git.GitChange
import com.usesenko.app.code.run.BuildMachine
import com.usesenko.app.code.senko.CodeCommitIdentity
import java.util.UUID
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * Something Senko proposed that only the person's tap does: a commit, a push, a pull request, or a command on a build
 * machine (Phase 4 Task 10). The host builds every card from what the engine, the app's settings and GitHub say now
 * (never from text the model wrote, beyond the command, message, title and body it proposes, which the card shows
 * whole), under the host-minted key of the tool call that asked (CodeCardStore.mint). The tool call only makes the card;
 * the action runs from the card's own button (CodeActionCards.confirm), on the main thread, for exactly what the card
 * shows, once. Kept in `cards.json` with the call's other cards; a card read back from an earlier launch is [State.RESTORED]
 * and does nothing until it is built again from what is true now (Check again). [note] and [result] are host codes, never
 * free text: the card draws them in the person's language (CodeActionNotes). iOS twin: Code/Senko/Cards/CodeActionCard.swift.
 */
@Serializable
data class CodeActionCard(
    val kind: Kind,
    val state: State,
    /**
     * Goes up with each rebuild (Check again, or what it showed changed under it): a tap carries the version it was
     * drawn from, and the whole card must be read again.
     */
    val version: Int = 0,
    val commit: Commit? = null,
    val push: Push? = null,
    val pullRequest: PullRequest? = null,
    val machineRun: MachineRun? = null,
    /** What the card says about its state (why it is blocked or failed): a [CodeActionNotes] code. */
    val note: String? = null,
    /** What came of it: the commit's id, the pushed commit, the pull request's number, the run's exit code. */
    val result: String? = null,
    /** The agent's run had ended when the person tapped: what came of it reaches the model with the next message. */
    val afterRun: Boolean = false,
    /**
     * A commit card over a merge started outside Senko (a `.git/MERGE_HEAD` the engine didn't record): it shows no parents
     * and offers only Discard outside merge state (the person's tap) and Dismiss.
     */
    val outsideMerge: Boolean = false,
    /**
     * A push card's answer from the remote, after the person's Check what will be sent: what the push would send. Push is
     * on only with one, for exactly the head it was checked for.
     */
    val pushCheck: PushCheck? = null,
    /**
     * What changed since an earlier version of this card was on screen (a rebuild after `stale`, Check again, the
     * remote's answer to Check what will be sent): one of the CHANGED_ codes, or null for a card as first made. The card
     * says so, and its button waits out CodeActionCards.REARM_MILLIS from when the new content was first laid out.
     */
    val changed: String? = null,
) {
    @Serializable
    enum class Kind(val family: String) {
        @SerialName("commit") COMMIT("commit"),
        @SerialName("push") PUSH("push"),
        @SerialName("pullRequest") PULL_REQUEST("pr"),
        @SerialName("machineRun") MACHINE_RUN("machine"),
    }

    @Serializable
    enum class State {
        /** Waiting for the person: the main button is on once the whole card has been on screen. */
        @SerialName("ready") READY,
        /** The person's tap is being carried out. */
        @SerialName("working") WORKING,
        @SerialName("done") DONE,
        /** The person said no (Cancel, Don't run), or dismissed a blocked card. */
        @SerialName("declined") DECLINED,
        @SerialName("failed") FAILED,
        /** It can't be done as shown: the only buttons are Dismiss (and, over an outside merge, Discard outside merge state). */
        @SerialName("blocked") BLOCKED,
        /** From an earlier launch: nothing on it acts until Check again builds it from what is true now. */
        @SerialName("restored") RESTORED,
    }

    @Serializable
    data class Commit(
        /** The message the commit gets: Senko's, as the person edited it (read from the store at the tap). */
        val message: String,
        val author: CodeCommitIdentity,
        /** The checked-out branch; null when HEAD is detached. */
        val branch: String?,
        /** The tree the index holds (the engine's dry run): the commit is made for exactly this tree. */
        val tree: String,
        /** The parents in order (the engine's own: HEAD's commit, then each merged one); two or more is a merge. */
        val parents: List<String>,
        val files: List<File>,
        val filesTruncated: Boolean = false,
    ) {
        val isMerge: Boolean get() = parents.size > 1

        @Serializable
        data class File(val path: String, val change: GitChange)
    }

    @Serializable
    data class Push(
        /** The remote's name and the URL the app stores for it (CodeProjectSettings.remotes), re-read at the tap. */
        val remoteName: String,
        val url: String,
        val branch: String,
        /** The branch's commit: exactly this is pushed (`expect`). */
        val head: String,
        val setUpstream: Boolean,
    ) {
        @Serializable
        data class Line(val oid: String, val summary: String)

        companion object {
            /** The commits a check lists at most (the engine sends up to 50). */
            const val MAX_COMMITS = 20
        }
    }

    /** What a push would send, from the remote's own answer (SE_GIT_OUTGOING), never from a ref on disk. */
    @Serializable
    data class PushCheck(
        /** The remote's branch as the remote answered; null when it has no such branch. */
        val remoteOid: String?,
        /** "new", "ahead", "upToDate" or "diverged". */
        val state: String,
        val commits: List<Push.Line>,
        val count: Int,
        val countExact: Boolean,
        /** The local commit the check was made for (the card's head then). */
        val checkedHead: String,
        /**
         * The engine's name for this answer: Push sends only if the list worked out again just before sending has the same
         * one (SE_GIT_PUSH `outgoing`). Null on a card saved before it existed: such a card checks again first.
         */
        val digest: String? = null,
    ) {
        /** Push may go: the remote has the branch's past only, or no such branch. */
        val allowsPush: Boolean get() = state == "new" || state == "ahead"

        /** Commits sent but not listed (0 when all are listed and the count is exact). */
        val unlisted: Int get() = (count - commits.size).coerceAtLeast(0)
    }

    @Serializable
    data class PullRequest(
        /** The github.com repository of the stored remote. */
        val owner: String,
        val repo: String,
        val remoteName: String,
        /** The branch, and the commit it is at here and on GitHub. */
        val head: String,
        val headOid: String,
        /** Editable: read from the store at the tap. */
        val base: String,
        val title: String,
        val body: String,
        /** The branches the base may be (the repository's default first). */
        val bases: List<String>,
    )

    @Serializable
    data class MachineRun(
        /** The machine's id (a UUID string). */
        val machine: String,
        /** The machine as it was when the card was made: a change to any of it stops the card. */
        val name: String,
        val host: String,
        val port: Int,
        val user: String,
        val workFolder: String,
        /** The command exactly as it runs there, byte for byte. */
        val command: String,
        /** BuildMachineStore.keyEpoch when the card was made: a host key trusted or forgotten since stops the card. */
        val keyEpoch: Int,
    ) {
        val machineId: UUID? get() = runCatching { UUID.fromString(machine) }.getOrNull()

        val address: String
            get() = BuildMachine(machineId ?: UUID(0, 0), name, host, port, user, workFolder).address

        fun matches(machine: BuildMachine): Boolean =
            machine.id == machineId && machine.name == name && machine.host == host && machine.port == port &&
                machine.user == user && machine.workFolder == workFolder

        companion object {
            fun of(machine: BuildMachine, command: String, keyEpoch: Int) = MachineRun(
                machine.id.toString(), machine.name, machine.host, machine.port, machine.user, machine.workFolder, command, keyEpoch)
        }
    }

    companion object {
        /** The commit's files, tree or parents changed (rebuilt). */
        const val CHANGED_COMMIT = "commit"
        /** The push's remote, branch or commit changed (rebuilt: back to the first step). */
        const val CHANGED_PUSH = "push"
        /** The remote's answer arrived: the commits to send are shown now. */
        const val CHANGED_COMMITS = "commits"
        /** The pull request's branch, commit or base changed (rebuilt). */
        const val CHANGED_PULL_REQUEST = "pullRequest"
        /** The machine or the command changed (rebuilt). */
        const val CHANGED_MACHINE = "machine"

        fun changedOf(kind: Kind): String = when (kind) {
            Kind.COMMIT -> CHANGED_COMMIT
            Kind.PUSH -> CHANGED_PUSH
            Kind.PULL_REQUEST -> CHANGED_PULL_REQUEST
            Kind.MACHINE_RUN -> CHANGED_MACHINE
        }

        /** The key the read-to-end gate uses: one per version, so a rebuilt card is read again. */
        fun readKey(cardKey: String, version: Int): String = "$cardKey#$version"
    }
}
