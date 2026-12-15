package com.usesenko.app.sandbox.offload

import android.content.BroadcastReceiver
import android.content.ContentResolver
import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.os.Bundle
import com.usesenko.app.SenkoApp
import com.usesenko.app.browser.BrowserAction
import com.usesenko.app.offload.OffloadPermissionManager
import com.usesenko.app.sandbox.NativeOffloadHandler
import com.usesenko.app.sandbox.NativeOffloadRequest
import com.usesenko.app.sandbox.NativeOffloadResult
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.time.ZoneOffset

/**
 * Contract for the regions cut from the guest command handlers (docs/cleanroom/android/sandbox-commands-holes.md).
 * Every test here passed on the code before the cut and must pass unchanged on the fill.
 */
class SandboxCommandsHolesTest {
    private lateinit var root: File
    private lateinit var context: TestContext
    private var savedPrefs: Any? = null

    @Before fun setUp() {
        root = Files.createTempDirectory("sandbox-commands").toFile()
        context = TestContext(root)
        savedPrefs = prefsField().get(null)
        OffloadPermissionManager.init(context)
    }

    @After fun tearDown() {
        // No path in this file may leave a host prompt waiting.
        assertNull(OffloadPermissionManager.pendingRequest.value)
        assertNull(OffloadPermissionManager.pendingAndroidPermission.value)
        assertNull(OffloadPermissionManager.pendingSettingsGate.value)
        prefsField().set(null, savedPrefs)
        root.deleteRecursively()
    }

    private fun prefsField() = OffloadPermissionManager::class.java.getDeclaredField("prefs").apply { isAccessible = true }

    private fun NativeOffloadHandler.run(command: String, vararg args: String): NativeOffloadResult =
        handle(NativeOffloadRequest(1, listOf(command) + args, emptyMap(), "/"))

    private fun assertNames(help: String, vararg tokens: String) {
        for (token in tokens) assertTrue("help must name $token", help.contains(token))
    }

    private fun assertHelpShape(help: String, command: String) {
        assertTrue(help.contains(command))
        assertTrue("help ends with a line feed", help.endsWith("\n"))
        assertTrue(help.trim().lines().size >= 2)
    }

    // ---- Hole 1: relative dates ----

    private val zone = ZoneOffset.ofHours(-6)
    private fun relative(text: String, now: Long = 1_000_000_000_000L) = CalendarCommand.parseDate(text, zone, now)

    @Test fun hole1_relativeDateAddsOrSubtractsWholeUnits() {
        val now = 1_000_000_000_000L
        assertEquals(now + 30 * 60_000L, relative("+30m"))
        assertEquals(now - 2 * 3_600_000L, relative("-2h"))
        assertEquals(now - 7 * 86_400_000L, relative("-7d"))
        assertEquals(now + 3 * 86_400_000L, relative("+3d"))
    }

    @Test fun hole1_relativeDateWithoutSignCountsForward() {
        assertEquals(1_000_000_000_000L + 45 * 60_000L, relative("45m"))
        assertEquals(1_000_000_000_000L + 86_400_000L, relative("1d"))
    }

    @Test fun hole1_relativeDateIgnoresOuterWhitespaceAndAcceptsZero() {
        assertEquals(1_000_000_000_000L + 2 * 3_600_000L, relative("  +2h\t"))
        assertEquals(1_000_000_000_000L, relative("-0d"))
        assertEquals(1_000_000_000_000L + 7 * 60_000L, relative("007m"))
    }

    @Test fun hole1_relativeDateUsesTheGivenNow() {
        assertEquals(1_000L + 2 * 3_600_000L, CalendarCommand.parseDate("+2h", zone, now = 1_000L))
        assertEquals(-60_000L, CalendarCommand.parseDate("-1m", zone, now = 0L))
    }

