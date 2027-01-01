# Senko Style 1.0 inventory: build environment and devices

Created 2026-12-07. Xcode 27.1 (27A9275), iOS 27.1 only.

## Devices

| Name | Id | Notes |
|---|---|---|
| Senko Style Duo (iPhone Duo, iOS 27.1) | `B42164B4-09A0-4346-ADD4-12CBAA96D857` | Two displays: outer 1398x2034 and inner 2007x2853. Their `--display` ids change when the simulator is recreated or its displays are re-added, so look them up (below) instead of copying one. The default screenshot target is the inner one and is black while the app runs on the outer display. |
| Senko Style iPhone | not created | The iOS 27.1 runtime only offers the iPhone Duo device type, so the Duo's outer display stands in for the iPhone. |
| Senko Style iPad | not created | No iPad device type is compatible with iOS 27.1 (only 27.0 offers iPads). Ruled 2026-12-07: no iPad on 27.1; iPad screens are recorded as not captured unless the creator allows a 27.0 iPad. |
| AVD `Senko_Style_Phone` | `emulator-5602` | API 34 google_apis arm64, pixel_8 |
| AVD `Senko_Style_Tablet` | `emulator-5604` | API 34 google_apis arm64, pixel_fold (foldable; use `screencap -d <id>`: inner 2208x1840 id 4619827259835644672, outer id 4619827551948147201) |

Emulators were started with `emulator -avd <name> -port <5602|5604> -no-snapshot -no-audio`.

## How the devices were created

    xcrun simctl create "Senko Style Duo" com.apple.CoreSimulator.SimDeviceType.iPhone-Duo com.apple.CoreSimulator.SimRuntime.iOS-27-1
    # prints B42164B4-09A0-4346-ADD4-12CBAA96D857

    # system image android-34 google_apis arm64-v8a was already installed; if not:
    #   sdkmanager "system-images;android-34;google_apis;arm64-v8a"
    export ANDROID_HOME=$HOME/Library/Android/sdk
    AM=$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager
    echo no | $AM create avd -n Senko_Style_Phone  -k "system-images;android-34;google_apis;arm64-v8a" -d pixel_8
    echo no | $AM create avd -n Senko_Style_Tablet -k "system-images;android-34;google_apis;arm64-v8a" -d pixel_fold

    $ANDROID_HOME/emulator/emulator -avd Senko_Style_Phone  -port 5602 -no-snapshot -no-audio &
    $ANDROID_HOME/emulator/emulator -avd Senko_Style_Tablet -port 5604 -no-snapshot -no-audio &

(The google_apis_playstore image was not installed locally, so the plain google_apis image is used.) Booting a simulator: `xcrun simctl boot <udid>`.

**Clipboard sharing off for the Android emulators.** The emulator copies the Mac clipboard into the guest, and Gboard offers
recent clips as chips above the keys, so a keyboard capture can show whatever was copied on the Mac. Emulator 37.3.1 has no
command-line switch for this (`emulator -help-all` lists none). The supported switch is in the emulator window: Extended
controls (⋯) › Settings › General › **Enable clipboard sharing**, off. It is a host-wide setting stored as
`set.clipboardSharing` in `~/Library/Preferences/com.android.Emulator.plist` and read when an emulator starts, so restart
running emulators after changing it. The walk adds its own protection on top: `android_tour.py` turns off Gboard's
clipboard (Gboard settings › Clipboard) before any section, and refuses every keyboard state when that could not be
confirmed or when the keyboard shows a clip-like chip.

## Setup (symlinks, removed before `git worktree remove`)

    M=<path to the main checkout>
    ln -s $M/deps/include deps/include
    ln -s $M/deps/resources deps/resources
    ln -s <simulator deps build>/deps/frameworks deps/frameworks
    ln -s <simulator deps build>/deps/libs deps/libs
    cp $M/src/ios/Configs/ProviderCustomization.xcconfig src/ios/Configs/
    ln -s $M/src/android/app/libs src/android/app/libs
    A=src/android/app/src/main/assets
    ln -s $M/$A/alpine-minirootfs.tar.gz $A/alpine-minirootfs.tar.gz
    ln -s $M/$A/bashism $A/bashism

Cleanup: `rm deps/include deps/resources deps/frameworks deps/libs src/android/app/libs src/android/app/src/main/assets/alpine-minirootfs.tar.gz src/android/app/src/main/assets/bashism src/ios/Configs/ProviderCustomization.xcconfig` (symlinks and the copied xcconfig only; `rm` them without `-r`).

