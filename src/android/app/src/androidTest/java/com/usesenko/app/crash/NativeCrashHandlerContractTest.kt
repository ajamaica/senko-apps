package com.usesenko.app.crash

import android.os.Build
import android.os.ParcelFileDescriptor
import android.system.Os
import android.system.OsConstants
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.concurrent.TimeUnit

/**
 * Contract of the native crash library, docs/cleanroom/android/native-crash-handler.md.
 * Test names carry the rule numbers of that document.
 *
 * A fatal signal cannot be raised in the instrumented process, so every test starts a short-lived
 * process (NativeCrashHelperMain, through /system/bin/app_process) that loads the app's real
 * library, installs the handler and dies; the test then reads what was left behind: the exit
 * status, the record folder, and the system's own crash report in the device log.
 *
 * Run on a device or emulator that may be wiped:
 *   ANDROID_SERIAL=<serial> ./gradlew :app:connectedDebugAndroidTest \
 *     -Pandroid.testInstrumentationRunnerArguments.class=com.usesenko.app.crash.NativeCrashHandlerContractTest
 */
@RunWith(AndroidJUnit4::class)
class NativeCrashHandlerContractTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val target = instrumentation.targetContext
    private lateinit var work: File

    @Before
    fun createWorkFolder() {
        work = File(target.cacheDir, "native-crash-contract/${System.nanoTime()}")
        assertTrue(work.mkdirs())
    }

    @After
    fun removeWorkFolder() {
        work.walkTopDown().filter { it.isDirectory }.forEach { it.setWritable(true) }
        File(target.cacheDir, "native-crash-contract").deleteRecursively()
    }

    // ---- Installing ----

    @Test
    fun rule01_loadingTheLibraryAloneInstallsNothing() {
        val run = helper("load", "kill=$SIGSEGV")
        assertKilledBy(SIGSEGV, run)
        assertTrue(work.walkTopDown().none { it.name.startsWith("native-crash-") })
        assertEquals(0, installLogLines(run.pid).size)
    }

    @Test
    fun rule02_aNullFolderInstallsNothingAndLogsNothing() {
        val run = helper("native-null", "kill=$SIGSEGV")
        assertKilledBy(SIGSEGV, run)
        assertTrue(work.walkTopDown().none { it.name.startsWith("native-crash-") })
        assertEquals(0, installLogLines(run.pid).size)
        assertSystemReport(run, SIGSEGV)
    }

    @Test
    fun rule03_aFolderPathLongerThan511BytesMakesInstallFailCleanly() {
        // Two long components, then one that the 511-byte limit would cut in the middle.
        val parent = File(File(work, "a".repeat(200)), "b".repeat(200))
        assertTrue(parent.mkdirs())
        val room = 511 - parent.absolutePath.length - 1
        assertTrue("work folder path too long for this test", room in 1..200)
        val asked = File(parent, "c".repeat(room + 1))
        val cut = File(parent, "c".repeat(room))
        assertEquals(512, asked.absolutePath.toByteArray().size)

        val run = helper("native=${asked.absolutePath}", "kill=$SIGBUS")

        // Nothing was installed: the signal ends the process as if the library were not there…
        assertKilledBy(SIGBUS, run)
        assertSystemReport(run, SIGBUS)
        // …no folder was made, neither the one asked for nor the one a cut path would name…
        assertFalse(asked.exists())
        assertFalse(cut.exists())
        assertTrue(work.walkTopDown().none { it.name.startsWith("native-crash-") })
        // …and one line says so, without the path.
        val lines = installLogLines(run.pid)
        assertEquals(lines.toString(), 1, lines.size)
        assertTrue(lines[0], lines[0].startsWith("E/SenkoCrashHandler"))
        assertFalse(lines[0], lines[0].contains("ccc") || lines[0].contains(work.absolutePath))
    }

    @Test
    fun rule03_aFolderPathOfExactly511BytesIsKeptWholeAndARefusedInstallDoesNotBlockALaterOne() {
        val parent = File(File(work, "a".repeat(200)), "b".repeat(200))
        assertTrue(parent.mkdirs())
        val room = 511 - parent.absolutePath.length - 1
        assertTrue("work folder path too long for this test", room in 1..200)
        val tooLong = File(parent, "c".repeat(room + 40))
        val longest = File(parent, "d".repeat(room))
        assertEquals(511, longest.absolutePath.toByteArray().size)

        val run = helper("native=${tooLong.absolutePath}", "native=${longest.absolutePath}", "kill=$SIGBUS")

        assertKilledBy(SIGBUS, run)
        assertFalse(tooLong.exists())
        assertComplete(singleRecord(longest))
        assertEquals(listOf('E', 'I'), installLogLines(run.pid).map { it[0] })
    }

    @Test
    fun rule04_installCreatesTheFolderButNotItsParents() {
        val single = File(work, "single")
        val nested = File(work, "absent/nested")
        val run = helper("native=${single.absolutePath}", "native=${nested.absolutePath}", "exit=0")
        assertEquals(0, run.exit)
        assertTrue(single.isDirectory)
        assertFalse(nested.exists())
        assertFalse(nested.parentFile!!.exists())
    }

    @Test
    fun rule05_exactlySixSignalsAreHandled() {
        for ((signal, name) in HANDLED) {
            val folder = File(work, "handled-$signal")
            val run = helper("install=${folder.absolutePath}", "kill=$signal")
            assertKilledBy(signal, run)
            val record = singleRecord(folder)
            assertEquals("Signal: $signal ($name)", record.lines[2])
            assertSystemReport(run, signal)
        }
        for (signal in listOf(OsConstants.SIGTRAP, OsConstants.SIGTERM)) {
            val folder = File(work, "other-$signal")
            val run = helper("install=${folder.absolutePath}", "kill=$signal")
            assertKilledBy(signal, run)
            assertEquals("no record for signal $signal", 0, records(folder).size)
        }
    }

    @Test
    fun rule06_installWritesOneInfoLogLineNamingTheFolder() {
        val folder = File(work, "logged")
        val run = helper("native=${folder.absolutePath}", "exit=0")
        assertEquals(0, run.exit)
        val lines = installLogLines(run.pid)
        assertEquals(lines.toString(), 1, lines.size)
        assertTrue(lines[0], lines[0].startsWith("I/SenkoCrashHandler"))
        assertTrue(lines[0], lines[0].contains(folder.absolutePath))
    }

    @Test
    fun rule07_aSecondNativeInstallDoesNothingAndTheChainToTheSystemStaysWhole() {
        val first = File(work, "first")
        val second = File(work, "second")
        val run = helper("native=${first.absolutePath}", "native=${second.absolutePath}", "exit=0")
        assertEquals(0, run.exit)
        assertEquals(2, run.facts("done").size)
        assertTrue(first.isDirectory)
        assertFalse(second.exists())
        assertEquals(1, installLogLines(run.pid).size)

        // After two installs a crash is recorded once, in the first folder, and then handed to the
        // system's reporter exactly as after one install: same signal, and the system's own report.
        val crashed = helper("native=${first.absolutePath}", "native=${second.absolutePath}", "kill=$SIGBUS")
        assertEquals(2, crashed.facts("done").size)
        assertKilledBy(SIGBUS, crashed)
        assertFalse(second.exists())
        val record = singleRecord(first)
        assertEquals("Signal: $SIGBUS (SIGBUS)", record.lines[2])
        assertComplete(record)
        assertSystemReport(crashed, SIGBUS)
    }

    @Test
    fun rule05_aSignalThatWasIgnoredBeforeInstallStaysIgnoredAndLeavesNoRecord() {
        // What the platform does with an ignored signal when the library is not there at all.
        val control = helper("ignore=$SIGFPE", "send=$SIGFPE", "exit=0")
        assertEquals(control.output, 0, control.exit)
        assertEquals("$SIGFPE", control.fact("sentAndAlive"))

        val folder = File(work, "ignored")
        val run = helper("ignore=$SIGFPE", "install=${folder.absolutePath}", "send=$SIGFPE", "send=$SIGFPE", "kill=$SIGSEGV")

        // The signal was sent, twice, after the install, and the process lived through both.
        assertEquals("$SIGFPE", run.fact("ignored"))
        assertEquals(listOf("$SIGFPE", "$SIGFPE"), run.facts("sentAndAlive"))
        assertEquals(1, installLogLines(run.pid).size)
        // It left no record and did not use up the one record of the process: the real crash
        // that follows is recorded, and ends the process in the usual way.
        assertKilledBy(SIGSEGV, run)
        val record = singleRecord(folder)
        assertEquals("Signal: $SIGSEGV (SIGSEGV)", record.lines[2])
        assertComplete(record)
        assertSystemReport(run, SIGSEGV)
    }

    @Test
    fun rule05_anExtendedFormActionWhoseHandlerIsIgnoreStaysIgnoredToo() {
        // The kernel reads "ignore" from the handler value whatever the form of the action.
        val control = helper("ignore-extended=$SIGSYS", "send=$SIGSYS", "exit=0")
        assertEquals(control.output, 0, control.exit)
        assertEquals("$SIGSYS", control.fact("sentAndAlive"))

        val folder = File(work, "ignored-extended")
        val run = helper("ignore-extended=$SIGSYS", "install=${folder.absolutePath}", "send=$SIGSYS", "kill=$SIGBUS")
        assertEquals("$SIGSYS", run.fact("ignored"))
        assertEquals(listOf("$SIGSYS"), run.facts("sentAndAlive"))
        assertKilledBy(SIGBUS, run)
        val record = singleRecord(folder)
        assertEquals("Signal: $SIGBUS (SIGBUS)", record.lines[2])
        assertComplete(record)
        assertSystemReport(run, SIGBUS)
    }

    // ---- Handling a signal ----

    @Test
    fun rule08_reviewFocus1_aSecondSignalWhileTheFirstIsHandledLeavesOneRecordOfTheFirst() {
        // The helper sends the second signal the moment it sees the first one's record appear,
        // and notes that it is sending. Two kinds of run prove nothing and are tried again, five
        // tries in all: one where the process was gone before the send, and one where the
        // system's reporter stalled on the stray signal and the helper gave up waiting to die.
        var folder = File(work, "second-signal-0")
        var run = secondSignalRun(folder)
        var attempt = 1
        while ((!run.has("secondSignalSending") || run.exit == 42) && attempt < 5) {
            folder = File(work, "second-signal-$attempt")
            run = secondSignalRun(folder)
            attempt++
        }
        assertTrue("the second signal was never sent while the first was in hand", run.has("secondSignalSending"))
        assertNotEquals(run.fact("signalThread"), run.fact("secondSignalSending"))

        // The library's part: one record, of the first signal, whole.
        val record = singleRecord(folder)
        assertEquals("Signal: $SIGSEGV (SIGSEGV)", record.lines[2])
        assertComplete(record)

        // The system's part: its reporter takes whichever of the two signals reaches it first,
        // reports that one and ends the process with it. Usually that is the first.
        val ending = run.exit - 128
        Log.i("NativeCrashContract", "second signal: process ended by signal $ending after $attempt run(s)")
        assertTrue("exit status ${run.exit}; helper output:\n${run.output}", ending == SIGSEGV || ending == SIGBUS)
        assertSystemReport(run, ending)
    }

    private fun secondSignalRun(folder: File): Run =
        helper("install=${folder.absolutePath}", "fault-then-kill=$SIGBUS,${folder.absolutePath}", mayOutlive = true)

    @Test
    fun rule09_anEmptyFolderStringWritesNoRecordAndStillPassesTheSignalOn() {
        val run = helper("native=", "kill=$SIGILL")
        assertKilledBy(SIGILL, run)
        assertTrue(work.walkTopDown().none { it.name.startsWith("native-crash-") })
        assertSystemReport(run, SIGILL)
    }

    @Test
    fun rule10_theRecordIsNamedAfterTheLocalTimeOfTheCrash() {
        val folder = File(work, "named")
        val before = System.currentTimeMillis()
        helper("install=${folder.absolutePath}", "kill=$SIGABRT")
        val after = System.currentTimeMillis()

        val record = singleRecord(folder)
        val match = Regex("""native-crash-(\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2})\.log""").matchEntire(record.file.name)
        assertNotNull(record.file.name, match)
        val stamp = SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", Locale.US).parse(match!!.groupValues[1])!!.time
        assertTrue("stamp $stamp outside $before..$after", stamp in (before - 1000)..after)
        // The Time line shows the same second with a space and colons.
        val shown = SimpleDateFormat("yyyy-MM-dd HH:mm:ss", Locale.US).format(Date(stamp))
        assertEquals("Time: $shown", record.lines[1])
    }

    @Test
    fun rule11_aSecondRecordOfTheSameSecondGetsANumberAndTheFirstIsLeftAlone() {
        val folder = File(work, "same-second")
        assertTrue(folder.mkdirs())
        val names = SimpleDateFormat("yyyy-MM-dd_HH-mm-ss", Locale.US)
        val now = System.currentTimeMillis()
        // A record already there for every second the crash can fall in: the new one must collide.
        val stamps = (0L..60L).map { names.format(Date(now + it * 1000)) }
        val earlier = stamps.map { File(folder, "native-crash-$it.log") }
        earlier.forEach { it.writeText("EARLIER ".repeat(100)) }

        helper("install=${folder.absolutePath}", "kill=$SIGFPE")

        assertTrue(earlier.all { it.readText() == "EARLIER ".repeat(100) })
        val added = folder.listFiles()!!.filter { it !in earlier }
        assertEquals(added.toString(), 1, added.size)
        val match = Regex("""native-crash-(\d{4}-\d{2}-\d{2}_\d{2}-\d{2}-\d{2})-1\.log""").matchEntire(added[0].name)
        assertNotNull(added[0].name, match)
        assertTrue(match!!.groupValues[1] in stamps)
        val second = Record(added[0])
        assertEquals("Signal: $SIGFPE (SIGFPE)", second.lines[2])
        assertEquals("Time: ${match.groupValues[1].replace('_', ' ').replaceRange(13, 14, ":").replaceRange(16, 17, ":")}", second.lines[1])
        assertComplete(second)

        // With the first number taken as well, a third record of that second gets the next one.
        stamps.forEach { File(folder, "native-crash-$it-1.log").let { taken -> if (!taken.exists()) taken.writeText("TAKEN") } }
        val before = folder.listFiles()!!.toSet()
        helper("install=${folder.absolutePath}", "kill=$SIGILL")
        val third = folder.listFiles()!!.filter { it !in before }
        assertEquals(third.toString(), 1, third.size)
        assertTrue(third[0].name, Regex("""native-crash-[\d_-]{19}-2\.log""").matches(third[0].name))
        assertEquals("Signal: $SIGILL (SIGILL)", Record(third[0]).lines[2])
        // The numbered names are still crash reports to the app's readers.
        assertTrue(third[0].name.startsWith("native-crash-") && third[0].name.endsWith(".log"))
    }

    @Test
    fun rule12_reviewFocus2_aFolderThatCannotBeCreatedLeavesNoRecordAndTheSignalIsStillPassedOn() {
        val missing = File(work, "absent/deeper")
        val run = helper("install=/proc/self/nothing/here", "kill=$SIGSEGV")
        assertKilledBy(SIGSEGV, run)
        assertSystemReport(run, SIGSEGV)

        val second = helper("native=${missing.absolutePath}", "kill=$SIGABRT")
        assertKilledBy(SIGABRT, second)
        assertFalse(missing.parentFile!!.exists())
        assertSystemReport(second, SIGABRT)
    }

    @Test
    fun rule12_reviewFocus2_aFolderThatCannotBeWrittenLeavesNoRecordAndTheSignalIsStillPassedOn() {
        val folder = File(work, "read-only")
        assertTrue(folder.mkdirs())
        Os.chmod(folder.absolutePath, 0x140) // r-x------
        val run = helper("install=${folder.absolutePath}", "kill=$SIGBUS")
        assertKilledBy(SIGBUS, run)
        assertEquals(0, folder.list()!!.size)
        assertSystemReport(run, SIGBUS)
    }

    @Test
    fun rule13_aFaultRecordHasTheFaultFieldsInOrder() {
        val folder = File(work, "fault")
        val run = helper("install=${folder.absolutePath}", "fault")
        assertKilledBy(SIGSEGV, run)
        val record = singleRecord(folder)
        val lines = record.lines
        assertEquals("=== Senko Native Crash ===", lines[0])
        assertTrue(lines[1], Regex("""Time: \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}""").matches(lines[1]))
        assertEquals("Signal: $SIGSEGV (SIGSEGV)", lines[2])
        assertEquals("si_code: 1", lines[3])
        assertEquals("Fault addr: 0x7ff0", lines[4])
        assertEquals("PID: ${run.pid}  TID: ${run.pid}  Thread: ${run.fact("mainThreadName")}", lines[5])
        assertEquals("", lines[6])
        assertFalse(record.text.contains("Sent by:"))
        assertComplete(record)
    }

    @Test
    fun rule14_aSentSignalRecordNamesTheSenderAndHasNoAddress() {
        val folder = File(work, "sent")
        val run = helper("install=${folder.absolutePath}", "kill=$SIGABRT")
        assertKilledBy(SIGABRT, run)
        val record = singleRecord(folder)
        val lines = record.lines
        assertEquals("=== Senko Native Crash ===", lines[0])
        assertTrue(lines[1], Regex("""Time: \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}""").matches(lines[1]))
        assertEquals("Signal: $SIGABRT (SIGABRT)", lines[2])
        assertEquals("si_code: 0 (SI_USER)", lines[3])
        // The sender is this very process, so a remark in brackets follows the uid.
        assertTrue(lines[4], lines[4].startsWith("Sent by: pid=${run.pid} uid=${run.fact("uid")} ("))
        assertTrue(lines[5], lines[5].startsWith("Fault addr: n/a"))
        assertEquals("PID: ${run.pid}  TID: ${run.pid}  Thread: ${run.fact("mainThreadName")}", lines[6])
        assertEquals("", lines[7])
        assertComplete(record)
    }

    @Test
    fun rule14_aRuntimeAbortIsRecordedAsASentSignal() {
        val folder = File(work, "abort")
        val run = helper("install=${folder.absolutePath}", "abort")
        assertKilledBy(SIGABRT, run)
        val lines = singleRecord(folder).lines
        assertEquals("Signal: $SIGABRT (SIGABRT)", lines[2])
        assertTrue(lines[3], lines[3] == "si_code: -6 (SI_TKILL)" || lines[3] == "si_code: -1 (SI_QUEUE/abort())")
        assertTrue(lines[4], lines[4].startsWith("Sent by: pid=${run.pid} uid=${run.fact("uid")} ("))
        assertTrue(lines[5], lines[5].startsWith("Fault addr: n/a"))
        assertSystemReport(run, SIGABRT)
    }

    @Test
    fun rule15_reviewFocus1_aCrashOffTheMainThreadGivesThatThreadsIdAndName() {
        val folder = File(work, "off-main")
        val run = helper("install=${folder.absolutePath}", "thread-fault")
        assertKilledBy(SIGSEGV, run)
        val record = singleRecord(folder)
        val thread = run.fact("signalThread")
        assertNotEquals(run.pid.toString(), thread)
        // The name is the crashing thread's own, not the process's main thread name.
        assertEquals("contract-second", run.fact("signalThreadName"))
        assertNotEquals(run.fact("mainThreadName"), run.fact("signalThreadName"))
        assertEquals("PID: ${run.pid}  TID: $thread  Thread: contract-second", record.lines[5])
        assertComplete(record)
        val report = assertSystemReport(run, SIGSEGV)
        assertTrue(report, report.contains("pid: ${run.pid}, tid: $thread,"))
    }

    @Test
    fun rule15_aCrashOnTheMainThreadGivesTheMainThreadsName() {
        val folder = File(work, "on-main")
        val run = helper("install=${folder.absolutePath}", "fault")
        assertKilledBy(SIGSEGV, run)
        assertEquals(run.pid.toString(), run.fact("signalThread"))
        assertEquals(run.fact("mainThreadName"), run.fact("signalThreadName"))
        val record = singleRecord(folder)
        assertEquals("PID: ${run.pid}  TID: ${run.pid}  Thread: ${run.fact("signalThreadName")}", record.lines[5])
    }

    @Test
    fun rule16_theBacktraceFollowsTheSummaryAndListsAtMost32Addresses() {
        val folder = File(work, "frames")
        helper("install=${folder.absolutePath}", "fault")
        val record = singleRecord(folder)
        val lines = record.lines
        val heading = lines.indexOfFirst { it.startsWith("Backtrace") }
        assertTrue("no backtrace in:\n${record.text}", heading > 6)
        assertEquals("", lines[heading - 1])
        val frames = lines.drop(heading + 1).filter { it.startsWith("  #") }
        assertTrue(frames.size in 1..32)
        frames.forEachIndexed { index, line ->
            assertTrue(line, Regex("""  #%02d 0x[0-9a-f]+""".format(index)).matches(line))
        }
        // The addresses are the last thing in the record.
        assertEquals(frames, lines.takeLast(frames.size))
        assertTrue(record.text.endsWith("\n"))
    }

    @Test
    fun rule17_reviewFocus2_installingTwiceThroughTheAppEntryPointKeepsTheFirstFolderAndTheChain() {
        val first = File(work, "kept")
        val second = File(work, "ignored")
        val run = helper("install=${first.absolutePath}", "install=${second.absolutePath}", "thread-kill=$SIGSEGV")
        assertKilledBy(SIGSEGV, run)
        assertComplete(singleRecord(first))
        assertEquals(0, records(second).size)
        assertEquals(1, installLogLines(run.pid).size)
        assertSystemReport(run, SIGSEGV)
    }

    @Test
    fun rule18_theRecordHasNothingTheReportReadersTreatAsASectionMark() {
        val folder = File(work, "readers")
        helper("install=${folder.absolutePath}", "fault")
        val record = singleRecord(folder)
        assertFalse(record.lines.contains("--- Stack Trace ---"))
        assertFalse(record.text.contains("\n--- Logcat"))
        assertEquals("=== Senko Native Crash ===", record.lines.first { it.isNotBlank() })
        assertTrue(record.text.toByteArray().size < 4096)
    }

    @Test
    fun rule19_aRecordInTheAppLogFolderIsListedAsACrashReport() {
        val folder = File(target.filesDir, "logs")
        val before = records(folder).map { it.file }.toSet()
        try {
            helper("install=${folder.absolutePath}", "kill=$SIGSEGV")
            val created = records(folder).map { it.file }.filter { it !in before }
            assertEquals(1, created.size)
            assertTrue(CrashReportFiles.crashes(target).any { it.name == created[0].name })
            assertTrue(CrashReportFiles.eligible(target, created[0]))
        } finally {
            records(folder).map { it.file }.filter { it !in before }.forEach { it.delete() }
        }
    }

    // ---- Harness ----

    private class Run(val exit: Int, private val facts: List<Pair<String, String>>, val output: String) {
        fun fact(key: String): String = facts.last { it.first == key }.second
        fun facts(key: String): List<String> = facts.filter { it.first == key }.map { it.second }
        fun has(key: String): Boolean = facts.any { it.first == key }
        val pid: Int get() = fact("pid").toInt()
    }

    private class Record(val file: File) {
        val text: String = file.readText()
        val lines: List<String> = text.removeSuffix("\n").split("\n")
    }

    private var runs = 0

    private fun helper(vararg steps: String, mayOutlive: Boolean = false): Run {
        val facts = File(work, "facts-${runs++}.txt")
        val app = target.applicationInfo
        val libraries = listOf(app.nativeLibraryDir, "${app.sourceDir}!/lib/${Build.SUPPORTED_ABIS[0]}")
            .joinToString(File.pathSeparator)
        val command = listOf(
            "/system/bin/app_process", "/system/bin", "com.usesenko.app.crash.NativeCrashHelperMain",
            app.sourceDir, libraries, facts.absolutePath,
        ) + steps
        val builder = ProcessBuilder(command).redirectErrorStream(true).directory(work)
        builder.environment()["CLASSPATH"] = instrumentation.context.packageCodePath
        val process = builder.start()
        val output = StringBuilder()
        val drain = Thread { runCatching { process.inputStream.bufferedReader().forEachLine { output.appendLine(it) } } }
        drain.start()
        if (!process.waitFor(90, TimeUnit.SECONDS)) {
            process.destroyForcibly()
            throw AssertionError("helper did not end: ${steps.toList()}\n$output")
        }
        drain.join(5000)
        val parsed = if (facts.isFile) facts.readLines().filter { it.contains('=') }
            .map { it.substringBefore('=') to it.substringAfter('=') } else emptyList()
        assertTrue("helper did not start: ${steps.toList()} exit=${process.exitValue()}\n$output", parsed.any { it.first == "pid" })
        if (!mayOutlive) assertNotEquals("helper outlived its signal: ${steps.toList()}\n$output", 42, process.exitValue())
        return Run(process.exitValue(), parsed, output.toString())
    }

    private fun records(folder: File): List<Record> = folder.listFiles().orEmpty()
        .filter { it.isFile && it.name.startsWith("native-crash-") && it.name.endsWith(".log") }
        .map { Record(it) }

    private fun singleRecord(folder: File): Record {
        val found = records(folder)
        assertEquals("records in $folder: ${folder.list()?.toList()}", 1, found.size)
        assertEquals(1, folder.listFiles()!!.size)
        return found[0]
    }

    /** A process killed by a signal reports 128 plus the signal number to its parent. */
    private fun assertKilledBy(signal: Int, run: Run) =
        assertEquals("exit status; helper output:\n${run.output}", 128 + signal, run.exit)

    /** One header, the identity line, the pointer to the system's report, and a clean end. */
    private fun assertComplete(record: Record) {
        assertEquals(record.text, 1, record.lines.count { it == "=== Senko Native Crash ===" })
        assertEquals(record.text, 1, record.lines.count { it.startsWith("PID: ") })
        assertTrue(record.text, record.text.contains("tombstone", ignoreCase = true))
        assertEquals(record.text, 1, record.lines.count { it.startsWith("Backtrace") })
        assertTrue(record.text, record.lines.last().startsWith("  #"))
        assertTrue(record.text.endsWith("\n"))
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command))
            .bufferedReader().use { it.readText() }

    /** The system's own crash report for the helper, as the device log shows it. */
    private fun assertSystemReport(run: Run, signal: Int): String {
        val deadline = System.currentTimeMillis() + 20_000
        var report = ""
        while (System.currentTimeMillis() < deadline) {
            val lines = shell("logcat -b crash -d -v brief").lines()
            val start = lines.indexOfLast { it.contains("pid: ${run.pid}, tid: ") }
            if (start >= 0) {
                report = lines.drop(start).take(12).joinToString("\n")
                if (report.contains("signal $signal (")) return report
            }
            Thread.sleep(250)
        }
        throw AssertionError("no system crash report for pid ${run.pid} signal $signal; last seen:\n$report")
    }

    private fun installLogLines(pid: Int): List<String> {
        Thread.sleep(300)
        return shell("logcat -d -v brief --pid=$pid -s SenkoCrashHandler:V").lines()
            .filter { it.contains("SenkoCrashHandler") }
    }

    private companion object {
        val SIGSEGV = OsConstants.SIGSEGV
        val SIGABRT = OsConstants.SIGABRT
        val SIGBUS = OsConstants.SIGBUS
        val SIGFPE = OsConstants.SIGFPE
        val SIGILL = OsConstants.SIGILL
        val SIGSYS = OsConstants.SIGSYS
        val HANDLED = listOf(
            SIGSEGV to "SIGSEGV", SIGABRT to "SIGABRT", SIGBUS to "SIGBUS",
            SIGFPE to "SIGFPE", SIGILL to "SIGILL", SIGSYS to "SIGSYS",
        )
    }
}
