package com.usesenko.app.browser

import android.content.Context
import com.usesenko.app.R
import com.usesenko.app.browser.ask.BrowserAsk
import com.usesenko.app.i18n.LocaleWrap
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.offload.OffloadPermissionManager.ActionConfirmation
import com.usesenko.app.ui.browser.BrowserInputResolver
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.withTimeoutOrNull

// The browser confirmations (spec 2026-11-25 §4.4, user decision A): every tab Senko drives, in any chat, panel open or
// not, asks the user before Senko submits, pays or signs in, sends data with a non-GET fetch, clears data or history, or
// closes the other tabs. BrowserTabPool.execute asks inside the tab's lane, right before the action runs (R14 C1); the
// Browser editor host asks for its destructive actions. The user's own actions (*FromUI, the panel) never go through
// here. iOS twin: SenkoBrowser/BrowserActionGuard.swift.
//
// A script (execute_js) asks on its card only in the Browser's own chat (a pool that followsVisibleTab). In every other
// chat it follows the "Website scripts" row in Settings > Permissions (OffloadPermissionManager.BROWSER_SCRIPT_TOOL):
// Allow, the default, runs it unasked; Ask first asks once for the chat; Don't allow refuses it.

/** What Senko is about to do that needs the user's yes. */
sealed interface BrowserConfirmationReason {
    /** A click or Enter that submits a form; [label] is the submit control's label when known. */
    data class Submit(val label: String?, val host: String) : BrowserConfirmationReason
    /** A click or Enter on a form with a password or payment field (ruling R9), submitting or not. */
    data class Sensitive(val host: String) : BrowserConfirmationReason
    /** `execute_js`: script can submit, POST or click in ways the submit check can't see. */
    data class Script(val host: String) : BrowserConfirmationReason
    /** A `fetch` whose method isn't GET or HEAD (dormant: Android's fetch only GETs, R13). */
    data class NetworkWrite(val method: String, val host: String) : BrowserConfirmationReason
    data object ClearData : BrowserConfirmationReason
    data object ClearHistory : BrowserConfirmationReason
    data class CloseOtherTabs(val count: Int) : BrowserConfirmationReason
}

/** The user's answer. There is no "always allow". */
enum class BrowserConfirmationAnswer {
    ALLOWED,
    DECLINED,
    /** Nobody answered within the time to answer (120 s from when the card showed): counts as Don't allow. */
    UNANSWERED,
}

/** Asks the user. The app's is [BrowserActionGuard.offloadConfirmer]; tests pass a fake. Cancellable: a stopped run's card goes away. */
fun interface BrowserActionConfirmer {
    suspend fun confirm(reason: BrowserConfirmationReason): BrowserConfirmationAnswer
}

object BrowserActionGuard {
    /** How long a card waits for an answer once it shows. */
    const val TIMEOUT_MS = OffloadPermissionManager.CONFIRMATION_TIMEOUT_MS
    /**
     * How long a card may wait in the confirmation queue before it would show: [OffloadPermissionManager.confirmAnswer]'s
     * not-after (shownWithin), which is the same [TIMEOUT_MS] the confirmer gives it. Past it the card never shows and
     * the answer is unanswered.
     */
    const val QUEUE_MS = TIMEOUT_MS

    /** Whether the intent must be read first (a click, or a type; the intent is null for a type that doesn't press Enter). */
    fun needsIntent(input: BrowserActionInput): Boolean = input.action == BrowserAction.CLICK || input.action == BrowserAction.TYPE

    /** Whether [input] may ask at all; everything else (reading, scrolling, navigating, tabs) runs unasked. */
    fun mayAsk(input: BrowserActionInput): Boolean =
        input.action == BrowserAction.EXECUTE_JS || input.action == BrowserAction.FETCH || needsIntent(input)

