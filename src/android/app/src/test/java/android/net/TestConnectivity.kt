package android.net

/**
 * JVM stand-ins for the system proxy lookup.
 *
 * The unit-test android.jar returns null from every framework method and
 * [ConnectivityManager] has no public constructor, so these subclasses live in
 * `android.net`. They answer only what the sandbox proxy lookup reads: the
 * default proxy, its host, its port and its exclusion list.
 */
class TestConnectivityManager(private val proxy: () -> ProxyInfo?) : ConnectivityManager() {
    override fun getDefaultProxy(): ProxyInfo? = proxy()
}

class TestProxyInfo(
    private val hostName: String?,
    private val portNumber: Int,
    private val exclusions: Array<String>? = emptyArray(),
) : ProxyInfo(null as ProxyInfo?) {
    override fun getHost(): String? = hostName
    override fun getPort(): Int = portNumber
    override fun getExclusionList(): Array<String>? = exclusions
}
