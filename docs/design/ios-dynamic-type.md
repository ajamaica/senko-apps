# iOS system text size

Senko uses the system Dynamic Type category, including accessibility1 through
accessibility5. Default local font preferences follow the system; resetting local
preferences does not reset the user's system setting.

The three saved preferences remain independent:

- App text shifts the inherited category by the saved number of steps, clamped
  only to the full native range (xSmall through accessibility5). At the native
  default `.large`, the existing six app choices retain their category mapping.
- Chat Input and Message Text apply their existing multipliers **after** native
  body metrics scaling. They do not inherit the App text adjustment. Explicit
  UIKit point sizes are already resolved, so automatic UIKit font adjustment
  must not be applied to them a second time.

`appFontScale()` retains the unadjusted environment category so applying it in a
root, nested sheet, split column, or independent collection-cell hosting hierarchy
cannot compound the preference. Windows no longer override system content-size
traits. System notifications update FontSettings; foreground activation reconciles
changes made while the app was inactive. The existing message typography event
clears completed attributed strings and collection height estimates. Observing
representables update the composer and standalone markdown, including unchanged
content. Pre-rendered strings carry their resolved font size, and measurements
are keyed by font size even when SwiftUI measures before updating the view.
Markdown font changes also clear code/table/math attachment themes and
sizes; media caches remain reusable.

The scoped layout changes let the composer placeholder wrap and reserve at least
two large lines before scrolling, size the Home history handle with its label,
retain the existing stacked Home tool layout, and wrap settings row labels. Font
adjustment controls have 48-point targets and an adjustable accessibility value.
At accessibility sizes the chat model picker uses a toolbar icon with the model
name as its accessibility value, avoiding a two-line title in the fixed native
navigation bar. The full model name remains available in the picker.

## Parent Xcode gates

Run on an iPhone simulator from the full Xcode environment (no sandboxed build
result was used to validate this change):

```sh
xcodebuild -project src/ios/Senko.xcodeproj -scheme Senko \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' \
  -only-testing:SenkoTests/FontSettingsTests test

xcodebuild -project src/ios/Senko.xcodeproj -scheme Senko \
  -destination 'platform=iOS Simulator,id=<SIMULATOR_UDID>' \
  -only-testing:SenkoUITests/SenkoHomeUITests/testSystemAccessibility5ReflowsHomeAndKeepsAppearanceSettingsReachable \
  -only-testing:SenkoUITests/SenkoHomeUITests/testIntroductionSupportsLargeText test
```

Also run the existing AttachmentHostingTests, OfficeLocalizedLayoutTests and
ChatComposerBaselineUITests, then the normal app build/test gates. The new unit
suite exercises real UIFontMetrics, hosted SwiftUI environments/sheets, UIKit
composer/markdown views, message cache invalidation, and attachment rendering;
there are no source-reading assertions. New tests are discovered by the existing
filesystem-synchronized test groups.

On a small iPhone, check Default and maximum Accessibility Larger Text with all
local settings at Default, then adjust each local preference independently.
While a conversation is open, change system text size and return: check typed and
empty drafts, placeholder wrapping, keyboard/send/stop controls, completed and
streaming replies, code blocks, tables, and older cells scrolled back into view.
Check Home history open/close, tool stacking, Settings/Appearance and presented
sheets. Repeat on an iPad split view. Confirm that text, selection, scrollability,
and task state survive size changes; no restart should be needed.

## Validation in the worker

Swift syntax parsing and `git diff --check` passed. FontSettings.swift was
independently type-checked with the installed simulator SDK and Swift 5 language
mode. These checks do not establish whole-app compilation or runtime test success.
The full XCTest/UI suites and visual/device checks above remain for the parent.
HEAD and the local origin/main ref both resolve to
`624332c2817a0c579546e0eead6b5b43038907a7`; a read-only remote freshness check failed
because this sandbox could not resolve github.com.
