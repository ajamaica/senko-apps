package com.usesenko.app.network

import android.content.Context
import com.usesenko.app.R
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.net.ProtocolException

/**
 * The redirect rule for every client that sends a credential: provider chat, speech, model
 * lists, images, OAuth token requests and connected-service sign-in. OkHttp follows redirects on
 * its own and drops `Authorization` when the host changes, but it keeps custom key headers
 * (`x-api-key`, `x-goog-api-key`, `api-key`, `xi-api-key`, …) and resends the body of a 307/308
 * (a token request's code, refresh token and client secret). So such a client follows a
 * redirect only to the same host and port: `http` to `https` on the same host is allowed (a
 * missing port is the scheme's default), anything else ends the call with [Refused], which names
 * the target host only. Downloads that redirect by design (skills, models, catalogues, updates)
 * use their own clients and are not guarded.
 */
object CredentialRedirects {
    /** A redirect this rule did not follow. A [ProtocolException], so OkHttp does not retry the call. */
    class Refused(val host: String) : ProtocolException(describe(host))

    @Volatile private var describe: (String) -> String = { host -> "The server redirected the request to $host. Senko did not follow it, so your credentials were not sent there." }

    /** Use the app's localized message for [Refused]. */
    fun prime(context: Context) {
        val app = context.applicationContext
        describe = { host -> app.getString(R.string.provider_redirect_refused, host) }
    }

    /** Whether a redirect from [from] to [to] may be followed with the request's credentials. */
    fun allows(from: HttpUrl, to: HttpUrl): Boolean {
        if (!from.host.equals(to.host, ignoreCase = true)) return false
        val sameScheme = from.scheme == to.scheme
        val upgrade = from.scheme == "http" && to.scheme == "https"
        if (!sameScheme && !upgrade) return false
        if (from.port == to.port) return true
        return upgrade && from.port == HttpUrl.defaultPort("http") && to.port == HttpUrl.defaultPort("https")
    }

    /** The network interceptor that applies the rule on every hop of a call. */
    object Guard : Interceptor {
        override fun intercept(chain: Interceptor.Chain): Response {
            val response = chain.proceed(chain.request())
            if (!response.isRedirect) return response
            val location = response.header("Location") ?: return response
            val from = chain.request().url
            val to = from.resolve(location) ?: return response
            if (allows(from, to)) return response
            response.close()
            throw Refused(to.host)
        }
    }

    /** [builder] with the rule. Its own redirect settings stay: a same-server move still works. */
    fun guard(builder: OkHttpClient.Builder): OkHttpClient.Builder = builder.addNetworkInterceptor(Guard)

    fun isGuarded(client: OkHttpClient): Boolean = Guard in client.networkInterceptors

    /** [block], with a refused redirect turned into the chat's own error kind ([LLMError.RedirectRefused]). */
    inline fun <T> mapped(block: () -> T): T = try {
        block()
    } catch (refused: Refused) {
        throw com.usesenko.app.data.model.LLMError.RedirectRefused(refused.host, refused.message.orEmpty())
    }
}
