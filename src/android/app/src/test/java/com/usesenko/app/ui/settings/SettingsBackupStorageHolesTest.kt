package com.usesenko.app.ui.settings

import com.usesenko.app.R
import com.usesenko.app.backup.BackupCategory
import com.usesenko.app.backup.BackupHistory
import com.usesenko.app.ui.settings.backup.BackupViewModel
import com.usesenko.app.ui.settings.backup.categoryNameRes
import com.usesenko.app.ui.settings.backup.formatTimeOnly
import com.usesenko.app.ui.settings.backup.formatTimestamp
import com.usesenko.app.ui.settings.backup.humanBytes
import java.io.File
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import java.nio.file.Files
import java.security.MessageDigest
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract around the holes described in
 * docs/cleanroom/android/settings-backup-storage-holes.md.
 *
 * Holes 7 and 8 are plain code and are run here. The other holes are
 * composable code, which a JVM test cannot run;
 * SettingsBackupStorageHolesUiTest (instrumented) drives those. The
 * `contract_` tests pin what the holes must fit into: the callable surface of
 * the ten files, the resources the holes name, the formatting the screens
 * share, the state owners the holes call, and what the About and licence
 * pages may show.
 */
class SettingsBackupStorageHolesTest {

    // The callable surface of the ten files, as the JVM sees it. A
    // composable's own parameters come before the composer the compiler adds;
    // a callback is a FunctionN.

    private fun surface(className: String): List<String> =
        Class.forName(className).declaredMethods
            .filter { Modifier.isPublic(it.modifiers) && Modifier.isStatic(it.modifiers) && !it.isSynthetic }
            .filterNot { it.name.contains("\$lambda") }
            .map(::describe)
            .sorted()

    private fun describe(method: Method): String {
        val own = method.parameterTypes.map { it.simpleName }.takeWhile { it != "Composer" }
        val composable = method.parameterTypes.any { it.simpleName == "Composer" }
        return (if (composable) "@Composable " else "") + method.name.substringBefore('-') +
            own.joinToString(", ", "(", ")") + ": " + method.returnType.simpleName
    }

    private val pkg = "com.usesenko.app.ui.settings"

