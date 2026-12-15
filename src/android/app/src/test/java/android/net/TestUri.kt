package android.net

/**
 * A real [Uri] instance for JVM unit tests.
 *
 * The unit-test android.jar stubs every framework method (`Uri.parse` and
 * `Uri.fromFile` return null), and [Uri]'s constructor is package-private, so
 * this subclass lives in `android.net`. It carries a string and answers only
 * what chat code reads: its text, its last path segment and equality.
 */
class TestUri(private val text: String) : Uri() {
    override fun toString(): String = text
    override fun equals(other: Any?): Boolean = other is TestUri && other.text == text
    override fun hashCode(): Int = text.hashCode()
    override fun compareTo(other: Uri): Int = text.compareTo(other.toString())

    override fun getLastPathSegment(): String? =
        text.substringAfter("://", text).substringAfterLast('/').takeIf { it.isNotEmpty() }

    override fun getPath(): String? = text.substringAfter("://", text)
    override fun getPathSegments(): List<String> = getPath().orEmpty().split('/').filter { it.isNotEmpty() }
    override fun getScheme(): String? = text.substringBefore("://", "").ifEmpty { null }
    override fun buildUpon(): Builder = throw UnsupportedOperationException()
    override fun getAuthority(): String? = null
    override fun getEncodedAuthority(): String? = null
    override fun getEncodedFragment(): String? = null
    override fun getEncodedPath(): String? = getPath()
    override fun getEncodedQuery(): String? = null
    override fun getEncodedSchemeSpecificPart(): String? = null
    override fun getEncodedUserInfo(): String? = null
    override fun getFragment(): String? = null
    override fun getHost(): String? = null
    override fun getPort(): Int = -1
    override fun getQuery(): String? = null
    override fun getSchemeSpecificPart(): String? = null
    override fun getUserInfo(): String? = null
    override fun isHierarchical(): Boolean = true
    override fun isRelative(): Boolean = getScheme() == null
    override fun describeContents(): Int = 0
    override fun writeToParcel(dest: android.os.Parcel, flags: Int) = throw UnsupportedOperationException()
}
