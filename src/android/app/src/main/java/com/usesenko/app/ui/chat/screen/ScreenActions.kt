package com.usesenko.app.ui.chat.screen

import android.content.res.Configuration

/** The composer's menus, focus and keyboard, as the screen's buttons drive them. */
internal interface ComposerChrome {
    fun dismissSlashMenu()
    fun dismissMentionMenu()
    fun setAttachMenu(open: Boolean)
    fun setChatMenu(open: Boolean)
    fun hideKeyboard()
    fun clearFocus()
}

internal object ComposerChromeRules {

    /**
     * After a send the keyboard goes away, except with a hardware keyboard attached: its user
     * expects to type on (Configuration's qwerty + keys-exposed, live as covers fold or BT connects).
     */
    fun hasHardwareKeyboard(keyboard: Int, hardKeyboardHidden: Int): Boolean =
        keyboard == Configuration.KEYBOARD_QWERTY && hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO

    fun releaseAfterSend(hardwareKeyboard: Boolean, chrome: ComposerChrome) {
        if (hardwareKeyboard) return
        chrome.hideKeyboard()
        chrome.clearFocus()
    }

    /** "+" opens the attachment sources, putting the keyboard and the other menus away. */
    fun openAttachMenu(slashOpen: Boolean, chrome: ComposerChrome) {
        if (slashOpen) chrome.dismissSlashMenu()
        chrome.setChatMenu(false)
        chrome.hideKeyboard()
        chrome.clearFocus()
        chrome.setAttachMenu(true)
    }

    /** "…" opens the chat options. */
    fun openChatMenu(slashOpen: Boolean, chrome: ComposerChrome) {
        if (slashOpen) chrome.dismissSlashMenu()
        chrome.setAttachMenu(false)
        chrome.setChatMenu(true)
    }

    /** Back, or a finger landing on the transcript, closes whichever composer menu is open. */
    fun dismissMenus(slashOpen: Boolean, mentionOpen: Boolean, chrome: ComposerChrome) {
        if (slashOpen) chrome.dismissSlashMenu()
        if (mentionOpen) chrome.dismissMentionMenu()
    }
}

/** What the mic button changes when it switches modes. */
internal interface VoiceModeEffects {
    fun closeMenus(slashOpen: Boolean)
    fun stopCapture()
    fun setVoiceActive(active: Boolean)
    fun saveTextMode()
    fun setVoiceUsed(used: Boolean)
    fun refreshEngines()
    fun markEnteredFromText()
}

internal object VoiceModeSwitch {

    /**
     * Leaving voice keeps the transcript and records text as the composer's mode; entering it gives
     * every engine a fresh start and marks the composition as voice (the next send commits it).
     */
    fun press(toggle: VoiceRules.Toggle, slashOpen: Boolean, fx: VoiceModeEffects) {
        fx.closeMenus(slashOpen)
        when (toggle) {
            is VoiceRules.Toggle.ToKeyboard -> {
                if (toggle.stopCapture) fx.stopCapture()
                fx.setVoiceActive(false)
                fx.saveTextMode()
                fx.setVoiceUsed(false)
            }
            VoiceRules.Toggle.ToVoice -> {
                fx.refreshEngines()
                fx.setVoiceUsed(true)
                fx.markEnteredFromText()
                fx.setVoiceActive(true)
            }
        }
    }
}

/** The input-mode memory a send commits: voice if this composition used the mic, text otherwise. */
internal interface InputModeEffects {
    fun saveMode(voice: Boolean)
    fun resetVoiceUsed()
    fun mineVocabulary()
}

internal object InputModeNote {
    fun onSend(voiceUsed: Boolean, fx: InputModeEffects) {
        fx.saveMode(voiceUsed)
        fx.resetVoiceUsed()
        // A committed message is when typed vocabulary is mined (consent-gated, throttled inside).
        fx.mineVocabulary()
    }
}

/** Moving the composer's draft to another chat. */
internal interface MoveDraftEffects {
    fun stash(targetId: String)
    fun clearInput()
    fun clearAttachments()
    fun clearShareFlag()
    fun closeSheet()
    fun navigate(targetId: String)
}

internal object MoveDraft {
    fun choose(targetId: String, fx: MoveDraftEffects) {
        fx.stash(targetId)
        fx.clearInput()
        fx.clearAttachments()
        fx.clearShareFlag()
        fx.closeSheet()
        fx.navigate(targetId)
    }
}

/** A share's items landing in this chat. */
internal interface ShareIntakeEffects {
    fun setInput(text: String)
    fun addStagedFile(name: String)
    fun markInjected()
    fun cleanStagedFiles()
}

internal object ShareIntake {
    /** Folds the items into [draft] in order, then marks the draft shared and frees the staging area. */
    fun take(draft: String, items: List<DraftIntake.Shared>, fx: ShareIntakeEffects): String {
        val result = DraftIntake.takeShare(draft, items, onText = fx::setInput, onFile = fx::addStagedFile)
        fx.markInjected()
        fx.cleanStagedFiles()
        return result
    }
}