    @Test fun contract_theBackupFilesExposeExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable BackupHistoryDetailScreen(Record, Function0, Function0, Function0): void",
                "@Composable BackupValueRow(String, String, Function0, Function2): void",
                "@Composable statusIcon(Status): Pair",
                "destinationSubtitle(DestinationOutcome): String",
                "durationText(long): String",
                "formatTimeOnly(long): String",
            ),
            surface("$pkg.backup.BackupHistoryDetailScreenKt"),
        )
        assertEquals(
            listOf(
                "@Composable BackupAndRestoreScreen(Function0, Function1): void",
                "@Composable RestoreSourceRow(ImageVector, String, boolean, Function0, String): void",
                "@Composable categoryLabel(String): String",
                "categoryNameRes(BackupCategory): int",
                "formatTimestamp(long): String",
                "humanBytes(long): String",
                "@Composable rememberRestorePassphrase(boolean): MutableState",
            ).sorted(),
            surface("$pkg.backup.BackupSettingsPageKt"),
        )
        // The view model of the backup page: what the page and the history rows read and call.
        val model = BackupViewModel::class.java.declaredMethods
            .filter { Modifier.isPublic(it.modifiers) && !it.isSynthetic }
            .map { it.name + it.parameterTypes.joinToString(", ", "(", ")") { type -> type.simpleName } }
            .sorted()
        assertEquals(
            listOf(
                "cancelRestore()", "clearError()", "clearSettledSuccess()", "dismissReport()",
                "getErrorText()", "getExportInProgress()", "getHistoryRecords()",
                "getLastResult()", "getPending()", "getReport()", "getRestoreProgress()",
                "getRestoreSelected()", "getSelected()", "getStatusText()", "isRunning()", "loadPackage(Uri)",
                "refreshHistory()", "restoreCanStart(String)", "startExport(Uri, String)", "startRestore(String)", "stopExport()",
                "toggleCategory(BackupCategory, boolean)", "toggleRestoreCategory(BackupCategory, boolean)",
            ),
            model,
        )
    }

    @Test fun contract_theStorageLogAndUsageFilesExposeExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable SessionStorageDetailScreen(String, ChatDao, Function0, Function1): void",
                "@Composable StorageManagementScreen(ChatDao, Function0, Function0, Function1): void",
            ),
            surface("$pkg.StorageManagementScreenKt"),
        )
        assertEquals(
            listOf(
                "@Composable LogDetailScreen(String, Function0, Function2): void",
                "@Composable LogManagementScreen(Function0, Function1): void",
                "diagnosticsTab(String): String",
                "readLogShareText(Reader): String",
                "shareLogFile(Context, File, Function2): void",
            ),
            surface("$pkg.DiagnosticLogScreensKt"),
        )
        assertEquals(
            listOf(
                "@Composable UsageStatsScreen(ChatDao, ProviderConfig, Function0): void",
                "aggregateUsage(List, Map, String): UsageSummary",
                "classifyAttribution(String, boolean, boolean): Attribution",
                "formatCount(long): String",
                "formatPlainCount(long): String",
                "providerDisplayName(String): String",
                "usageModelLookup(ProviderConfig): Map",
            ),
            surface("$pkg.UsageStatsScreenKt"),
        )
    }

    @Test fun contract_theAboutLicenceAppearanceAndBackgroundFilesExposeExactlyThisSurface() {
        assertEquals(listOf("@Composable LicensesScreen(Function0): void"), surface("$pkg.LicensesScreenKt"))
        assertEquals(listOf("@Composable AboutScreen(Function0, Function0): void"), surface("$pkg.AboutScreenKt"))
        assertEquals(
            listOf(
                "@Composable AppearanceScreen(Function0, Function1): void",
                "@Composable ChatPreferencesScreen(Function0): void",
                "autoExpandThinkingEnabled(Context): boolean",
                "autoGroupingEnabled(Context): boolean",
                "fontScaleForLevel(int): float",
                "getAppearancePrefs(Context): SharedPreferences",
                "getThemeMode(Context): int",
                "keepScreenAwakeEnabled(Context): boolean",
                "returnKeySendsMessage(Context): boolean",
            ),
            surface("$pkg.AppearanceScreenKt"),
        )
        // BackgroundActivityPage.kt compiles to this class name; the navigation host imports the function.
        assertEquals(
            listOf("@Composable BackgroundSettingsScreen(Function0): void"),
            surface("$pkg.BackgroundSettingsScreenKt"),
        )
    }

    // The resources the hole entries name.

    @Test fun contract_theStringsTheHolesNameExist() {
        val ids = listOf(
            // hole 1
            R.string.backup_history_remove, R.string.backup_history_remove_title,
            R.string.backup_history_remove_note, R.string.backup_dest_cancel, R.string.backup_history_destinations,
            // hole 2
            R.string.backup_history_started, R.string.backup_history_duration,
            // hole 4
            R.string.backup_history_running, R.string.backup_status_succeeded, R.string.backup_status_issues,
            R.string.backup_status_failed,
            // hole 7
            R.string.backup_category_chats, R.string.backup_category_shared_files, R.string.backup_category_skills,
            R.string.backup_category_memory, R.string.backup_category_providers, R.string.backup_category_mcp,
            R.string.backup_category_env_vars, R.string.backup_category_voice,
            // hole 9
            R.string.usage_attr_unknown_session, R.string.usage_attr_removed,
            // hole 10
            R.string.licenses_title, R.string.common_back,
            // hole 11
            R.string.app_name, R.string.about_version_format, R.string.identity_intro_subtitle_idea,
        )
        assertTrue(ids.all { it != 0 })
        assertEquals(ids.size, ids.toSet().size)
    }

    // Hole 7: the name of a backup category

    @Test fun hole7_everyCategoryHasItsOwnName() {
        val expected = mapOf(
            BackupCategory.CHATS to R.string.backup_category_chats,
            BackupCategory.SHARED_FILES to R.string.backup_category_shared_files,
            BackupCategory.SKILLS to R.string.backup_category_skills,
            BackupCategory.MEMORY to R.string.backup_category_memory,
            BackupCategory.PROVIDERS to R.string.backup_category_providers,
            BackupCategory.MCP_SERVERS to R.string.backup_category_mcp,
            BackupCategory.ENVIRONMENT_VARIABLES to R.string.backup_category_env_vars,
            BackupCategory.VOICE_CORRECTIONS to R.string.backup_category_voice,
        )
        assertEquals(BackupCategory.entries.toSet(), expected.keys)
        for ((category, name) in expected) assertEquals(category.name, name, categoryNameRes(category))
    }

    // Hole 8: how far a usage row's model can be trusted

    @Test fun hole8_theFourAnswersInTheirOrderOfPrecedence() {
        // A row without a model id is an unknown session, whatever else is known about it.
        for (snapshot in listOf(false, true)) for (resolves in listOf(false, true)) {
            assertEquals(Attribution.UNKNOWN_SESSION, classifyAttribution(null, snapshot, resolves))
        }
        // Without a snapshot the model is a guess, also when its id is still configured.
        assertEquals(Attribution.ESTIMATED, classifyAttribution("made-up", hasSnapshot = false, resolvesInConfig = true))
        assertEquals(Attribution.ESTIMATED, classifyAttribution("made-up", hasSnapshot = false, resolvesInConfig = false))
        // With a snapshot it is measured; the id not being configured any more only adds "removed".
        assertEquals(Attribution.MEASURED_REMOVED, classifyAttribution("made-up", hasSnapshot = true, resolvesInConfig = false))
        assertEquals(Attribution.MEASURED, classifyAttribution("made-up", hasSnapshot = true, resolvesInConfig = true))
        // An empty id is no id (fixed after the rewrite, 8).
        assertEquals(Attribution.UNKNOWN_SESSION, classifyAttribution("", hasSnapshot = true, resolvesInConfig = true))
        assertEquals(
            listOf("MEASURED", "ESTIMATED", "UNKNOWN_SESSION", "MEASURED_REMOVED"),
            Attribution.entries.map { it.name },
        )
    }

    // Formatting the screens share (kept code the holes call)

    private fun <T> inLocale(locale: Locale, block: () -> T): T {
        val before = Locale.getDefault()
        Locale.setDefault(locale)
        try { return block() } finally { Locale.setDefault(before) }
    }

    @Test fun contract_sizesUseDecimalUnitsAndTheLocalesDecimalMark() {
        inLocale(Locale.US) {
            assertEquals("0 B", humanBytes(0))
            assertEquals("999 B", humanBytes(999))
            assertEquals("1 KB", humanBytes(1_000))
            assertEquals("2 KB", humanBytes(1_500))
            assertEquals("1000 KB", humanBytes(999_999))
            assertEquals("1.0 MB", humanBytes(1_000_000))
            assertEquals("1000.0 MB", humanBytes(999_999_999))
            assertEquals("1.5 GB", humanBytes(1_500_000_000))
        }
        inLocale(Locale.GERMANY) {
            assertEquals("999 B", humanBytes(999))
            assertEquals("1,0 MB", humanBytes(1_000_000))
            assertEquals("1,5 GB", humanBytes(1_500_000_000))
        }
    }

    @Test fun contract_timesAreThePlatformsMediumDateShortTimeAndMediumTime() {
        val moment = 1_700_000_000_000L
        val shown = listOf(Locale.US, Locale.GERMANY, Locale.JAPAN).map { locale ->
            inLocale(locale) {
                assertEquals(
                    DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(moment)),
                    formatTimestamp(moment),
                )
                assertEquals(DateFormat.getTimeInstance(DateFormat.MEDIUM).format(Date(moment)), formatTimeOnly(moment))
                formatTimestamp(moment)
            }
        }
        // The locale is read at every call, not once.
        assertEquals(3, shown.toSet().size)
    }

    @Test fun contract_tokenCountsUseTheLocalesDecimalMark() {
        inLocale(Locale.US) {
            assertEquals("1.5k", formatCount(1_500))
            assertEquals("1.2M", formatCount(1_234_567))
        }
        inLocale(Locale.GERMANY) {
            assertEquals("950", formatCount(950))
            assertEquals("2k", formatCount(2_000))
            assertEquals("1,5k", formatCount(1_500))
            assertEquals("1,2M", formatCount(1_234_567))
        }
    }

    @Test fun fix16_aCountThatRoundsToAWholeThousandLosesItsDecimalAndDigitsMatchTheLocale() {
        inLocale(Locale.US) {
            assertEquals("2k", formatCount(1_950))
            assertEquals("2k", formatCount(2_000))
            assertEquals("1.9k", formatCount(1_949))
            // Millions keep their one decimal, as before ("1.0M").
            assertEquals("1.0M", formatCount(999_960))
        }
        // Every number of the page is written with the locale's digits, also the plain ones.
        for (locale in listOf(Locale.US, Locale.GERMANY, Locale.forLanguageTag("ar-EG"), Locale.forLanguageTag("hi-IN-u-nu-deva"))) {
            inLocale(locale) {
                assertEquals(String.format(locale, "%d", 950), formatCount(950))
                assertEquals(String.format(locale, "%dk", 2), formatCount(2_000))
                assertEquals(String.format(locale, "%d", 12), formatPlainCount(12))
            }
        }
    }

    @Test fun fix18_theBackupModelHasNoStateThatNothingReads() {
        val getters = com.usesenko.app.ui.settings.backup.BackupViewModel::class.java.methods.map { it.name }.toSet()
        for (gone in listOf("getEncrypt", "getMaxFileSizeMB", "getExportReady")) assertFalse(gone, gone in getters)
    }

    // State owners the holes call (kept code)

    @Test fun contract_theRunMarkersAndWhatCountsAsDelivered() {
        assertEquals("stopped", BackupViewModel.STOPPED_MARKER)
        assertEquals("interrupted", BackupHistory.INTERRUPTED_MARKER)
        fun outcome(ok: Boolean) = BackupHistory.DestinationOutcome("made-up", ok)
        assertFalse(BackupViewModel.RunResult(1, 0, emptyList()).allDelivered)
        assertTrue(BackupViewModel.RunResult(1, 0, listOf(outcome(true))).allDelivered)
        assertFalse(BackupViewModel.RunResult(1, 0, listOf(outcome(true), outcome(false))).allDelivered)
        assertFalse(BackupViewModel.RunResult(1, 0, listOf(outcome(true))).localCopyRemoved)
    }

    @Test fun contract_aRecordsDurationIsAbsentWhileItRuns() {
        val running = BackupHistory.Record(backupId = "", startedAt = 1_000, status = BackupHistory.Status.RUNNING)
        assertEquals(null, running.durationMillis)
        assertEquals(4_000L, running.copy(finishedAt = 5_000).durationMillis)
        assertNotEquals(running.id, BackupHistory.Record(backupId = "", startedAt = 1_000, status = BackupHistory.Status.RUNNING).id)
    }

    @Test fun contract_logFilesAreListedNewestNameFirstInTwoGroups() {
        val folder = Files.createTempDirectory("holes6-logs").toFile()
        try {
            val names = listOf(
                "senko-2026-01-02.log", "senko-2026-01-10.log", "senko-2026-01-01.log", "crash-2026-01-03.log",
                "native-crash-2026-01-04.log", "notes.txt", "other.log", "senko-2026-01-05.txt",
            )
            names.forEachIndexed { index, name -> File(folder, name).writeBytes(ByteArray(index + 1)) }
            val inventory = LogInventory.fromFiles(names.map { File(folder, it) })
            assertEquals(
                listOf("senko-2026-01-10.log", "senko-2026-01-02.log", "senko-2026-01-01.log"),
                inventory.daily.map { it.name },
            )
            assertEquals(listOf("native-crash-2026-01-04.log", "crash-2026-01-03.log"), inventory.crashes.map { it.name })
            // The total is of the listed files only.
            assertEquals(2L + 1 + 3 + 5 + 4, inventory.totalBytes)
            assertFalse(inventory.isEmpty)
            assertTrue(LogInventory.fromFiles(listOf(File(folder, "notes.txt"), File(folder, "other.log"))).isEmpty)
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test fun fix15_theStorageFigureAndDeleteAllCoverTheWholeFolderThatDeleteAllEmpties() {
        val listed = LogInventory.fromFiles(emptyList(), folderBytes = 4_096L)
        // Nothing is listed, but the folder holds files: the figure and the delete row say so.
        assertTrue(listed.isEmpty)
        assertEquals(4_096L, listed.storageBytes)
        assertTrue(listed.hasFilesToDelete)
        val empty = LogInventory.fromFiles(emptyList(), folderBytes = 0L)
        assertFalse(empty.hasFilesToDelete)
        // Without a folder figure, the listed files are the figure, as before.
        val folder = Files.createTempDirectory("fix15-logs").toFile()
        try {
            File(folder, "senko-2026-01-01.log").writeBytes(ByteArray(7))
            val plain = LogInventory.fromFiles(listOf(File(folder, "senko-2026-01-01.log")))
            assertEquals(7L, plain.storageBytes)
            assertTrue(plain.hasFilesToDelete)
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test fun contract_aLongLogIsReadInPagesOfThirtyTwoRows() = runTest {
        val file = Files.createTempFile("holes6-long", ".log").toFile()
        try {
            file.writeText((0 until 1_000).joinToString("") { "made-up line $it\n" })
            assertEquals(32, IndexedLogText.PAGE_ROWS)
            IndexedLogText.open(file).use { log ->
                assertEquals(1_000, log.lineCount)
                assertEquals((0 until 32).map { "made-up line $it" }, log.page(0))
                assertEquals((992 until 1_000).map { "made-up line $it" }, log.page(992))
                assertEquals(emptyList<String>(), log.page(1_000))
            }
            file.writeText("")
            IndexedLogText.open(file).use { log -> assertEquals(0, log.lineCount) }
        } finally {
            file.delete()
        }
    }

    // What the About and licence pages may show

    private val notices = File("src/main/assets/licenses/senko-core-licenses.txt")

    /** The sections of the bundled notices, in the order the licence page shows them. */
    @Test fun contract_theNoticesHaveTheseSectionsInThisOrder() {
        val headings = LicenseText.parse(notices.readText()).filter { it.heading }.map { it.text }
        assertEquals(
            listOf(
                "Crates linked into the apps",
                "Senko's crates with adapted code",
                "The Rust standard library",
                "Fonts",
                "Data",
                "Build-time crates",
                "License texts",
            ),
            headings.takeWhile { !it.startsWith("License text ") },
        )
        // After them come the license texts, each under its own title.
        assertTrue(headings.count { it.startsWith("License text ") } > 50)
        assertEquals("Open-source notices: Senko's Rust core (libsenko_core)", notices.readLines().first())
    }

    private fun sha256(text: String): String =
        MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }

    /** True when [text] holds, in any letter case, a nine-letter word with this digest. */
    private fun holdsWord(text: String, digest: String): Boolean {
        val lower = text.lowercase(Locale.ROOT)
        for (start in 0..lower.length - 9) {
            val window = lower.substring(start, start + 9)
            if (window.all { it in 'a'..'z' } && sha256(window) == digest) return true
        }
        return false
    }

    /** The digest of the lower-case name of the project this app's own code once descended from. */
    private val withheldName = "3a384f067fb7f236d9869bda431b46af2b6d3c833af4acfa6afb70a67f6e7e09"

    /**
     * The licence page shows the bundled notices and nothing else. They never
     * name the project this app's own code once descended from; the test knows
     * that name only by its digest.
     */
    @Test fun contract_theNoticesNeverNameTheProjectTheAppDescendsFrom() {
        val text = notices.readText()
        // The scan finds a nine-letter name the notices do hold, so a miss below is a real miss.
        assertTrue(holdsWord(text, sha256("gridcraft")))
        assertFalse(holdsWord(text, withheldName))
        assertFalse(holdsWord(File("src/main/assets/licenses/Manrope-OFL.txt").readText(), withheldName))
    }

    /** Every string the About page and the licence page show, in every language the app ships. */
    @Test fun contract_theAboutAndLicenceStringsHoldNoLinkAndNoWithheldName() {
        val names = setOf(
            "app_name", "about_title", "about_version_format", "identity_intro_subtitle_idea", "about_licenses",
            "about_licenses_subtitle", "licenses_title", "licenses_search", "licenses_clear", "licenses_no_matches",
            "licenses_match_count", "licenses_previous", "licenses_next", "licenses_unreadable", "common_back",
        )
        val entry = Regex("""<(string|plurals) name="([a-z_]+)"[^>]*>(.*?)</(string|plurals)>""", RegexOption.DOT_MATCHES_ALL)
        val folders = File("src/main/res").listFiles { file -> file.isDirectory && file.name.startsWith("values") }!!
        val seen = HashSet<String>()
        var checked = 0
        for (folder in folders) for (file in folder.listFiles { f -> f.extension == "xml" }!!) {
            for (match in entry.findAll(file.readText())) {
                val name = match.groupValues[2]
                if (name !in names) continue
                val value = match.groupValues[3]
                seen += name
                checked++
                val where = "${folder.name}/${file.name} $name"
                assertFalse(where, value.contains("http", ignoreCase = true))
                assertFalse(where, value.contains("www.", ignoreCase = true))
                assertFalse(where, value.contains("github", ignoreCase = true))
                assertFalse(where, holdsWord(value, withheldName))
            }
        }
        assertEquals(names, seen)
        assertTrue(checked > names.size)
    }

    // After review: the restore question opens only for a restore that can start.

    @Test fun aRestoreIsRefusedBeforeItsQuestionWithoutACategoryOrAPassphrase() {
        assertEquals(R.string.backup_restore_needs_category,
            com.usesenko.app.ui.settings.backup.restoreRefusal(emptySet<String>(), encrypted = false, passphrase = null))
        assertEquals(R.string.backup_restore_needs_passphrase,
            com.usesenko.app.ui.settings.backup.restoreRefusal(setOf("chats"), encrypted = true, passphrase = ""))
        assertEquals(null, com.usesenko.app.ui.settings.backup.restoreRefusal(setOf("chats"), encrypted = true, passphrase = "made-up"))
        assertEquals(null, com.usesenko.app.ui.settings.backup.restoreRefusal(setOf("chats"), encrypted = false, passphrase = null))
    }
}
