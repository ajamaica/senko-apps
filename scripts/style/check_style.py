#!/usr/bin/env python3
"""The Senko Style 1.0 check: a plain ban on raw style values and system controls in native UI.

    check_style.py [--root DIR] [--summary] [--report-padding]

Prints `path:line: <rule>: reason` per finding and exits 1 when there is any (CI: .github/workflows/style.yml); a line
is allowed only with a valid exception marker of a named class. Every run ends with the exception totals per class.
`--root DIR` runs against another checkout; the tests use it. `--summary` prints counts per rule and platform and
exceptions per rule. `--report-padding` also prints `padding` findings, which are report-only: they never fail. A scan
that finds no source files exits 2.

Scope: non-test `.swift` under src/ios and `.kt` under src/android/app/src/main, except the style files listed in
scripts/style/style-files.txt (globs) and the surfaces not in 1.0 (OUT_OF_SCOPE: widgets and Live Activities,
share extensions, Android widget providers). Test targets (`src/ios/<Target>Tests/`; Android outside src/main) are
exempt. Comment lines and trailing comments are skipped; string contents are ignored except for a `#RRGGBB` literal
passed to a colour call.

Rules:
  colour       Color(red:/hue:/hex/0x...), Color(.system...)/Color(uiColor: .label), UIColor(red:...), UIColor.system*/
               .label/.white/.black, `.backgroundColor = .white`, SenkoDesign.color(, a `#RRGGBB` string passed to a
               colour call, SwiftUI .red/.blue/.gray/.black/.white/.primary/.secondary (and the other system hues) as a
               colour argument, Color.accentColor/.accentColor (use SenkoColor.ember); Compose Color.Red/Color.White/...,
               Color(color = 0x...), Color.hsv(/.rgb(/.argb(, Color.parseColor.
  font         .system(size:, .system(.body..., .custom(..., size:, SenkoDesign.font(<number> (also in a ternary),
               .systemFont(, .boldSystemFont(, .monospacedSystemFont(, .preferredFont(, a system text style passed to
               .font( (.font(.body), each one in .font(on ? .caption : .footnote)); Kotlin every non-zero <n>.sp
               (fontSize, lineHeight, TextStyle or anywhere else) and a product converted to sp ((x.value * f).sp);
               both: a size scaled from another (<x>.fontSize * <f>, pointSize * <f>, <x>.sp * <f>).
  radius       cornerRadius: <n>, cornerRadius = <n>, top/bottom...Radius: <n>, .cornerRadius(<n>),
               RoundedCornerShape with a non-zero <n>.dp or a percent other than 50, CornerSize(<n>).
  border       lineWidth: <number>, borderWidth = <n>, BorderStroke(<n>.dp, .border(<n>.dp.
  padding      numeric padding or stack spacing not in the space scale (report only).
  declare      a type conforming to ButtonStyle, ToggleStyle, MenuStyle, PickerStyle, LabelStyle, ProgressViewStyle,
               TextFieldStyle or GroupBoxStyle; a struct named *Button*, *Slider*, *Menu*, *Chip*, *Toast*, *Dialog*
               or *Banner* conforming to View; a Kotlin top-level @Composable fun named *Button, *Slider, *Menu, *Chip,
               *Toast, *Dialog, *Field, *Banner or *Segmented (comment lines between its annotations and `fun` are
               skipped). NAME_ALLOW lists the few names that are not controls; a body with raw values is never allowed.
  (token)      outside the Style folders, a Style low-level constructor called with a literal: SenkoType.manrope(<number>
               is a font finding, SenkoColor.dynamic(<hex or number> a colour finding (Android has no such public one).
  raw-control  Kotlin Button(, OutlinedButton(, TextButton(, FilledTonalButton(, ElevatedButton(, IconButton(,
               FilledIconButton(, OutlinedIconButton(, FilledTonalIconButton(, Slider(,
               DropdownMenu(, DropdownMenuItem(, FilterChip(, AssistChip(, SuggestionChip(, InputChip(,
               SegmentedButton(, FloatingActionButton(, AlertDialog(, CircularProgressIndicator(,
               LinearProgressIndicator(, TextField(, OutlinedTextField(, Toast.makeText( (also written with their
               `material3.` package; not a declaration of the name such as `data class Slider(`, nor a bare call
               inside a type's body of a class/object of that name nested in the same type, unless the file
               imports the Material one by name); Swift Slider(,
               ProgressView(, .buttonStyle(.bordered/.borderedProminent, ContentUnavailableView(. Android menu rows:
               DropdownMenuItem( and its import; no marker class excuses one.
  icon-size    a glyph size written as a number, read across lines: an Android Icon( or SenkoMark( whose size
               modifier (.size/.requiredSize/.width/.height/.requiredWidth/.requiredHeight/.sizeIn/.requiredSizeIn/
               .defaultMinSize) or size argument (SenkoMark: also its first argument), or a SenkoIconButton( whose
               iconSize, holds a non-zero <n>.dp, <n>f.dp, (<expr with a number>).dp or Dp(<n>); an iOS SenkoMark.image(/uiImage(/scaledImage(, SenkoRowGlyph( or
               SenkoRowSymbol( with a number in size:/base:/upTo:/width:. A marker on the call's first line or the
               size's line excuses it.
  shrink       iOS minimumScaleFactor( / minimumScaleFactor = outside the style files (use .senkoFit(_:)).
  motion       a raw motion value outside the style files (use the SenkoMotion tokens and helpers). Swift, read across
               lines: withAnimation( or .animation( whose first argument holds a spring, .bouncy/.snappy/.smooth, a
               .linear/.easeIn/.easeOut/.easeInOut/.timingCurve curve or `duration: <n>`; UIView.animate(withDuration:
               <n>; `<x>.duration = <n>` where <x> is a CABasicAnimation or CASpringAnimation of the same body;
               SenkoMotion.ease(<n>). Kotlin: tween(, spring(, keyframes, repeatable( and infiniteRepeatable(, unless
               reached through SenkoMotion; and <n> as the duration of SenkoMotion.tween/spec/fadeIn/fadeOut/enter/exit(
               or senkoSpec(. Both: a scale driven by a pressed state
               (scaleEffect( on a line naming isPressed; graphicsLayer or scale( reading a value that comes from
               collectIsPressedAsState): use senkoPress. A marker on the call's first line or the value's line excuses it.
  office-shell iOS, the Docs, Sheets and Slides editors (src/ios/Office/ and src/ios/Decks/UI/, except the shell itself in
               src/ios/Office/Shell/ and the documents list in src/ios/Office/UI/): a line with .sideRailActions(,
               ToolbarItem(, ToolbarItemGroup( (or either with a `{`) or SenkoToolDock(. The Office app shell draws an
               editor's bars; the bar of a dialog or sheet the editor opens takes a marker. Android, the same editors
               (office/ and decks/ in the app package, except office/shell/ and the documents list in office/ui/): a
               line with SenkoNavigationBar(, SenkoEditorTitleButton(, SenkoToolDock( or a Material TopAppBar( or
               BottomAppBar(.
  circle-press iOS, read across lines: a Button whose label holds a SenkoCircleLabel( and whose own modifiers include
               .buttonStyle(.plain) or PlainButtonStyle(): use .senkoCircle, which presses. A marker on the style's
               line or the label's line excuses it. A style set on a container, or a label built by a helper, is not read.
  studio-shell iOS, the Photos, Videos and Code editors on the studio app shell (the files in STUDIO_EDITORS): a line with
               .sideRailActions(, ToolbarItem(, ToolbarItemGroup( (or either with a `{`), SenkoModeControl( or
               SenkoToolStrip(. The studio app shell draws an editor's bars and tools; the bar of a sheet the editor
               opens takes a marker. Android, the editors that are on the shell (the files in STUDIO_EDITORS_ANDROID): a
               line with SenkoNavigationBar(, SenkoEditorTitleButton(, SenkoToolStrip( or a Material
               TopAppBar( or BottomAppBar(.
  bad-marker   an exception marker whose class is not one of EXCEPTION_CLASSES (the spec's table), whose reason is
               empty, or that does not parse; a Style composition marker that is not directly above a declaration,
               whose declaration's body uses no Senko Style component (a name starting with Senko/senko declared in a
               style file other than tokens and theme; or, one level, a same-file declaration with a valid Style
               composition marker), or whose body holds a raw value (colour, font, radius, border, raw-control,
               icon-size, shrink, motion or off-scale padding) that no valid marker of another class excuses (markers never excuse padding, so an
               off-scale padding always voids it). A bad marker excuses nothing.
System chrome is not flagged: ModalBottomSheet, Switch, Scaffold/TopAppBar, the system date picker; iOS Toggle,
Picker, Menu, .alert and .sheet.

A line is excused by `// style: exception (<class>: <reason>)` (a `//` comment; `/* */` is never a marker, and a
quoted form starting `(<` is prose) in its trailing comment, or on a comment-only line right
above it (only annotation lines may sit between); it is then counted per rule and per class as an exception (every run
ends with the per-class totals). A declaration's body is found by indentation. Globs in scripts/style/excused-paths.txt (`**` any depth, `*` within a folder; `#` comments) skip the
`colour` rule only.
"""
import argparse
from bisect import bisect_right
import os
from pathlib import Path
import re
import sys

