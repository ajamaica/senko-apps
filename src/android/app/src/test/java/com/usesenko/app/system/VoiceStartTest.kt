package com.usesenko.app.system

import com.usesenko.app.deeplink.DeepLinkAction
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Voice mode starts the microphone by itself only for Senko's own entry points; a link from outside only offers it. */
class VoiceStartTest {
    @Test fun aTicketMintedInsideTheAppIsAcceptedOnce() {
        val ticket = VoiceStart.mint()
        assertTrue(VoiceStart.redeem(ticket))
        assertFalse("used up", VoiceStart.redeem(ticket))
    }

    @Test fun anythingElseIsNotATicket() {
        VoiceStart.mint()
        assertFalse(VoiceStart.redeem(null))
        assertFalse(VoiceStart.redeem(""))
        assertFalse(VoiceStart.redeem("00000000-0000-4000-8000-000000000000"))
        assertNotEquals(VoiceStart.mint(), VoiceStart.mint())
    }

    @Test fun anOutsideVoiceLinkOpensAPlainNewChat() {
        assertEquals(DeepLinkAction.NewChat, VoiceStart.gate(DeepLinkAction.NewVoiceChat, trusted = false))
        assertEquals(DeepLinkAction.NewVoiceChat, VoiceStart.gate(DeepLinkAction.NewVoiceChat, trusted = true))
        assertEquals(DeepLinkAction.NewChat, VoiceStart.gate(DeepLinkAction.NewChat, trusted = false))
        assertEquals(DeepLinkAction.OpenSession("s"), VoiceStart.gate(DeepLinkAction.OpenSession("s"), trusted = false))
    }

    @Test fun theAssistEntryTrustsOnlyThePlatformsOwnStartWhileSenkoIsTheAssistant() {
        val assist = "android.intent.action.ASSIST"
        assertTrue(VoiceStart.assistFromSystem(assist, false, "android", roleHeld = true))
        assertTrue(VoiceStart.assistFromSystem(assist, false, "com.android.systemui", roleHeld = true))
        assertTrue("no referrer recorded", VoiceStart.assistFromSystem(assist, false, null, roleHeld = true))
        assertFalse("not the assistant", VoiceStart.assistFromSystem(assist, false, "com.android.systemui", roleHeld = false))
        assertFalse("another system app", VoiceStart.assistFromSystem(assist, false, "com.android.settings", roleHeld = true))
        assertFalse("another app", VoiceStart.assistFromSystem(assist, false, "com.example.other", roleHeld = true))
        assertFalse("a referrer the caller wrote", VoiceStart.assistFromSystem(assist, true, "android", roleHeld = true))
        assertFalse(VoiceStart.assistFromSystem("android.intent.action.VIEW", false, "android", roleHeld = true))
    }

    @Test fun aMalformedExtraIsAnUntrustedStartNotACrash() {
        // Reading the extras of a malformed intent throws; that start counts as one the caller wrote.
        assertTrue(VoiceStart.callerWroteReferrer { throw RuntimeException("bad parcel") })
        assertFalse(VoiceStart.callerWroteReferrer { false })
        assertTrue(VoiceStart.callerWroteReferrer { true })
    }

    @Test fun anOutsideCameraLinkOpensAPlainNewChat() {
        assertEquals(DeepLinkAction.NewChat, VoiceStart.gate(DeepLinkAction.NewCameraChat, trusted = false))
        assertEquals(DeepLinkAction.NewCameraChat, VoiceStart.gate(DeepLinkAction.NewCameraChat, trusted = true))
    }

    @Test fun theCameraShortcutGoesThroughSenkosOwnEntry() {
        val factory = javax.xml.parsers.DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
        val android = "http://schemas.android.com/apk/res/android"
        val shortcuts = factory.newDocumentBuilder().parse(java.io.File("src/main/res/xml/shortcuts.xml")).getElementsByTagName("shortcut")
        val camera = (0 until shortcuts.length).map { shortcuts.item(it) as org.w3c.dom.Element }
            .single { it.getAttributeNS(android, "shortcutId") == "camera_chat" }
        val target = (camera.getElementsByTagName("intent").item(0) as org.w3c.dom.Element).getAttributeNS(android, "targetClass")
        assertEquals("com.usesenko.app.system.CameraEntryActivity", target)
        val activities = factory.newDocumentBuilder().parse(java.io.File("src/main/AndroidManifest.xml")).getElementsByTagName("activity")
        val entry = (0 until activities.length).map { activities.item(it) as org.w3c.dom.Element }
            .single { it.getAttributeNS(android, "name") == ".system.CameraEntryActivity" }
        assertEquals("only Senko's own uid may start it", "false", entry.getAttributeNS(android, "exported"))
    }

    @Test fun oneTicketExtraServesEveryEntryPointUnderANeutralName() {
        assertEquals("com.usesenko.app.extra.ENTRY_TICKET", VoiceStart.EXTRA_TICKET)
    }
}