## iOS build

The deps symlinks above must exist before this build. `build/*.log` files are untracked.

Duo displays: the Duo simulator boots folded and the app appears on the outer display (observed; the inner display screenshot stayed black). Whether the inner display can be brought up by unfolding in DeviceHub was not tried; assume only the user can do that. Screenshot commands:

    UDID=B42164B4-09A0-4346-ADD4-12CBAA96D857
    # The display ids: every framebuffer port with "Display class: 0", shot once and named by its size.
    for id in $(xcrun simctl io $UDID enumerate | awk '/UUID:/ {u = $2} /Display class: 0/ {print u}'); do
      xcrun simctl io $UDID screenshot --display=$id probe.png >/dev/null 2>&1 &&
        echo "$id $(sips -g pixelWidth -g pixelHeight probe.png | awk '/pixel/ {printf "%s ", $2}')"
    done
    # 1398 2034 is the outer display (shows the app); 2007 2853 the inner one (black while folded).
    OUTER=<outer id>; INNER=<inner id>
    xcrun simctl io $UDID screenshot --display=$OUTER outer.png
    xcrun simctl io $UDID screenshot --display=$INNER inner.png

The tour script looks the `duo-outer` and `duo-inner` ids up the same way when it starts (the smaller display-class-0
port is the outer one) and prints the id it uses; `SENKO_TOUR_DISPLAY=<id>` still overrides it.

CODE_SIGNING_ALLOWED=NO builds fine but the app traps at launch in `SenkoPaths.appGroup` (no app-group entitlement). Use ad-hoc signing:

    xcodebuild build -project src/ios/Senko.xcodeproj -scheme Senko \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData \
      CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= > build/ios-build-adhoc.log 2>&1
    grep '\*\* BUILD' build/ios-build-adhoc.log

    xcrun simctl boot B42164B4-09A0-4346-ADD4-12CBAA96D857
    xcrun simctl install B42164B4-09A0-4346-ADD4-12CBAA96D857 build/DerivedData/Build/Products/Debug-iphonesimulator/Senko.app
    xcrun simctl launch B42164B4-09A0-4346-ADD4-12CBAA96D857 com.usesenko.app
    xcrun simctl io B42164B4-09A0-4346-ADD4-12CBAA96D857 screenshot --display=$OUTER out.png

## Android build

    cd src/android
    ANDROID_HOME=$HOME/Library/Android/sdk ./gradlew :app:assembleDebug   # BUILD SUCCESSFUL, no -x flags needed
    # phone
    adb -s emulator-5602 install -r app/build/outputs/apk/debug/app-debug.apk
    adb -s emulator-5602 shell am start -n com.usesenko.app/.MainActivityIconAuto
    adb -s emulator-5602 exec-out screencap -p > phone.png
    # tablet (pixel_fold has two displays; screencap without -d writes a warning, not a PNG)
    adb -s emulator-5604 install -r app/build/outputs/apk/debug/app-debug.apk
    adb -s emulator-5604 shell am start -n com.usesenko.app/.MainActivityIconAuto
    adb -s emulator-5604 exec-out screencap -d 4619827259835644672 -p > tablet-inner.png   # 2208x1840
    adb -s emulator-5604 exec-out screencap -d 4619827551948147201 -p > tablet-outer.png   # 1080x2092

## Git hygiene

The symlinks `src/android/app/libs`, `assets/bashism` and `assets/alpine-minirootfs.tar.gz` are listed in this worktree's `info/exclude` (`git rev-parse --git-path info/exclude`). Never run `git add -A` or `git add .` here: stage files by name.

## iOS walk: Duo inner display and sidecars

- `scripts/style/tour/ios_tour.sh "Senko Style Duo" duo-inner [section ...]` shoots the inner display
  (2853x2007, landscape; look its id up as above: the app window is 951x669 pt). Only the user can unfold the Duo, in DeviceHub;
  there is no simctl or DeviceHub command-line control for the fold. While unfolded, the outer display is black, so
  duo-outer captures need the device folded again. The script checks the inner display before each section and stops
  when it is black.
- Never kill `xcodebuild` while a test case is running: a kill during a test has shut the simulator down, which folds
  the Duo. The script kills a hung `xcodebuild` only `SENKO_TOUR_EXIT_GRACE` seconds (default 30) after the test case
  ended.
