package com.usesenko.app.backup

import android.content.Context
import java.io.File

/**
 * Removes what the retired remote backup destinations (rclone: SMB / WebDAV /
 * SFTP / S3 / FTP) left on the device: the saved server list, the encrypted
 * credentials, and the ephemeral rclone config written under cacheDir.
 *
 * Idempotent and cheap: three `stat`s on a device that never had (or already
 * dropped) the files, so it can run on every launch without a flag. The
 * shared master-key alias is deliberately left alone — other encrypted
 * preference files use it.
 */
object LegacyRemoteCleanup {
    private const val REMOTES_PREFS = "backup_rclone_remotes"
    private const val SECRETS_PREFS = "backup_rclone_secrets"
    private const val EPHEMERAL_CONFIG = "rclone-ephemeral.conf"

    fun run(context: Context) {
        val prefsDir = File(context.applicationInfo.dataDir, "shared_prefs")
        for (name in listOf(REMOTES_PREFS, SECRETS_PREFS)) {
            if (File(prefsDir, "$name.xml").exists()) context.deleteSharedPreferences(name)
        }
        File(context.cacheDir, EPHEMERAL_CONFIG).delete()
    }
}