    /**
     * Why [input] must ask first, or null when it runs unasked. In order: `execute_js` always asks; `fetch` asks when its
     * method isn't GET or HEAD (none counts as GET); a click or Enter asks when its intent is sensitive ([Sensitive][BrowserConfirmationReason.Sensitive])
     * or submits ([Submit][BrowserConfirmationReason.Submit], also for [BrowserSubmitIntent.UNKNOWN]).
     */
    fun reason(input: BrowserActionInput, intent: BrowserSubmitIntent?, pageHost: String): BrowserConfirmationReason? = when (input.action) {
        BrowserAction.EXECUTE_JS -> BrowserConfirmationReason.Script(pageHost)
        BrowserAction.FETCH -> {
            val method = (input.method ?: "GET").trim().uppercase()
            if (method.isEmpty() || method == "GET" || method == "HEAD") null
            else BrowserConfirmationReason.NetworkWrite(method, input.url?.let(::displayHost)?.ifEmpty { null } ?: pageHost)
        }
        else -> when {
            intent == null || !needsIntent(input) -> null
            intent.sensitive -> BrowserConfirmationReason.Sensitive(pageHost)
            intent.submits -> BrowserConfirmationReason.Submit(intent.label, pageHost)
            else -> null
        }
    }

    /** The tool result for an action the user didn't allow (contract `results.declined` / `results.unanswered`); null when allowed. */
    fun refusal(answer: BrowserConfirmationAnswer): BrowserActionResult? = when (answer) {
        BrowserConfirmationAnswer.ALLOWED -> null
        BrowserConfirmationAnswer.DECLINED -> BrowserActionResult(BrowserAsk.Outcome.DECLINED, success = false)
        BrowserConfirmationAnswer.UNANSWERED -> BrowserActionResult(BrowserAsk.Outcome.UNANSWERED, success = false)
    }

    private val webPrefixes = listOf("http://", "https://", "senko://")

    /**
     * The refusal for a Senko `navigate` or `new_tab` whose address isn't a web page (ruling R15), or null when it may
     * load. An allow-list on exactly the string [BrowserUseManager.loadTarget] loads (normalized like Chromium): it must
     * start, in any case, with http://, https:// or senko:// (the chat's guest files), or be about:blank. An address
     * without "://" gets https:// from loadTarget, so it loads as a web address. Worded as iOS's browser_use navigate
     * (BrowserUseManager+Actions.swift). The user's own address bar is unchanged.
     */
    fun schemeRefusal(input: BrowserActionInput): BrowserActionResult? {
        if (input.action != BrowserAction.NAVIGATE && input.action != BrowserAction.NEW_TAB) return null
        val url = input.url ?: return null
        if (BrowserUseManager.normalizedURL(url).isEmpty()) return null
        val target = BrowserUseManager.loadTarget(url)
        if (webPrefixes.any { target.startsWith(it, ignoreCase = true) } || target.equals("about:blank", ignoreCase = true)) return null
        val scheme = target.substringBefore(':').lowercase()
        return BrowserActionResult.error("Unsupported URL scheme '$scheme'. ${input.action.value} opens http, https and senko URLs only.")
    }

    /** The host a page shows, as the card names it: "" for no page or about:blank (iOS: BrowserTabPool.pageHost). */
    fun pageHost(page: String): String = if (page.isEmpty() || page == "about:blank") "" else displayHost(page)

    /** iOS's BrowserInputResolver.displayHost: the host without www., or the whole text when it has none. */
    private fun displayHost(url: String): String = (BrowserInputResolver.host(url) ?: url).removePrefix("www.")

    /**
     * Whether [page] is a file Senko keeps in the chat's own workspace (`senko://workspace/...`): a page it wrote itself,
     * such as a game it is testing. A script Senko runs there asks nobody: the page's code is already Senko's, and the
     * page reaches no account. Attachments and shared files are the user's and still ask. iOS: BrowserActionGuard.isOwnPage.
     */
    fun isOwnPage(page: String): Boolean = page.startsWith("senko://workspace/", ignoreCase = true)

    /** What the model reads when the "Website scripts" permission keeps a script from running. */
    const val SCRIPT_REFUSED =
        "The user doesn't allow scripts on web pages in this chat. They can change it: [Open Permissions](senko://settings/permissions)"

    /**
     * The result for the "Website scripts" permission's [answer] in a chat outside the Browser's own: null when the
     * script may run (true), [SCRIPT_REFUSED] when the row or the user says no (false), unanswered when nobody answered
     * the ask or the run stopped meanwhile (null).
     */
    suspend fun scriptRefusal(answer: Boolean?): BrowserActionResult? = when {
        !currentCoroutineContext().isActive || answer == null -> refusal(BrowserConfirmationAnswer.UNANSWERED)
        answer -> null
        else -> BrowserActionResult(SCRIPT_REFUSED, success = false)
    }

