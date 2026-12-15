# Store screenshot capture

Tools for the native captures behind [docs/design/store-screenshots](../../../docs/design/store-screenshots/README.md).
Temporary output goes to `build/store-iphone/`. Nothing here ships in the app.

The Debug-only seams the tours rely on are kept out of the app source. Before capturing:

1. `git apply scripts/design/store_capture/debug-hooks.patch`
2. Copy `StoreTourUITests.swift.txt` to `src/ios/SenkoUITests/StoreTourUITests.swift`.
3. Run `lang_fixtures.py` (`uv run --with openpyxl --with python-docx`), then build for testing, or `assembleDebug`.

- `run_tour.py <udid> <iphone|ipad|duo-closed|duo-open> <lang...>` seeds and captures iOS scenes. iPhone and iPad need
  the iOS 27.0 runtime, because 27.1 here only runs Duo. Duo open needs the simulator unfolded in DeviceHub first.
- `run_android.py <serial> <phone|tablet7|tablet10> <lang...>` does the same on one emulator. Disable the launcher while
  capturing tablets (`pm disable-user`) or its taskbar appears, then re-enable it.

Render every family you changed in one command: `render_identity_campaign.py --platform iphone ipad`.
Captures are gitignored and the manifest records their hashes. Simulators grow quickly: keep 10 GB free, and
`data/Library/Application Support/PRBPosterExtensionDataStore` can be removed from a shut-down simulator.
