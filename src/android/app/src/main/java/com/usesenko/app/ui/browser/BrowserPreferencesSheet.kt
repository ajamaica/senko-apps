package com.usesenko.app.ui.browser

import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.*
import androidx.activity.compose.BackHandler
import com.usesenko.app.ui.components.SenkoCircleButton
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.browser.BrowserHistoryStore
import com.usesenko.app.browser.BrowserTabPool
import com.usesenko.app.browser.UserAgentProfile
import com.usesenko.app.ui.components.SenkoActionButton
import com.usesenko.app.ui.components.SenkoActionKind
import com.usesenko.app.ui.components.SenkoActionSize
import com.usesenko.app.ui.components.SenkoDialog
import com.usesenko.app.ui.components.SenkoDialogAction
import com.usesenko.app.ui.components.SenkoField
import com.usesenko.app.ui.components.SenkoSearchField
import com.usesenko.app.ui.components.SenkoChoiceRow
import com.usesenko.app.ui.components.SenkoIconButton
import com.usesenko.app.ui.theme.SenkoControl
import com.usesenko.app.ui.theme.SenkoIconSize
import com.usesenko.app.ui.theme.SenkoRadius
import com.usesenko.app.ui.theme.SenkoType
import com.usesenko.app.ui.util.bringIntoViewOnFocus
import com.usesenko.app.ui.direction.leftToRight

