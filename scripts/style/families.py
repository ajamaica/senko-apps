"""The UI families the Senko Style 1.0 inventory counts, and the source patterns that find each one.

PATTERNS[family][platform] is a list of (kind, pattern_name, regex):
  declares  the line declares a custom control or style of the family (a `ButtonStyle`, a `*Slider` view, a `*Card`
            view); a regex with a `name` group gives the symbol, else the enclosing top-level declaration is used.
  uses      the line calls or applies a control or helper of the family (platform controls, theme tokens).
  literal   the line writes a value the style should take from a token (a colour, a font size, a radius).
A hit is one occurrence of a pattern (so two `Color(0x...)` on a line are two hits); each carries its 1-based column.
A pattern that matches a declaration line suppresses the `uses` of its own family on that line. The regexes are plain greps, deliberately simple: the counts feed the
inventory and the clean-up's surface reports, and a reader should be able to reproduce them with grep.
"""

FAMILIES = [
    "colours", "typography", "spacing-radii-borders", "icons", "buttons", "bars", "side-rail", "mode-controls",
    "menus", "sliders-dials", "selects-toggles", "text-fields", "sheets-dialogs", "lists-rows", "cards",
    "empty-loading-error", "toasts-banners", "motion-haptics",
]

# Targets that Senko Style 1.0 leaves out (spec: "Watch, widgets, extensions and website are out of 1.0"). Hits under
# these prefixes are listed in sweep.json tagged "not-in-1.0" and excluded from the totals.
#   iOS: the Watch app and its UI tests; the widget / Live Activity extension (AgentWidget); the share extension and
#        the share action extensions (ShareExtension, ShareActions).
#   Android: the home-screen widget providers (com.usesenko.app.widget).
# The App Clip (SenkoClip) is a small app surface rather than one of the named targets, so it stays in scope.
NOT_IN_1_0 = (
    "src/ios/SenkoWatch/",
    "src/ios/SenkoWatchUITests/",
    "src/ios/AgentWidget/",
    "src/ios/ShareExtension/",
    "src/ios/ShareActions/",
    "src/android/app/src/main/java/com/usesenko/app/widget/",
)

_SWIFT_CHROMATIC = r"red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown"
_SWIFT_SEMANTIC = r"primary|secondary|gray|white|black"
_SWIFT_MODIFIERS = r"foregroundStyle|foregroundColor|background|tint|fill|stroke|accentColor"
_TEXT_STYLES = r"largeTitle|title|title2|title3|headline|subheadline|body|callout|footnote|caption|caption2"

# Called as a function, not as a member (`.Button(`) or as part of a longer name (`OutlinedButton(`).
# A declaration (`fun Slider(`, `func errorBanner(`) is not a call.
def _call(names: str) -> str:
    return r"(?<![\w.])(?<!fun )(?<!func )(?:" + names + r")\s*[({]"


# Names are matched on camel-case words: `Dial` is the word in `ColorDial` but not in `Dialog`, `Bar` not in `Barcode`.
def _word(words: str) -> str:
    return r"(?:" + words + r")(?![a-z])"


def _swift_view(words: str) -> str:
    return (r"\b(?:struct|class)\s+(?P<name>\w*?" + _word(words) + r"\w*)\s*(?:<[^>]*>)?\s*:\s*(?:[\w.]+\s*,\s*)*View\b")


# Composables only: the name starts upper-case and sweep.py requires `@Composable` on this line or just above
# (patterns named `*-composable`); an optional extension receiver (`ColumnScope.FooCard`) is skipped.
def _kt_fun(words: str) -> str:
    return (r"\bfun\s+(?:<[^>]*>\s*)?(?:[\w<>?, ]+\.)?(?P<name>(?=[A-Z])\w*?" + _word(words) + r"\w*)\s*\(")


# Patterns that must see the next lines too (a call whose argument is on the next line), by name.
WINDOW_LINES = {"icon-call": 2}


