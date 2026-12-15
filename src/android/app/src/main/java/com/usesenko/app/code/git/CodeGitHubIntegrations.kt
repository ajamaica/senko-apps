package com.usesenko.app.code.git

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import com.usesenko.app.SenkoApp
import com.usesenko.app.ui.settings.IntegrationsScreen

/**
 * Connect GitHub from Code: Settings › Integrations over the Code screen (Code runs in its own activity), the same
 * screen Settings shows. [onBack] runs when the person leaves it, so the caller reads the account again.
 */
@Composable
fun CodeIntegrationsOverlay(onBack: () -> Unit) {
    val app = LocalContext.current.applicationContext as? SenkoApp
    val environment = app?.let { runCatching { it.envVarRepository }.getOrNull() }
    val skills = app?.skillRepositoryOrNull
    if (environment == null || skills == null) {
        LaunchedEffect(Unit) { onBack() }
        return
    }
    Dialog(onDismissRequest = onBack, properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background)) {
            IntegrationsScreen(environment, skills, onBack, onEnvironmentClick = {})
        }
    }
}

/**
 * Settings › Integrations, on the GitHub row while Code is on: the scopes notice when the saved classic token lacks one
 * Code needs, asked of GitHub when the saved token changes ([fingerprint]: a digest of it, never the token itself, from
 * [codeGitHubTokenFingerprint]). Nothing shows with Code off, while signed out, or on any failure.
 */
@Composable
fun CodeGitHubIntegrationNotice(fingerprint: String?) {
    if (!com.usesenko.app.code.core.CodeFeature.isEnabled || fingerprint == null) return
    CodeGitHub.attach(LocalContext.current)
    var missing by androidx.compose.runtime.remember(fingerprint) { androidx.compose.runtime.mutableStateOf<GitHubAccount?>(null) }
    LaunchedEffect(fingerprint) {
        missing = runCatching { CodeGitHub.client().account() }.getOrNull()?.takeIf { it.missingScopes.isNotEmpty() }
    }
    missing?.let { account -> CodeGitHubScopesNotice(account.missingScopes, GitHubClient.tokenUrl(account)) }
}

/**
 * The saved GitHub token's digest for [CodeGitHubIntegrationNotice], read (decrypted) only while Code is on and off the
 * main thread; null with Code off (the public build reads nothing new) or when nothing is saved.
 */
suspend fun codeGitHubTokenFingerprint(read: () -> String?): String? {
    if (!com.usesenko.app.code.core.CodeFeature.isEnabled) return null
    return kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
        read()?.let { token -> java.security.MessageDigest.getInstance("SHA-256").digest(token.toByteArray()).joinToString("") { "%02x".format(it) } }
    }
}