from families import NOT_IN_1_0

REPO = Path(__file__).resolve().parents[2]
EXCUSED = "scripts/style/excused-paths.txt"
STYLE_FILES = "scripts/style/style-files.txt"
SKIP_DIRS = {".git", "build", ".build", "Pods", "DerivedData", "node_modules", ".gradle", ".cxx", "target"}
ANDROID_MAIN = "src/android/app/src/main/"
ANDROID_APP = ANDROID_MAIN + "java/com/usesenko/app/"
# Surfaces the spec leaves out of 1.0: the sweep's list (widgets and Live Activities, share extensions, the
# Android widget providers). The App Clip stays in scope, as in the sweep.
OUT_OF_SCOPE = NOT_IN_1_0
RULES = ("colour", "font", "radius", "border", "declare", "raw-control", "icon-size", "shrink", "motion",
         "office-shell", "circle-press", "studio-shell", "bad-marker")
SPACE_SCALE = {0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 24, 32}

# The named exception classes: exactly the table under "Named exception classes" in docs/design/senko-style.md (a
# test compares them). A marker reads `// style: exception (<class>: <reason>)`.
EXCEPTION_CLASSES = (
    "Chat content",
    "Markdown and code",
    "Terminal",
    "Camera and media overlays",
    "Document and canvas content",
    "Style composition",
    "Brand marks and mascot",
    "Third-party attribution marks",
    "System alerts, menus and lists",
    "Settings platform metrics (tokens)",
    "Duo rail glyph (`icon.rail`)",
    "Motion",
)
COMPOSITION = "Style composition"
# Android menu rows are SenkoMenuItem: no class excuses a raw DropdownMenuItem (the system class did until the
# follow-up moved the 172 rows); a marker on its line still excuses the line's other findings.
MENU_ROW = "DropdownMenuItem: use SenkoMenuItem"
MENU_ROW_NOTE = " (no class excuses an Android menu row; use SenkoMenuItem, with preview: for a caller-drawn slot)"
# Declarations the name rule (`declare`) would flag but that are not controls: "<path>::<name>" (the path may be the
# file name or any trailing part of it) and why. A declaration whose body has raw values cannot be allowlisted.
NAME_ALLOW = {
    "src/android/app/src/main/java/com/usesenko/app/images/ui/ImagesLayersPanel.kt::NameButton":
        "inline rename target, not a button style: text that turns into a field",
    "src/android/app/src/main/java/com/usesenko/app/code/ui/CodeStatusLine.kt::PathButton":
        "the status line's path, not a button style: the file's path as text, which shows the file in Files",
}
MARKER_TEXT = re.compile(r"//\s*style:\s*exception\b")
MARKER = re.compile(r"//\s*style:\s*exception\s*\((.*)\)")
STRING = re.compile(r'"(?:\\.|[^"\\])*"')

_HUES = r"red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|black|white|primary|secondary"
_MODIFIERS = r"foregroundStyle|foregroundColor|background|tint|fill|stroke|accentColor|shadow|border"
_TEXT_STYLES = r"largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2"
_KT_HUES = r"Red|Green|Blue|Yellow|Cyan|Magenta|Gray|LightGray|DarkGray|White|Black"
# UIKit system colours, written as `UIColor.<name>` or `.<name>` where a UIColor is expected.
_UI_SYSTEM = (r"system\w+|label|secondaryLabel|tertiaryLabel|quaternaryLabel|separator|opaqueSeparator|placeholderText|"
              r"link|white|black|gray|darkGray|lightGray|red|green|blue|cyan|yellow|magenta|orange|purple|brown")
_COLOUR_CALL = r"\b\w*[Cc]olou?r\w*\(\s*(?:hex:\s*)?"
_HEX_STRING = r'"#(?:[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})"'

MODIFIER_CALL = re.compile(r"\.(?:" + _MODIFIERS + r")\(")
SWIFT_HUE_ARG = re.compile(r"(?<![\w)\]])\.(?:" + _HUES + r")\b(?![\w(])")

# (rule, regex) tried on the line with strings blanked and the trailing comment cut.
SWIFT = [
    ("colour", re.compile(r"(?<![\w.])Color\(\s*(?:red:|hue:|hex|0x|\.sRGB|white:)|"
                          r"(?<![\w.])Color\(\s*(?:uiColor:\s*)?\.(?:" + _UI_SYSTEM + r")\b|"
                          r"\bUIColor\(\s*(?:red:|white:|hue:|displayP3Red:)|\bUIColor\.(?:" + _UI_SYSTEM + r")\b|"
                          r"\b(?:backgroundColor|tintColor|textColor)\s*=\s*\.(?:" + _UI_SYSTEM + r")\b|"
                          r"\bSenkoDesign\.color\(|(?<![\w.])Color\.(?:" + _HUES + r")\b(?![\w(])")),
    ("font", re.compile(r"\.system\(size:|\.system\(\s*\.(?:" + _TEXT_STYLES + r")\b|\.custom\([^)]*?\b(?:size|fixedSize):|"
                        r"\bSenkoDesign\.font\(\s*(?:[^,()?]*\?\s*)?[0-9]|"
                        r"\.(?:systemFont|boldSystemFont|italicSystemFont|monospacedSystemFont|monospacedDigitSystemFont|"
                        r"preferredFont)\(")),
    ("radius", re.compile(r"\b(?:cornerRadius|(?:top|bottom)(?:Leading|Trailing|Left|Right)Radius)\s*[:=]\s*[0-9]|"
                          r"\.cornerRadius\(\s*[0-9]")),
    ("border", re.compile(r"\blineWidth:\s*[0-9]|\bborderWidth\s*=\s*[0-9]")),
    ("declare", re.compile(r"\b(?:struct|class|enum)\s+\w+\s*(?:<[^>]*>)?\s*:\s*(?:[\w.]+\s*,\s*)*"
                           r"(?:Primitive)?(?:Button|Toggle|Menu|Picker|Label|ProgressView|TextField|GroupBox)Style\b|"
                           r"\bstruct\s+\w*(?:Button|Slider|Menu|Chip|Toast|Dialog|Banner)\w*\s*(?:<[^>]*>)?\s*:\s*"
                           r"(?:[\w.]+\s*,\s*)*View\b")),
    ("raw-control", re.compile(r"(?<![\w.])(?:Slider|ProgressView)\s*\(|\.buttonStyle\(\s*\.bordered(?:Prominent)?\b|"
                               r"(?<![\w.])ContentUnavailableView\s*\(")),
    # Shrink-to-fit outside the Style layer: `.senkoFit(_:)` (SenkoFitText) is the only way to shrink a label.
    ("shrink", re.compile(r"\bminimumScaleFactor\s*(?:\(|=(?!=))")),
]
SWIFT_DECLARE = dict(SWIFT)["declare"]
# The editors on the studio app shell, with what they put in it. A library screen is not one.
STUDIO_EDITORS = ("src/ios/Images/UI/ImagesEditorView.swift", "src/ios/Images/UI/ImagesShell.swift",
                  "src/ios/Images/UI/ImagesWideChrome.swift", "src/ios/Videos/UI/VideosEditor.swift",
                  "src/ios/Videos/UI/VideosShell.swift", "src/ios/Videos/UI/VideosEditorSheets.swift",
                  "src/ios/Code/UI/CodeWorkspaceView.swift", "src/ios/Code/UI/CodeShell.swift",
                  "src/ios/Code/UI/CodePhoneTabs.swift", "src/ios/Code/UI/CodeWidePanes.swift",
                  "src/ios/Code/Git/CodeGitTabView.swift", "src/ios/Code/Run/CodeRunTabView.swift")
