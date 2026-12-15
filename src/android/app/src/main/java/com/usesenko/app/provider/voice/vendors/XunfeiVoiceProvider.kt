package com.usesenko.app.provider.voice

import android.util.Base64
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

class XunfeiVoiceProvider(providerId: String, private val appId: String, apiKey: String, private val apiSecret: String) :
    VoiceProvider(providerId, "https://iat-api.xfyun.cn", apiKey) {
    companion object {}
    override fun applyVoiceAuth(builder: Request.Builder) = Unit

    private fun encode(data: ByteArray): String = Base64.encodeToString(data, Base64.NO_WRAP)

    private fun signedUrl(host: String, path: String, scheme: String): String {
        val date = SimpleDateFormat("EEE, dd MMM yyyy HH:mm:ss z", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("GMT")
        }.format(Date())
        val signingText = "host: $host\ndate: $date\nGET $path HTTP/1.1"
        val mac = Mac.getInstance("HmacSHA256").apply {
            init(SecretKeySpec(apiSecret.toByteArray(Charsets.UTF_8), "HmacSHA256"))
        }
        val signature = encode(mac.doFinal(signingText.toByteArray(Charsets.UTF_8)))
        val auth = encode("api_key=\"$apiKey\", algorithm=\"hmac-sha256\", headers=\"host date request-line\", signature=\"$signature\"".toByteArray(Charsets.UTF_8))
        return "$scheme://$host$path?authorization=$auth&date=${URLEncoder.encode(date, "UTF-8")}&host=$host"
    }

    override fun buildVoiceInputRequest(request: VoiceInputRequest): Request {
        val result = JSONObject().put("encoding", "utf8").put("compress", "raw").put("format", "json")
        val options = JSONObject().put("domain", "iat").put("language", request.language ?: "zh_cn")
            .put("accent", "mandarin").put("result", result)
        val audio = JSONObject().put("encoding", "raw").put("sample_rate", 16000).put("channels", 1)
            .put("bit_depth", 16).put("status", 3).put("audio", encode(request.audioData))
        val payload = JSONObject().put("header", JSONObject().put("app_id", appId).put("status", 3))
            .put("parameter", JSONObject().put("iat", options)).put("payload", JSONObject().put("audio", audio))
        return Request.Builder().url(signedUrl("iat-api.xfyun.cn", "/v2/iat", "https"))
            .post(payload.toString().toRequestBody("application/json; charset=utf-8".toMediaType())).build()
    }

    override fun parseVoiceInputResponse(data: ByteArray, request: VoiceInputRequest): VoiceInputResponse =
        voiceResponses.xunfeiText(data, request.language)

    override suspend fun synthesize(request: VoiceOutputRequest): ByteArray {
        val call = Request.Builder().url(signedUrl("tts-api.xfyun.cn", "/v2/tts", "wss")).build()
        val business = JSONObject().put("aue", "raw").put("auf", "audio/L16;rate=16000")
            .put("vcn", request.voice?.takeIf { it.isNotEmpty() } ?: "xiaoyan").put("tte", "UTF8")
        val message = JSONObject().put("common", JSONObject().put("app_id", appId)).put("business", business)
            .put("data", JSONObject().put("status", 2).put("text", encode(request.input.toByteArray(Charsets.UTF_8)))).toString()
        return suspendCancellableCoroutine { continuation ->
            val terminal = AtomicBoolean(false)
            val stream = XunfeiAudioStream { Base64.decode(it, Base64.DEFAULT) }
            val listener = object : WebSocketListener() {
                override fun onOpen(webSocket: WebSocket, response: Response) {
                    if (continuation.isActive && !terminal.get()) webSocket.send(message)
                }
                override fun onMessage(webSocket: WebSocket, text: String) {
                    if (!continuation.isActive || terminal.get()) return
                    when (val update = stream.accept(text)) {
                        XunfeiAudioStream.Update.More -> Unit
                        XunfeiAudioStream.Update.Complete -> {
                            if (!terminal.compareAndSet(false, true)) return
                            webSocket.close(1000, null)
                            if (continuation.isActive) stream.finish().fold(
                                { continuation.resume(wrapPcm16InWav(it, 16000)) },
                                { continuation.resumeWithException(it) },
                            )
                        }
                        is XunfeiAudioStream.Update.Rejected -> {
                            if (!terminal.compareAndSet(false, true)) return
                            webSocket.cancel()
                            if (continuation.isActive) continuation.resumeWithException(VoiceProviderException.Parse(update.message))
                        }
                    }
                }
                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    if (terminal.compareAndSet(false, true) && continuation.isActive) continuation.resumeWithException(t)
                }
                private fun closedBeforeAudio(webSocket: WebSocket) {
                    if (terminal.compareAndSet(false, true) && continuation.isActive) {
                        webSocket.cancel()
                        continuation.resumeWithException(IOException("Xunfei TTS socket closed before final audio"))
                    }
                }
                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) = closedBeforeAudio(webSocket)
                override fun onClosed(webSocket: WebSocket, code: Int, reason: String) = closedBeforeAudio(webSocket)
            }
            val socket = httpClient.newWebSocket(call, listener)
            continuation.invokeOnCancellation { terminal.set(true); socket.cancel() }
        }
    }
}
