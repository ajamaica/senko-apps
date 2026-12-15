package com.usesenko.app.backup

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

/**
 * A CONSTRUCTED iOS-format package (no in-repo means produces a real iOS export with these): a member whose name
 * is not ASCII, and a control character in the device name. The expected canonical form is written out by hand
 * from iOS's `BackupManifestAuth.canonical(raw:)` (JSONSerialization, sorted keys, slashes unescaped): non-ASCII
 * left as is, U+0007 written `\u0007`. To be checked against a real iOS export on a device.
 */
class BackupManifestCanonicalFormTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun theCanonicalFormMatchesIosForNonAsciiNamesAndControlCharacters() {
        val root = tmp.newFolder()
        val kdf = BackupManifest.Encryption.KDF("pbkdf2-hmac-sha256", "AAECAwQFBgcICQoLDA0ODw==", iterations = 100_000)
        val keys = BackupCrypto.deriveKeys("made-up passphrase", kdf)
        val member = "data/memory/café ☕ メモ.md.enc"
        val memberFile = File(root, member).apply { parentFile!!.mkdirs() }
        BackupCrypto.encryptFile(tmp.newFile().apply { writeText("made-up") }, memberFile, keys.dataKey, member)
        val hash = BackupBlobStore.sha256OfFile(memberFile)
        // As iOS writes it: pretty, sorted, `" : "` separators.
        val body = { mac: String? -> """{
  "app" : {
    "build" : "1",
    "platform" : "ios",
    "version" : "2.0"
  },
  "backup_id" : "made-up",
  "device_name" : "Made\u0007Up phone",
  "encryption" : {
    "kdf" : {
      "alg" : "pbkdf2-hmac-sha256",
      "iterations" : 100000,
      "salt" : "AAECAwQFBgcICQoLDA0ODw=="
    },
    "scheme" : "senkobak-enc/1",
    "verifier" : "${keys.verifier}"
  },
  "format" : "senkobak/1",
  "integrity" : {
    "$member" : "$hash"
  }${if (mac != null) ",\n  \"manifest_mac\" : \"$mac\"" else ""}
}""" }
        val canonical = """{"app":{"build":"1","platform":"ios","version":"2.0"},"backup_id":"made-up","device_name":"Made\u0007Up phone",""" +
            """"encryption":{"kdf":{"alg":"pbkdf2-hmac-sha256","iterations":100000,"salt":"AAECAwQFBgcICQoLDA0ODw=="},"scheme":"senkobak-enc/1","verifier":"${keys.verifier}"},""" +
            """"format":"senkobak/1","integrity":{"$member":"$hash"}}"""
        assertEquals(canonical, String(BackupPackageReader.canonicalManifest(body(null).toByteArray())!!, Charsets.UTF_8))

        val mac = BackupCrypto.manifestMac(canonical.toByteArray(Charsets.UTF_8), keys.macKey)
        File(root, "manifest.json").writeText(body(mac))
        val reader = BackupPackageReader(root)
        reader.unlock("made-up passphrase").destroy()
        assertEquals(emptyList<String>(), reader.verifyIntegrity(reader.readManifest()))
        assertEquals("Made\u0007Up phone", reader.readManifest().deviceName)
    }
}