# The same on Android.
STUDIO_EDITORS_ANDROID = tuple(ANDROID_APP + path for path in ("images/ui/ImagesEditor.kt", "images/ui/ImagesShell.kt", "images/ui/ImagesWideChrome.kt",
                                                               "videos/VideosEditor.kt", "videos/VideosShell.kt",
                                                               "code/ui/CodeWorkspaceScreen.kt", "code/ui/CodeShell.kt", "code/ui/CodePhoneTabs.kt",
                                                               "code/ui/CodeWidePanes.kt", "code/git/CodeGitTab.kt", "code/run/CodeRunTab.kt"))
# Editor chrome only an app shell draws (docs/design/senko-style.md, "Office app shell" and "Studio app shell"):
# (rule, the editors' files, what is not an editor among them, the chrome, the reason).
SHELL_CHROME = (
    ("office-shell", ("src/ios/Office/", "src/ios/Decks/UI/"), ("src/ios/Office/Shell/", "src/ios/Office/UI/"),
     re.compile(r"\.sideRailActions\(|\bToolbarItem(?:Group)?\s*[({]|\bSenkoToolDock\("),
     "the Office app shell draws an editor's bars"),
    ("office-shell", (ANDROID_APP + "office/", ANDROID_APP + "decks/"), (ANDROID_APP + "office/shell/", ANDROID_APP + "office/ui/"),
     re.compile(r"\b(?:SenkoNavigationBar|SenkoEditorTitleButton|SenkoToolDock|\w*TopAppBar|BottomAppBar)\("),
     "the Office app shell draws an editor's bars"),
    ("studio-shell", STUDIO_EDITORS, (),
     re.compile(r"\.sideRailActions\(|\bToolbarItem(?:Group)?\s*[({]|\bSenkoModeControl\(|\bSenkoToolStrip\("),
     "the studio app shell draws an editor's bars and tools"),
    ("studio-shell", STUDIO_EDITORS_ANDROID, (),
     re.compile(r"\b(?:SenkoNavigationBar|SenkoEditorTitleButton|SenkoToolStrip|\w*TopAppBar|BottomAppBar)\("),
     "the studio app shell draws an editor's bars and tools"),
)
_KT_RAW = (r"Button|OutlinedButton|TextButton|FilledTonalButton|ElevatedButton|(?:Filled|Outlined|FilledTonal)?IconButton|"
           r"Slider|DropdownMenu|DropdownMenuItem|"
           r"FilterChip|AssistChip|SuggestionChip|InputChip|SegmentedButton|(?:Small|Large|Extended)?FloatingActionButton|"
           r"AlertDialog|CircularProgressIndicator|LinearProgressIndicator|TextField|OutlinedTextField")
KOTLIN = [
    ("colour", re.compile(r"(?<![\w.])Color\(\s*(?:0x|[0-9]|(?:red|green|blue|alpha)\s*=|color\s*=\s*(?:0x|[0-9]))|"
                          r"\bColor\.(?:parseColor|hsv|hsl|rgb|argb)\(|(?<![\w.])Color\.(?:" + _KT_HUES + r")\b")),
    ("border", re.compile(r"\bBorderStroke\(\s*(?:width\s*=\s*)?[0-9]|\.border\(\s*(?:width\s*=\s*)?[0-9]")),
    # Bare names, or written with their package (`androidx.compose.material3.Button(`); not a declaration of the name
    # (`fun Button(`, `data class Slider(`: DECLARED_BEFORE).
    ("raw-control", re.compile(r"(?:(?<![\w.])|(?<=material3\.)|(?<=material\.))(?:" + _KT_RAW + r")\s*[({]|\bToast\.makeText\(|"
                               r"^\s*import\s+androidx\.compose\.material3?\.DropdownMenuItem\b")),
]
DECLARED_BEFORE = re.compile(r"\b(?:fun\s+(?:<[^>]*>\s*)?|(?:class|object|interface|typealias)\s+)$")
# A control-named class or object nested in a type (`data class Slider(` inside `sealed class VideoEffectControl`): a
# bare call of that name inside the same enclosing type's body builds the nested type, not the Material control. Read
# from code lines only (comments and strings blanked); a top-level declaration, an interface or a typealias never
# counts, and a call outside the enclosing body, a named Material import or a package-qualified call stays a finding.
KT_NESTED_CONTROL = re.compile(r"^\s+(?:[\w@]+\s+)*(?:class|object)\s+(" + _KT_RAW + r")\b")
KT_TYPE_HEAD = re.compile(r"^\s*(?:[@\w]+(?:\((?:[^()]|\([^()]*\))*\))?\s+)*?(?:class|object|interface)\s+\w+")
KT_MATERIAL_IMPORT = re.compile(r"^\s*import\s+androidx\.compose\.material3?\.(\w+)\s*$", re.M)
# Colour: the system accent (follows the asset catalogue or the system blue), never the Style palette.
# Not a `case .accentColor:`, a key path `\.accentColor` or a subscript key `[.accentColor]`.
SWIFT_ACCENT = re.compile(r"(?<![\w.])Color\.accentColor\b|(?<![\w)\]\\\[])(?<!case )\.accentColor\b(?!\s*\()")
# Font: a size worked out from another size (`base.pointSize * 0.9`, `style.fontSize * zoom`, `size.sp * 1.2`); a
# literal `14.sp * 1.2` is already one KT_SP finding.
FONT_SCALE = re.compile(r"\.\w*(?:fontSize|FontSize)\s*\*|\bpointSize\s*\*|(?<![0-9])\.sp\s*\*")
# Kotlin: a product converted to sp afterwards, `(size.value * 0.42f).sp`, `maxOf(9f, h.value * 0.72f).sp`.
KT_SP_PRODUCT = re.compile(r"\((?:[^()]|\([^()]*\))*\*(?:[^()]|\([^()]*\))*\)\.sp\b")
FONT_CALL = re.compile(r"(?:\b([A-Z]\w*))?\.font\(")  # a type's `.font(` (SenkoDesign.font) is not the modifier
SWIFT_TEXT_STYLE_ARG = re.compile(r"(?:(?<![\w)\]])|(?<=\bFont))\.(?:" + _TEXT_STYLES + r")\b(?![\w(])")
# The Style layer's low-level constructors that turn a raw value into a font or colour (iOS SenkoType.manrope( and
# SenkoColor.dynamic(; Android's token files have no public one). Outside the Style folders a call with a literal is
# a finding: a raw size (any number in the size argument) or a raw colour (a hex or plain number for light or dark).
# Tokens and values (`SenkoType.body.size`, `rgb.light`) are fine.
STYLE_FOLDERS = ("src/ios/SenkoStyle/", ANDROID_MAIN + "java/com/usesenko/app/ui/theme/")
TOKEN_CONSTRUCTOR = re.compile(r"\bSenko(Type\.manrope|Color\.dynamic)\(")
RAW_SIZE_ARG = re.compile(r"(?<![\w.])[0-9]+(?:\.[0-9]+)?(?![\w])")
RAW_COLOUR_ARG = re.compile(r"^\s*(?:0x[0-9A-Fa-f_]+|[0-9][0-9_]*)\s*$|(?<![\w.])0x[0-9A-Fa-f_]+")