- Sidecars are cleaned by `scripts/style/tour/ios_sidecars.py`, which the host runs after every shot: element frames
  are clipped to the window (`size`) and elements wholly off screen are dropped; any `/Users/<name>/` in a label, id
  or value (simulator container paths) becomes `/Users/user/`. To repair existing sidecars:
  `python3 scripts/style/tour/ios_sidecars.py build/style/captures/ios`.

## Publishing the inventory

1. Build: `python3 scripts/style/build_inventory.py --out build/style/site --strict`.
2. Make each page one file: `python3 scripts/style/inline_site.py build/style/site build/style/site-inline`. It inlines
   every `img/` file as a data: URI (JPEG, PNG, GIF, WebP) and fails on a missing file, another type, or a page with
   more than 300 images.
3. Publish each `build/style/site-inline/<page>/index.html` as a private artifact with the claude-artifacts
   `publish_files` tool. Titles: "Senko Style 1.0 inventory" (index) and "Senko Style 1.0 inventory: <Family title>".
4. Write the page to URL map to `build/style/published.json`, rebuild with `--links build/style/published.json`, inline
   again, and republish each page with its slug and `base_version`. Slug and version are kept in
   `build/style/published-artifacts.json`.
5. Before any publish, look at every image for account names, home paths, keys, tokens and clipboard content.

Extra slider captures live in `build/style/extra-captures/`, outside the coverage tree.

## The check

`python3 scripts/style/check_style.py` (CI: `.github/workflows/style.yml`) is a plain ban: it prints every finding as
`path:line: <rule>: reason` and exits 1 when there is any. A line is allowed only with a valid exception marker (below).
Every run ends with the exception totals per class; `--summary` adds counts per rule and platform. A scan that finds no
source files exits 2. There is no baseline: the ratchet (`baseline.json`, `check_baseline.py`) was removed once the
clean-up reached zero (Task 17d).

Scope: `.swift` under `src/ios` and `.kt` under `src/android/app/src/main`, except the style files, the iOS test targets
(`src/ios/<Target>Tests/`) and the surfaces not in 1.0 (widgets and Live Activities, share extensions, Android
widget providers: `OUT_OF_SCOPE` in `check_style.py`). Comment lines and string contents are skipped.

**Style files** are listed in `scripts/style/style-files.txt` (globs, `#` comments): `src/ios/SenkoStyle/Tokens/**`,
`Components/**` and `Gallery/**`, and each Android token, theme and Style component file by name. They may hold raw
values; every other file is checked, including other files in the same folders. A new style file needs a line there.

Rules:

- `colour`: `Color(red:`, `Color(hue:`, `Color(0x...)`, `Color(hex`, `Color(.system...)`, `Color(uiColor: .label)`,
  `UIColor(red:`, `UIColor.systemRed` and the other UIKit system colours (`.label`, `.white`, `.black`, ...),
  `view.backgroundColor = .white` (also `tintColor`, `textColor`), a `#RRGGBB` string passed to a colour call,
  `SenkoDesign.color(`, SwiftUI `.red`, `.white`, `.primary`, `.secondary` and the other system colours as a colour
  argument, `Color.accentColor` and `.accentColor` (use `SenkoColor.ember`); Compose `Color.Red`, `Color.White` and friends, `Color(color = 0x...)`, `Color.hsv(`, `Color.rgb(`,
  `Color.argb(` (also `android.graphics.Color.*`), `Color.parseColor`.
- `font`: `.system(size:`, `.system(.body, ...)` and the other text styles, `.custom(name, size:)`,
  `SenkoDesign.font(<number>` (also `SenkoDesign.font(a ? 18 : 15`), `.systemFont(`, `.boldSystemFont(`,
  `.monospacedSystemFont(`, `.preferredFont(`, `.font(.body)` and the other system text styles, one finding each in
  a ternary (`.font(on ? .caption : .footnote)` is two); Kotlin every non-zero `<n>.sp` (`fontSize`, `lineHeight`,
  `TextStyle(` or anywhere else) and a product converted to sp (`(size.value * 0.42f).sp`); both: a size scaled from another (`<x>.fontSize * <f>`, `pointSize * <f>`,
  `<x>.sp * <f>`).
- `radius`: `cornerRadius: <n>`, `cornerRadius = <n>`, `topLeadingRadius: <n>` and the other corner radii,
  `.cornerRadius(<n>)`; Kotlin `RoundedCornerShape(` or `CornerSize(` with a non-zero `<n>.dp` or a percent other
  than 50. `RoundedCornerShape(percent = 50)`, `0.dp` and digits inside names (`SenkoSpace.s12`) are not findings.