    /** The tab an action was resolved to, as the check reads it. */
    interface Target {
        /** Whether the tab shows one of the chat's own workspace pages now ([isOwnPage]). */
        suspend fun ownPage(): Boolean = false
        /** The host the tab shows now ([pageHost]). */
        suspend fun host(): String
        /** The submit intent of [input] on the tab's page now ([BrowserUseManager.submitIntent]). */
        suspend fun submitIntent(input: BrowserActionInput): BrowserSubmitIntent?
        /** Still the open tab the action was resolved to: not closed, not replaced. */
        fun isOpen(): Boolean
    }

    /**
     * Null when [input] may run on [target]: it needs no yes, or the user allowed it. Otherwise the declined or unanswered
     * result. Called inside the tab's lane, after every earlier action on the tab ran, so the intent sees the page this
     * action will hit. After an Allow the action still doesn't run when the run stopped meanwhile (unanswered), or the tab
     * is gone, now shows another host than the card named, or the page changed under the card so the click or Enter would
     * now do something else (declined). The intent is read again for that: a re-laid-out page or a changed DOM can put
     * another control under the same selector or point. The Allow is bound to the control the card was about: only the
     * same reason and the same intent (submits, sensitive and the control's label, kept for a sensitive non-submit too
     * though its card doesn't show it) run, so "Show password" turning into "Sign in" in a login form, both
     * [Sensitive][BrowserConfirmationReason.Sensitive], is declined. A changed read declines and never asks a second
     * time, so the user gets no surprise second card.
     *
     * [scriptRule] is set in every chat but the Browser's own: a script on a page that isn't the chat's own is its to
     * decide (the "Website scripts" permission row), not a card's. It answers null when the script may run.
     */
    suspend fun check(
        input: BrowserActionInput,
        target: Target,
        confirmer: BrowserActionConfirmer,
        scriptRule: (suspend () -> BrowserActionResult?)? = null,
    ): BrowserActionResult? {
        if (!mayAsk(input)) return null
        if (input.action == BrowserAction.EXECUTE_JS && target.ownPage()) return null
        if (input.action == BrowserAction.EXECUTE_JS && scriptRule != null) return scriptRule()
        val host = target.host()
        val intent = if (needsIntent(input)) target.submitIntent(input) else null
        val reason = reason(input, intent, host) ?: return null
        refusal(confirmer.confirm(reason))?.let { return it }
        if (!currentCoroutineContext().isActive) return refusal(BrowserConfirmationAnswer.UNANSWERED)
        if (!target.isOpen() || target.host() != host) return refusal(BrowserConfirmationAnswer.DECLINED)
        if (needsIntent(input)) {
            val now = target.submitIntent(input)
            if (!currentCoroutineContext().isActive) return refusal(BrowserConfirmationAnswer.UNANSWERED)
            if (!target.isOpen() || now != intent || reason(input, now, target.host()) != reason) {
                return refusal(BrowserConfirmationAnswer.DECLINED)
            }
        }
        return null
    }

    /**
     * The card for [reason] (user-facing; [text] is getString, [plural] is getQuantityString). The iOS table:
     *
     * | reason                     | title                                    | subject  | detail                         |
     * |----------------------------|------------------------------------------|----------|--------------------------------|
     * | Submit(label, host)        | Allow Senko to submit this form?         | host     | label (trimmed), else host     |
     * | Sensitive(host)            | Allow Senko to pay or sign in on {host}? | host     | host                           |
     * | Script(host)               | Allow Senko to run a script on {host}?   | host     | host                           |
     * | NetworkWrite(method, host) | Allow Senko to send data to {host}?      | host     | method ("POST")                |
     * | ClearData                  | Clear browsing data?                     | Browser  | History, cookies and site data |
     * | ClearHistory               | Clear history?                           | Browser  | Browsing history               |
     * | CloseOtherTabs(count)      | Close {count} other tabs?                | Browser  | Only the front tab stays open. |
     *
     * app is always "Browser"; an empty host reads "this page". The dialog hides a detail equal to the subject.
     */
    fun card(
        reason: BrowserConfirmationReason,
        text: (Int, Array<out Any>) -> String,
        plural: (Int, Int, Array<out Any>) -> String,
    ): ActionConfirmation {
        fun s(id: Int, vararg args: Any) = text(id, args)
        val app = s(R.string.document_app_browser)
        fun shown(host: String) = host.ifEmpty { s(R.string.browser_confirm_this_page) }
        return when (reason) {
            is BrowserConfirmationReason.Submit -> {
                val h = shown(reason.host)
                ActionConfirmation(s(R.string.browser_confirm_submit_title), app, h, reason.label?.trim()?.ifEmpty { null } ?: h)
            }
            is BrowserConfirmationReason.Sensitive -> shown(reason.host).let { h -> ActionConfirmation(s(R.string.browser_confirm_sensitive_title, h), app, h, h) }
            is BrowserConfirmationReason.Script -> shown(reason.host).let { h -> ActionConfirmation(s(R.string.browser_confirm_script_title, h), app, h, h) }
            is BrowserConfirmationReason.NetworkWrite ->
                shown(reason.host).let { h -> ActionConfirmation(s(R.string.browser_confirm_network_title, h), app, h, reason.method) }
            BrowserConfirmationReason.ClearData ->
                ActionConfirmation(s(R.string.browser_confirm_clear_data_title), app, app, s(R.string.browser_confirm_clear_data_detail))
            BrowserConfirmationReason.ClearHistory ->
                ActionConfirmation(s(R.string.browser_confirm_clear_history_title), app, app, s(R.string.browser_confirm_clear_history_detail))
            is BrowserConfirmationReason.CloseOtherTabs ->
                ActionConfirmation(plural(R.plurals.browser_confirm_close_others_title, reason.count, arrayOf(reason.count)), app, app, s(R.string.browser_confirm_close_others_detail))
        }
    }

