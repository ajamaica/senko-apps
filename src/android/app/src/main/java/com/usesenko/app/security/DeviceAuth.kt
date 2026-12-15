package com.usesenko.app.security

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import androidx.annotation.VisibleForTesting
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.sync.Mutex

/** Fingerprint or face, falling back to the screen lock. */
object DeviceAuth {
    private val inFlight = Mutex()

    @Volatile internal var pending: CompletableDeferred<Boolean>? = null

    /** Device tests answer here instead of at a sensor. */
    @VisibleForTesting @Volatile var testResult: Boolean? = null

    /** False only with no screen lock set, so nothing could unlock. */
    fun isAvailable(context: Context): Boolean =
        context.getSystemService(KeyguardManager::class.java).isDeviceSecure

    /** True if the user authenticated. A cancelled prompt, or one already showing, is false. */
    suspend fun authenticate(context: Context, title: String): Boolean {
        testResult?.let { return it }
        if (!inFlight.tryLock()) return false
        try {
            val result = CompletableDeferred<Boolean>()
            pending = result
            val intent = Intent(context, DeviceAuthActivity::class.java).putExtra(DeviceAuthActivity.EXTRA_TITLE, title)
            if (context !is Activity) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            return result.await()
        } finally {
            pending = null
            inFlight.unlock()
        }
    }
}

/** Hosts the system prompt, which needs a FragmentActivity, for any caller. */
class DeviceAuthActivity : FragmentActivity() {
    private fun finishWith(result: Boolean) {
        DeviceAuth.pending?.complete(result)
        finish()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val prompt = BiometricPrompt(this, ContextCompat.getMainExecutor(this), object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) = finishWith(true)
            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) = finishWith(false)
        })
        // The rebuilt prompt above reattaches to one that survived a recreation.
        if (savedInstanceState != null) return
        prompt.authenticate(
            BiometricPrompt.PromptInfo.Builder()
                .setTitle(intent.getStringExtra(EXTRA_TITLE).orEmpty())
                .setAllowedAuthenticators(BIOMETRIC_WEAK or DEVICE_CREDENTIAL)
                .build(),
        )
    }

    override fun onDestroy() {
        // Also when the system destroys it unasked, or the caller would wait forever.
        if (!isChangingConfigurations) DeviceAuth.pending?.complete(false)
        super.onDestroy()
    }

    companion object {
        const val EXTRA_TITLE = "title"
    }
}