- `border`: `lineWidth: <n>`, `borderWidth = <n>`, `BorderStroke(<n>.dp`, `.border(<n>.dp`.
- `declare`: a type conforming to `ButtonStyle`, `ToggleStyle`, `MenuStyle`, `PickerStyle`, `LabelStyle`,
  `ProgressViewStyle`, `TextFieldStyle` or `GroupBoxStyle`; a `struct` whose name contains `Button`, `Slider`,
  `Menu`, `Chip`, `Toast`, `Dialog` or `Banner` conforming to `View`; a Kotlin top-level `@Composable fun` named
  `*Button`, `*Slider`, `*Menu`, `*Chip`, `*Toast`, `*Dialog`, `*Field`, `*Banner` or `*Segmented` (also with a
  comment between `@Composable` and `fun`). New controls belong in the style files. `NAME_ALLOW` in `check_style.py`
  (`"<path>::<name>": "<reason>"`) lists the few such names that are not controls (Images' `NameButton`, an inline
  rename target); a declaration whose body has raw values is flagged even when listed.
- Style constructors with literals: outside `src/ios/SenkoStyle/` and Android `ui/theme/`, `SenkoType.manrope(<number>…`
  is a `font` finding and `SenkoColor.dynamic(<hex or number>…` a `colour` finding (colour-excused paths skip it).
  A token or a value (`SenkoType.manrope(SenkoType.body.size`, `SenkoColor.dynamic(rgb.light, rgb.dark)`) is fine.
  Android's token files have no public constructor from a raw sp or ARGB; raw `<n>.sp` and `Color(0x…)` are already
  findings anywhere.
- `raw-control`: Kotlin `Button(`, `OutlinedButton(`, `TextButton(`, `FilledTonalButton(`, `ElevatedButton(`,
  `IconButton(`, `FilledIconButton(`, `OutlinedIconButton(`, `FilledTonalIconButton(` (not `SenkoIconButton(`),
  `Slider(`, `DropdownMenu(`, `DropdownMenuItem(`, `FilterChip(`, `AssistChip(`, `SuggestionChip(`, `InputChip(`,
  `SegmentedButton(`, `FloatingActionButton(` (and its small, large and extended forms), `AlertDialog(`,
  `CircularProgressIndicator(`, `LinearProgressIndicator(`, Material `TextField(` (not `BasicTextField(`),
  `OutlinedTextField(`, `Toast.makeText(`, also when written with their `material3.` package (a declaration such as
  `data class Slider(` is not a call; nor is a bare `Slider(` inside a type's body when a `class`/`object Slider` is
  nested in that same type, read from code lines only, unless the file imports the Material one by name; a top-level
  declaration, an interface, a typealias, a comment or a string never counts); Swift `Slider(`,
  `ProgressView(`, `.buttonStyle(.bordered)`, `ContentUnavailableView(`. Use the Senko component instead.
  Android menu rows: `DropdownMenuItem(` and `import androidx.compose.material3.DropdownMenuItem` are findings
  everywhere but `ui/components/SenkoMenu.kt` (a style file), with the reason `DropdownMenuItem: use SenkoMenuItem`.
  No marker class excuses one (the "System alerts, menus and lists" class covered the 172 rows until `SenkoMenuItem`
  existed; `SenkoMenuItem(preview:)` covers a caller-drawn slot); a marker on its line still excuses the line's other
  findings, and a Style composition holding a raw row is void.