/** Settings retain the browser pool as the authority for applied UA and viewport values. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BrowserSettingsSheet(tabPool: BrowserTabPool, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val preferences = remember(context) { context.getSharedPreferences("browser_prefs", 0) }
    var profile by remember { mutableStateOf(tabPool.currentUserAgentProfile.value) }
    var customAgent by remember { mutableStateOf(preferences.getString("custom_user_agent", "").orEmpty()) }
    var page by remember { mutableStateOf<Int?>(null) }
    BackHandler(enabled = page != null) { page = null }
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = MaterialTheme.colorScheme.background,
        contentColor = MaterialTheme.colorScheme.onSurface,
    ) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).imePadding()
            .navigationBarsPadding().padding(horizontal = 16.dp)) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                SenkoCircleButton(if (page == null) Icons.Default.Close else Icons.AutoMirrored.Filled.ArrowBack,
                    stringResource(if (page == null) R.string.common_close else R.string.back),
                    { if (page == null) onDismiss() else page = null })
                Text(stringResource(page ?: R.string.browser_settings_title), Modifier.weight(1f),
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                    style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.width(48.dp))
            }
            Spacer(Modifier.height(16.dp))
            if (page == null) {
                val width by tabPool.customViewportWidth.collectAsState()
                val height by tabPool.customViewportHeight.collectAsState()
                val size = if (width > 0 && height > 0) width to height else profile.viewportSize
                val identity = when(profile) {
                    UserAgentProfile.MOBILE_CHROME -> R.string.browser_settings_ua_mobile_chrome
                    UserAgentProfile.DESKTOP_CHROME -> R.string.browser_settings_ua_desktop_chrome
                    UserAgentProfile.CUSTOM -> R.string.browser_settings_ua_custom
                }
                SettingsSummary(R.string.browser_settings_user_agent, stringResource(identity), Icons.Default.Language) { page = R.string.browser_settings_user_agent }
                SettingsSummary(R.string.browser_viewport_title, "${size.first} × ${size.second}", Icons.Default.AspectRatio) { page = R.string.browser_viewport_title }
                SettingsSummary(R.string.browser_settings_idle_timeout, tabPool.idleTimeoutMinutes.toString() + " " + stringResource(R.string.browser_settings_minutes_label), Icons.Default.Timer) { page = R.string.browser_settings_idle_timeout }
                SettingsSummary(R.string.browser_settings_cookies_title, "", Icons.Default.Storage) { page = R.string.browser_settings_cookies_title }
            }
            if (page == R.string.browser_settings_user_agent) {
            SettingsHeading(R.string.browser_settings_user_agent)
            Spacer(Modifier.height(8.dp))
            UserAgentProfile.entries.forEach { option ->
                val title = when (option) {
                    UserAgentProfile.MOBILE_CHROME -> R.string.browser_settings_ua_mobile_chrome
                    UserAgentProfile.DESKTOP_CHROME -> R.string.browser_settings_ua_desktop_chrome
                    UserAgentProfile.CUSTOM -> R.string.browser_settings_ua_custom
                }
                SenkoChoiceRow(stringResource(title), profile == option, onSelect = {
                    profile = option
                    preferences.edit().putString("user_agent_profile", option.name).apply()
                    tabPool.setUserAgentFromUI(option, if (option == UserAgentProfile.CUSTOM) customAgent.takeIf { it.isNotBlank() } else null)
                }, subtitle = displayUA(option, customAgent, stringResource(R.string.browser_settings_ua_not_set)))
            }
            if (profile == UserAgentProfile.CUSTOM) {
                Spacer(Modifier.height(8.dp))
                SenkoField(stringResource(R.string.browser_settings_custom_ua_label), customAgent, {
                    customAgent = it
                    preferences.edit().putString("custom_user_agent", it).apply()
                }, textStyle = SenkoType.footnote, modifier = Modifier.bringIntoViewOnFocus())
                Spacer(Modifier.height(8.dp))
                SenkoActionButton(stringResource(R.string.browser_settings_apply), Icons.Default.Check,
                    { tabPool.setUserAgentFromUI(UserAgentProfile.CUSTOM, customAgent) },
                    kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
            }
            }
            if (page == R.string.browser_viewport_title) ViewportPreferences(tabPool, profile)
            if (page == R.string.browser_settings_idle_timeout) TimeoutPreferences(tabPool)
            if (page == R.string.browser_settings_cookies_title) WebsiteDataPreferences()
            Spacer(Modifier.height(32.dp))
        }
    }
}

@Composable
private fun SettingsSummary(title: Int, detail: String, symbol: androidx.compose.ui.graphics.vector.ImageVector, open: () -> Unit) {
    Surface(onClick = open, color = MaterialTheme.colorScheme.surfaceContainer, shape = RoundedCornerShape(SenkoRadius.lg), modifier = Modifier.fillMaxWidth().padding(bottom = 8.dp)) {
        Row(Modifier.heightIn(min = 76.dp).padding(16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            Icon(symbol, null, Modifier.size(SenkoIconSize.large))
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(stringResource(title), style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
                if (detail.isNotEmpty()) Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, Modifier.size(SenkoIconSize.control))
        }
    }
}

@Composable
private fun SettingsHeading(resource: Int) {
    Text(stringResource(resource), style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun SettingsDivider() {
    Spacer(Modifier.height(4.dp))
    HorizontalDivider(Modifier.padding(vertical = 16.dp))
}



private fun displayUA(profile: UserAgentProfile, customUA: String, notSetPlaceholder: String): String =
    profile.userAgentString ?: customUA.takeUnless { it.isBlank() } ?: notSetPlaceholder

private fun uaMismatchWarning(profile: UserAgentProfile, widthText: String): Int? {
    val width = widthText.toIntOrNull()?.takeIf { it > 0 } ?: return null
    return when {
        profile == UserAgentProfile.DESKTOP_CHROME && width < 768 -> R.string.browser_viewport_warn_narrow_desktop
        profile != UserAgentProfile.DESKTOP_CHROME && width >= 768 -> R.string.browser_viewport_warn_wide_mobile
        else -> null
    }
}

private data class ViewportPreset(val label: Int, val width: Int, val height: Int)
private val viewportPresets = listOf(
    ViewportPreset(R.string.browser_viewport_preset_phone, 412, 915),
    ViewportPreset(R.string.browser_viewport_preset_phone_pro, 430, 932),
    ViewportPreset(R.string.browser_viewport_preset_tablet, 820, 1180),
    ViewportPreset(R.string.browser_viewport_preset_laptop, 1280, 800),
    ViewportPreset(R.string.browser_viewport_preset_desktop, 1440, 900),
    ViewportPreset(R.string.browser_viewport_preset_full_hd, 1920, 1080),
)

@Composable
private fun ViewportPreferences(pool: BrowserTabPool, profile: UserAgentProfile) {
    val appliedWidth by pool.customViewportWidth.collectAsState()
    val appliedHeight by pool.customViewportHeight.collectAsState()
    val hasOverride = appliedWidth > 0 && appliedHeight > 0
    var editing by remember(appliedWidth, appliedHeight) { mutableStateOf(hasOverride) }
    var width by remember(appliedWidth) { mutableStateOf(appliedWidth.takeIf { it > 0 }?.toString().orEmpty()) }
    var height by remember(appliedHeight) { mutableStateOf(appliedHeight.takeIf { it > 0 }?.toString().orEmpty()) }
    fun applySize(w: Int, h: Int) {
        width = w.toString()
        height = h.toString()
        pool.setGlobalViewportFromUI(w, h)
    }
    val defaultSize = profile.viewportSize
    SettingsHeading(R.string.browser_viewport_title)
    Spacer(Modifier.height(8.dp))
    SenkoChoiceRow(stringResource(R.string.browser_viewport_default), !editing, subtitle = "${defaultSize.first} × ${defaultSize.second}", onSelect = {
        editing = false
        width = ""
        height = ""
        pool.setGlobalViewportFromUI(0, 0)
    })
    SenkoChoiceRow(stringResource(R.string.browser_settings_ua_custom), editing, subtitle = stringResource(R.string.browser_viewport_custom_desc), onSelect = {
        editing = true
    })
    if (editing) {
        // Bottom-aligned: the labels sit above the boxes, and × and Apply line up with the boxes.
        Row(Modifier.fillMaxWidth().padding(top = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.Bottom) {
            SenkoField(stringResource(R.string.browser_viewport_width), width, { width = it.filter(Char::isDigit) },
                textStyle = SenkoType.body.leftToRight(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                modifier = Modifier.weight(1f, fill = false).widthIn(max = 110.dp).bringIntoViewOnFocus())
            Box(Modifier.heightIn(min = SenkoControl.Field.height), contentAlignment = Alignment.Center) {
                Text("×", style = MaterialTheme.typography.bodyLarge)
            }
            SenkoField(stringResource(R.string.browser_viewport_height), height, { height = it.filter(Char::isDigit) },
                textStyle = SenkoType.body.leftToRight(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                modifier = Modifier.weight(1f, fill = false).widthIn(max = 110.dp).bringIntoViewOnFocus())
            SenkoActionButton(stringResource(R.string.browser_settings_apply), Icons.Default.Check, {
                val w = width.toIntOrNull()
                val h = height.toIntOrNull()
                if (w != null && h != null && w > 0 && h > 0) applySize(w.coerceIn(200, 4096), h.coerceIn(200, 4096))
            }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
        }
        uaMismatchWarning(profile, width)?.let { warning ->
            Surface(Modifier.fillMaxWidth().padding(top = 8.dp), shape = RoundedCornerShape(SenkoRadius.sm),
                color = MaterialTheme.colorScheme.tertiaryContainer.copy(alpha = 0.5f),
                contentColor = MaterialTheme.colorScheme.onSurface) {
                Row(Modifier.padding(8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Default.Warning, contentDescription = null, modifier = Modifier.size(SenkoIconSize.control), tint = MaterialTheme.colorScheme.tertiary)
                    Text(stringResource(warning, 768), style = MaterialTheme.typography.bodySmall)
                }
            }
        }
        Text(stringResource(R.string.browser_viewport_quick_set), Modifier.padding(top = 12.dp),
            style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(top = 6.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            viewportPresets.forEach { preset ->
                val selected = appliedWidth == preset.width && appliedHeight == preset.height
                Surface(onClick = { applySize(preset.width, preset.height) }, shape = RoundedCornerShape(SenkoRadius.sm),
                    color = if (selected) MaterialTheme.colorScheme.primary.copy(alpha = 0.18f) else androidx.compose.ui.graphics.Color.Transparent,
                    contentColor = if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant) {
                    Column(Modifier.heightIn(min = 48.dp).padding(horizontal = 10.dp, vertical = 6.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        Text(stringResource(preset.label), style = MaterialTheme.typography.bodySmall, fontWeight = FontWeight.Medium)
                        Text("${preset.width} × ${preset.height}", style = SenkoType.micro, fontFamily = FontFamily.Monospace)
                    }
                }
            }
        }
    }
    Text(if (hasOverride) stringResource(R.string.browser_viewport_using_custom, appliedWidth, appliedHeight)
        else stringResource(R.string.browser_viewport_using_default, defaultSize.first, defaultSize.second),
        Modifier.padding(top = 8.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun TimeoutPreferences(pool: BrowserTabPool) {
    var minutes by remember { mutableStateOf(pool.idleTimeoutMinutes.toString()) }
    SettingsHeading(R.string.browser_settings_idle_timeout)
    Text(stringResource(R.string.browser_settings_idle_timeout_desc) + " " +
        stringResource(R.string.browser_settings_idle_timeout_range, 15, 1, 240),
        Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    Row(Modifier.fillMaxWidth().padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
        SenkoField(stringResource(R.string.browser_settings_minutes_label), minutes, { minutes = it.filter(Char::isDigit) },
            textStyle = SenkoType.body.leftToRight(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            modifier = Modifier.weight(1f).bringIntoViewOnFocus())
        SenkoActionButton(stringResource(R.string.browser_settings_apply), Icons.Default.Check, {
            pool.setIdleTimeoutMinutes(minutes.toIntOrNull()?.coerceIn(1, 240) ?: pool.idleTimeoutMinutes)
            minutes = pool.idleTimeoutMinutes.toString()
        }, kind = SenkoActionKind.Secondary, size = SenkoActionSize.Compact)
    }
}

@Composable
private fun WebsiteDataPreferences() {
    val context = LocalContext.current
    val history = remember(context) { BrowserHistoryStore.getInstance(context.applicationContext) }
    val cookies = remember { CookieManager.getInstance() }
    fun domainsWithCookies(): List<String> = history.uniqueDomains().filter { domain ->
        !cookies.getCookie("https://$domain/").isNullOrEmpty() || !cookies.getCookie("http://$domain/").isNullOrEmpty()
    }
    var domains by remember { mutableStateOf(domainsWithCookies()) }
    var anyCookies by remember { mutableStateOf(cookies.hasCookies()) }
    var filter by remember { mutableStateOf("") }
    var confirmClear by remember { mutableStateOf(false) }
    SettingsHeading(R.string.browser_settings_cookies_title)
    if (domains.isEmpty()) {
        Text(stringResource(if (anyCookies) R.string.browser_settings_cookies_stored else R.string.browser_settings_no_cookies), Modifier.padding(top = 8.dp),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    } else {
        SenkoSearchField(filter, { filter = it }, stringResource(R.string.browser_settings_filter_by_domain),
            Modifier.padding(top = 8.dp).bringIntoViewOnFocus())
        val visible = domains.filter { it.contains(filter, ignoreCase = true) }
        if (visible.isEmpty()) Text(stringResource(R.string.browser_settings_no_domains_match, filter),
            Modifier.padding(vertical = 8.dp), style = MaterialTheme.typography.bodySmall)
        visible.forEach { domain ->
            Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(domain, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                SenkoIconButton(Icons.Default.Delete, stringResource(R.string.browser_settings_clear_cookies_for, domain),
                    { expireDomainCookies(domain) { domains = domainsWithCookies(); anyCookies = cookies.hasCookies() } }, selected = null)
            }
        }
    }
    SenkoActionButton(stringResource(R.string.browser_settings_clear_all_cookies), Icons.Default.Delete, { confirmClear = true },
        kind = SenkoActionKind.Destructive, size = SenkoActionSize.Compact, modifier = Modifier.padding(top = 8.dp))
    if (confirmClear) SenkoDialog(
        title = stringResource(R.string.browser_settings_clear_all_dialog_title),
        text = stringResource(R.string.browser_settings_clear_all_dialog_message),
        actions = listOf(
            SenkoDialogAction(stringResource(R.string.cancel), Icons.Default.Close) { confirmClear = false },
            SenkoDialogAction(stringResource(R.string.browser_settings_clear), Icons.Default.Delete, SenkoActionKind.Destructive) {
                confirmClear = false
                clearWebsiteData { domains = domainsWithCookies(); anyCookies = cookies.hasCookies() }
            },
        ),
        onDismiss = { confirmClear = false },
    )
}

/** Expire both host-only and Domain cookies; changing only Domain misses host-only cookies. */
private fun expireDomainCookies(domain: String, completed: () -> Unit) {
    val cookies = CookieManager.getInstance()
    val writes = listOf("https", "http").flatMap { scheme ->
        val url = "$scheme://$domain/"
        cookies.getCookie(url).orEmpty().split(';').map { it.substringBefore('=').trim() }
            .filter { it.isNotEmpty() }.distinct().flatMap { name ->
                listOf("", "; Domain=$domain", "; Domain=.$domain").map { scope ->
                    url to "$name=; Max-Age=0; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Path=/$scope"
                }
            }
    }
    if (writes.isEmpty()) { completed(); return }
    var remaining = writes.size
    writes.forEach { (url, expired) ->
        cookies.setCookie(url, expired) {
            remaining--
            if (remaining == 0) { cookies.flush(); completed() }
        }
    }
}

internal fun clearBrowserSiteData() = clearWebsiteData {}

/** Deletes web storage and every cookie; [completed] runs once the cookies are gone and flushed. */
internal fun clearWebsiteData(completed: () -> Unit) {
    WebStorage.getInstance().deleteAllData()
    // Chat pages' own profiles hold site data too.
    com.usesenko.app.ui.preview.PageProfiles.deleteAll()
    val cookies = CookieManager.getInstance()
    cookies.removeAllCookies { cookies.flush(); completed() }
}
