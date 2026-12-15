package com.usesenko.app.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import com.usesenko.app.logging.AppLogger
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import okhttp3.ConnectionPool
import okhttp3.OkHttpClient

/** Owns one connectivity subscription; retired callbacks cannot publish effects. */
class NetworkMonitor {
    enum class NetworkStatus { CONNECTED, DISCONNECTED }

    companion object {
        val sharedLLMConnectionPool = ConnectionPool()
    }

    private val guard = Any()
    private val published = MutableStateFlow(NetworkStatus.DISCONNECTED)
    val status: StateFlow<NetworkStatus> = published.asStateFlow()
    private var subscription: Subscription? = null
    private val cleanup = mutableListOf<Subscription>()

    fun start(context: Context, client: OkHttpClient? = null) {
        synchronized(guard) {
            retire()
            val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
            val current = manager.activeNetwork
            val connected = current != null && manager.getNetworkCapabilities(current)
                ?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
            val next = Subscription(manager, client?.connectionPool)
            if (connected) next.online.add(current!!)
            published.value = if (connected) NetworkStatus.CONNECTED else NetworkStatus.DISCONNECTED
            subscription = next
            try {
                val request = NetworkRequest.Builder()
                    .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                    .build()
                manager.registerNetworkCallback(request, next)
            } catch (failure: Exception) {
                subscription = null
                throw failure
            }
        }
    }

    fun stop() {
        synchronized(guard) { retire() }
    }

    // The caller holds guard throughout invalidation and framework cleanup.
    private fun retire() {
        subscription?.let(cleanup::add)
        subscription = null
        val pending = cleanup.iterator()
        while (pending.hasNext()) {
            val previous = pending.next()
            try {
                previous.manager.unregisterNetworkCallback(previous)
                pending.remove()
            } catch (failure: Exception) {
                AppLogger.warning("Connectivity", "Could not release network callback: ${failure.javaClass.simpleName}")
            }
        }
    }

    private inner class Subscription(
        val manager: ConnectivityManager,
        val clientPool: ConnectionPool?,
    ) : ConnectivityManager.NetworkCallback() {
        val online = mutableSetOf<Network>()

        override fun onAvailable(network: Network) = update(network, true)

        override fun onLost(network: Network) = update(network, false)

        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) =
            update(network, capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET))

        private fun update(network: Network, connected: Boolean) {
            synchronized(guard) {
                if (subscription !== this) return
                if (connected) online.add(network) else online.remove(network)
                val next = if (online.isEmpty()) NetworkStatus.DISCONNECTED else NetworkStatus.CONNECTED
                if (published.value == next) return
                // Evict only on connectivity transitions, before publishing to collectors.
                sharedLLMConnectionPool.evictAll()
                if (clientPool !== sharedLLMConnectionPool) clientPool?.evictAll()
                published.value = next
            }
        }
    }
}
