package com.usesenko.app.data

import com.usesenko.app.data.FileMentionIndex.Entry
import com.usesenko.app.data.FileMentionIndex.Scope
import org.junit.Assert.*
import org.junit.Test

class FileMentionRankingTest {
    private val now = 10_000_000_000L
    private fun entry(path: String, scope: Scope = Scope.SHARED, modified: Long = now, directory: Boolean = false) =
        Entry(path, scope, null, modified, directory)
    private fun rank(entries: List<Entry>, query: String, limit: Int = 100) =
        FileMentionRanking.rank(entries, query, limit, now)

    @Test fun `name tiers outrank scope and freshness bonuses`() {
        val paths = listOf(
            "/var/senko/shared/foo", "/var/senko/shared/foo.txt", "/var/senko/shared/foobar.txt",
            "/var/senko/shared/my-foo.txt", "/var/senko/shared/myfoo.txt", "/var/senko/shared/foo/other.txt",
        )
        val entries = paths.mapIndexed { index, path ->
            entry(path, if (index == 0) Scope.MEMORY else Scope.SKILLS, if (index == 0) 0 else now)
        }
        assertEquals(paths, rank(entries.reversed(), "FOO").map { it.linuxPath })
        assertEquals(paths.take(2), rank(entries.reversed(), "foo", 2).map { it.linuxPath })
    }

    @Test fun `word boundary matching includes queries crossing a separator`() {
        val boundary = entry("/root/x-foo-bar.txt")
        val middle = entry("/root/xfoo-bar.txt")
        assertEquals(listOf(boundary, middle), rank(listOf(middle, boundary), "foo-bar"))
        assertEquals(listOf(boundary), rank(listOf(boundary), "root/x-"))
    }

    @Test fun `blank query preserves published order and nonblank whitespace is literal`() {
        val entries = listOf(entry("/z/foo"), entry("/a/foo"))
        assertEquals(entries, rank(entries, " \n "))
        assertTrue(rank(entries, " foo ").isEmpty())
        assertTrue(rank(entries, "foo", 0).isEmpty())
        assertTrue(rank(entries, "zzz").isEmpty())
    }

    @Test fun `scope root freshness and path length break ties predictably`() {
        val ordinary = entry("/var/senko/skills/sub/foo", Scope.SKILLS, directory = true)
        val root = entry("/var/senko/skills/foo", Scope.SKILLS, directory = true)
        assertEquals(listOf(root, ordinary), rank(listOf(ordinary, root), "foo"))
        val old = entry("/a/foo", modified = now - 56L * 86_400_000)
        val fresh = entry("/longer/foo")
        val future = entry("/future/foo", modified = now + 1)
        assertEquals(listOf(future, fresh, old), rank(listOf(old, fresh, future), "foo"))
        assertEquals(listOf(entry("/a/foo"), entry("/long/foo")), rank(listOf(entry("/long/foo"), entry("/a/foo")), "foo"))
        assertTrue(FileMentionRanking.isScopeRoot(root))
        assertFalse(FileMentionRanking.isScopeRoot(root.copy(isDirectory = false)))
        assertFalse(FileMentionRanking.isScopeRoot(ordinary))
        assertFalse(FileMentionRanking.isScopeRoot(entry("/var/senko/skills/", directory = true)))
    }
}