    @Test fun hole1_otherShapesAreNotRelative() {
        for (text in listOf("+30M", "2H", "1D", "+ 3d", "1.5h", "3w", "3s", "++3d", "+d", "d", "3 d", "+3dd", "-", "")) {
            assertNull(text, relative(text))
        }
        // A date still goes to the calendar formats that follow the hole.
        assertEquals(java.time.OffsetDateTime.parse("2026-10-05T00:00:00-06:00").toInstant().toEpochMilli(), relative("2026-10-05"))
    }

    @Test fun hole1_aRelativeDateOutsideTheTimeLineIsNoDate() {
        // Fixed after the rewrite: no wrap-around and no exception; the command then says the date is invalid.
        assertNull(CalendarCommand.parseDate("9223372036854775807m", zone, now = 0L))
        assertNull(relative("99999999999999999999d"))
        assertNull(CalendarCommand.parseDate("+106751991168d", zone, now = 0L))
        assertNull(CalendarCommand.parseDate("-1m", zone, now = Long.MIN_VALUE))
        // A date that fits in 64 bits but lies outside the years 1 to 9999 is no calendar date either (after review).
        assertNull(CalendarCommand.parseDate("+106751991167d", zone, now = 0L))
        assertNull(CalendarCommand.parseDate("+3000000d", zone, now = 0L))
        assertNull(CalendarCommand.parseDate("-800000d", zone, now = 0L))
        assertNull(CalendarCommand.parseDate("99999-01-01", zone, now = 0L))
        assertEquals(2_000_000L * 86_400_000L, CalendarCommand.parseDate("+2000000d", zone, now = 0L))
    }

    // ---- Hole 2: android-device help ----

    private fun device() = DeviceOffloadHandler(context)
    private fun deviceHelp() = device().run("android-device", "--help").output