# Glyph sizes (`icon-size`), read across lines up to the call's closing parenthesis. Android: a material `Icon(` and
# the Style glyph helpers `SenkoMark(` and `SenkoIconButton(`; a `.size(`/`.requiredSize(` modifier among their
# arguments (also width/height, required*, sizeIn, defaultMinSize; not on SenkoIconButton, whose modifier sizes its
# frame), a `size =`/`iconSize =` argument, or SenkoMark's first positional argument, holding a non-zero raw dp.
# iOS: `SenkoMark.image(`/`uiImage(`/`scaledImage(`, `SenkoRowGlyph(` and `SenkoRowSymbol(` with a number in their
# `size:`, `base:`, `upTo:` or `width:` argument. `Image(`, `Box(Modifier.size(..))` around a glyph and a size held in
# a variable are not read.
KT_GLYPH_CALL = re.compile(r"(?:(?<![\w.])|(?<=material3\.)|(?<=material\.))(Icon|SenkoMark|SenkoIconButton)\s*\(")
KT_SIZE_MODIFIER = re.compile(r"\.(?:size|requiredSize|width|height|requiredWidth|requiredHeight|sizeIn|requiredSizeIn|"
                              r"defaultMinSize)\s*\(")
# A raw dp in a glyph size: `20.dp`, `20f.dp`, `(20 * scale).dp` (a number inside), `Dp(20f)`.
KT_GLYPH_DP = re.compile(r"(?<![\w.])([0-9]+(?:\.[0-9]+)?)f?\.dp\b|(\((?:[^()]|\([^()]*\))*\))\.dp\b|"
                         r"(?<![\w.])Dp\(\s*([0-9]+(?:\.[0-9]+)?)f?\s*\)")


def glyph_dp(text: str, start: int = 0, end: int = None):
    """The first raw non-zero dp literal in text[start:end], or None."""
    for m in KT_GLYPH_DP.finditer(text, start, len(text) if end is None else end):
        number = m.group(1) or m.group(3)
        if number is not None and float(number):
            return m
        if m.group(2) and any(float(n) for n in RAW_SIZE_ARG.findall(m.group(2))):
            return m
    return None
KT_SIZE_NAMED = re.compile(r"^\s*(?:size|iconSize)\s*=")
SWIFT_GLYPH_CALL = re.compile(r"\bSenkoMark\.(?:image|uiImage|scaledImage)\s*\(|(?<![\w.])(SenkoRow(?:Glyph|Symbol))\s*\(")
SWIFT_SIZE_LABEL = re.compile(r"^\s*(?:size|base|upTo|width)\s*:")


def top_args(text: str, start: int) -> list:
    """(offset, text) of each top-level argument of the call whose `(` ends at start; offsets index into text."""
    args, depth, begin, i = [], 1, start, start
    while i < len(text):
        ch = text[i]
        depth += {"(": 1, "[": 1, ")": -1, "]": -1}.get(ch, 0)
        if depth == 0 or (ch == "," and depth == 1):
            args.append((begin, text[begin:i]))
            begin = i + 1
            if depth == 0:
                break
        i += 1
    return args


def join_lines(codes: list):
    """(text, line_of): the code lines as one text, and the 0-based line of an offset in it."""
    text = "\n".join(c or "" for c in codes)
    starts, offset = [], 0
    for c in codes:
        starts.append(offset)
        offset += len(c or "") + 1
    return text, lambda pos: bisect_right(starts, pos) - 1


def glyph_size_hits(codes: list, swift: bool) -> list:
    """(line, call line, reason) for each raw glyph size; lines are 0-based. One finding per size argument or
    modifier (its first literal)."""
    text, line_of = join_lines(codes)
    hits, seen = [], set()
    for call in (SWIFT_GLYPH_CALL if swift else KT_GLYPH_CALL).finditer(text):
        head = text[text.rfind("\n", 0, call.start()) + 1:call.start()]
        if not swift and DECLARED_BEFORE.search(head):
            continue
        name = call.group(1) or call.group(0).split("(")[0].strip()
        for index, (at, arg) in enumerate(top_args(text, call.end())):
            spots = []  # (offset in arg, shown) of the literal
            if swift:
                if SWIFT_SIZE_LABEL.match(arg):
                    number = RAW_SIZE_ARG.search(arg)
                    if number:
                        spots.append((number.start(), number.group(0)))
            elif KT_SIZE_NAMED.match(arg) or (name == "SenkoMark" and index == 0 and "=" not in arg):
                number = glyph_dp(arg)
                if number:
                    spots.append((number.start(), number.group(0)))
            elif name != "SenkoIconButton":
                for size in KT_SIZE_MODIFIER.finditer(arg):
                    inner = top_args(arg, size.end())
                    end = inner[-1][0] + len(inner[-1][1]) if inner else size.end()
                    number = glyph_dp(arg, size.end(), end)
                    if number:
                        spots.append((number.start(), number.group(0)))
            for spot, shown in spots:
                pos = at + spot
                if pos in seen:
                    continue
                seen.add(pos)
                token = "SenkoMarkSize/SenkoGlyphColumn/SenkoIconSize" if swift else "SenkoIconSize"
                hits.append((line_of(pos), line_of(call.start()), f"{name} size {' '.join(shown.split())}: use a {token} token"))
    return hits


# Raw motion values (`motion`), read across lines. Swift: a curve, a spring or a numeric duration in the first argument
# of `withAnimation(`/`.animation(` (`SenkoMotion.` and `.senko(` never match), a numeric `UIView.animate` duration,
# and a numeric duration set on a CABasicAnimation or CASpringAnimation held in a variable. Kotlin: Compose's animation
# specs, bare or with their package; `snap` is allowed, as it carries no duration, curve or spring. Both: a duration
# written as a number in a call of a Senko entry point. An animation held in a variable or built by a helper elsewhere
# is not read.
SWIFT_ANIMATE_CALL = re.compile(r"(?:\bwithAnimation|\.animation)\s*\(")
SWIFT_RAW_CURVE = re.compile(r"(?:\bAnimation|(?<![\w)\]]))\.(?:spring|interpolatingSpring|interactiveSpring|bouncy|snappy|"
                             r"smooth|linear|easeInOut|easeIn|easeOut|timingCurve)\b|\bduration:\s*\.?[0-9]")
SWIFT_UIVIEW_ANIMATE = re.compile(r"\bUIView\.animate\(\s*(withDuration:\s*\.?[0-9])")
SWIFT_CA_ANIMATION = re.compile(r"\b(\w+)\s*(?::[^=\n]*)?=\s*CA(?:Basic|Spring)Animation\s*\(")
KT_SPEC = re.compile(r"(?:(?<![\w.])|(?<=animation\.core\.))(tween|spring|keyframes(?:WithSpline)?|repeatable|"
                     r"infiniteRepeatable)\s*(?:<[^<>()]*>\s*)?[({]")
SWIFT_MOTION_ENTRY = re.compile(r"\bSenkoMotion\s*\.\s*(ease)\s*\(")
KT_MOTION_ENTRY = re.compile(r"(?:\bSenkoMotion\s*\.\s*(tween|spec|fadeIn|fadeOut|enter|exit)|\b(senkoSpec))\s*"
                             r"(?:<[^()\n]*>\s*)?\(")
KT_DURATION_NAME = re.compile(r"\s*durationMillis\s*=")
# An argument made of numbers alone (`300`, `0.3`, `2 * 150`); one that names anything is not read further.
NUMBER_ONLY = re.compile(r"(?=.*\d)[\s\d._()*/+\-fFL]+", re.S)
# A scale driven by a pressed state: Swift reads one line; Kotlin follows the pressed value through the `val`s of the
# body it is read in, up to a `graphicsLayer` or `scale(`.
SWIFT_PRESS_SCALE = re.compile(r"\bscaleEffect\(.*\bisPressed\b|\bisPressed\b.*\bscaleEffect\(")
KT_PRESSED = "collectIsPressedAsState"
KT_VAL = re.compile(r"\bval\s+(\w+)[^\n=]*?(?:\bby\b|=)")
KT_SCALE_CALL = re.compile(r"(?<!\w)(graphicsLayer|scale)\s*([({])")
KT_LAYER_SCALE = re.compile(r"\bscale[XY]\b")
MOTION_TOKEN = "use a SenkoMotion token or helper"
MOTION_PRESS = "press scale written by hand: use senkoPress"


