package com.usesenko.app.shared

import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.lang.reflect.InvocationTargetException
import java.util.concurrent.CyclicBarrier
import java.util.concurrent.TimeUnit

/**
 * Contract of the Chinese segmentation library, docs/cleanroom/android/jieba-bridge.md.
 * Test names carry the rule numbers of that document.
 *
 * The library keeps what it loaded for the life of the process. Tests about "nothing loaded yet",
 * a first load, a second load and a failed load therefore each start a short-lived process
 * (JiebaBridgeHelperMain, through /system/bin/app_process) that loads the app's real library and
 * calls its JNI entry points. Tests about token lists run in the instrumented process, after
 * making sure something is loaded there.
 *
 * Run on a device or emulator that may be wiped:
 *   ANDROID_SERIAL=<serial> ./gradlew :app:connectedDebugAndroidTest \
 *     -Pandroid.testInstrumentationRunnerArguments.class=com.usesenko.app.shared.JiebaBridgeContractTest
 */
@RunWith(AndroidJUnit4::class)
class JiebaBridgeContractTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val target = instrumentation.targetContext
    private lateinit var work: File

    /** The two shipped files and nothing else, as the app's assets have them. */
    private lateinit var shipped: File

    @Before
    fun createWorkFolder() {
        work = File(target.cacheDir, "jieba-bridge-contract/${System.nanoTime()}")
        assertTrue(work.mkdirs())
        shipped = folder("shipped", dictionary = SHIPPED, model = SHIPPED)
    }

    @After
    fun removeWorkFolder() {
        File(target.cacheDir, "jieba-bridge-contract").deleteRecursively()
    }

    // ---- Loading ----

    @Test
    fun rule01_loadingTheLibraryLoadsNoDictionaryAndLogsNothing() {
        val run = helper()
        assertEquals(run.output, 0, run.exit)
        assertEquals("true", run.fact("loaded"))
        assertEquals(emptyList<String>(), bridgeLogLines(run.pid))
    }

    @Test
    fun rule02_beforeALoadEveryTextCallReturnsAnEmptyArrayAndLogsOneError() {
        val text = hex(NANJING)
        val run = helper(
            "segment=$text", "search=$text", "tag=$text",
            "segment=", "search-null", "tag-null",
        )
        assertEquals(run.output, 0, run.exit)
        for (step in listOf("segment", "search", "tag", "search-null", "tag-null")) {
            assertEquals(step, listOf("0:"), run.facts(step).distinct())
        }
        assertEquals(2, run.facts("segment").size)
        val lines = bridgeLogLines(run.pid)
        assertEquals(lines.toString(), 6, lines.size)
        assertTrue(lines.toString(), lines.all { it.startsWith("E/") })
    }

    @Test
    fun rule03_aNullOrEmptyFolderIsRefusedAndALaterLoadStillWorks() {
        val run = helper("init-null", "init=", "segment=${hex(NANJING)}", "init=${shipped.absolutePath}", "segment=${hex(NANJING)}")
        assertEquals(run.output, 0, run.exit)
        assertEquals("false", run.fact("init-null"))
        assertEquals(listOf("false", "true"), run.facts("init"))
        assertEquals(listOf("0:", encode(NANJING_EXACT)), run.facts("segment"))
        val lines = bridgeLogLines(run.pid)
        // null, empty, the text call before the load, then the load.
        assertEquals(lines.toString(), listOf('E', 'E', 'E', 'I'), lines.map { it[0] })
    }

    @Test
    fun rule04_aFolderWithOnlyTheTwoFilesLoadsAndLogsOneInfoLineNamingIt() {
        assertEquals(setOf("jieba.dict.utf8", "hmm_model.utf8"), shipped.list()!!.toSet())
        val run = helper("init=${shipped.absolutePath}", "segment=${hex(NANJING)}")
        assertEquals(run.output, 0, run.exit)
        assertEquals("true", run.fact("init"))
        assertEquals(encode(NANJING_EXACT), run.fact("segment"))
        val lines = bridgeLogLines(run.pid)
        assertEquals(lines.toString(), 1, lines.size)
        assertTrue(lines[0], lines[0].startsWith("I/"))
        assertTrue(lines[0], lines[0].contains(shipped.absolutePath))
    }

    @Test
    fun rule04_aFolderPathEndingInASlashLoadsTheSameFiles() {
        val run = helper("init=${shipped.absolutePath}/", "segment=${hex(NANJING)}")
        assertEquals(run.output, 0, run.exit)
        assertEquals("true", run.fact("init"))
        assertEquals(encode(NANJING_EXACT), run.fact("segment"))
        val lines = bridgeLogLines(run.pid)
        assertEquals(lines.toString(), 1, lines.size)
        assertTrue(lines[0], lines[0].contains(shipped.absolutePath + "/"))
    }

    @Test
    fun rule05_theWordsComeFromTheFolderGivenAndFromNowhereElse() {
        val small = folder("small", dictionary = SMALL_DICTIONARY, model = SHIPPED)
        val run = helper(
            "init=${small.absolutePath}",
            "segment=${hex(NANJING)}", "search=${hex(NANJING)}", "tag=${hex(NANJING)}",
        )
        assertEquals(run.output, 0, run.exit)
        assertEquals("true", run.fact("init"))
        assertEquals(encode(NANJING_SMALL), run.fact("segment"))
        assertEquals(encode(NANJING_SMALL), run.fact("search"))
        assertEquals(encode(NANJING_SMALL_TAGGED), run.fact("tag"))
    }

    @Test
    fun rule06_aSecondLoadReturnsTrueAtOnceAndChangesNothing() {
        val small = folder("small", dictionary = SMALL_DICTIONARY, model = SHIPPED)
        val run = helper(
            "init=${small.absolutePath}",
            "init=${shipped.absolutePath}",
            "init=${small.absolutePath}",
            "init=${File(work, "not-there").absolutePath}",
            "init=${folder("hollow").absolutePath}",
            "init=",
            "init-null",
            "segment=${hex(NANJING)}", "tag=${hex(NANJING)}",
        )
        assertEquals(run.output, 0, run.exit)
        assertEquals(List(6) { "true" }, run.facts("init"))
        assertEquals("true", run.fact("init-null"))
        // Still the first folder's words.
        assertEquals(encode(NANJING_SMALL), run.fact("segment"))
        assertEquals(encode(NANJING_SMALL_TAGGED), run.fact("tag"))
        val lines = bridgeLogLines(run.pid)
        assertEquals(lines.toString(), 1, lines.size)
        assertTrue(lines[0], lines[0].startsWith("I/") && lines[0].contains(small.absolutePath))
    }

    @Test
    fun rule08_aMissingFolderOrFileMakesTheLoadReturnFalseWithOneErrorLine() {
        assertLoadIsRefused(File(work, "not-there"), names = "jieba.dict.utf8")
        assertLoadIsRefused(folder("hollow"), names = "jieba.dict.utf8")
        assertLoadIsRefused(folder("no-model", dictionary = SHIPPED), names = "hmm_model.utf8")
        assertLoadIsRefused(folder("no-dictionary", model = SHIPPED), names = "jieba.dict.utf8")
    }

    @Test
    fun rule08_anEmptyFileMakesTheLoadReturnFalseWithOneErrorLine() {
        assertLoadIsRefused(folder("empty-dictionary", dictionary = ByteArray(0), model = SHIPPED), names = "jieba.dict.utf8")
        assertLoadIsRefused(folder("empty-model", dictionary = SHIPPED, model = ByteArray(0)), names = "hmm_model.utf8")
    }

    @Test
    fun rule08_aFileThatCannotBeReadMakesTheLoadReturnFalseWithOneErrorLine() {
        val closedDictionary = folder("closed-dictionary", dictionary = SHIPPED, model = SHIPPED)
        Os.chmod(File(closedDictionary, "jieba.dict.utf8").absolutePath, 0)
        assertLoadIsRefused(closedDictionary, names = "jieba.dict.utf8")

        val closedModel = folder("closed-model", dictionary = SHIPPED, model = SHIPPED)
        Os.chmod(File(closedModel, "hmm_model.utf8").absolutePath, 0)
        assertLoadIsRefused(closedModel, names = "hmm_model.utf8")

        // A folder where the file should be is not a file that can be read either.
        val folderForModel = folder("folder-for-model", dictionary = SHIPPED)
        assertTrue(File(folderForModel, "hmm_model.utf8").mkdirs())
        assertLoadIsRefused(folderForModel, names = "hmm_model.utf8")
    }

    @Test
    fun rule08_aFileWithMalformedContentStillEndsTheProcessWithAbort() {
        val whole = File(shipped, "jieba.dict.utf8").readBytes()
        val damaged = listOf(
            folder("two-columns", dictionary = "南京 100\n".toByteArray(), model = SHIPPED),
            // Cut in the middle of a line, as an interrupted copy would leave it.
            folder("cut-dictionary", dictionary = whole.copyOf(1_000_001), model = SHIPPED),
            folder("noise-model", dictionary = SHIPPED, model = ByteArray(4096) { (it * 31).toByte() }),
        )
        for (folder in damaged) assertLoadAborts(folder)
    }

    // ---- Segmenting ----

    @Test
    fun rule09_exactModeGivesThePinnedTokensAndLosesNoCharacter() {
        loadHere()
        for (case in CASES) {
            val tokens = segment(case.text)
            assertEquals(show(case.text), case.exact, tokens)
            assertEquals(show(case.text), case.text, tokens.joinToString(""))
        }
    }

    @Test
    fun rule10_searchModeGivesThePinnedTokens() {
        loadHere()
        for (case in CASES) assertEquals(show(case.text), case.search, search(case.text))
        // The sentence set must show the two modes apart.
        assertTrue(CASES.any { it.search != it.exact })
    }

    @Test
    fun rule11_taggingGivesAFlatArrayOfExactModeTokensEachFollowedByItsTag() {
        loadHere()
        for (case in CASES) {
            val flat = tag(case.text)
            assertEquals(show(case.text), case.tagged, flat)
            assertEquals(show(case.text), 0, flat.size % 2)
            assertEquals(show(case.text), case.exact, flat.filterIndexed { index, _ -> index % 2 == 0 })
        }
    }

    @Test
    fun rule12_emptyOrNullTextGivesAnEmptyArrayOnceLoadedAndLogsNothing() {
        loadHere()
        for (entry in ENTRY_POINTS) {
            assertEquals(entry, 0, raw(entry, "").size)
            assertEquals(entry, 0, raw(entry, null).size)
        }
        val run = helper(
            "init=${shipped.absolutePath}",
            "segment=", "search=", "tag=", "segment-null", "search-null", "tag-null",
        )
        assertEquals(run.output, 0, run.exit)
        for (step in listOf("segment", "search", "tag", "segment-null", "search-null", "tag-null")) {
            assertEquals(step, "0:", run.fact(step))
        }
        assertEquals(1, bridgeLogLines(run.pid).size)
    }

    @Test
    fun rule13_charactersOutsideTheBasicPlaneUnpairedSurrogatesAndNulComeBackUnchanged() {
        loadHere()
        val cases = CASES.filter { case -> case.text.any { it.isSurrogate() || it == '\u0000' } }
        assertTrue(cases.size >= 8)
        for (case in cases) {
            assertEquals(show(case.text), case.exact, segment(case.text))
            assertEquals(show(case.text), case.search, search(case.text))
            assertEquals(show(case.text), case.tagged, tag(case.text))
            assertEquals(show(case.text), case.text, segment(case.text).joinToString(""))
        }
        // A whole pair stays one token; a half on its own is a token of one code unit.
        assertEquals(listOf("😀"), segment("😀"))
        assertEquals(listOf("\uDE00", "\uD83D"), segment("\uDE00\uD83D"))
        assertEquals(listOf("你好", "\uD83D", "世界"), segment("你好\uD83D世界"))
    }

    @Test
    fun rule14_textWithNoChineseIsStillCutAndTagged() {
        loadHere()
        val cases = CASES.filter { case ->
            case.text.isNotEmpty() && case.text.none { it in '一'..'鿿' || it.isSurrogate() || it == '\u0000' }
        }
        assertTrue(cases.size >= 6)
        for (case in cases) {
            assertEquals(show(case.text), case.exact, segment(case.text))
            assertEquals(show(case.text), case.search, search(case.text))
            assertEquals(show(case.text), case.tagged, tag(case.text))
        }
    }

    @Test
    fun rule16_textCallsChangeNothingSoTheSameTextAlwaysGivesTheSameAnswer() {
        loadHere()
        repeat(3) {
            for (case in CASES) {
                assertEquals(show(case.text), case.tagged, tag(case.text))
                assertEquals(show(case.text), case.search, search(case.text))
                assertEquals(show(case.text), case.exact, segment(case.text))
            }
        }
        val first = raw("nativeSegment", NANJING)
        val second = raw("nativeSegment", NANJING)
        assertFalse(first === second)
        first[0] = "changed by the caller"
        assertEquals(NANJING_EXACT, segment(NANJING))
    }

    // ---- Threads ----

    @Test
    fun rule17_twoThreadsCallingAtOnceEachGetTheirOwnRightAnswer() {
        loadHere()
        val gate = CyclicBarrier(2)
        val failures = java.util.Collections.synchronizedList(mutableListOf<Throwable>())
        fun worker(name: String, offset: Int) = Thread({
            try {
                gate.await(30, TimeUnit.SECONDS)
                repeat(150) { round ->
                    val case = CASES[(round + offset) % CASES.size]
                    when ((round + offset) % 3) {
                        0 -> assertEquals(show(case.text), case.exact, segment(case.text))
                        1 -> assertEquals(show(case.text), case.search, search(case.text))
                        else -> assertEquals(show(case.text), case.tagged, tag(case.text))
                    }
                }
            } catch (failure: Throwable) {
                failures += failure
            }
        }, name)
        val threads = listOf(worker("contract-a", 0), worker("contract-b", 7))
        threads.forEach { it.start() }
        threads.forEach { it.join(120_000) }
        assertTrue(threads.none { it.isAlive })
        assertEquals(failures.toString(), 0, failures.size)
    }

    @Test
    fun rule18_twoThreadsLoadingAtOnceBothGetTrueAndTheFilesAreLoadedOnce() {
        val run = helper("init-race=${shipped.absolutePath}", "segment=${hex(NANJING)}")
        assertEquals(run.output, 0, run.exit)
        assertEquals("true,true", run.fact("init-race"))
        assertEquals(encode(NANJING_EXACT), run.fact("segment"))
        val lines = bridgeLogLines(run.pid).filter { it.startsWith("I/") }
        assertEquals(lines.toString(), 1, lines.size)
    }

    @Test
    fun rule19_aTextCallDuringALoadSeesNothingLoadedOrEverythingLoaded() {
        val run = helper("load-race=${shipped.absolutePath}|${hex(NANJING)}", "segment=${hex(NANJING)}")
        assertEquals(run.output, 0, run.exit)
        assertEquals("true", run.fact("load-race-init"))
        val seen = run.fact("load-race").split("|").toSet()
        assertTrue(seen.toString(), seen.contains(encode(NANJING_EXACT)))
        assertEquals(seen.toString(), emptySet<String>(), seen - setOf("0:", encode(NANJING_EXACT)))
        assertEquals(encode(NANJING_EXACT), run.fact("segment"))
    }

    // ---- The app's own caller ----

    @Test
    fun rule20_theAppsOwnCallerLoadsFromItsFilesFolderAndGetsTheSameAnswers() {
        val caller = JiebaEngine(target)
        assertTrue(caller.ensureInitialized())
        assertTrue(caller.isReady)
        assertTrue(File(target.filesDir, "jieba/jieba.dict.utf8").isFile)
        assertTrue(File(target.filesDir, "jieba/hmm_model.utf8").isFile)
        for (case in CASES) {
            assertEquals(show(case.text), case.exact, caller.segment(case.text))
            assertEquals(show(case.text), case.search, caller.segmentForSearch(case.text))
            assertEquals(show(case.text), case.tagged.chunked(2).map { it[0] to it[1] }, caller.posTag(case.text))
        }
    }

    // ---- Harness: this process ----

    private val here by lazy { JiebaEngine(target) }

    private fun invoke(name: String, argument: String?): Any? {
        val entry = JiebaEngine::class.java.getDeclaredMethod(name, String::class.java)
        entry.isAccessible = true
        return try {
            entry.invoke(here, argument)
        } catch (wrapped: InvocationTargetException) {
            throw wrapped.cause ?: wrapped
        }
    }

    /** Whatever was loaded first in this process stays; both possible sources hold the shipped files. */
    private fun loadHere() = assertEquals(true, invoke("nativeInit", shipped.absolutePath))

    @Suppress("UNCHECKED_CAST")
    private fun raw(name: String, text: String?): Array<String> {
        val result = invoke(name, text)
        assertNotNull("$name returned null", result)
        return result as Array<String>
    }

    private fun segment(text: String) = raw("nativeSegment", text).toList()
    private fun search(text: String) = raw("nativeSegmentForSearch", text).toList()
    private fun tag(text: String) = raw("nativePosTag", text).toList()

    // ---- Harness: the helper process ----

    private class Run(val exit: Int, private val all: List<Pair<String, String>>, val output: String) {
        fun facts(key: String): List<String> = all.filter { it.first == key }.map { it.second }
        fun fact(key: String): String = facts(key).last()
        val pid: Int get() = fact("pid").toInt()
    }

    private var runs = 0

    private fun helper(vararg steps: String): Run {
        val facts = File(work, "facts-${runs++}.txt")
        val app = target.applicationInfo
        val libraries = listOf(app.nativeLibraryDir, "${app.sourceDir}!/lib/${Build.SUPPORTED_ABIS[0]}")
            .joinToString(File.pathSeparator)
        val command = listOf(
            "/system/bin/app_process", "/system/bin", "com.usesenko.app.shared.JiebaBridgeHelperMain",
            app.sourceDir, libraries, facts.absolutePath,
        ) + steps
        val builder = ProcessBuilder(command).redirectErrorStream(true).directory(work)
        builder.environment()["CLASSPATH"] = instrumentation.context.packageCodePath
        val process = builder.start()
        val output = StringBuilder()
        val drain = Thread { runCatching { process.inputStream.bufferedReader().forEachLine { output.appendLine(it) } } }
        drain.start()
        if (!process.waitFor(120, TimeUnit.SECONDS)) {
            process.destroyForcibly()
            throw AssertionError("helper did not end: ${steps.toList()}\n$output")
        }
        drain.join(5000)
        val parsed = if (facts.isFile) facts.readLines().filter { it.contains('=') }
            .map { it.substringBefore('=') to it.substringAfter('=') } else emptyList()
        assertTrue(
            "helper did not start: ${steps.toList()} exit=${process.exitValue()}\n$output",
            parsed.any { it.first == "loaded" },
        )
        return Run(process.exitValue(), parsed, output.toString())
    }

    /**
     * A load from [folder] returns false and leaves the process unharmed: a text call still
     * answers, and a later load from a good folder works. The library logs one error line for
     * the refused load, which names the file [names] and not the folder it was looked for in.
     */
    private fun assertLoadIsRefused(folder: File, names: String) {
        val text = hex(NANJING)
        val run = helper("init=${folder.absolutePath}", "segment=$text", "init=${shipped.absolutePath}", "segment=$text")
        assertEquals("${folder.name}: exit status; helper output:\n${run.output}", 0, run.exit)
        assertEquals(folder.name, listOf("false", "true"), run.facts("init"))
        assertEquals(folder.name, listOf("0:", encode(NANJING_EXACT)), run.facts("segment"))
        val lines = bridgeLogLines(run.pid)
        // The refused load, the text call made while nothing was loaded, then the good load.
        assertEquals("${folder.name}: $lines", listOf('E', 'E', 'I'), lines.map { it[0] })
        assertTrue("${folder.name}: ${lines[0]}", lines[0].contains(names))
        assertFalse("${folder.name}: ${lines[0]}", lines[0].contains(work.absolutePath) || lines[0].contains(folder.name))
    }

    /** A load from [folder] kills the helper with SIGABRT before it returns, and the library logs nothing. */
    private fun assertLoadAborts(folder: File) {
        val run = helper("init=${folder.absolutePath}", "exit=0")
        assertEquals("${folder.name}: exit status; helper output:\n${run.output}", 128 + OsConstants.SIGABRT, run.exit)
        assertEquals(folder.name, emptyList<String>(), run.facts("init"))
        assertEquals(folder.name, emptyList<String>(), bridgeLogLines(run.pid))
    }

    /** A folder under the work folder; SHIPPED copies the app's asset, null leaves the file out. */
    private fun folder(name: String, dictionary: ByteArray? = null, model: ByteArray? = null): File {
        val made = File(work, name)
        assertTrue(made.mkdirs() || made.isDirectory)
        fun put(file: String, bytes: ByteArray?) {
            when {
                bytes == null -> Unit
                bytes === SHIPPED -> target.assets.open("jieba/$file").use { input ->
                    File(made, file).outputStream().use { input.copyTo(it) }
                }
                else -> File(made, file).writeBytes(bytes)
            }
        }
        put("jieba.dict.utf8", dictionary)
        put("hmm_model.utf8", model)
        return made
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command))
            .bufferedReader().use { it.readText() }

    /** The library's own lines for one process, oldest first, each starting with its priority letter. */
    private fun bridgeLogLines(pid: Int): List<String> {
        Thread.sleep(300)
        return shell("logcat -d -v brief --pid=$pid -s JiebaJNI:V").lines().filter { it.contains("JiebaJNI") }
    }

    private class Case(val text: String, val exact: List<String>, val search: List<String>, val tagged: List<String>)

    private companion object {
        val ENTRY_POINTS = listOf("nativeSegment", "nativeSegmentForSearch", "nativePosTag")

        /** Marker: copy this file from the app's assets. */
        val SHIPPED = ByteArray(0)

        const val NANJING = "南京市长江大桥"
        val NANJING_EXACT = listOf("南京市", "长江大桥")

        /** Three words that cut the same sentence another way, with tags the shipped file does not give them. */
        val SMALL_DICTIONARY = "南京 100 ns\n市长 100 n\n江大桥 100 nr\n".toByteArray()
        val NANJING_SMALL = listOf("南京", "市长", "江大桥")
        val NANJING_SMALL_TAGGED = listOf("南京", "ns", "市长", "n", "江大桥", "nr")

        fun hex(text: String): String = text.map { "%04x".format(it.code) }.joinToString("")

        /** The helper's way of writing an array: length, ':', elements in hex joined by ','. */
        fun encode(array: List<String>): String = "${array.size}:" + array.joinToString(",") { hex(it) }

        /** A string that is safe to print in a failure message whatever it holds. */
        fun show(text: String): String = text.map { unit ->
            if (unit.isSurrogate() || unit.code < 0x20) "\\u%04X".format(unit.code) else unit.toString()
        }.joinToString("", "\"", "\"")

        /**
         * The fixed sentence set with the answers of the three text entry points, taken from the
         * shipped dictionary and model on an API 34 arm64 emulator.
         */
        val CASES = listOf(
            Case(
                "南京市长江大桥",
                exact = listOf("南京市", "长江大桥"),
                search = listOf("南京", "京市", "南京市", "长江", "大桥", "长江大桥"),
                tagged = listOf("南京市", "ns", "长江大桥", "ns"),
            ),
            Case(
                "结婚的和尚未结婚的",
                exact = listOf("结婚", "的", "和", "尚未", "结婚", "的"),
                search = listOf("结婚", "的", "和", "尚未", "结婚", "的"),
                tagged = listOf("结婚", "v", "的", "uj", "和", "c", "尚未", "d", "结婚", "v", "的", "uj"),
            ),
            Case(
                "中国科学院计算技术研究所",
                exact = listOf("中国科学院计算技术研究所"),
                search = listOf("中国", "科学", "学院", "计算", "技术", "研究", "科学院", "研究所", "中国科学院计算技术研究所"),
                tagged = listOf("中国科学院计算技术研究所", "nt"),
            ),
            Case(
                "小明硕士毕业于中国科学院计算所，后在日本京都大学深造",
                exact = listOf("小明", "硕士", "毕业", "于", "中国科学院", "计算所", "，", "后", "在", "日本京都大学", "深造"),
                search = listOf(
                    "小明", "硕士", "毕业", "于", "中国", "科学", "学院", "科学院", "中国科学院", "计算", "计算所", "，", "后", "在", "日本", "京都",
                    "大学", "日本京都大学", "深造",
                ),
                tagged = listOf(
                    "小明", "x", "硕士", "n", "毕业", "n", "于", "p", "中国科学院", "nt", "计算所", "n", "，", "x", "后", "f", "在",
                    "p", "日本京都大学", "nt", "深造", "v",
                ),
            ),
            Case(
                "他来到了网易杭研大厦",
                exact = listOf("他", "来到", "了", "网易", "杭研", "大厦"),
                search = listOf("他", "来到", "了", "网易", "杭研", "大厦"),
                tagged = listOf("他", "r", "来到", "v", "了", "ul", "网易", "n", "杭研", "x", "大厦", "n"),
            ),
            Case(
                "我在2024年用iPhone 15拍了3张照片。",
                exact = listOf("我", "在", "2024", "年用", "iPhone", " ", "15", "拍", "了", "3", "张", "照片", "。"),
                search = listOf("我", "在", "2024", "年用", "iPhone", " ", "15", "拍", "了", "3", "张", "照片", "。"),
                tagged = listOf(
                    "我", "r", "在", "p", "2024", "m", "年用", "x", "iPhone", "eng", " ", "x", "15", "m", "拍", "v", "了",
                    "ul", "3", "x", "张", "q", "照片", "n", "。", "x",
                ),
            ),
            Case(
                "苹果iPhone手机很好用",
                exact = listOf("苹果", "iPhone", "手机", "很", "好", "用"),
                search = listOf("苹果", "iPhone", "手机", "很", "好", "用"),
                tagged = listOf("苹果", "n", "iPhone", "eng", "手机", "n", "很", "zg", "好", "a", "用", "p"),
            ),
            Case(
                "第一行\u000A第二行",
                exact = listOf("第一行", "\u000A", "第二行"),
                search = listOf("第一", "一行", "第一行", "\u000A", "第二", "二行", "第二行"),
                tagged = listOf("第一行", "m", "\u000A", "x", "第二行", "m"),
            ),
            Case(
                "",
                exact = listOf(),
                search = listOf(),
                tagged = listOf(),
            ),
            Case(
                "  \u0009\u000A",
                exact = listOf(" ", " ", "\u0009", "\u000A"),
                search = listOf(" ", " ", "\u0009", "\u000A"),
                tagged = listOf(" ", "x", " ", "x", "\u0009", "x", "\u000A", "x"),
            ),
            Case(
                "Hello, world! It's 9:30.",
                exact = listOf("Hello", ",", " ", "world", "!", " ", "It", "'", "s", " ", "9", ":", "30", "."),
                search = listOf("Hello", ",", " ", "world", "!", " ", "It", "'", "s", " ", "9", ":", "30", "."),
                tagged = listOf(
                    "Hello", "eng", ",", "x", " ", "x", "world", "eng", "!", "x", " ", "x", "It", "eng", "'", "x",
                    "s", "x", " ", "x", "9", "x", ":", "x", "30", "m", ".", "x",
                ),
            ),
            Case(
                "A",
                exact = listOf("A"),
                search = listOf("A"),
                tagged = listOf("A", "x"),
            ),
            Case(
                "3.14",
                exact = listOf("3.14"),
                search = listOf("3.14"),
                tagged = listOf("3.14", "eng"),
            ),
            Case(
                "na\u00EFve caf\u00E9 \u03A9",
                exact = listOf("na", "\u00EF", "ve", " ", "caf", "\u00E9", " ", "\u03A9"),
                search = listOf("na", "\u00EF", "ve", " ", "caf", "\u00E9", " ", "\u03A9"),
                tagged = listOf(
                    "na", "eng", "\u00EF", "x", "ve", "eng", " ", "x", "caf", "eng", "\u00E9", "x", " ", "x",
                    "\u03A9", "x",
                ),
            ),
            Case(
                "今天天气真好\uD83D\uDE00\uD83D\uDC4D",
                exact = listOf("今天天气", "真好", "\uD83D\uDE00", "\uD83D\uDC4D"),
                search = listOf("今天", "天天", "天气", "今天天气", "真好", "\uD83D\uDE00", "\uD83D\uDC4D"),
                tagged = listOf("今天天气", "i", "真好", "d", "\uD83D\uDE00", "x", "\uD83D\uDC4D", "x"),
            ),
            Case(
                "\uD83D\uDE00",
                exact = listOf("\uD83D\uDE00"),
                search = listOf("\uD83D\uDE00"),
                tagged = listOf("\uD83D\uDE00", "x"),
            ),
            Case(
                "\uD83D\uDC68\u200D\uD83D\uDC69\u200D\uD83D\uDC67",
                exact = listOf("\uD83D\uDC68", "\u200D", "\uD83D\uDC69", "\u200D", "\uD83D\uDC67"),
                search = listOf("\uD83D\uDC68", "\u200D", "\uD83D\uDC69", "\u200D", "\uD83D\uDC67"),
                tagged = listOf(
                    "\uD83D\uDC68", "x", "\u200D", "x", "\uD83D\uDC69", "x", "\u200D", "x", "\uD83D\uDC67", "x",
                ),
            ),
            Case(
                "\uD842\uDFB7野家",
                exact = listOf("\uD842\uDFB7", "野", "家"),
                search = listOf("\uD842\uDFB7", "野", "家"),
                tagged = listOf("\uD842\uDFB7", "x", "野", "n", "家", "q"),
            ),
            Case(
                "你好\uD83D世界",
                exact = listOf("你好", "\uD83D", "世界"),
                search = listOf("你好", "\uD83D", "世界"),
                tagged = listOf("你好", "l", "\uD83D", "x", "世界", "n"),
            ),
            Case(
                "\uDE00",
                exact = listOf("\uDE00"),
                search = listOf("\uDE00"),
                tagged = listOf("\uDE00", "x"),
            ),
            Case(
                "\uD83D",
                exact = listOf("\uD83D"),
                search = listOf("\uD83D"),
                tagged = listOf("\uD83D", "x"),
            ),
            Case(
                "\uDE00\uD83D",
                exact = listOf("\uDE00", "\uD83D"),
                search = listOf("\uDE00", "\uD83D"),
                tagged = listOf("\uDE00", "x", "\uD83D", "x"),
            ),
            Case(
                "中\u0000文",
                exact = listOf("中", "\u0000", "文"),
                search = listOf("中", "\u0000", "文"),
                tagged = listOf("中", "f", "\u0000", "x", "文", "n"),
            ),
            Case(
                "\u0000",
                exact = listOf("\u0000"),
                search = listOf("\u0000"),
                tagged = listOf("\u0000", "x"),
            ),
            Case(
                "東京は日本の首都です",
                exact = listOf("東京", "は", "日本", "の", "首都", "で", "す"),
                search = listOf("東京", "は", "日本", "の", "首都", "で", "す"),
                tagged = listOf("東京", "x", "は", "x", "日本", "ns", "の", "x", "首都", "d", "で", "x", "す", "x"),
            ),
            Case(
                "\uD55C\uAD6D\uC5B4 \uD14D\uC2A4\uD2B8",
                exact = listOf("\uD55C", "\uAD6D", "\uC5B4", " ", "\uD14D", "\uC2A4", "\uD2B8"),
                search = listOf("\uD55C", "\uAD6D", "\uC5B4", " ", "\uD14D", "\uC2A4", "\uD2B8"),
                tagged = listOf(
                    "\uD55C", "x", "\uAD6D", "x", "\uC5B4", "x", " ", "x", "\uD14D", "x", "\uC2A4", "x", "\uD2B8",
                    "x",
                ),
            ),
        )
    }
}