    @Test fun hole2_deviceHelpNamesEverySubcommand() {
        val result = device().run("android-device", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-device")
        assertNames(result.output, "all", "info", "battery", "storage")
        assertEquals(result, device().run("android-device", "-h"))
        assertEquals(result, device().run("android-device", "battery", "--help"))
    }

    @Test fun hole2_deviceUnknownSubcommandPrintsNameThenHelp() {
        val result = device().run("android-device", "my \"info\"")
        assertEquals(2, result.exitCode)
        assertEquals("android-device: unknown subcommand 'my \"info\"'\n" + deviceHelp(), result.output)
    }

    @Test fun hole2_deviceWithNoArgumentsIsAll() {
        context.battery = BatteryIntent(mapOf("level" to 50, "scale" to 100))
        val none = device().run("android-device")
        assertEquals(0, none.exitCode)
        val body = JSONObject(none.output)
        assertEquals(setOf("device", "battery", "storage"), body.keySet())
        assertEquals(50L, body.getJSONObject("battery").getLong("level_percent"))
        assertEquals(body.getJSONObject("battery").toString(), JSONObject(device().run("android-device", "all").output).getJSONObject("battery").toString())
    }

    // ---- Hole 3: battery report ----

    private fun battery(vararg values: Pair<String, Int>): JSONObject {
        context.battery = BatteryIntent(values.toMap())
        val result = device().run("android-device", "battery")
        assertEquals(0, result.exitCode)
        assertTrue(result.output.endsWith("\n"))
        return JSONObject(result.output)
    }

    @Test fun hole3_batteryWithoutAReadingReportsUnavailable() {
        context.battery = null
        val result = device().run("android-device", "battery")
        assertEquals(0, result.exitCode)
        val body = JSONObject(result.output)
        assertEquals(setOf("error"), body.keySet())
        assertEquals("Battery info unavailable", body.getString("error"))
    }

    @Test fun hole3_batteryLevelIsAWholePercentOrMinusOne() {
        assertEquals(66L, battery("level" to 2, "scale" to 3).getLong("level_percent"))
        assertEquals(100L, battery("level" to 200, "scale" to 200).getLong("level_percent"))
        assertEquals(0L, battery("level" to 0, "scale" to 100).getLong("level_percent"))
        assertEquals(-1L, battery("scale" to 100).getLong("level_percent"))
        assertEquals(-1L, battery("level" to 40).getLong("level_percent"))
        assertEquals(-1L, battery("level" to 40, "scale" to 0).getLong("level_percent"))
        assertEquals(42949672L, battery("level" to Int.MAX_VALUE, "scale" to 5000).getLong("level_percent"))
    }

    @Test fun hole3_batteryStatusNamesAndChargingFlag() {
        val expected = mapOf(2 to ("charging" to true), 3 to ("discharging" to false), 4 to ("not_charging" to false),
            5 to ("full" to false), 1 to ("unknown" to false), 0 to ("unknown" to false), 99 to ("unknown" to false))
        for ((code, want) in expected) {
            val body = battery("status" to code)
            assertEquals("status $code", want.first, body.getString("status"))
            assertEquals("charging $code", want.second, body.getBoolean("charging"))
        }
        val absent = battery()
        assertEquals("unknown", absent.getString("status"))
        assertFalse(absent.getBoolean("charging"))
        // Fixed after the rewrite: a full battery is charging only while it is plugged in.
        assertTrue(battery("status" to 5, "plugged" to 2).getBoolean("charging"))
        assertFalse(battery("status" to 5, "plugged" to 0).getBoolean("charging"))
    }

    @Test fun hole3_batteryPowerSourceNames() {
        // Fixed after the rewrite: a dock is named.
        val expected = mapOf(1 to "ac", 2 to "usb", 4 to "wireless", 8 to "dock", 0 to "none", 3 to "none")
        for ((code, want) in expected) assertEquals("plugged $code", want, battery("plugged" to code).getString("power_source"))
        assertEquals("none", battery().getString("power_source"))
    }

    @Test fun hole3_batteryTemperatureIsTenthsOfADegreeWhateverItsValue() {
        assertEquals(31.5, battery("temperature" to 315).getDouble("temperature_celsius"), 1e-9)
        assertEquals(0.1, battery("temperature" to 1).getDouble("temperature_celsius"), 1e-9)
        assertEquals(80.0, battery("temperature" to 800).getDouble("temperature_celsius"), 1e-9)
        // Fixed after the rewrite: a hot, a freezing and a frozen battery are reported in degrees too.
        for ((raw, celsius) in listOf(801 to 80.1, 0 to 0.0, -5 to -0.5, -1 to -0.1)) {
            val body = battery("temperature" to raw)
            assertEquals("temperature $raw", celsius, body.getDouble("temperature_celsius"), 1e-9)
            assertFalse(body.has("temperature_celsius_raw"))
        }
        val absent = battery()
        assertFalse(absent.has("temperature_celsius"))
        assertFalse(absent.has("temperature_celsius_raw"))
    }

    @Test fun hole3_batteryHealthNames() {
        // Fixed after the rewrite: a failed reading is named.
        val expected = mapOf(2 to "good", 3 to "overheat", 4 to "dead", 5 to "over_voltage", 7 to "cold",
            6 to "failure", 1 to "unknown", 0 to "unknown")
        for ((code, want) in expected) assertEquals("health $code", want, battery("health" to code).getString("health"))
        assertEquals("unknown", battery().getString("health"))
    }

    @Test fun hole3_batteryKeysAndOutputFlags() {
        assertEquals(setOf("level_percent", "charging", "status", "power_source", "health"), battery().keySet())
        assertEquals(setOf("level_percent", "charging", "status", "power_source", "temperature_celsius", "health"),
            battery("temperature" to 250).keySet())
        context.battery = BatteryIntent(mapOf("level" to 1, "scale" to 2))
        val compact = device().run("android-device", "battery", "--compact")
        assertEquals(1, compact.output.trimEnd('\n').lines().size)
        assertEquals(50L, JSONObject(compact.output).getLong("level_percent"))
    }

    // ---- Hole 4: android-player help ----

    private fun playerHelp() = PlayerOffloadHandler().run("android-player", "--help").output

    @Test fun hole4_playerHelpNamesEverySubcommand() {
        val result = PlayerOffloadHandler().run("android-player", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-player")
        assertNames(result.output, "play", "pause", "resume", "seek", "stop", "status", "list", "session", "path", "ms")
        assertEquals(result, PlayerOffloadHandler().run("android-player", "-h"))
        assertEquals(result, PlayerOffloadHandler().run("android-player", "bogus", "--help"))
    }

    @Test fun hole4_playerUnknownSubcommandPrintsNameThenHelp() {
        val result = PlayerOffloadHandler().run("android-player", "pl\"ay it'")
        assertEquals(2, result.exitCode)
        assertEquals("android-player: unknown subcommand 'pl\"ay it''\n" + playerHelp(), result.output)
    }

    @Test fun hole4_playerMissingOperandsDoNotPrintHelp() {
        assertEquals(NativeOffloadResult(2, "android-player play: need <session> <path>\n"), PlayerOffloadHandler().run("android-player", "play", "one"))
        assertEquals(NativeOffloadResult(2, "android-player seek: need <session> <position_ms>\n"), PlayerOffloadHandler().run("android-player", "seek", "one", "soon"))
        assertEquals(NativeOffloadResult(2, "android-player pause: need <session>\n"), PlayerOffloadHandler().run("android-player", "pause"))
    }

    // ---- Hole 5: android-speech help ----

    private fun speech() = SpeechOffloadHandler(context)
    private fun speechHelp() = speech().run("android-speech", "status", "--help").output

    @Test fun hole5_speechHelpNamesCommandsOptionsAndLimits() {
        val result = speech().run("android-speech", "status", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-speech")
        assertNames(result.output, "transcribe", "listen", "languages", "status",
            "--help", "-h", "--compact", "-q", "--quiet", "--source", "--duration", "--language", "--max",
            "mic", "30", "3", "en-US", "RECORD_AUDIO", "not_supported", "/var/senko/attachments/")
        assertEquals(result, speech().run("android-speech", "transcribe", "-h"))
        assertEquals(result.output, speechCommandHelp)
    }

    @Test fun hole5_speechWithoutACommandPrintsHelpAsAnError() {
        assertEquals(NativeOffloadResult(2, speechHelp()), speech().run("android-speech"))
        // Fixed after the rewrite: --help asked for help, so it is not an error, with or without a command word.
        assertEquals(NativeOffloadResult(0, speechHelp()), speech().run("android-speech", "--help"))
        assertEquals(NativeOffloadResult(0, speechHelp()), speech().run("android-speech", "-h"))
        assertEquals(NativeOffloadResult(2, speechHelp()), speech().run("android-speech", "--language", "en-US"))
    }

    @Test fun hole5_speechUnknownSubcommandPrintsNameThenHelp() {
        val result = speech().run("android-speech", "say \"hi\"")
        assertEquals(2, result.exitCode)
        assertEquals("android-speech: unknown subcommand 'say \"hi\"'\n" + speechHelp(), result.output)
    }

    // ---- Hole 6: android-open help ----

    private fun open() = OpenOffloadHandler(context)
    private fun openHelp() = open().run("android-open", "--help").output

    @Test fun hole6_openHelpNamesSchemesAndTheErrorShape() {
        val result = open().run("android-open", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-open")
        assertNames(result.output, "<url>", "--help", "https://", "tel:", "mailto:", "geo:", "market:", "intent:",
            "AppGallery", "no_handler", "\"error\"", "\"message\"", "\"url\"")
        assertEquals(result, open().run("android-open", "-h"))
        assertEquals(result, open().run("android-open", "https://example.com", "--help"))
        assertTrue(context.started.isEmpty())
    }

    @Test fun hole6_openWithoutAUrlPrintsTheMissingLineThenHelp() {
        val expected = NativeOffloadResult(2, "android-open: missing <url>\n" + openHelp())
        assertEquals(expected, open().run("android-open"))
        assertEquals(expected, open().run("android-open", "   "))
        assertEquals(expected, open().run("android-open", ""))
        assertTrue(context.started.isEmpty())
    }

    @Test fun hole6_openPassesAUrlWithSpacesAndQuotesThroughUnchanged() {
        val url = "https://example.com/a b?q=\"it's\"&x=1"
        val result = open().run("android-open", url)
        assertEquals(NativeOffloadResult(0, "Opened: $url\n"), result)
        assertEquals(1, context.started.size)
    }

    @Test fun openRefusesASecondOperandInsteadOfIgnoringIt() {
        // Fixed after the rewrite: an unquoted address split in two is refused, not opened cut short.
        val result = open().run("android-open", "https://example.com/a", "b c")
        assertEquals(NativeOffloadResult(2, "android-open: unexpected operand 'b c': give one <url>, quoted if it has spaces\n" + openHelp()), result)
        assertTrue(context.started.isEmpty())
    }

    // ---- Hole 7: senko-browser-use help ----

    private fun browser() = BrowserUseOffloadHandler(SenkoApp())
    private fun browserHelp() = browser().run("senko-browser-use", "--help").output

    @Test fun hole7_browserHelpNamesEveryActionOptionAndOutputField() {
        val result = browser().run("senko-browser-use", "--help")
        assertEquals(0, result.exitCode)
        val help = result.output
        assertHelpShape(help, "senko-browser-use")
        assertEquals(22, BrowserAction.allValues.size)
        assertNames(help, *BrowserAction.allValues.toTypedArray())
        assertNames(help, "--url", "--selector", "--coordinate-x", "--coordinate-y", "--text", "--direction", "up", "down",
            "--amount", "--script", "--user-agent", "mobile_chrome", "desktop_chrome", "custom", "--width", "--height",
            "--reset", "--max-depth", "--tab-id", "--keywords", "--fuzzy", "--cookies", "--cookies-file",
            "--scroll-count", "--item-selector", "--timeout", "--json", "--with-base64", "--compact", "-q", "--quiet",
            "-h", "--help")
        assertNames(help, "name", "value", "domain", "path", "secure", "http_only", "expires",
            "httpOnly", "expirationDate", "sameSite", "Netscape", "cookies.txt")
        assertNames(help, "data", "text", "success", "page_url", "image_path", "senko_url", "image_base64",
            "fetched_file", "fetched_path", "fetched_senko_url", "/var/senko/browser/", "senko://browser/", "browser_use")
    }

    @Test fun hole7_browserWithNoArgumentsPrintsHelpAsSuccess() {
        val help = browserHelp()
        assertEquals(NativeOffloadResult(0, help), browser().run("senko-browser-use"))
        assertEquals(NativeOffloadResult(0, help), browser().run("senko-browser-use", "-h"))
        assertEquals(NativeOffloadResult(0, help), browser().run("senko-browser-use", "navigate", "--url", "https://example.com", "--help"))
    }

    @Test fun hole7_browserUnknownActionIsAnArgumentErrorWithoutHelp() {
        val result = browser().run("senko-browser-use", "open \"page\"", "--text", "hello 'big' world")
        assertEquals(2, result.exitCode)
        val body = JSONObject(result.output)
        assertFalse(body.getBoolean("ok"))
        assertEquals("senko-browser-use", body.getString("tool"))
        assertEquals("execute", body.getString("action"))
        assertEquals("invalid_args", body.getJSONObject("error").getString("code"))
        assertEquals("Invalid browser_use input. Required: 'action' (one of ${BrowserAction.allValues.joinToString()})",
            body.getJSONObject("error").getString("message"))
        val missing = JSONObject(browser().run("senko-browser-use", "--compact").output)
        assertEquals("missing <action>. Use --help for usage.", missing.getJSONObject("error").getString("message"))
    }

    // Behaviour review of the fill (P9).

    @Test fun hole7_browserHelpShowsAScriptExampleThatReturnsItsValue() {
        // The script runs as a function body: without `return` the action yields nothing.
        assertTrue(browserHelp().lines().any { it.contains("execute_js") && it.contains("--script") && Regex("\\breturn\\b").containsMatchIn(it) })
    }

    @Test fun hole7_browserHelpMarksScrollDirectionAndAmountOptional() {
        val help = browserHelp()
        assertTrue(Regex("\\[--direction [^\\]]*]").containsMatchIn(help))
        assertTrue(Regex("\\[--amount [^\\]]*]").containsMatchIn(help))
    }

    // ---- Hole 8: android-calendar help ----

    private fun calendar() = CalendarOffloadHandler(context)

    @Test fun hole8_calendarHelpNamesSubcommandsFlagsAndDateForms() {
        val result = calendar().run("android-calendar", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-calendar")
        assertNames(result.output, "list", "create", "update", "delete", "freebusy", "calendars",
            "--today", "--days", "--start", "--end", "--limit", "--calendar", "--block", "--title", "--notes",
            "--location", "--all-day", "--alarm", "--calendar-id", "--dry-run", "--id", "--max", "--description",
            "ISO 8601", "-7d", "-2h", "+30m", "YYYY-MM-DD", "agenda_block", "```agenda", "\"error\"", "\"message\"")
        assertEquals(result, calendar().run("android-calendar", "-h"))
        assertEquals(result, calendar().run("android-calendar", "create", "--title", "Lunch with \"Ana\"", "--help"))
        assertEquals(result.output, CALENDAR_HELP)
    }

    @Test fun hole8_calendarUnknownSubcommandPrintsNameThenHelp() {
        val result = calendar().run("android-calendar", "li st")
        assertEquals(2, result.exitCode)
        assertEquals("android-calendar: unknown subcommand 'li st'\n$CALENDAR_HELP", result.output)
    }

    // ---- Hole 10: android-location help ----

    private fun location() = LocationOffloadHandler(context)

    @Test fun hole10_locationHelpNamesSubcommandsFlagsAndPermissions() {
        val result = location().run("android-location", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-location")
        assertNames(result.output, "current", "geocode", "forward", "--timeout", "--lat", "--lon", "--lng", "--address",
            "ACCESS_FINE_LOCATION", "ACCESS_COARSE_LOCATION", "8", "\"error\"", "\"message\"", "\"enabled_providers\"")
        assertEquals(result, location().run("android-location", "-h"))
        assertEquals(result, location().run("android-location", "forward", "--address", "1 Main St, \"Springfield\"", "--help"))
        assertEquals(result.output, LOCATION_HELP)
    }

    @Test fun hole10_locationUnknownSubcommandPrintsNameThenHelp() {
        val result = location().run("android-location", "where am \"I\"")
        assertEquals(2, result.exitCode)
        assertEquals("android-location: unknown subcommand 'where am \"I\"'\n" + LOCATION_HELP.trimEnd('\n') + "\n", result.output)
    }

    // ---- Hole 11: android-photos help ----

    private fun photos() = PhotosOffloadHandler(context)

    @Test fun hole11_photosHelpNamesSubcommandsFlagsAndEdgeCases() {
        val result = photos().run("android-photos", "list", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-photos")
        assertNames(result.output, "list", "stats", "near", "albums", "album", "export", "import", "save",
            "create-album", "favorite", "delete",
            "--type", "photo", "video", "all", "user", "smart", "--start", "--end", "--days", "--limit", "--lat", "--lon",
            "--radius", "--id", "--name", "--size", "thumb", "medium", "original", "--album-name", "--path", "--ids",
            "--confirm", "--max", "--lng", "write_denied", "linux_path", "senko_url", "host_path",
            "/var/senko/offloads/", "senko://offloads/", "\"error\"", "\"message\"")
        assertEquals(result, photos().run("android-photos", "delete", "-h"))
        assertEquals(result.output, PHOTOS_HELP)
    }

    @Test fun hole11_photosWithoutACommandPrintsHelpAsAnError() {
        assertEquals(NativeOffloadResult(2, PHOTOS_HELP), photos().run("android-photos"))
        // Fixed after the rewrite: --help asked for help, so it is not an error, with or without a command word.
        assertEquals(NativeOffloadResult(0, PHOTOS_HELP), photos().run("android-photos", "--help"))
        assertEquals(NativeOffloadResult(0, PHOTOS_HELP), photos().run("android-photos", "-h"))
        assertEquals(NativeOffloadResult(2, PHOTOS_HELP), photos().run("android-photos", "--limit", "5"))
    }

    @Test fun hole11_photosUnknownSubcommandPrintsNameThenHelp() {
        val result = photos().run("android-photos", "show \"all\"")
        assertEquals(2, result.exitCode)
        assertEquals("android-photos: unknown subcommand 'show \"all\"'\n" + PHOTOS_HELP.trimEnd('\n') + "\n", result.output)
    }

    // ---- Hole 12: senko-scheduled repeat ----
    // Fixed after the rewrite: every error line ends with a line feed, as the other commands' do.

    private fun scheduled(vararg args: String) = ScheduledTaskOffloadHandler(context).run("senko-scheduled", *args)
    private val badRepeat = NativeOffloadResult(2, "senko-scheduled: --repeat must be once|daily|weekdays|custom\n")
    private val badTarget = NativeOffloadResult(2, "senko-scheduled: --target must be new|follow-up|rerun\n")

    @Test fun hole12_unknownRepeatIsRefusedWithTheFixedLine() {
        assertEquals(badRepeat, scheduled("create", "--time", "08:30", "--repeat", "hourly", "--prompt", "say \"hi\" now"))
        assertEquals(badRepeat, scheduled("add", "--time", "08:30", "--repeat", "every day"))
        assertEquals(badRepeat, scheduled("create", "--time", "08:30", "--repeat="))
        assertEquals(badRepeat, scheduled("create", "--time", "08:30", "--repeat", " daily"))
    }

    @Test fun hole12_repeatIsCheckedAfterTimeAndBeforeTarget() {
        assertEquals(NativeOffloadResult(2, "senko-scheduled: bad hour in --time\n"), scheduled("create", "--time", "25:00", "--repeat", "hourly"))
        assertEquals(badRepeat, scheduled("create", "--time", "08:30", "--repeat", "hourly", "--target", "bogus"))
    }

    @Test fun hole12_knownRepeatsAnyCaseAndAbsentArePassedOn() {
        for (word in listOf("once", "daily", "weekdays", "custom", "DAILY", "WeekDays", "Once", "CUSTOM")) {
            assertEquals(word, badTarget, scheduled("create", "--time", "08:30", "--repeat", word, "--target", "bogus"))
        }
        assertEquals(badTarget, scheduled("create", "--time", "08:30", "--target", "bogus"))
    }

    @Test fun hole12_onlyCustomAsksForDays() {
        val needDays = NativeOffloadResult(2, "senko-scheduled: --days required for custom repeat\n")
        assertEquals(needDays, scheduled("create", "--time", "08:30", "--repeat", "custom", "--prompt", "water the plants"))
        assertEquals(needDays, scheduled("create", "--time", "08:30", "--repeat", "Custom", "--prompt", "water the plants"))
    }

    // ---- Hole 13: android-weather help ----

    private fun weather() = WeatherOffloadHandler(context)

    @Test fun hole13_weatherHelpNamesSubcommandsFlagsAndLimits() {
        val result = weather().run("android-weather", "--help")
        assertEquals(0, result.exitCode)
        assertHelpShape(result.output, "android-weather")
        assertNames(result.output, "current", "hourly", "daily", "alerts", "report", "--lat", "--lon", "--lng", "--hours",
            "--days", "--block", "--label", "24", "48", "7", "10", "weather_block", "```weather", "<lat> <lon>",
            "-90", "90", "-180", "180", "Open-Meteo", "weather_fetch_failed", "\"error\"", "\"message\"", "\"endpoint\"")
        assertEquals(result, weather().run("android-weather", "-h"))
        assertEquals(result, weather().run("android-weather", "report", "--label", "Mom's \"place\"", "--help"))
        assertEquals(result.output, WEATHER_HELP)
    }

    @Test fun hole13_weatherWithoutTwoOperandsPrintsHelpAsAnError() {
        assertEquals(NativeOffloadResult(2, WEATHER_HELP), weather().run("android-weather"))
        assertEquals(NativeOffloadResult(2, WEATHER_HELP), weather().run("android-weather", "19.4"))
        assertEquals(NativeOffloadResult(2, WEATHER_HELP), weather().run("android-weather", "forecast"))
        assertEquals(NativeOffloadResult(2, WEATHER_HELP), weather().run("android-weather", "--label", "Home"))
    }

    @Test fun hole13_weatherBadOperandsGetOneLineWithoutHelp() {
        assertEquals(NativeOffloadResult(2, "android-weather: <latitude> and <longitude> must be numeric\n"),
            weather().run("android-weather", "19.4 N", "99.1 \"W\""))
        assertEquals(NativeOffloadResult(2, "android-weather: latitude out of range\n"), weather().run("android-weather", "95", "10"))
        assertEquals(NativeOffloadResult(2, "android-weather: longitude out of range\n"), weather().run("android-weather", "10", "-181"))
    }

    // ---- Test doubles ----

    private class BatteryIntent(private val values: Map<String, Int>) : Intent() {
        override fun getIntExtra(name: String?, defaultValue: Int): Int = values[name] ?: defaultValue
    }

    /**
     * Nothing stored but the person's Allow for the five privacy tools: these tests pin the commands' own text past
     * the permission gate, whose defaults ask first (an unanswered ask is a refusal; PermissionDefaultsTest).
     */
    private class EmptyPreferences : SharedPreferences {
        private val allowed = listOf("calendar", "location", "clipboard", "contacts", "photos").map { "level_$it" }.toSet()
        override fun getAll(): MutableMap<String, *> = mutableMapOf<String, Any>()
        override fun getString(key: String?, defValue: String?): String? = if (key in allowed) "BYPASS" else defValue
        override fun getStringSet(key: String?, defValues: MutableSet<String>?): MutableSet<String>? = defValues
        override fun getInt(key: String?, defValue: Int): Int = defValue
        override fun getLong(key: String?, defValue: Long): Long = defValue
        override fun getFloat(key: String?, defValue: Float): Float = defValue
        override fun getBoolean(key: String?, defValue: Boolean): Boolean = defValue
        override fun contains(key: String?): Boolean = false
        override fun edit(): SharedPreferences.Editor = throw UnsupportedOperationException()
        override fun registerOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
        override fun unregisterOnSharedPreferenceChangeListener(listener: SharedPreferences.OnSharedPreferenceChangeListener?) = Unit
    }

    private class TestContext(private val root: File) : ContextWrapper(null) {
        var battery: Intent? = null
        val started = mutableListOf<Intent?>()
        private val resolver = object : ContentResolver(null) {}
        override fun getApplicationContext(): Context = this
        override fun getFilesDir(): File = File(root, "files").apply { mkdirs() }
        override fun getCacheDir(): File = File(root, "cache").apply { mkdirs() }
        override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = EmptyPreferences()
        override fun getContentResolver(): ContentResolver = resolver
        override fun registerReceiver(receiver: BroadcastReceiver?, filter: IntentFilter?): Intent? = battery
        override fun startActivity(intent: Intent?) { started.add(intent) }
        override fun startActivity(intent: Intent?, options: Bundle?) { started.add(intent) }
    }

    @Test fun scheduledFailuresEndWithALineFeed() {
        // Without an --id, and with one the test context cannot look up: an argument error and a failure.
        for (result in listOf(scheduled("delete"), scheduled("delete", "--id", "made-up-task"))) {
            assertTrue(result.output, result.exitCode != 0 && result.output.startsWith("senko-scheduled: ") && result.output.endsWith("\n"))
        }
    }
}