# A hand-built circle button (`circle-press`): each SenkoCircleLabel( belongs to the innermost Button whose call and
# closures hold it; that button's own modifier chain (through `#if` lines) is then read for the plain style.
SWIFT_BUTTON = re.compile(r"(?<![\w.])Button(?=\s*[({])")
SWIFT_CIRCLE_LABEL = re.compile(r"(?<![\w.])SenkoCircleLabel\s*\(")
SWIFT_GAP = re.compile(r"(?:\s|#(?:if|elseif|else|endif)\b[^\n]*)*")
SWIFT_CALL_OPEN = re.compile(r"\s*([({])")
SWIFT_NEXT_CLOSURE = re.compile(r"\s*\w+\s*:\s*\{")
SWIFT_MODIFIER = re.compile(r"\.\w+")
SWIFT_PLAIN_STYLE = re.compile(r"\.buttonStyle\(\s*(?:\.plain\b|PlainButtonStyle\(\))")


def swift_call_end(text: str, at: int) -> int:
    """The offset past a call's argument list and trailing closures, which start at `at` (past its name)."""
    opened = SWIFT_CALL_OPEN.match(text, at)
    if opened and opened.group(1) == "(":
        at = bracket_end(text, opened.end()) + 1
        opened = SWIFT_CALL_OPEN.match(text, at)
    if opened and opened.group(1) == "{":
        at = bracket_end(text, opened.end()) + 1
        while closure := SWIFT_NEXT_CLOSURE.match(text, at):
            at = bracket_end(text, closure.end()) + 1
    return at


def circle_press_hits(codes: list) -> list:
    """(line, label line, reason) for each circle button styled plain; lines are 0-based."""
    text, line_of = join_lines(codes)
    buttons = [(m.start(), swift_call_end(text, m.end())) for m in SWIFT_BUTTON.finditer(text)]
    hits = {}
    for label in SWIFT_CIRCLE_LABEL.finditer(text):
        holding = [b for b in buttons if b[0] < label.start() < b[1]]
        if not holding:
            continue
        at = max(holding)[1]
        while modifier := SWIFT_MODIFIER.match(text, SWIFT_GAP.match(text, at).end()):
            plain = SWIFT_PLAIN_STYLE.match(text, modifier.start())
            if plain:
                hits[line_of(modifier.start())] = line_of(label.start())
                break
            at = swift_call_end(text, modifier.end())
    return [(line, label, "a SenkoCircleLabel button styled .plain: use .buttonStyle(.senkoCircle)")
            for line, label in sorted(hits.items())]


def scope_end(codes: list, index: int) -> int:
    """The last line of the block that lines[index] sits in, by indentation."""
    indent = len(codes[index]) - len(codes[index].lstrip())
    for j in range(index + 1, len(codes)):
        if codes[j] and codes[j].strip() and len(codes[j]) - len(codes[j].lstrip()) < indent:
            return j - 1
    return len(codes) - 1


def bracket_end(text: str, start: int, stop_at_newline: bool = False) -> int:
    """The offset where the bracket opened just before start closes; with stop_at_newline, the end of the statement
    at start: its first line end outside any bracket."""
    depth = 0 if stop_at_newline else 1
    for i in range(start, len(text)):
        ch = text[i]
        depth += 1 if ch in "([{" else -1 if ch in ")]}" else 0
        if (stop_at_newline and (depth < 0 or (ch == "\n" and depth == 0))) or (not stop_at_newline and depth == 0):
            return i
    return len(text)


def kt_press_scale_hits(codes: list) -> list:
    """The 0-based (line, call line) of each scale that follows a collectIsPressedAsState value."""
    hits = set()
    for i, code in enumerate(codes):
        if not code or not re.search(r"\b" + KT_PRESSED + r"\b", code) or code.lstrip().startswith("import "):
            continue
        text, line_of = join_lines(codes[i:scope_end(codes, i) + 1])
        pressed = {KT_PRESSED}
        for val in KT_VAL.finditer(text):
            if pressed & set(IDENT.findall(text[val.end():bracket_end(text, val.end(), stop_at_newline=True)])):
                pressed.add(val.group(1))
        for call in KT_SCALE_CALL.finditer(text):
            body = text[call.end():bracket_end(text, call.end())]
            if pressed & set(IDENT.findall(body)) and (call.group(1) == "scale" or KT_LAYER_SCALE.search(body)):
                hits.add(i + line_of(call.start()))
    return sorted((line, line) for line in hits)


def entry_duration_hits(text: str, line_of, swift: bool) -> list:
    """(call offset, line, call line, reason) for each number passed as the duration of a Senko motion entry point."""
    hits = []
    for call in (SWIFT_MOTION_ENTRY if swift else KT_MOTION_ENTRY).finditer(text):
        name = call.group(1) or call.group(2)
        position = 1 if name in ("enter", "exit") else 0  # reduceMotion comes first there
        for index, (at, arg) in enumerate(top_args(text, call.end())):
            named = None if swift else KT_DURATION_NAME.match(arg)
            value = arg[named.end():] if named else arg
            if (named or index == position) and NUMBER_ONLY.fullmatch(value):
                start = at + len(arg) - len(value.lstrip())
                hits.append((call.start(), line_of(start), line_of(call.start()),
                             f"{name} {' '.join(value.split())}: {MOTION_TOKEN}"))
    return hits


def motion_hits(codes: list, swift: bool) -> list:
    """(line, call line, reason) for each raw motion value; lines are 0-based. One finding per call."""
    text, line_of = join_lines(codes)
    hits = []
    if not swift:
        spans = []  # a number inside a raw spec (the pass of a loop) belongs to that spec's finding
        for spec in KT_SPEC.finditer(text):
            head = text[text.rfind("\n", 0, spec.start()) + 1:spec.start()]
            if DECLARED_BEFORE.search(head):
                continue
            spans.append((spec.start(), bracket_end(text, spec.end())))
            hits.append((line_of(spec.start()), line_of(spec.start()), f"{spec.group(1)}: {MOTION_TOKEN}"))
        hits += [hit for at, *hit in entry_duration_hits(text, line_of, swift) if not any(a < at < b for a, b in spans)]
        return hits + [(line, call_line, MOTION_PRESS) for line, call_line in kt_press_scale_hits(codes)]
    hits += [hit for _, *hit in entry_duration_hits(text, line_of, swift)]
    for call in SWIFT_ANIMATE_CALL.finditer(text):
        at, first = top_args(text, call.end())[0]
        raw = SWIFT_RAW_CURVE.search(first)
        if raw:
            hits.append((line_of(at + raw.start()), line_of(call.start()), f"{raw.group(0)}: {MOTION_TOKEN}"))
    for call in SWIFT_UIVIEW_ANIMATE.finditer(text):
        hits.append((line_of(call.start(1)), line_of(call.start()), f"UIView.animate {call.group(1)}: {MOTION_TOKEN}"))
    for i, code in enumerate(codes):
        made = SWIFT_CA_ANIMATION.search(code or "")
        if made:
            duration = re.compile(r"\b" + made.group(1) + r"\.duration\s*=\s*\.?[0-9]")
            hits += [(j, i, f"{made.group(1)}.duration: {MOTION_TOKEN}") for j in range(i, scope_end(codes, i) + 1)
                     if duration.search(codes[j] or "")]
        if code and SWIFT_PRESS_SCALE.search(code):
            hits.append((i, i, MOTION_PRESS))
    return hits


def call_args(code: str, start: int) -> list:
    """The top-level arguments of the call whose `(` ends at start."""
    args, depth, current = [], 1, []
    for ch in code[start:]:
        depth += {"(": 1, "[": 1, ")": -1, "]": -1}.get(ch, 0)
        if depth == 0:
            break
        if ch == "," and depth == 1:
            args.append("".join(current))
            current = []
        else:
            current.append(ch)
    return args + ["".join(current)]


