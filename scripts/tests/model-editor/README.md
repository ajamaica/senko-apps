# Model details editor

Scope: the model-details form reached from provider settings on iOS and Android.
Provider authentication, adding models, routing and other screens are outside it.

## Behavior and design

Native value types describe the catalog, sparse overrides and editable draft.
Swift and Kotlin initialize the draft, compute advisory warnings and return an
edit patch. SwiftUI and Compose own bindings, keyboards, confirmations,
persistence and dismissal. These small form rules stay native: a Rust/JSON/JNI
bridge would cost more complexity than the duplication it removes. Foundation
and Kotlin retain their existing whitespace and integer parsing semantics.

- Identity, name, context, token limit, thinking, visibility and six additional
  input/output modality controls remain editable as previously exposed. Built-in
  IDs remain immutable. Editing a custom ID preserves its entry identity.
- iOS displays effective context, preserves nonblank name spacing, trims custom
  IDs, accepts any parsed Int and uses a single modality override including text.
  Android starts context at its override, trims names, preserves custom IDs
  verbatim, accepts positive Int values and stores separate modality lists.
- Differences from base catalog values become overrides. Token limits always
  remain explicit when entered. Android context remains explicit even when equal
  to the base value; iOS equal context inherits. Invalid numbers clear overrides.
- Limit warnings do not prevent Save. iOS warns only for built-in models;
  Android also warns for custom models with a catalog limit.
- iOS built-in thinking remains Supported, Not Supported, or Unknown with a
  confirmation to force-enable Unknown. Custom iOS models and Android use toggles.
- Cancel makes no changes. Quick Test uses the saved entry, not an unsaved draft.
- Reset intentionally clears all overrides. iOS confirms, persists immediately,
  retains saved visibility and stays in the sheet with reset capability fields;
  draft visibility/ID edits survive. Android unhides and leaves the screen.

Two related data-loss fixes are intentional: Save preserves the thinking ceiling
(not edited here), and iOS preserves all catalog metadata when renaming a model.
Previously constructing fresh override/model objects dropped these fields.

The new SwiftUI composition uses one draft and reusable native field/modality
sections. Policy is independent of UI rendering and serialized model storage;
adapters apply a patch to the existing entry instead of rebuilding unrelated data.

## Provenance and validation

The implementer inspected old behavior; this is not a clean-room claim. Design
references: [SwiftUI Binding](https://developer.apple.com/documentation/swiftui/binding)
and [Compose state](https://developer.android.com/develop/ui/compose/state).
Blame/similarity are supporting evidence only. GPL-3.0-only remains in place.
No dependency, Rust, JNI, Cargo, Swift Package Manager or Gradle manifest changes are required.

Validation on 2026-10-21:

- 94 explicit contract cases pass in Swift and Kotlin on the host, iOS 27.0
  simulator (Xcode 27.1), and Android API 35 ART. Cases include every combination
  of the six modality controls, native integer limits/Unicode digits/whitespace,
  name and ID behavior, advisory limits, existing overrides and reset semantics.
- The production iOS model types and adapter pass identity, full reasoning
  metadata, ceiling, timestamps, unrepresented modality bits and reset/resave
  checks on the host and iOS simulator. Unrelated catalog enrichment is stubbed.
- Three Android adapter tests pass against actual app model types. Gradle also
  compiles the entire Android app, including the Compose owner.
- A disposable SwiftUI app compiles the actual model-detail owner, controls,
  policy, adapter and model declarations. Only persistence, localization,
  appearance styling and Quick Test are fixture owners. Agent-device checks
  verified field focus/values, Save/reopen, Cancel, thinking confirmation,
  provider-limit warnings, and Reset followed by Save. The checks caught and
  corrected merged text-field hit targets and an alert attached off-screen.
- Xcode project syntax and whitespace checks pass. This is component validation;
  it does not claim a full iOS application or release-package build.

Reproduce with `sh scripts/tests/test_model_editor.sh` (set JAVA_HOME), then
`python3 scripts/tests/model-editor/mobile.py ios SIMULATOR_ID` or
`python3 scripts/tests/model-editor/mobile.py android SERIAL`. Set
SENKO_MODEL_EDITOR_OUTPUT to use an external artifact directory. The host Kotlin
harness uses the pinned jars already resolved by the Android build. Run Android
adapter tests with `:app:testDebugUnitTest --tests
com.usesenko.app.provider.ModelEditorAdapterTest`.

For UI checks, run `ios_ui.py`, install the resulting ModelEditorChecks.app on a
throwaway simulator, and run `ui_check.py SIMULATOR_NAME` with agent-device
0.14 or newer. All data is synthetic; the fixture has no account or network.

Dependency review: all 34 tracked Cargo/SPM/Gradle/dependency-license manifests
are unchanged. Imports use existing Foundation, SwiftUI, Compose and app types;
no native payload is added. Existing release-wide licensing obligations remain.

Attribution against parent `7a10af47`: plain `git blame -c` for tracked source
under `src`, excluding dedicated test directories, test-named files and fixtures,
moves from 243,681 / 606,308 (40.1910%) to 243,262 / 606,330 (40.1204%). Inline
tests remain included. This is 419 fewer inherited-attributed lines; total source
grows by 22 lines. Authors counted: Open Minis, ethan, Ethan and Ethan Wang.
Within changed production files, `git blame -c -w -M -C` moves from 1,811 to
1,392 inherited-attributed lines, also a reduction of 419. Some native UI text
and API patterns still match inherited lines; neither metric proves provenance.
An exact trimmed nontrivial-line comparison of the old iOS sheet against its new
owner and ModelEditor Swift files finds 25 matching lines (longest run 7), out of
301 old and 303 new lines (`SequenceMatcher`, autojunk disabled).

Remaining work is separate from this completed editor component: Rust agent/
provider/runtime logic remains; iOS provider credential/settings screens, other
Views and provider implementations remain; Android session/file/UI screens and
provider implementations remain. ContentView.swift and the browser component
remain excluded from edits and continue to count toward the goal's denominator
and inherited-code total. These exclusions prevent a literal zero outcome.
