package com.usesenko.app.sandbox.offload

import android.app.Activity
import android.app.Application
import android.content.Context
import android.nfc.NdefMessage
import android.nfc.NdefRecord
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.MifareUltralight
import android.nfc.tech.Ndef
import android.nfc.tech.NdefFormatable
import android.os.Bundle
import android.widget.Toast
import com.usesenko.app.R
import com.usesenko.app.logging.AppLogger
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONArray
import org.json.JSONObject
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * android-nfc — read and write NFC tags (NDEF), and make tap-to-prompt tags.
 *
 * Mirrors the NDEF part of apple-nfc (NativeOffloads/NFCOffload.m): same subcommand names, flags
 * (`--type`, `--payload`, `--mime`, `--locale`, `--timeout`, `--message`) and record keys. The raw
 * tag / APDU / EMV commands are iOS-only for now.
 *
 * Android reader mode needs a resumed Activity, so scan/write only work while Senko is on screen
 * (the normal case: the user is in the chat). While reader mode is on, Senko's own prompt tags are
 * read instead of opening a new chat.
 *
 * Tap-to-prompt: `write --type prompt --payload "<text>"` stores `senko://action/prompt?text=…`.
 * Tapping that tag with the screen unlocked opens Senko with a new chat whose composer holds the
 * text; the user still taps Send, so a stranger's tag can never run tools by itself.
 *
 * Usage:
 *   android-nfc status
 *   android-nfc scan [--timeout SEC] [--message TEXT]
 *   android-nfc write --type text|url|mime|prompt --payload <content> [--mime TYPE] [--locale LANG]
 *                     [--timeout SEC] [--message TEXT]
 */
class NfcOffloadHandler(private val context: Context) : NativeOffloadHandler {

    /** Last resumed Activity; reader mode must be enabled on one. */
    @Volatile private var resumed: WeakReference<Activity>? = null

    init {
        (context.applicationContext as? Application)?.registerActivityLifecycleCallbacks(
            object : Application.ActivityLifecycleCallbacks {
                override fun onActivityResumed(activity: Activity) { resumed = WeakReference(activity) }
                override fun onActivityPaused(activity: Activity) {
                    if (resumed?.get() === activity) resumed = null
                }
                override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
                override fun onActivityStarted(activity: Activity) {}
                override fun onActivityStopped(activity: Activity) {}
                override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
                override fun onActivityDestroyed(activity: Activity) {}
            },
        )
    }

    override fun handle(request: NativeOffloadRequest): NativeOffloadResult {
        val args = OffloadArgs(request.argv.drop(1))
        if (args.hasFlag("h", "help")) return NativeOffloadResult(0, HELP)
        OffloadGate.enforce("nfc", "android-nfc", args, request)?.let { return it }
        return try {
            when (val sub = args.positional.firstOrNull() ?: "status") {
                "status" -> ok(status(), args)
                "scan" -> scan(args)
                "write" -> write(args)
                else -> NativeOffloadResult(2, "android-nfc: unknown subcommand '$sub'\n$HELP")
            }
        } catch (e: Throwable) {
            AppLogger.warning(TAG, "uncaught: ${e.message}")
            fail("internal", e.message ?: "unknown", args)
        }
    }

    private fun ok(json: JSONObject, args: OffloadArgs) =
        NativeOffloadResult(0, OffloadOutput.formatBody(json.toString(2), args) + "\n")

    private fun fail(code: String, message: String, args: OffloadArgs, exit: Int = 1): NativeOffloadResult {
        val body = JSONObject().put("error", code).put("message", message).toString()
        return NativeOffloadResult(exit, OffloadOutput.formatBody(body, args) + "\n")
    }

    private fun adapter(): NfcAdapter? = NfcAdapter.getDefaultAdapter(context)

    // ── status ───────────────────────────────────────────────────

    private fun status(): JSONObject {
        val adapter = adapter()
        return JSONObject()
            .put("available", adapter != null)
            .put("enabled", adapter?.isEnabled == true)
            .put("app_foreground", resumed?.get() != null)
            .put("supports", JSONArray(listOf("ndef_read", "ndef_write", "prompt_tags")))
    }

    // ── reader session ───────────────────────────────────────────

    private class Session<T> {
        val done = CountDownLatch(1)
        @Volatile var result: T? = null
        @Volatile var error: Pair<String, String>? = null
    }