def token_constructor_hits(code: str, colour_excused: bool) -> list:
    hits = []
    for call in TOKEN_CONSTRUCTOR.finditer(code):
        args = call_args(code, call.end())
        if call.group(1) == "Type.manrope":
            if RAW_SIZE_ARG.search(args[0]):
                hits.append(("font", f"SenkoType.manrope({args[0].strip()}…): raw size; use a SenkoType role"))
        elif not colour_excused and any(RAW_COLOUR_ARG.search(a) for a in args[:2]):
            hits.append(("colour", f"SenkoColor.dynamic({args[0].strip()}…): raw colour; use a SenkoColor token"))
    return hits


# A line holding only annotations (`@Composable`, `@OptIn(X::class)`, `@MainActor`), with strings blanked.
PURE_ANNOTATION = re.compile(r"^\s*(?:@[\w.:]+(?:\((?:[^()]|\([^()]*\))*\))?\s*)+$")
# A type or function declaration and its name, after any annotations and modifiers.
_DECL_HEAD = r"^\s*(?:[@\w]+(?:\((?:[^()]|\([^()]*\))*\))?\s+)*?"
SWIFT_DECL = re.compile(_DECL_HEAD + r"(?:struct|class|enum|actor|extension|func)\s+(\w+)")
KOTLIN_DECL = re.compile(_DECL_HEAD + r"(?:fun|class|object|interface)\s+(?:<[^>]*>\s*)?(?:[\w.]+\.)?(\w+)")
# Names a Style component file declares; those starting with Senko/senko are the components a composition may use.
SWIFT_NAMES = re.compile(r"\b(?:struct|class|enum|actor|protocol|func|var|let|case|typealias)\s+(\w+)")
KOTLIN_NAMES = re.compile(r"\b(?:fun|class|object|interface|val|var|typealias)\s+(?:<[^>]*>\s*)?(?:[\w.]+\.)?(\w+)")
TOKEN_FILES = ("src/ios/SenkoStyle/Tokens/", "src/ios/SenkoShell/Motion/", "/ui/theme/")
IDENT = re.compile(r"\b[A-Za-z_]\w*\b")
# Rules whose hits are raw values: a Style composition or an allowlisted name may hold none of them.
RAW_RULES = {"colour", "font", "radius", "border", "raw-control", "icon-size", "shrink", "motion", "padding"}
KT_SHAPE_CALL = re.compile(r"\b(?:RoundedCornerShape|CornerSize)\(")
KT_SHAPE_NUMBER = re.compile(r"(?<![\w.])([0-9]+(?:\.[0-9]+)?)(f?)(\s*\.dp\b)?")
HEX_STRING_CALL = re.compile(_COLOUR_CALL + _HEX_STRING + r"|\bparseColor\(\s*" + _HEX_STRING + r"|\bhex:\s*" + _HEX_STRING)
KT_SP = re.compile(r"\b[0-9][0-9._]*\.sp\b")
KT_DECLARE = re.compile(r"^(@Composable\s+)?(?:(?:private|internal|public)\s+)?fun\s+(?:<[^>]*>\s*)?(?:[\w<>?, ]+\.)?"
                        r"(\w*(?:Button|Slider|Menu|Chip|Toast|Dialog|Field|Banner|Segmented))\s*\(")
SWIFT_PADDING = re.compile(r"\.padding\(((?:[^()]|\([^()]*\))*)\)|\b(?:Lazy)?[HV]Stack\((?:[^()]*?,\s*)?spacing:\s*([0-9.]+)|"
                           r"\bspacing:\s*([0-9.]+)")
KT_PADDING = re.compile(r"\b(?:padding|PaddingValues|spacedBy)\(((?:[^()]|\([^()]*\))*)\)")
NUMBER = re.compile(r"(?<![\w.])([0-9]+(?:\.[0-9]+)?)(?![\w.])")
KT_DP = re.compile(r"(?<![\w.])([0-9]+(?:\.[0-9]+)?)\.dp\b")


def split_line(line: str):
    """The code of a line twice: strings kept and strings blanked, both without the trailing `//` comment."""
    kept, blank, i, n = [], [], 0, len(line)
    while i < n:
        ch = line[i]
        if ch == "'" and i + 2 < n and line[i + 2] == "'":
            kept.append(line[i:i + 3])
            blank.append("   ")
            i += 3
        elif ch == '"':
            match = STRING.match(line, i)
            end = match.end() if match else n
            kept.append(line[i:end])
            blank.append('""')
            i = end
        elif line.startswith("//", i):
            break
        else:
            kept.append(ch)
            blank.append(ch)
            i += 1
    return "".join(kept), "".join(blank)


def strip_triple(line: str, in_triple: bool):
    """(code, in_triple, comment): the code of a line with every `\"\"\"` string (Kotlin raw, Swift multi-line, `#\"\"\"`)
    replaced by `""` and the trailing `//` comment cut off and returned; in_triple says whether the line starts inside
    one. Code after a closing `\"\"\"` stays."""
    out, i, n = [], 0, len(line)
    while i < n:
        if in_triple:
            j = line.find('"' * 3, i)
            if j < 0:
                return "".join(out), True, ""
            in_triple, i = False, j + 3
        elif line.startswith('"' * 3, i):
            out.append('""')
            in_triple, i = True, i + 3
        elif line[i] == '"':
            match = STRING.match(line, i)
            end = match.end() if match else n
            out.append(line[i:end])
            i = end
        elif line[i] == "'" and i + 2 < n and line[i + 2] == "'":
            out.append(line[i:i + 3])
            i += 3
        elif line.startswith("//", i):
            return "".join(out), in_triple, line[i:]
        else:
            out.append(line[i])
            i += 1
    return "".join(out), in_triple, ""


def swift_hue_args(code: str) -> int:
    """Count `.white`-style members inside colour modifiers: `.fill(on ? .green : .gray)` is two."""
    total = 0
    for call in MODIFIER_CALL.finditer(code):
        depth, end = 1, call.end()
        while end < len(code) and depth:
            depth += {"(": 1, ")": -1}.get(code[end], 0)
            end += 1
        total += len(SWIFT_HUE_ARG.findall(code[call.end():end]))
    return total


def kt_radius_hits(code: str) -> list:
    """One finding per RoundedCornerShape(/CornerSize( call with a literal corner: a non-zero `<n>.dp` (or px float), or a
    percent other than 50 (`percent = 50` and `50` draw a capsule). `0.dp` and digits inside names (`SenkoSpace.s12`)
    are not findings."""
    hits = []
    for call in KT_SHAPE_CALL.finditer(code):
        depth, end = 1, call.end()
        while end < len(code) and depth:
            depth += {"(": 1, ")": -1}.get(code[end], 0)
            end += 1
        for number, px, dp in KT_SHAPE_NUMBER.findall(code[call.end():end - 1]):
            if float(number) != 0 and (dp or px or float(number) != 50):
                hits.append(call.group(0) + "..." + number + (".dp" if dp else px))
                break
    return hits


def padding_hits(code: str, swift: bool) -> list:
    values = []
    if swift:
        for match in SWIFT_PADDING.finditer(code):
            args = match.group(1) if match.group(1) is not None else (match.group(2) or match.group(3))
            values += NUMBER.findall(args)
    else:
        for match in KT_PADDING.finditer(code):
            values += KT_DP.findall(match.group(1))
    return [v for v in values if float(v) not in SPACE_SCALE]


def swift_text_styles(code: str) -> int:
    """Count system text styles passed straight to `.font(`: `.font(.caption)` is one, `.font(on ? .caption : .footnote)`
    two. Only the call's own level counts, so `.font(.system(.body))` is left to the `.system(` pattern."""
    total = 0
    for call in FONT_CALL.finditer(code):
        if call.group(1):
            continue
        depth, end, top = 1, call.end(), []
        while end < len(code) and depth:
            ch = code[end]
            depth += {"(": 1, ")": -1}.get(ch, 0)
            top.append(ch if depth == 1 and ch != ")" else " ")
            end += 1
        total += len(SWIFT_TEXT_STYLE_ARG.findall("".join(top)))
    return total


def is_comment(line: str) -> bool:
    return line.lstrip().startswith(("//", "/*", "*"))


def is_annotation(line: str) -> bool:
    return bool(PURE_ANNOTATION.match(split_line(line)[1]))


