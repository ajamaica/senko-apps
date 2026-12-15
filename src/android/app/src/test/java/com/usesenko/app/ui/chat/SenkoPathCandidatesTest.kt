package com.usesenko.app.ui.chat

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.URLEncoder

/** File links in replies may be percent-encoded once or twice; both readings are tried, single first. */
class SenkoPathCandidatesTest {

    private val dir = "厚升凭证拆分"
    private val file = "厚博-2026-03-935.pdf"

    /** UTF-8 percent-encoding of a path segment (the names here have no spaces or plus signs). */
    private fun encode(segment: String) = URLEncoder.encode(segment, "UTF-8")

    private fun doubleEncode(segment: String) = encode(segment).replace("%", "%25")

    private fun candidates(path: String) = ChatLinkResolver.senkoPathCandidates(path)

    @Test
    fun `encoded CJK names decode on the first pass`() {
        assertEquals("%E5%8E%9A%E5%8D%87%E5%87%AD%E8%AF%81%E6%8B%86%E5%88%86", encode(dir))
        assertEquals(
            "workspace/$dir/$file",
            candidates("workspace/${encode(dir)}/${encode(file)}").first(),
        )
    }

    @Test
    fun `a raw path is tried as it is`() {
        assertEquals("workspace/$dir/$file", candidates("workspace/$dir/$file").first())
        assertEquals(listOf("workspace/houbo-vouchers/report.pdf"), candidates("workspace/houbo-vouchers/report.pdf"))
    }

    @Test
    fun `double-encoded names decode on the second pass`() {
        val found = candidates("workspace/${doubleEncode(dir)}/${doubleEncode(file)}")
        assertTrue(found.size >= 2)
        assertEquals("workspace/$dir/$file", found[1])

        val mixed = "workspace/houbo-vouchers/%25E5%258E%259A%25E5%258D%259A-2026-03-931.pdf"
        val second = candidates(mixed)
        assertTrue(second.size >= 2)
        assertEquals("workspace/houbo-vouchers/厚博-2026-03-931.pdf", second[1])
    }

    @Test
    fun `a literal percent in a name is the single-decoded first candidate`() {
        assertEquals("workspace/100%-done/report.pdf", candidates("workspace/100%25-done/report.pdf").first())
    }

    @Test
    fun `a plus sign is not a space in a path`() {
        val found = candidates("workspace/a+b/file.pdf")
        assertEquals("workspace/a+b/file.pdf", found.first())
        assertFalse(found.any { "a b" in it })
    }

    @Test
    fun `common escapes decode`() {
        assertEquals("workspace/my dir/file.pdf", candidates("workspace/my%20dir/file.pdf").first())
        assertEquals("attachments/foo #China.mp4", candidates("attachments/foo %23China.mp4").first())
    }

    @Test
    fun `malformed escapes stay literal`() {
        assertTrue(candidates("workspace/broken%ZZ/file.pdf").isNotEmpty())
        assertEquals(listOf("x%ZZ y"), candidates("x%ZZ%20y"))
        assertEquals(listOf("x%2"), candidates("x%2"))
    }

    @Test
    fun `an empty path is one empty candidate`() {
        assertEquals(listOf(""), candidates(""))
    }

    @Test
    fun `an invalid UTF-8 byte becomes the replacement character`() {
        assertEquals(listOf("\uFFFD"), candidates("%FF"))
    }

    @Test
    fun `both readings of a double-encoded slash are offered in order`() {
        assertEquals(listOf("%2Fetc", "/etc"), candidates("%252Fetc"))
    }
}