    /**
     * Enables reader mode on the resumed Activity, runs [onTag] for the first tag (on the NFC binder
     * thread, while the tag is in range) and disables reader mode again. Returns an error result, or
     * null with the session filled in.
     */
    private fun <T> withTag(args: OffloadArgs, defaultMessage: String, onTag: (Tag, Session<T>) -> Unit): Pair<Session<T>?, NativeOffloadResult?> {
        val adapter = adapter() ?: return null to fail("not_available", "This device has no NFC.", args)
        if (!adapter.isEnabled) {
            return null to fail("nfc_disabled", "NFC is turned off. Ask the user to turn on NFC in system settings.", args)
        }
        val activity = resumed?.get()
            ?: return null to fail("app_not_foreground", "Senko must be open on screen to use NFC. Ask the user to open the app and try again.", args)
        val timeout = (args.getInt("timeout") ?: DEFAULT_TIMEOUT_S).let { if (it in 1..MAX_TIMEOUT_S) it else DEFAULT_TIMEOUT_S }
        val message = args.get("message") ?: defaultMessage
        val session = Session<T>()
        val callback = NfcAdapter.ReaderCallback { tag ->
            if (session.done.count == 0L) return@ReaderCallback
            try {
                onTag(tag, session)
            } catch (e: Exception) {
                session.error = "tag_error" to (e.message ?: e.javaClass.simpleName)
            } finally {
                session.done.countDown()
            }
        }
        val flags = NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or
            NfcAdapter.FLAG_READER_NFC_F or NfcAdapter.FLAG_READER_NFC_V
        activity.runOnUiThread {
            adapter.enableReaderMode(activity, callback, flags, Bundle().apply {
                putInt(NfcAdapter.EXTRA_READER_PRESENCE_CHECK_DELAY, 250)
            })
            // style: exception (System alerts, menus and lists: a toast with no screen; an agent offload running as background work; no passing-note host reachable outside Compose)
            Toast.makeText(activity, message, Toast.LENGTH_LONG).show()
        }
        try {
            if (!session.done.await(timeout.toLong(), TimeUnit.SECONDS)) {
                return null to fail("timeout", "No tag detected within ${timeout}s.", args)
            }
        } finally {
            activity.runOnUiThread { runCatching { adapter.disableReaderMode(activity) } }
        }
        session.error?.let { (code, msg) -> return null to fail(code, msg, args) }
        return session to null
    }

    // ── scan ─────────────────────────────────────────────────────

    private fun scan(args: OffloadArgs): NativeOffloadResult {
        val (session, error) = withTag<JSONObject>(args, context.getString(R.string.nfc_hold_tag_scan)) { tag, s ->
            s.result = readTag(tag)
        }
        if (error != null) return error
        return ok(session!!.result ?: JSONObject(), args)
    }

    private fun readTag(tag: Tag): JSONObject {
        val info = tagInfo(tag)
        val records = JSONArray()
        var writable = false
        Ndef.get(tag)?.let { ndef ->
            ndef.connect()
            try {
                writable = ndef.isWritable
                info.put("ndef_type", ndef.type).put("max_size", ndef.maxSize)
                ndef.ndefMessage?.records?.forEach { records.put(recordJson(it)) }
            } finally {
                runCatching { ndef.close() }
            }
        }
        if (!info.has("ndef_type") && NdefFormatable.get(tag) != null) {
            writable = true
            info.put("ndef_formatable", true)
        }
        val out = JSONObject()
            .put("records", records)
            .put("record_count", records.length())
            .put("writable", writable)
            .put("tag", info)
        out.put("hint", when {
            records.length() > 0 -> "Use the parsed text/url. A senko_prompt field means this is a Senko tap-to-prompt tag."
            writable -> "Tag is empty and writable. Use 'android-nfc write --type text --payload \"your text\"', or --type prompt to make a tap-to-prompt tag."
            else -> "No NDEF data and the tag is not writable as NDEF (raw tag commands are iOS-only)."
        })
        return out
    }

    private fun tagInfo(tag: Tag): JSONObject {
        val tech = tag.techList.map { it.substringAfterLast('.') }
        val info = JSONObject()
            .put("id_hex", NfcCodec.hex(tag.id ?: ByteArray(0)))
            .put("tech", JSONArray(tech))
        MifareUltralight.get(tag)?.let { mu ->
            info.put("mifare_ultralight", when (mu.type) {
                MifareUltralight.TYPE_ULTRALIGHT -> "ultralight"
                MifareUltralight.TYPE_ULTRALIGHT_C -> "ultralight_c"
                else -> "unknown"
            })
        }
        return info
    }