- `icon-size`: a glyph size written as a number, read across lines from the call to its closing parenthesis.
  Android: a Material `Icon(` (also `material3.Icon(`) or `SenkoMark(` when a size modifier among its arguments
  (`.size(`, `.requiredSize(`, `.width(`, `.height(`, `.requiredWidth(`, `.requiredHeight(`, `.sizeIn(`,
  `.requiredSizeIn(`, `.defaultMinSize(`, anywhere in the chain: `Modifier.padding(2.dp).size(20.dp)`,
  `Modifier.size(width = 20.dp, height = 18.dp)`, `Modifier.size(SenkoIconSize.large + 4.dp)`), its `size =` argument
  or `SenkoMark`'s first positional argument holds a raw non-zero dp: `20.dp`, `20f.dp`, `(20 * scale).dp` (a number
  inside the brackets) or `Dp(20f)`; and a `SenkoIconButton(` whose `iconSize =` holds one (its modifier sizes the
  button's frame, not the glyph, and is not read). On-token values count too (`18.dp` is written
  `SenkoIconSize.control`); `SenkoIconSize.large * scale` and `(SenkoIconSize.large.value * scale).dp` pass. One
  finding per modifier or argument, on the line of its first literal. iOS: `SenkoMark.image(`, `uiImage(`,
  `scaledImage(`, `SenkoRowGlyph(` and `SenkoRowSymbol(` with a number in their `size:`, `base:`, `upTo:` or `width:`
  argument. `SenkoMarkSize` and `SenkoGlyphColumn` refuse a number already (private inits); `SenkoRowGlyph(_:size:)`
  and `SenkoRowSymbol(size:)` take a `CGFloat`, so a size held in a variable passes there. A marker on the call's
  first line or on the size's own line excuses it. Not read: `Image(` (photos, app icons and art share it), a
  `Box(Modifier.size(…))` around a glyph, a size held in a variable, parameter or modifier value, a local function
  that shadows a helper's name (it is read as the helper), and iOS `.senkoIcon(`, `.font(` or `.frame(` sizes on a
  plain `Image(systemName:)`.
- `shrink`: iOS `minimumScaleFactor(` (SwiftUI, also as the end of a chain) and `minimumScaleFactor =` (UIKit) outside
  the style files. Use `.senkoFit(_:)` with a `SenkoFitScale`; the content classes mark theirs on the line or the
  comment line right above it.
- `motion`: a raw motion value outside the style files; use the `SenkoMotion` tokens and the helpers built on them.
  Swift: `withAnimation(` or `.animation(` whose first argument (read across lines) holds a spring,
  `.bouncy`/`.snappy`/`.smooth`, a `.linear`/`.easeIn`/`.easeOut`/`.easeInOut`/`.timingCurve` curve or a numeric
  `duration:`; `UIView.animate(withDuration:` a number; a numeric `duration =` on a `CABasicAnimation` or
  `CASpringAnimation` made in the same body; a number passed to `SenkoMotion.ease(`. Kotlin: `tween(`, `spring(`,
  `keyframes`, `repeatable(` and `infiniteRepeatable(`, not reached through `SenkoMotion.`; a number passed as the
  duration to `SenkoMotion.tween(`, `.spec(`, `.fadeIn(`, `.fadeOut(`, `.enter(` or `.exit(`, or to `senkoSpec(`
  (inside one of the raw specs above it is part of that finding). Named durations and expressions built from them are
  allowed, and so is Compose's `snap(`, which carries no duration, curve or spring. Both: a scale driven by a pressed
  state (`scaleEffect(` on a line naming `isPressed`; `graphicsLayer` or `scale(` using a value that comes from
  `collectIsPressedAsState`), which is `senkoPress`. A marker (class `Motion`) goes on the value's line or the call's first line. Not read: an animation held in a
  variable, a number inside an expression that also names something (`tween(if (open) 90 else motion)`) or held in a
  variable, delays, `withAnimation { }` and `.default`, `animate*AsState` without a spec, `CAKeyframeAnimation`, Android
  view animators, and a pressed state passed to another function.
- `office-shell`: iOS `.sideRailActions(`, `ToolbarItem(`, `ToolbarItemGroup(` (or either with a `{` and no parentheses)
  or `SenkoToolDock(` in a file under `src/ios/Office/` or `src/ios/Decks/UI/`: the Office app shell
  (`src/ios/Office/Shell/`, not read) draws an editor's chrome. The documents list (`src/ios/Office/UI/`) is not an
  editor and is not read. Android: `SenkoNavigationBar(`, `SenkoEditorTitleButton(`, `SenkoToolDock(`, a Material
  `TopAppBar(` (and its variants) or `BottomAppBar(` under the app package's `office/` or `decks/`, except `office/shell/`
  and the documents list in `office/ui/`. A sheet's own navigation bar keeps its buttons with a marker. Not seen: chrome
  behind a helper that lives outside these folders.