    /**
     * The app's confirmer (ruling R3): the reason's card in the app's language on the offload dialog host, queued with the
     * permission requests, [TIMEOUT_MS] from when it shows.
     */
    fun offloadConfirmer(context: Context): BrowserActionConfirmer {
        val app = context.applicationContext
        return BrowserActionConfirmer { reason ->
            val localized = LocaleWrap.localized(app)
            val card = card(
                reason,
                text = { id, args -> localized.getString(id, *args) },
                plural = { id, count, args -> localized.resources.getQuantityString(id, count, *args) },
            )
            OffloadPermissionManager.confirmAnswer(card, TIMEOUT_MS)
        }
    }
}

/**
 * One action at a time per tab: callers on the shared pool would otherwise interleave on one page. The intent is read and
 * the card asked inside the lane, right before the action (R14 C1), so a card holds its tab: another action on it waits up
 * to [busyWaitMs] and then gets the busy error. iOS twin: the tab's serial gate in BrowserTabPool+Execute.swift.
 */
internal class BrowserTabLanes(private val busyWaitMs: Long) {
    private val locks = ConcurrentHashMap<Int, Mutex>()

    /**
     * Runs Senko's [input] on tab [id] holding its lane: [enter], the confirmation ([BrowserActionGuard.check] on [target],
     * with its [scriptRule]), then [act]; [exit] runs once [enter] did, however it ends. A refusal comes back with the
     * tab's id. [stop], read before the check and again before [act], ends it with its result instead (the checkout hold).
     * Null when the lane stayed busy for [busyWaitMs] (nothing ran).
     */
    suspend fun run(
        id: Int,
        input: BrowserActionInput,
        target: BrowserActionGuard.Target,
        confirmer: BrowserActionConfirmer,
        scriptRule: (suspend () -> BrowserActionResult?)? = null,
        stop: () -> BrowserActionResult? = { null },
        enter: suspend () -> Unit = {},
        exit: () -> Unit = {},
        act: suspend () -> BrowserActionResult,
    ): BrowserActionResult? {
        val held = hold(id) {
            try {
                enter()
                stop()
                    ?: BrowserActionGuard.check(input, target, confirmer, scriptRule)?.copy(tabId = id)
                    ?: stop()
                    ?: act()
            } finally {
                exit()
            }
        }
        return held?.value
    }

    /** What [block] returned. A box, so a [block] that returns null still reads as "ran". */
    class Held<T>(val value: T)

    /**
     * Runs [block] holding tab [id]'s lane, after every Senko action ahead on it: also for the Ask panel's fill_form,
     * which must not change a form whose submit waits on a card. Null when the lane stayed busy for [busyWaitMs] (nothing
     * ran).
     */
    suspend fun <T> hold(id: Int, block: suspend () -> T): Held<T>? {
        val lock = locks.getOrPut(id) { Mutex() }
        if (withTimeoutOrNull(busyWaitMs) { lock.lock() } == null) return null
        try {
            return Held(block())
        } finally {
            lock.unlock()
        }
    }
}