def annotated_composable(lines: list, index: int) -> bool:
    """Whether the annotation lines above lines[index] include @Composable; comment and blank lines among them are
    skipped."""
    while index > 0:
        index -= 1
        if is_comment(lines[index]) or not lines[index].strip():
            continue
        if not is_annotation(lines[index]):
            return False
        if "@Composable" in lines[index]:
            return True
    return False


def body_end(lines: list, index: int) -> int:
    """The last line (0-based) of the declaration on lines[index], by indentation: lines indented deeper belong to it,
    as do lines at its own indentation that start with `)` or `]` (the end of a parameter list); a `}` at its own
    indentation closes it."""
    indent = len(lines[index]) - len(lines[index].lstrip())
    last = index
    for j in range(index + 1, len(lines)):
        stripped = lines[j].strip()
        if not stripped:
            continue
        here = len(lines[j]) - len(lines[j].lstrip())
        if here > indent or (here == indent and stripped[0] in ")]"):
            last = j
        elif here == indent and stripped[0] == "}":
            return j
        else:
            break
    return last


def parse_marker(comment: str):
    """(class, None) for a valid `// style: exception (<class>: <reason>)`, (None, why) for a broken one, None when
    the comment holds no marker."""
    if not MARKER_TEXT.search(comment):
        return None
    match = MARKER.search(comment)
    if not match:
        return None, "a marker needs `(<class>: <reason>)`"
    text = match.group(1).strip()
    if text.startswith("<"):  # prose quoting the form: `// style: exception (<class>: <reason>)`
        return None
    for cls in EXCEPTION_CLASSES:
        if text == cls:
            return None, f"missing reason for {cls}: write ({cls}: <reason>)"
        if text.startswith(cls + ":"):
            if not text[len(cls) + 1:].strip():
                return None, f"empty reason for {cls}"
            return cls, None
    return None, f"unknown exception class {text.split(':', 1)[0].strip()!r} (see docs/design/senko-style.md)"


def allowlisted(rel: str, name: str) -> bool:
    for key in NAME_ALLOW:
        path, _, allowed = key.rpartition("::")
        if allowed == name and (rel == path or rel.endswith("/" + path)):
            return True
    return False


def check_lines(rel: str, lines: list, swift: bool, colour_excused: bool, components: frozenset = frozenset()):
    """(findings, exceptions): findings are (line, rule, reason); exceptions are (rule, class) per excused finding.
    components are the Style component names a Style composition may use."""
    count = len(lines)
    codes = [None] * count      # blanked code of each code line
    hits = [[] for _ in range(count)]  # (rule, reason) before markers, `declare` apart
    declares = {}               # index -> (name, reason) for the name rule
    decl_names = {}             # index -> name of a type or function declaration
    markers = []                # (index, class or None, why, own line)
    bare_controls = []          # (index, position in hits, name) of bare Kotlin raw-control calls
    in_block = in_triple = False
    for i, raw in enumerate(lines):
        if not in_triple and not in_block:
            head = raw.lstrip()
            if head.startswith("/*"):
                in_block = "*/" not in raw
                continue
            if head.startswith("//"):
                parsed = parse_marker(head)
                if parsed:
                    markers.append((i, parsed[0], parsed[1], False))
                continue
            if head.startswith("*"):
                continue
        elif in_block:
            in_block = "*/" not in raw
            continue
        line, in_triple, comment = strip_triple(raw, in_triple)
        parsed = parse_marker(comment)
        if parsed:
            markers.append((i, parsed[0], parsed[1], True))
        kept, code = split_line(line)
        codes[i] = code
        found = []
        for rule, regex in SWIFT if swift else KOTLIN:
            if rule == "declare" or (rule == "colour" and colour_excused):
                continue
            for match in regex.finditer(code):
                if rule == "raw-control" and not swift and DECLARED_BEFORE.search(code[:match.start()]):
                    continue
                if rule == "raw-control" and not swift and not code[:match.start()].endswith("."):
                    bare_controls.append((i, len(found), match.group(0).rstrip("({ ")))
                reason = match.group(0).strip()
                if rule == "raw-control" and "DropdownMenuItem" in reason:
                    reason = MENU_ROW + (" (import)" if reason.startswith("import") else "")
                found.append((rule, reason))
        if swift:
            found += [("colour", "system colour as a colour argument")] * swift_hue_args(code)
            if not colour_excused:
                found += [("colour", m.group(0) + ": use SenkoColor.ember") for m in SWIFT_ACCENT.finditer(code)]
            found += [("font", "system text style in .font(")] * swift_text_styles(code)
        else:
            found += [("font", m) for m in KT_SP.findall(code) if float(m[:-3].replace("_", "")) != 0]
            found += [("radius", m) for m in kt_radius_hits(code)]
        scaled = list(FONT_SCALE.finditer(code))
        found += [("font", "size scaled from " + m.group(0).rstrip("* ").strip()) for m in scaled]
        for rule, editors, others, regex, why in SHELL_CHROME:
            chrome = regex.search(code) if rel.startswith(editors) and not rel.startswith(others) else None
            if chrome:
                found.append((rule, f"{chrome.group(0)}: {why}"))
        if not rel.startswith(STYLE_FOLDERS):
            found += token_constructor_hits(code, colour_excused)
        if not swift:  # one finding per expression: `(x.fontSize * 0.8).sp` is already a FONT_SCALE finding
            found += [("font", "size scaled to sp: " + m.group(0)) for m in KT_SP_PRODUCT.finditer(code)
                      if not any(m.start() <= f.start() < m.end() for f in scaled)]
        if not colour_excused:
            found += [("colour", m.group(0).strip()) for m in HEX_STRING_CALL.finditer(kept)]
        for value in padding_hits(code, swift):
            found.append(("padding", f"{value} is not in the space scale"))
        hits[i] = found
        decl = (SWIFT_DECL if swift else KOTLIN_DECL).match(code)
        if decl:
            decl_names[i] = decl.group(1)
        if swift:
            declared = SWIFT_DECLARE.search(code)
            if declared:
                declares[i] = (decl.group(1) if decl else None, declared.group(0).strip())
        else:
            declared = KT_DECLARE.match(code)
            if declared and (declared.group(1) or annotated_composable(lines, i)):
                declares[i] = (declared.group(2), declared.group(2))

    def body(i):
        return range(i, body_end(lines, i) + 1)

    if bare_controls:
        imported = set(KT_MATERIAL_IMPORT.findall("\n".join(lines)))
        scopes = []  # (name, first line, last line) of each enclosing type body holding a nested control-named type
        for i, code in enumerate(codes):
            nested = KT_NESTED_CONTROL.match(code) if code else None
            if not nested or nested.group(1) in imported:
                continue
            indent = len(code) - len(code.lstrip())
            for j in range(i - 1, -1, -1):
                outer = codes[j]
                if outer is None or not outer.strip() or len(outer) - len(outer.lstrip()) >= indent:
                    continue
                if KT_TYPE_HEAD.match(outer) and body_end(lines, j) >= i:
                    scopes.append((nested.group(1), j, body_end(lines, j)))
                break
        drop = {(i, k) for i, k, name in bare_controls if any(n == name and a < i <= b for n, a, b in scopes)}
        for i in {i for i, _ in drop}:
            hits[i] = [h for k, h in enumerate(hits[i]) if (i, k) not in drop]

    # A value read across lines is excused by a marker on its own line or on the line where its call starts.
    reach = {}  # (line, position in hits) -> the call's first line
    for rule, across in (("icon-size", glyph_size_hits(codes, swift)), ("motion", motion_hits(codes, swift)),
                         ("circle-press", circle_press_hits(codes) if swift else [])):
        for line, call_line, reason in across:
            if call_line != line:
                reach[(line, len(hits[line]))] = call_line
            hits[line].append((rule, reason))

    def excusing(markers_by_line, j, k, rule, reason):
        """The class of the valid marker that excuses hit k on line j, or None."""
        for at in (j, reach.get((j, k))):
            cls = markers_by_line.get(at) if at is not None else None
            if cls and rule != "padding" and not reason.startswith(MENU_ROW):
                return cls
        return None

    def raw_in(i, own_markers=None):
        """Raw values in the body of the declaration on line i; with own_markers, those on lines a valid marker of a
        named class excuses are left out (padding is never excused)."""
        return [(j, rule) for j in body(i) for k, (rule, reason) in enumerate(hits[j])
                if rule in RAW_RULES and not (own_markers and excusing(own_markers, j, k, rule, reason))]

    def names_in(i):
        """Identifiers the declaration on line i uses: its body without its own name, generic parameters and
        parameter list (a parameter's type is not composition; an overload still sees a call to its namesake)."""
        text = "\n".join(codes[j] or "" for j in body(i))
        own = re.search(r"\b" + re.escape(decl_names[i]) + r"\b", text) if i in decl_names else None
        if own:
            k = own.end()
            for open_, close in (("<", ">"), ("(", ")")):
                while k < len(text) and text[k].isspace():
                    k += 1
                if k < len(text) and text[k] == open_:
                    depth = 0
                    while k < len(text):
                        depth += {open_: 1, close: -1}.get(text[k], 0)
                        k += 1
                        if not depth:
                            break
            text = text[k:]
        return set(IDENT.findall(text))

    # Where each marker points: its own line, or the line below a comment-only marker past annotation-only lines.
    def target(index, own):
        if own:
            return index
        j = index + 1
        while j < count and codes[j] is not None and is_annotation(lines[j]):
            j += 1
        return j if j < count and codes[j] is not None else None

    bad, excused, compositions = [], {}, {}
    for index, cls, why, own in markers:
        if cls is None:
            bad.append((index, why))
            continue
        aim = target(index, own)
        if cls == COMPOSITION:
            if aim is None or aim not in decl_names:
                bad.append((index, "a Style composition marker belongs directly above a declaration"))
                continue
            compositions[index] = aim
            continue
        if aim is not None:
            excused.setdefault(aim, cls)
    # A Style composition: some Senko component in the body (or, one level, a same-file declaration that is itself a
    # valid composition) and no raw value in it that its own marker of a named class does not excuse.
    marked = dict(excused)  # only the other classes' markers so far
    direct, pending = {}, {}
    for index, aim in compositions.items():
        raw = raw_in(aim, marked)
        if raw:
            j, rule = raw[0]
            bad.append((index, f"Style composition body has a raw value ({rule} on line {j + 1})"))
        elif names_in(aim) & components:
            direct[index] = aim
        else:
            pending[index] = aim
    lent = {(aim, decl_names[aim]) for aim in direct.values()}
    for index, aim in pending.items():
        if names_in(aim) & {name for other, name in lent if other != aim}:
            direct[index] = aim
        else:
            bad.append((index, "Style composition body uses no Senko Style component"))
    for aim in direct.values():
        excused.setdefault(aim, COMPOSITION)

    for i, (name, reason) in declares.items():
        if name and allowlisted(rel, name):
            if not raw_in(i):
                continue
            reason += " (on the name allowlist, but its body has raw values)"
        hits[i].append(("declare", reason))

    findings, exceptions = [], []
    for i in range(count):
        for k, (rule, reason) in enumerate(hits[i]):
            cls = excusing(excused, i, k, rule, reason)
            if cls:
                exceptions.append((rule, cls))
            else:
                if reason.startswith(MENU_ROW):
                    reason += MENU_ROW_NOTE
                findings.append((i + 1, rule, reason))
    findings += [(i + 1, "bad-marker", why) for i, why in bad]
    return sorted(findings), exceptions


