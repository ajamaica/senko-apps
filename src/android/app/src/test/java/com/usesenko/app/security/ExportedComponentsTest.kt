package com.usesenko.app.security

import java.io.File
import javax.xml.parsers.DocumentBuilderFactory
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.w3c.dom.Element

/**
 * The manifest's entry points from other apps. Each exported component was reviewed for what an outside caller can
 * make Senko do; a new one, or one that becomes exported, fails here until it has been reviewed too.
 */
class ExportedComponentsTest {
    private val android = "http://schemas.android.com/apk/res/android"
    private val components: List<Element> by lazy {
        val factory = DocumentBuilderFactory.newInstance().apply { isNamespaceAware = true }
        val document = factory.newDocumentBuilder().parse(File("src/main/AndroidManifest.xml"))
        val application = document.getElementsByTagName("application").item(0) as Element
        (0 until application.childNodes.length).map { application.childNodes.item(it) }
            .filterIsInstance<Element>()
            .filter { it.tagName in setOf("activity", "activity-alias", "service", "receiver", "provider") }
    }
    private fun Element.name() = getAttributeNS(android, "name")
    private fun Element.filters() = getElementsByTagName("intent-filter").length
    private fun Element.exported(): Boolean = when (getAttributeNS(android, "exported")) {
        "true" -> true
        "false" -> false
        else -> filters() > 0 // the platform's default before API 31; the build requires the attribute since.
    }
    private fun component(name: String) = components.single { it.name() == name }

    @Test fun theSavedWebAppScreenIsNotAnEntryPoint() {
        // Pinned launcher shortcuts start it as Senko itself (ShortcutManager, API 25+), so it needs no export.
        val screen = component(".webapp.WebAppActivity")
        assertFalse(screen.exported())
        assertEquals(0, screen.filters())
    }

    @Test fun theAlarmReceiverTakesOnlyTheSystemsBroadcasts() {
        // Boot is sent by the system and alarms by Senko's own pending intents; neither needs an export.
        assertFalse(component(".offload.AlarmReceiver").exported())
    }

    @Test fun everyExportedComponentIsOneThatWasReviewed() {
        val exported = components.filter { it.exported() }.map { it.name() }.toSet()
        assertEquals(
            setOf(
                ".office.sheets.SheetsOpenActivity", ".MainActivity",
                ".MainActivityIconAuto", ".MainActivityIconLight", ".MainActivityIconDark", ".MainActivityIconSenko",
                ".share.ShareReceiverActivity", ".auth.OAuthRedirectActivity", ".system.AssistEntryActivity",
                ".system.NewChatTileService", ".system.VoiceChatTileService", ".system.CameraChatTileService",
                ".offload.SenkoNotificationListenerService", "rikka.shizuku.ShizukuProvider",
                ".providers.SenkoDocumentsProvider",
            ),
            exported,
        )
    }

    @Test fun exportedServicesAndProvidersAreHeldBySystemPermissions() {
        val held = mapOf(
            ".system.NewChatTileService" to "android.permission.BIND_QUICK_SETTINGS_TILE",
            ".system.VoiceChatTileService" to "android.permission.BIND_QUICK_SETTINGS_TILE",
            ".system.CameraChatTileService" to "android.permission.BIND_QUICK_SETTINGS_TILE",
            ".offload.SenkoNotificationListenerService" to "android.permission.BIND_NOTIFICATION_LISTENER_SERVICE",
            "rikka.shizuku.ShizukuProvider" to "android.permission.INTERACT_ACROSS_USERS_FULL",
            ".providers.SenkoDocumentsProvider" to "android.permission.MANAGE_DOCUMENTS",
        )
        for ((name, permission) in held) assertEquals(name, permission, component(name).getAttributeNS(android, "permission"))
    }
}