    private fun recordJson(record: NdefRecord): JSONObject {
        val o = JSONObject()
        o.put("tnf", when (record.tnf) {
            NdefRecord.TNF_EMPTY -> "empty"
            NdefRecord.TNF_WELL_KNOWN -> "well_known"
            NdefRecord.TNF_MIME_MEDIA -> "media"
            NdefRecord.TNF_ABSOLUTE_URI -> "absolute_uri"
            NdefRecord.TNF_EXTERNAL_TYPE -> "external"
            NdefRecord.TNF_UNCHANGED -> "unchanged"
            else -> "unknown"
        })
        val type = String(record.type, Charsets.UTF_8)
        o.put("type", type)
        val payload = record.payload ?: ByteArray(0)
        o.put("payload_hex", NfcCodec.hex(payload)).put("payload_bytes", payload.size)
        NfcCodec.utf8OrNull(payload)?.let { o.put("payload_text", it) }
        if (record.tnf == NdefRecord.TNF_WELL_KNOWN && type == "T") {
            NfcCodec.decodeText(payload)?.let { o.put("parsed_type", "text").put("language", it.language).put("text", it.text) }
        }
        record.toUri()?.toString()?.let { uri ->
            o.put("parsed_type", "url").put("url", uri)
            NfcCodec.promptFromUri(uri)?.let { o.put("senko_prompt", it) }
        }
        if (record.tnf == NdefRecord.TNF_MIME_MEDIA) o.put("mime", record.toMimeType())
        return o
    }

    // ── write ────────────────────────────────────────────────────

    private fun write(args: OffloadArgs): NativeOffloadResult {
        val type = args.get("type") ?: "text"
        val payload = args.get("payload")
            ?: return fail("invalid_args", "--payload is required. Use --type text|url|mime|prompt with --payload <content>.", args, 2)
        val record = when (type) {
            "text" -> NdefRecord.createTextRecord(args.get("locale") ?: Locale.getDefault().language, payload)
            "url" -> {
                if (!payload.contains(':')) return fail("invalid_args", "Invalid URL (needs a scheme, e.g. https://).", args, 2)
                NdefRecord.createUri(payload)
            }
            "mime" -> NdefRecord.createMime(args.get("mime") ?: "application/octet-stream", payload.toByteArray(Charsets.UTF_8))
            "prompt" -> {
                if (payload.isBlank() || payload.length > NfcCodec.MAX_PROMPT_CHARS) {
                    return fail("invalid_args", "Prompt must be 1-${NfcCodec.MAX_PROMPT_CHARS} characters.", args, 2)
                }
                NdefRecord.createUri(NfcCodec.promptUri(payload))
            }
            else -> return fail("invalid_args", "Unknown type '$type'. Valid: text, url, mime, prompt.", args, 2)
        }
        val message = NdefMessage(record)
        val (session, error) = withTag<JSONObject>(args, context.getString(R.string.nfc_hold_tag_write)) { tag, s ->
            val bytes = message.byteArrayLength
            val ndef = Ndef.get(tag)
            if (ndef != null) {
                ndef.connect()
                try {
                    when {
                        !ndef.isWritable -> s.error = "read_only" to "This tag is read-only."
                        bytes > ndef.maxSize -> s.error = "too_large" to
                            "Message is $bytes bytes but the tag holds ${ndef.maxSize}. Use a shorter payload or a larger tag (NTAG215/216)."
                        else -> {
                            ndef.writeNdefMessage(message)
                            s.result = JSONObject().put("written", true).put("bytes", bytes).put("capacity", ndef.maxSize)
                        }
                    }
                } finally {
                    runCatching { ndef.close() }
                }
                return@withTag
            }
            val formatable = NdefFormatable.get(tag)
            if (formatable == null) {
                s.error = "not_ndef" to "This tag does not support NDEF."
                return@withTag
            }
            formatable.connect()
            try {
                formatable.format(message)
                s.result = JSONObject().put("written", true).put("bytes", bytes).put("formatted", true)
            } finally {
                runCatching { formatable.close() }
            }
        }
        if (error != null) return error
        val out = session!!.result ?: JSONObject()
        out.put("type", type)
        if (type == "prompt") {
            out.put("uri", NfcCodec.promptUri(payload))
            out.put("hint", "Tapping this tag opens Senko with the prompt in a new chat; the user taps Send.")
        }
        return ok(out, args)
    }

    companion object {
        private const val TAG = "NfcOffload"
        private const val DEFAULT_TIMEOUT_S = 30
        private const val MAX_TIMEOUT_S = 120

        private val HELP = """
            android-nfc — read and write NFC tags

            Usage:
              android-nfc status
                  NFC availability, whether it is on, and whether Senko is on screen.
              android-nfc scan [--timeout SEC] [--message TEXT]
                  Waits for a tag (default 30s, max 120) and prints its NDEF records (text, url,
                  mime; senko_prompt for Senko tap-to-prompt tags) and tag info (id, tech, size).
              android-nfc write --type text|url|mime|prompt --payload <content>
                                [--mime TYPE] [--locale LANG] [--timeout SEC] [--message TEXT]
                  Writes one NDEF record. --type prompt makes a tap-to-prompt tag: tapping it opens
                  a new Senko chat with <content> in the composer (the user still taps Send).

            Senko must be open on screen while scanning or writing. Raw tag, APDU and EMV commands
            are only available on iOS (apple-nfc).
        """.trimIndent() + "\n"
    }
}