def load_globs(root: Path, name: str) -> list:
    path = root / name
    patterns = []
    if path.is_file():
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.split("#", 1)[0].strip()
            if line:
                regex = re.escape(line).replace(r"\*\*", "\0").replace(r"\*", "[^/]*").replace("\0", ".*")
                patterns.append(re.compile(regex + r"\Z"))
    return patterns


def is_test_source(rel: str) -> bool:
    """iOS test targets: a folder right under src/ios whose name ends in `Tests` (SenkoTests, SenkoUITests, ...)."""
    parts = rel.split("/")
    return len(parts) > 3 and parts[2].endswith("Tests")


def source_files(root: Path):
    """(path, rel, swift, checked, style) for every .swift under src/ios and .kt under the Android main source set;
    checked is False for test targets, style files and surfaces not in 1.0; style says it is a style file."""
    style = load_globs(root, STYLE_FILES)
    for top in ("src/ios", "src/android"):
        for dirpath, dirnames, filenames in os.walk(root / top):
            dirnames[:] = sorted(d for d in dirnames if d not in SKIP_DIRS)
            for name in sorted(filenames):
                rel = (Path(dirpath) / name).relative_to(root).as_posix()
                is_style = any(p.match(rel) for p in style)
                skip = rel.startswith(OUT_OF_SCOPE) or is_style
                if rel.startswith("src/ios/") and rel.endswith(".swift"):
                    yield Path(dirpath) / name, rel, True, not (skip or is_test_source(rel)), is_style
                elif rel.startswith(ANDROID_MAIN) and rel.endswith(".kt"):
                    yield Path(dirpath) / name, rel, False, not skip, is_style


def component_names(files) -> frozenset:
    """Names starting with Senko/senko declared in the style files other than tokens and theme: the Style components
    (and their styles, kinds and modifiers) a Style composition must use."""
    names = set()
    for path, rel, swift, _checked, is_style in files:
        if is_style and not any(part in rel for part in TOKEN_FILES):
            text = path.read_text(encoding="utf-8", errors="replace")
            names.update(n for n in (SWIFT_NAMES if swift else KOTLIN_NAMES).findall(text) if n.lower().startswith("senko"))
    return frozenset(names)


def check(root: Path, by_class: dict = None):
    """(findings, exceptions, per_file, found): findings are (path, line, rule, reason); exceptions maps rule to
    count; per_file maps path to its number of excused findings; found is how many source files the scan saw (checked
    or exempt), so a moved tree is noticed. by_class, when given, receives the excused findings per exception class."""
    excused = load_globs(root, EXCUSED)
    files = list(source_files(root))
    components = component_names(files)
    findings, exceptions, per_file = [], {}, {}
    for path, rel, swift, checked, _style in files:
        if not checked:
            continue
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        found, excepted = check_lines(rel, lines, swift, any(p.match(rel) for p in excused), components)
        findings += [(rel, number, rule, reason) for number, rule, reason in found]
        for rule, cls in excepted:
            exceptions[rule] = exceptions.get(rule, 0) + 1
            if by_class is not None:
                by_class[cls] = by_class.get(cls, 0) + 1
        if excepted:
            per_file[rel] = len(excepted)
    return sorted(findings), exceptions, per_file, len(files)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--root", type=Path, default=REPO, help="checkout to check (default: this repo)")
    parser.add_argument("--summary", action="store_true", help="print counts per rule and platform")
    parser.add_argument("--report-padding", action="store_true", help="also print padding findings (never fail)")
    args = parser.parse_args()
    by_class = {}
    findings, exceptions, _per_file, scanned = check(args.root, by_class)
    if not scanned:
        print(f"no source files found under {args.root}/src/ios or {args.root}/{ANDROID_MAIN}", file=sys.stderr)
        return 2
    failing = [f for f in findings if f[2] != "padding"]
    for rel, line, rule, reason in failing:
        print(f"{rel}:{line}: {rule}: {reason}")
    if args.report_padding:
        for rel, line, rule, reason in findings:
            if rule == "padding":
                print(f"{rel}:{line}: {rule}: {reason}")
    if args.summary:
        print("summary:")
        for rule in RULES + ("padding",):
            ios = sum(1 for f in findings if f[2] == rule and f[0].startswith("src/ios/"))
            android = sum(1 for f in findings if f[2] == rule and f[0].startswith("src/android/"))
            print(f"  {rule}: ios {ios}, android {android}")
        print("  exceptions: " + (", ".join(f"{r} {n}" for r, n in sorted(exceptions.items())) or "none"))
    print("exceptions by class: " + (", ".join(f"{c} {by_class[c]}" for c in EXCEPTION_CLASSES if c in by_class) or "none"))
    return 1 if failing else 0


if __name__ == "__main__":
    sys.exit(main())