PATTERNS = {
    "colours": {
        "ios": [
            ("literal", "color-literal-init", r"Color\((?:red:|hex|\.sRGB|white:)|UIColor\((?:red:|white:|hue:|displayP3Red:)"),
            ("literal", "color-hex-int", r"Color\(0x"),
            ("literal", "system-chromatic-colour",
             r"\.(?:" + _SWIFT_MODIFIERS + r")\(\s*\.(?:" + _SWIFT_CHROMATIC + r")\b|\bColor\.(?:" + _SWIFT_CHROMATIC + r")\b"),
            ("uses", "semantic-system-colour",
             r"\.(?:" + _SWIFT_MODIFIERS + r")\(\s*\.(?:" + _SWIFT_SEMANTIC + r")\b|\bColor\.(?:" + _SWIFT_SEMANTIC + r")\b"),
            ("uses", "named-colour", r"\bColor\(\""),
        ],
        "android": [
            ("literal", "color-hex-int", r"Color\(\s*0x[0-9A-Fa-f_]+"),
            ("literal", "color-components", r"\bColor\(\s*(?:red|green|blue|alpha)\s*="),
            ("literal", "system-chromatic-colour", r"(?<![\w.])Color\.(?:Red|Green|Blue|Yellow|Cyan|Magenta)\b"),
            ("uses", "named-constant-colour", r"(?<![\w.])Color\.(?:Gray|LightGray|DarkGray|White|Black|Transparent|Unspecified)\b"),
            ("literal", "color-parse", r"\bColor\.parseColor\(|\bColor\(\s*(?!0x)[0-9]"),
            ("uses", "material-colour-scheme", r"\bMaterialTheme\.colorScheme\."),
        ],
    },
    "typography": {
        "ios": [
            ("literal", "system-size", r"\.system\(size:"),
            ("literal", "senko-font-numeric", r"\bSenkoDesign\.font\(\s*[0-9]"),
            ("literal", "system-text-style", r"\.font\(\s*\.(?:" + _TEXT_STYLES + r")\b"),
            ("uses", "senko-font", r"\bSenkoDesign\.font\("),
        ],
        "android": [
            ("literal", "sp-literal", r"\b[0-9]+(?:\.[0-9]+)?\.sp\b"),
            ("uses", "material-typography", r"\bMaterialTheme\.typography\."),
        ],
    },
    "spacing-radii-borders": {
        "ios": [
            ("literal", "corner-radius", r"cornerRadius:\s*[0-9]|\.cornerRadius\(\s*[0-9]"),
            ("literal", "border-width", r"\blineWidth:\s*[0-9]"),
            ("literal", "padding", r"\.padding\(\s*(?:\.\w+(?:\s*,\s*|\s*\)))?[0-9]"),
            ("literal", "stack-spacing", r"\b(?:Lazy)?[HV]Stack\((?:[^)]*,\s*)?spacing:\s*[0-9]"),
        ],
        "android": [
            ("literal", "corner-radius", r"\bRoundedCornerShape\((?:[^()]|\([^()]*\))*?\b[0-9]|\bCornerSize\(\s*[0-9]"),
            ("literal", "border-width", r"\.border\(\s*[0-9]|\bBorderStroke\(\s*[0-9]"),
            ("literal", "padding", r"\.padding\([^)]*\b[0-9]+(?:\.[0-9]+)?\.dp|\bPaddingValues\([^)]*\b[0-9]+(?:\.[0-9]+)?\.dp"),
            ("literal", "spacing", r"\bArrangement\.spacedBy\(\s*[0-9]"),
            ("uses", "shape", r"\bCircleShape\b|\bMaterialTheme\.shapes\."),
        ],
    },
    "icons": {
        "ios": [
            ("uses", "sf-symbol", r"\bImage\(systemName:|\bLabel\([^)]*systemImage:"),
            ("uses", "asset-image", r"\bImage\(\""),
        ],
        "android": [
            ("uses", "material-icon", r"\bIcons\.[A-Za-z]+\.[A-Z]"),
            ("uses", "icon-call", r"(?<![\w.])(?<!fun )Icon\s*\((?!\s*(?:(?:imageVector|painter)\s*=\s*)?(?:Icons\.|painterResource\())"),
            ("uses", "painter-resource", r"\bpainterResource\("),
        ],
    },
    "buttons": {
        "ios": [
            ("declares", "ButtonStyle", r"\b(?:struct|class|enum)\s+(?P<name>\w+)\s*(?:<[^>]*>)?\s*:\s*(?:[\w.]+\s*,\s*)*(?:Primitive)?ButtonStyle\b"),
            ("uses", "Button", _call("Button")),
            ("uses", "buttonStyle", r"\.buttonStyle\("),
        ],
        "android": [
            ("uses", "Button", _call("Button")),
            ("uses", "OutlinedButton", _call("OutlinedButton")),
            ("uses", "TextButton", _call("TextButton")),
            ("uses", "FilledTonalButton", _call("FilledTonalButton")),
            ("uses", "ElevatedButton", _call("ElevatedButton")),
            ("uses", "IconButton", _call("IconButton")),
            ("uses", "FilledIconButton", _call("FilledIconButton|FilledTonalIconButton|OutlinedIconButton")),
            ("uses", "FloatingActionButton", _call("FloatingActionButton|ExtendedFloatingActionButton|SmallFloatingActionButton")),
        ],
    },
    "bars": {
        "ios": [
            ("declares", "bar-view", _swift_view("Bar|Toolbar|Header|TitleRow")),
            ("uses", "toolbar", r"\.toolbar\s*[({]|\bToolbarItem(?:Group)?\("),
            ("uses", "navigation", r"\.navigationTitle\(|\bNavigationStack\b|\bNavigationSplitView\b|\.navigationBar"),
            ("uses", "tab-bar", r"\bTabView\b|\.tabItem\b"),
            ("uses", "safe-area-inset", r"\.safeAreaInset\("),
        ],
        "android": [
            ("declares", "bar-composable", _kt_fun("Bar|Toolbar|Header|TitleRow")),
            ("uses", "TopAppBar", _call("TopAppBar|CenterAlignedTopAppBar|MediumTopAppBar|LargeTopAppBar")),
            ("uses", "BottomAppBar", _call("BottomAppBar|NavigationBar|NavigationBarItem|TabRow|ScrollableTabRow|Tab")),
            ("uses", "Scaffold", _call("Scaffold")),
        ],
    },
    "side-rail": {
        "ios": [
            ("declares", "side-rail-view", _swift_view("SideRail|Rail")),
            ("uses", "sideRailActions", r"\bsideRailActions\b|\bSideRail\w*\b"),
        ],
        "android": [
            ("declares", "side-rail-composable", _kt_fun("SideRail|Rail")),
            ("uses", "NavigationRail", _call("NavigationRail|NavigationRailItem|PermanentNavigationDrawer")),
        ],
    },
    "mode-controls": {
        "ios": [
            ("uses", "segmented-picker", r"\.pickerStyle\(\s*\.segmented\s*\)"),
            ("declares", "segmented-view", _swift_view("Segmented|ModeSwitch|ModePicker|ModeBar")),
        ],
        "android": [
            ("uses", "SegmentedButton", _call("SegmentedButton|SingleChoiceSegmentedButtonRow|MultiChoiceSegmentedButtonRow")),
            ("uses", "FilterChip", _call("FilterChip|ElevatedFilterChip|InputChip|AssistChip|SuggestionChip")),
            ("declares", "segmented-composable", _kt_fun("Segmented|ModeSwitch|ModePicker|ModeBar")),
        ],
    },
    "menus": {
        "ios": [
            ("uses", "Menu", _call("Menu")),
            ("uses", "contextMenu", r"\.contextMenu\b|\.menuStyle\(|\.menuIndicator\("),
            ("uses", "confirmationDialog", r"\.confirmationDialog\("),
            ("declares", "menu-view", _swift_view("Menu")),
        ],
        "android": [
            ("uses", "DropdownMenu", _call("DropdownMenu|ExposedDropdownMenu")),
            ("uses", "DropdownMenuItem", _call("DropdownMenuItem")),
            ("declares", "menu-composable", _kt_fun("Menu")),
        ],
    },
    "sliders-dials": {
        "ios": [
            ("declares", "slider-view", _swift_view("Slider|Dial|Knob|Scrubber|Stepper")),
            ("uses", "Slider", _call("Slider")),
            ("uses", "Stepper", _call("Stepper")),
        ],
        "android": [
            ("declares", "slider-composable", _kt_fun("Slider|Dial|Knob|Scrubber|Stepper")),
            ("uses", "Slider", _call("Slider|RangeSlider")),
        ],
    },
    "selects-toggles": {
        "ios": [
            ("uses", "Picker", _call("Picker|DatePicker|ColorPicker")),
            ("uses", "Toggle", _call("Toggle")),
            ("uses", "pickerStyle", r"\.pickerStyle\("),
        ],
        "android": [
            ("uses", "Switch", _call("Switch|Checkbox|RadioButton|TriStateCheckbox")),
            ("uses", "ExposedDropdownMenuBox", _call("ExposedDropdownMenuBox")),
            ("uses", "DatePicker", _call("DatePicker|TimePicker|DatePickerDialog|TimePickerDialog")),
        ],
    },
    "text-fields": {
        "ios": [
            ("uses", "TextField", _call("TextField|SecureField|TextEditor")),
            ("declares", "text-field-view", _swift_view("TextField|InputField|SearchField")),
        ],
        "android": [
            ("uses", "TextField", _call("TextField|OutlinedTextField|BasicTextField|SearchBar|DockedSearchBar")),
            ("declares", "text-field-composable", _kt_fun("TextField|InputField|SearchField")),
        ],
    },
    "sheets-dialogs": {
        "ios": [
            ("uses", "sheet", r"\.(?:sheet|fullScreenCover|popover|presentationDetents|presentationDragIndicator)\("),
            ("uses", "alert", r"\.alert\("),
            ("declares", "sheet-view", _swift_view("Sheet|Dialog|Popup|Popover")),
        ],
        "android": [
            ("uses", "ModalBottomSheet", _call("ModalBottomSheet|BottomSheetScaffold|ModalBottomSheetLayout")),
            ("uses", "AlertDialog", _call("AlertDialog|BasicAlertDialog|Dialog|Popup|DropdownPopup")),
            ("declares", "sheet-composable", _kt_fun("Sheet|Dialog|Popup")),
        ],
    },
    "lists-rows": {
        "ios": [
            ("uses", "List", _call("List|Form|LazyVStack|LazyHStack|LazyVGrid|LazyHGrid")),
            ("declares", "row-view", _swift_view("Row|Cell|ListItem")),
        ],
        "android": [
            ("uses", "LazyColumn", _call("LazyColumn|LazyRow|LazyVerticalGrid|LazyHorizontalGrid|LazyVerticalStaggeredGrid")),
            ("uses", "ListItem", _call("ListItem")),
            ("declares", "row-composable", _kt_fun("Row|Cell|ListItem")),
        ],
    },
    "cards": {
        "ios": [
            ("declares", "card-view", _swift_view("Card|Tile|Panel|Chip|Pill|Badge")),
            ("uses", "glass", r"\.glassEffect\(|\bGlassEffectContainer\b|\.buttonStyle\(\s*\.glass"),
            ("uses", "material", r"\.(?:ultraThin|thin|regular|thick|ultraThick|bar)Material\b|\bMaterial\.\w+"),
        ],
        "android": [
            ("declares", "card-composable", _kt_fun("Card|Tile|Panel|Chip|Pill|Badge")),
            ("uses", "Card", _call("Card|ElevatedCard|OutlinedCard")),
            ("uses", "Surface", _call("Surface")),
        ],
    },
    "empty-loading-error": {
        "ios": [
            ("uses", "ProgressView", _call("ProgressView|ContentUnavailableView")),
            ("declares", "state-view", _swift_view("Empty|Loading|Error|Placeholder|Skeleton|Shimmer")),
        ],
        "android": [
            ("uses", "ProgressIndicator", _call("CircularProgressIndicator|LinearProgressIndicator|CircularWavyProgressIndicator|LinearWavyProgressIndicator")),
            ("declares", "state-composable", _kt_fun("Empty|Loading|Error|Placeholder|Skeleton|Shimmer")),
        ],
    },
    "toasts-banners": {
        "ios": [
            ("declares", "banner-view", _swift_view("Toast|Banner|Snackbar|Notice")),
            ("uses", "toast", _call(r"\w*Toast\w*|\w*Banner\w*|\w*Snackbar\w*")),
        ],
        "android": [
            ("declares", "banner-composable", _kt_fun("Toast|Banner|Snackbar|Notice")),
            ("uses", "Snackbar", _call("Snackbar|SnackbarHost")),
            ("uses", "Toast", r"\bToast\.makeText\("),
        ],
    },
    "motion-haptics": {
        "ios": [
            ("uses", "animation", r"\bwithAnimation\(|\.animation\(|\.transition\(|\.matchedGeometryEffect\(|\.contentTransition\(|\.symbolEffect\(|\bSenkoMotion\b"),
            ("uses", "spring", r"\.(?:spring|easeInOut|easeIn|easeOut|linear|interactiveSpring|smooth|snappy|bouncy)\("),
            ("uses", "haptic", r"\bUI(?:Impact|Notification|Selection)FeedbackGenerator\b|\.sensoryFeedback\(|\bSenkoHaptics\b"),
        ],
        "android": [
            ("uses", "animation", r"\banimate\w+AsState\(|\bAnimatedVisibility\(|\bAnimatedContent\(|\bCrossfade\(|\.animateContentSize\(|\bupdateTransition\(|\brememberInfiniteTransition\(|\bSenkoMotion\b"),
            ("uses", "spec", r"(?<![\w.])(?:tween|spring|keyframes|snap)\("),
            ("uses", "haptic", r"\bHapticFeedback\w*|\bperformHapticFeedback\(|\bSenkoHaptics\b|\bVibrator\w*\b"),
        ],
    },
}

assert list(PATTERNS) == FAMILIES
