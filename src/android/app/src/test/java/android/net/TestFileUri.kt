package android.net

/**
 * JVM stand-in for a file Uri. android.net.Uri's constructor is
 * package-private and the unit-test android.jar has no concrete subclass, so
 * tests that need real, distinguishable Uri instances use this one.
 */
class TestFileUri(private val path: String) : Uri() {
    override fun buildUpon(): Builder = throw UnsupportedOperationException()
    override fun getAuthority(): String? = null
    override fun getEncodedAuthority(): String? = null
    override fun getEncodedFragment(): String? = null
    override fun getEncodedPath(): String = path
    override fun getEncodedQuery(): String? = null
    override fun getEncodedSchemeSpecificPart(): String = path
    override fun getEncodedUserInfo(): String? = null
    override fun getFragment(): String? = null
    override fun getHost(): String? = null
    override fun getLastPathSegment(): String = path.substringAfterLast('/')
    override fun getPath(): String = path
    override fun getPathSegments(): List<String> = path.split('/').filter { it.isNotEmpty() }
    override fun getPort(): Int = -1
    override fun getQuery(): String? = null
    override fun getScheme(): String = "file"
    override fun getSchemeSpecificPart(): String = path
    override fun getUserInfo(): String? = null
    override fun isHierarchical(): Boolean = true
    override fun isRelative(): Boolean = false
    override fun toString(): String = "file://$path"
    override fun equals(other: Any?): Boolean = other is TestFileUri && other.path == path
    override fun hashCode(): Int = path.hashCode()
    override fun describeContents(): Int = 0
    override fun writeToParcel(dest: android.os.Parcel, flags: Int) = Unit
}
