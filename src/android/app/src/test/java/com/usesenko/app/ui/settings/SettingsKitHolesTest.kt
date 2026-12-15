package com.usesenko.app.ui.settings

import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.usesenko.app.R
import com.usesenko.app.ui.settings.kit.SecretFieldKeyboard
import com.usesenko.app.ui.settings.kit.SettingsMetrics
import java.lang.reflect.Method
import java.lang.reflect.Modifier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Contract around the settings kit holes described in
 * docs/cleanroom/android/settings-kit-holes.md.
 *
 * Every hole of this task is composable drawing code, which a JVM test cannot
 * run; SettingsKitHolesUiTest (instrumented) measures the holes themselves.
 * The tests here pin what the holes must fit into and what every settings
 * screen compiles against: the kit's measurements, its callable surface and
 * the resources and destinations the Advanced page uses.
 */
class SettingsKitHolesTest {

    // The measurements the hole entries refer to by name.

    @Test fun contract_theKitMeasurementsKeepTheirValues() {
        assertEquals(60.dp, SettingsMetrics.RowMinHeight)
        assertEquals(16.dp, SettingsMetrics.RowHorizontalPadding)
        assertEquals(10.dp, SettingsMetrics.RowVerticalPadding)
        assertEquals(30.dp, SettingsMetrics.IconFrame)
        assertEquals(22.dp, SettingsMetrics.IconSize)
        assertEquals(10.dp, SettingsMetrics.IconGap)
        assertEquals(56.dp, SettingsMetrics.LabelInsetWithIcon)
        assertEquals(16.dp, SettingsMetrics.PageGutter)
        assertEquals(20.dp, SettingsMetrics.GroupSpacing)
        assertEquals(17.dp, SettingsMetrics.CardCorner)
    }

    @Test fun contract_aLabelWithAnIconStartsAfterThePaddingTheFrameAndTheGap() {
        assertEquals(
            SettingsMetrics.RowHorizontalPadding + SettingsMetrics.IconFrame + SettingsMetrics.IconGap,
            SettingsMetrics.LabelInsetWithIcon,
        )
    }

    // The callable surface of the three kit files, as the JVM sees it. A
    // composable's own parameters come before the composer the compiler adds;
    // a Dp is a float and a Color is a long; a slot is a FunctionN.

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

