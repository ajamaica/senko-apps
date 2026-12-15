# Camera validation

The camera tests can run independently of the main app's iSH framework.

On macOS 15 or later, run the core tests with:

```sh
bash scripts/tests/test_camera_core.sh
```

For the two UI tests, install `xcodegen`, boot a dedicated iPhone simulator, and run:

```sh
bash scripts/tests/test_camera_ui.sh SIMULATOR_UDID
```

The script imports the generated `flyer.jpg` fixture into that simulator's photo
library. Use a dedicated simulator so the fixture is the newest photo. It builds
the production camera screen, capture engine, image processor, and measurement
model in an isolated app, with the production Manrope fonts and Senko mark. The
app shell, palette, shared button style, and attachment type are test stand-ins
that follow the app's values; this does not validate the main app's chat navigation or AI responses.

The UI tests cover library selection, on-device text recognition, translation
language selection, four-point reference measurement, draft creation, and the
existence of the attachment file. The core tests cover geometry, invalid input,
orientation normalization, image-size limits, GPS metadata removal, OCR, live
text quads and reading order, translation cache keys, AR ruler polylines and
snapping, unit formatting, and the live-translation and AR draft wording.

Validated on an iPhone 18 Pro simulator running iOS 27.0. The simulator has no
camera, so it exercises the photo-library path and the fallbacks. These need
physical-device checks:

- Ask: full-screen preview, pinch and lens zoom chips, tap to focus, flash,
  live subject label, and QR links.
- Read and Translate: live text tracking (VisionKit `DataScannerViewController`),
  tap-to-select actions, and in-place translation with the Translation
  framework, including the first-use language download sheet.
- Measure: ARKit world tracking, coaching overlay, reticle, polylines, LiDAR
  meshing where available, and the annotated snapshot.
- Rotation and interruptions for every mode.
