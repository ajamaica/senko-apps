package com.usesenko.app.ui.voice

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import com.usesenko.app.SenkoApp
import com.usesenko.app.speech.RecognitionState
import com.usesenko.app.ui.theme.SenkoSpace
import com.usesenko.app.ui.theme.SenkoTheme

/**
 * Debug builds only. Shows Voice's banners with made-up state, so each can be looked at and screenshotted without
 * the microphone, a permission prompt or a model download:
 *
 *   adb shell am start -n com.usesenko.app/.ui.voice.VoicePlaygroundActivity --es show consent [--es theme dark]
 *
 * `show`: permission, consent, downloading, error, or all (the four, one under another); `conversation` is the
 * Translate tab with a made-up conversation held in memory (scroll it up for the jump-to-bottom button). The mic and
 * the banners' buttons do nothing.
 */
class VoicePlaygroundActivity : ComponentActivity() {
    private var conversation: VoiceWorkspaceModel? = null

    override fun onDestroy() {
        conversation?.close()
        super.onDestroy()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val show = intent.getStringExtra("show") ?: "all"
        val dark = intent.getStringExtra("theme") == "dark"
        if (show == "conversation") {
            val model = VoiceWorkspaceModel(application as SenkoApp, VoiceMode.TRANSLATE).also { conversation = it }
            sample.forEachIndexed { index, (source, translated) ->
                val side = if (index % 2 == 0) SIDE_A else SIDE_B
                model.turns += VoiceTurn(index.toLong() + 1, side, if (side == SIDE_A) "en-US" else "es-ES",
                    if (side == SIDE_A) "es-ES" else "en-US", source, translated)
            }
            setContent {
                SenkoTheme(darkTheme = dark) {
                    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                        Box(Modifier.fillMaxSize().systemBarsPadding()) {
                            VoiceTranslateTab(model, listOf("en-US", "es-ES"), { it }, RecognitionState.IDLE,
                                onMic = {}, onTypingChanged = {}, messages = {})
                        }
                    }
                }
            }
            return
        }
        setContent {
            SenkoTheme(darkTheme = dark) {
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    Column(Modifier.statusBarsPadding().padding(top = SenkoSpace.s24),
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(SenkoSpace.s16)) {
                        for (kind in if (show == "all") listOf("permission", "consent", "downloading", "error") else listOf(show)) {
                            VoiceMessageBanners(
                                permissionDenied = kind == "permission",
                                consentLanguage = "ja".takeIf { kind == "consent" },
                                downloading = "ja".takeIf { kind == "downloading" },
                                errorText = "Couldn't reach the speech service. Check your connection and try again.".takeIf { kind == "error" },
                                onOpenSettings = {}, onAnswerDownload = {}, onDismissError = {},
                            )
                        }
                    }
                }
            }
        }
    }
}

private val sample = listOf(
    "Where is the museum?" to "¿Dónde está el museo?",
    "Está a dos calles, junto a la plaza." to "It's two streets away, next to the square.",
    "What time does it open?" to "¿A qué hora abre?",
    "Abre a las diez y cierra a las seis." to "It opens at ten and closes at six.",
    "How much are the tickets?" to "¿Cuánto cuestan las entradas?",
    "Doce euros cada una." to "Twelve euros each.",
    "Is there a café inside?" to "¿Hay una cafetería dentro?",
    "Sí, en el segundo piso." to "Yes, on the second floor.",
    "Thank you very much." to "Muchas gracias.",
    "De nada, que lo disfruten." to "You're welcome, enjoy it.",
)