    @Test fun contract_thePageFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable SettingsBlock(Modifier, float, Function3): void",
                "@Composable SettingsGroup(Modifier, String, String, boolean, Function2): void",
                "@Composable SettingsListDivider(float): void",
                "@Composable SettingsPage(String, Function0, Modifier, Function3, Function2, boolean, Function2, boolean, float, SenkoPassingNoteState, Function3): void",
                "@Composable SettingsPageText(String, Modifier): void",
                "defaultSettingsDividerInset(Modifier, float): Modifier",
                "getLocalSettingsNotes(): ProvidableCompositionLocal",
                "noSettingsDivider(Modifier): Modifier",
                "settingsDividerInset(Modifier, float): Modifier",
                "settingsGutter(Modifier): Modifier",
            ),
            surface("com.usesenko.app.ui.settings.kit.SettingsPageKt"),
        )
    }

    @Test fun contract_theRowsFileExposesExactlyThisSurface() {
        assertEquals(
            listOf(
                "@Composable ChoiceRow(String, Boolean, Function0, Modifier, String, ImageVector, Function2, boolean, boolean): void",
                "@Composable DestructiveRow(String, Function0, Modifier, String, ImageVector, boolean): void",
                "@Composable NavigationRow(String, Function0, Modifier, String, ImageVector, String, boolean, Function2, boolean): void",
                "@Composable RowFrame(Modifier, boolean, float, boolean, float, Function2, Function2, Function2): void",
                "@Composable RowSwitch(boolean, Function1, Modifier, boolean, SwitchColors): void",
                "@Composable SettingsItem(String, Modifier, String, ImageVector, long, Function2, long, boolean, Function0, String, boolean, float, boolean, Function2): void",
                "@Composable SwitchRow(String, boolean, Function1, Modifier, String, ImageVector, boolean): void",
                "@Composable TextFieldRow(String, Function1, String, Modifier, String, String, boolean, boolean, boolean, int, boolean, KeyboardOptions, KeyboardActions, VisualTransformation, Function2): void",
                "@Composable ValueRow(String, String, Modifier, String, ImageVector, long, Function0, boolean): void",
            ),
            surface("com.usesenko.app.ui.settings.kit.SettingsRowsKt"),
        )
    }

    // Secrets: the keyboard every masked settings field asks for.

    @Test fun secrets_theSecretKeyboardIsAPasswordKeyboardThatLearnsNothing() {
        assertEquals(KeyboardType.Password, SecretFieldKeyboard.keyboardType)
        assertEquals(false, SecretFieldKeyboard.autoCorrectEnabled)
        assertEquals(KeyboardCapitalization.None, SecretFieldKeyboard.capitalization)
    }

    // Style 1.0: settings confirmations are SenkoDialog, whose actions carry an icon each; the kit has no dialog file.
    @Test fun contract_theKitHasNoDialogsFile() {
        assertEquals(
            false,
            runCatching { Class.forName("com.usesenko.app.ui.settings.kit.SettingsDialogsKt") }.isSuccess,
        )
    }

    @Test fun contract_theEntryScreenKeepsItsTwoCallbacks() {
        assertEquals(
            listOf("@Composable SettingsScreen(Function0, Function1, boolean): void"),
            surface("com.usesenko.app.ui.settings.SettingsScreenKt"),
        )
    }

    // Hole 8 (the Advanced page): its strings and where its rows lead.

    @Test fun contract_theAdvancedPageStringsExistUnderTheseNames() {
        val ids = listOf(
            R.string.settings_advanced_title,
            R.string.settings_assistant_behavior,
            R.string.settings_model_groups, R.string.settings_model_groups_subtitle,
            R.string.settings_skills, R.string.settings_skills_subtitle,
            R.string.settings_assistant_identity, R.string.settings_soul_subtitle,
            R.string.settings_memory, R.string.settings_memory_subtitle,
            R.string.settings_connected_services, R.string.settings_mcp_subtitle,
            R.string.settings_env_vars, R.string.settings_env_vars_subtitle,
            R.string.settings_files_storage,
            R.string.settings_section_storage, R.string.settings_storage_subtitle,
            R.string.settings_shared_folders, R.string.settings_shared_folders_subtitle,
            R.string.settings_mount_external_folders, R.string.settings_mount_external_folders_subtitle,
            R.string.settings_diagnostics,
            R.string.settings_section_logs, R.string.settings_logs_subtitle,
        )
        assertEquals(24, ids.toSet().size)
        assertTrue(ids.all { it != 0 })
    }

    @Test fun contract_theAdvancedPageIsItsOwnRootPageAndBackLeavesIt() {
        val advanced = SettingsNavigationState().showAdvanced()
        assertEquals(SettingsRootPage.Advanced, advanced.page)
        assertEquals(SettingsRootPage.Basic, advanced.back()?.page)
        assertEquals(listOf(true, false), advanced.savedFields())
    }

    @Test fun contract_theTenAdvancedDestinationsExist() {
        val names = SettingsDestination.entries.map { it.name }
        val advanced = listOf(
            "ModelGroups", "Skills", "Soul", "Memory", "Mcp", "EnvironmentVariables",
            "Storage", "SharedFolders", "MountedFolders", "Logs",
        )
        assertTrue(names.containsAll(advanced))
    }

    @Test fun bug1_everyRowOfTheAdvancedPageHasItsOwnIcon() {
        val source = java.io.File("src/main/java/com/usesenko/app/ui/settings/SettingsScreen.kt").readText()
        val start = source.indexOf("SettingsPage(title = stringResource(R.string.settings_advanced_title)")
        assertTrue(start >= 0)
        val page = source.substring(start, source.indexOf("\n}\n", start))
        val icons = Regex("""icon = (Icons\.[\w.]+)""").findAll(page).map { it.groupValues[1] }.toList()
        assertTrue(icons.size > 5)
        assertEquals(icons.groupBy { it }.filterValues { it.size > 1 }.keys, emptySet<String>())
    }
}
