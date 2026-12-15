# Slides shape glyphs

Generates the Shapes gallery glyphs from the pinned engine's own preset geometry: `src/shared/decks/ui/shape-glyphs.json`, `src/ios/Decks/UI/Office/SlideShapeGlyphs.swift` and `src/android/app/src/main/java/com/usesenko/app/decks/office/SlideShapeGlyphs.kt`.

When the engine pin moves (the deckcraft `rev` in `src/shared/core/decks/engine/Cargo.toml`), set the same `rev` in this crate's `Cargo.toml` and run, from the repo root:

    CARGO_TARGET_DIR=$TMPDIR/slides-glyphs cargo run --manifest-path scripts/office/slides_shape_glyphs/Cargo.toml

Then commit the three outputs. `SlideGalleryTest` (Android) and `SlideGalleryTests` (iOS) fail while the two pins differ.