- `studio-shell`: iOS `.sideRailActions(`, `ToolbarItem(`, `ToolbarItemGroup(` (or either with a `{` and no
  parentheses), `SenkoModeControl(` or `SenkoToolStrip(` in an editor on the studio app shell. The files are listed by
  name (`STUDIO_EDITORS` in `check_style.py`): Photos' `ImagesEditorView.swift`, `ImagesShell.swift` and
  `ImagesWideChrome.swift`; Videos' `VideosEditor.swift`, `VideosShell.swift` and `VideosEditorSheets.swift`; Code's
  `CodeWorkspaceView.swift`, `CodeShell.swift`, `CodePhoneTabs.swift`, `CodeWidePanes.swift`, `CodeGitTabView.swift` and
  `CodeRunTabView.swift`. Add a file there when one is split off an editor; a test checks that the listed ones exist.
  The shell (`src/ios/SenkoShell/Studio/`) draws an editor's bars and tools. The libraries and other files are not read;
  a sheet's bar in a listed file keeps its buttons with a marker. Not seen, as above: chrome behind a helper in another
  file. Android: `SenkoNavigationBar(`, `SenkoEditorTitleButton(`, `SenkoToolStrip(`, a Material
  `TopAppBar(` (and its variants) or `BottomAppBar(` in the editors that are on the shell, listed in
  `STUDIO_EDITORS_ANDROID`: Photos' `ImagesEditor.kt`, `ImagesShell.kt` and `ImagesWideChrome.kt`; Videos'
  `VideosEditor.kt` and `VideosShell.kt`; Code's `CodeWorkspaceScreen.kt`, `CodeShell.kt`, `CodePhoneTabs.kt`,
  `CodeWidePanes.kt`, `CodeGitTab.kt` and `CodeRunTab.kt`.
- `circle-press`: iOS, a `Button` whose label holds a `SenkoCircleLabel(` and whose own modifiers (read across lines
  and through `#if`) include `.buttonStyle(.plain)` or `PlainButtonStyle()`: use `.buttonStyle(.senkoCircle)`, which
  presses, or `SenkoCircleButton`. A `Menu` or `NavigationLink` label is not a button's. A marker on the style's line
  or the label's line excuses it. Not seen, so a pass is not proof: a style set on a container around the button, a
  style given through a helper, a ternary or a variable, `PlainButtonStyle.plain`, a qualified `SwiftUI.Button`, and a
  label built by a helper or a property.
- `padding`: padding or stack spacing not in the space scale (0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32). Report
  only (`--report-padding`): it never fails.

System chrome is not flagged (ruling of the Project 2 final review, also in `docs/design/senko-style.md`):
`ModalBottomSheet`, `Switch`, `Scaffold` and `TopAppBar`, the system date picker, and iOS `Toggle`, `Picker`, `Menu`,
`.alert` and `.sheet` are the platform's own versions of a component.

- `bad-marker`: an exception marker that does not read `(<class>: <reason>)` with one of the classes in
  `EXCEPTION_CLASSES` (exactly the table in `docs/design/senko-style.md`; a test compares them) and a non-empty
  reason. A `Style composition` marker must sit directly above a declaration (annotations may sit between) whose body
  (found by indentation) uses a Senko Style component (a `Senko…`/`senko…` name declared in a style file other than
  the tokens and theme; or, one level, a declaration in the same file with a valid `Style composition` marker) and
  holds no raw value (colour, font, radius, border, raw control, glyph size, shrink, motion or off-scale spacing) unless the value's own line
  carries a valid marker of another class (a `Toast.makeText(` marked as system chrome). Markers never
  excuse padding, so an off-scale padding always voids a composition. The body's own name, generic parameters and
  parameter list do not count as using a component. A bad marker excuses nothing.

Exceptions: `// style: exception (<class>: <reason>)` (a `//` comment; `/* */` is never a marker) on the line, or on a comment-only line right above it (only
annotation lines may sit between), excuses every rule on that line; `--summary` counts them per rule and every run ends
with the totals per class. Content colours (code syntax, terminals, canvases, timelines, Markdown code
blocks) are excused by path in `scripts/style/excused-paths.txt` for `colour` only; list a file there only when the
inventory names its colours as content.

Excused paths (`excused-paths.txt`) skip `colour` only, so `icon-size`, `shrink` and `motion` apply there; the surfaces not in
1.0, the test targets and the style files are not checked at all.

Known limits: a declaration's body is found by indentation; a `.font(` ternary split across lines and a scaled size
nested three parentheses deep are not seen; an enum entry named like a control (Kotlin `Slider(1)` in an `enum class`)
is flagged. A Material control called inside a type that also nests a class of the same name (a nested `class Button`
and a Material `Button(` in one sealed class) is not seen. Fix such a false positive in the checker, with a test; never rename a declaration to get past the check.

Clean-up reports: `python3 scripts/style/surface_report.py <surface-id>...` prints one surface's findings and totals;
`--unmapped` lists source files with a finding or a marker that no surface in `surfaces.json` claims.
