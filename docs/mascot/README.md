# Senko, the mascot

Senko is the app's relaxed white cat: a calm companion with enough expression to make waiting, discovery, and success feel personal. The approved reference sheet is the visual source of truth for future illustrations and animation.

This package contains approved design references and a proposed usage flow. The iOS and Android home screens use a static peeking Senko above the existing “Ask Senko” entry, and Appearance settings offer the cat as an optional app icon. The other state-specific poses remain design references.

## Home input implementation

Senko looks toward the user with two paws resting on the top edge near the input's trailing controls. The existing input, microphone, start action, readiness behavior, and accessibility labels remain intact. The illustration is decorative, excluded from accessibility, and does not handle taps. Both platforms reserve 52 points/dp above the entry for the head; a 96 × 64 point/dp image overlaps only the top rim. The home screen omits the “What’s the task?” heading to keep the entry compact.

The shared transparent illustration is packaged as `SenkoPeeking` in the iOS asset catalog and `senko_peeking.png` in Android's `drawable-nodpi`. It is static, so it requires no reduced-motion alternative. Runtime pose switching is not implemented.

Appearance settings offer "Show Senko on Home", on by default and stored per device. Turning it off removes the cat and the space reserved for it, and stops event checks and downloads.

## Holiday cats

The Home cat can change for dated events such as Christmas, New Year and Halloween, with no app release. The approved autumn/Thanksgiving cat is scheduled for November 4–30, 2026, inclusive. The approved Christmas cat is saved for later and is not scheduled.

Both app-ready transparent PNGs are in `src/backend/app/site/mascot/`: `thanksgiving-autumn-2026.png` and `christmas-2026.png`. Full-resolution originals are in [the holiday artwork folder](assets/holiday-2026/). Both preserve the peeking pose, with warm autumn leaves or a cranberry-red Santa hat.

Home never waits on the network. It draws the bundled cat unless art for today is already saved on the device. The app checks `GET /v1/mascot/events` in the background when Home appears, at most every 6 hours (1 hour after a failed check), and saves art up to 14 days ahead. New art appears the next time Home opens or the app returns to the foreground. Any failure keeps the bundled cat. Turning the cat off stops a check in progress. Dates use each device's local time, so events start at the user's midnight and end on time offline.

Client code: `src/ios/SenkoShell/SenkoMascotStore.swift` and `src/android/app/src/main/java/com/usesenko/app/managed/SenkoMascot.kt`. Backend: `src/backend/app/mascot.py`.

### Instructions: add an event

1. **Make the art.** It must be a transparent PNG of exactly 576 × 384 pixels and at most 1 MB. Start from `src/ios/Assets.xcassets/SenkoPeeking.imageset/senko-peeking.png` and keep the same pose, scale and position, so the paws still rest on the input's rim and nothing covers the controls. Add only the holiday detail, such as a Santa hat. This is the one exception to the "no clothing or accessories" rule below. Check it at 83 × 56 points on light and dark surfaces.
2. **Add the file** to `src/backend/app/site/mascot/` with a new lowercase name, such as `christmas-2026.png`. Names may use `a-z`, `0-9` and `-`. Devices cache by file name, so changed art needs a new name; reusing one leaves saved copies unchanged.
3. **Add the event** to `src/backend/app/mascot_events.json`:

   ```json
   {
     "events": [
       { "id": "christmas-2026", "starts": "2026-12-20", "ends": "2026-12-26", "image": "christmas-2026.png" }
     ]
   }
   ```

   Both dates are inclusive. Events may not overlap. Remove past events when adding new ones; the list holds at most 32.
4. **Run the checks** in `src/backend`: `uv run pytest tests/test_mascot.py`. They reject bad dates, overlaps, and art that is missing, too large or the wrong size.
5. **Merge to `main`** at least two weeks before `starts` if possible. Production deploys automatically from `main` when `src/backend` changes. Users who have opened Home in the 14 days before `starts` already have the art when the date arrives.
6. **Confirm it is live:** `curl https://api.senko.computer/v1/mascot/events` and `curl -I https://api.senko.computer/site/mascot/<file>.png`. The list response can be cached for up to an hour.

To withdraw an event early, delete it from the JSON and merge. Devices drop it at their next check, so allow up to about 7 hours. The PNG can be removed in the same change.

Requires an app version that includes this feature. Older versions keep the bundled cat.

## Character and style

![Senko character reference](assets/character-reference-sheet.png)

- Keep the rounded white body, large head, small triangular ears, soft paws, and long curved tail consistent.
- Draw warm dark-brown contours with broad, tapered brush strokes and subtle dry-brush ends. Preserve the hand-drawn character when simplifying for small sizes.
- Use peach inside the ears and on the cheeks, with restrained cream accents. Keep most of the fur white.
- The resting expression has closed curved eyes and a tiny content smile. Other expressions should still feel like the same gentle character.
- Use the unbranded cat shown here, without a chest emblem, clothing, or accessories. Holiday cats may add one seasonal accessory.

The app palette informed the artwork: warm ink `#29251F`, pale peach `#F5DDCB`, and paper cream `#F7F3EC`, alongside white. Generated artwork contains tonal variation; use the app's semantic color tokens for surrounding UI instead of sampling the PNGs.

## Mascot flow in the app

Use Senko at meaningful moments, with one pose that reflects the current state. Keep the illustration secondary to the user's task and pair status or error illustrations with clear text.

| Moment | Pose | Intended behavior |
| --- | --- | --- |
| First welcome or return | Waving | A friendly introduction beside the primary action. |
| Ready or idle | Relaxing | The default personality, including a quiet starting screen. |
| Discovering a feature | Curious or Pointing | Direct attention to one useful action or tip. |
| Working on a request | Thinking | Accompany an actual active operation and its status text. |
| Waiting for user input | Waiting | Show that the next step belongs to the user. |
| Completed successfully | Proud or Celebrating | Brief acknowledgement of a meaningful result. |
| Optional celebratory moment | Dancing | Reserve for milestones so the pose stays special. |
| No active work | Sleeping or Stretching | Quiet rest or return-from-idle illustrations. |
| Recoverable failure | Dizzy | Pair with an explanation and a concrete retry or recovery action. |
| Unexpected result | Surprised | Accompany useful context; never replace the explanation. |
| Playful expressive content | Mad or Shy | Optional personality moments; never blame the user for errors. |
| Movement between illustrated scenes | Walking | A reference for future transitions or animation. |

A typical sequence is **Waving → Relaxing → Thinking → Proud → Relaxing**. If work fails, move from **Thinking → Dizzy**, offer recovery, and return to **Thinking** only when the operation restarts. If user input is needed, use **Waiting** until they act. States should follow real app events, not invented progress or timers.

For future animation, keep movement restrained and support reduced motion with static poses. Avoid placing a repeated animation beside long-form reading. Provide accessible status text independently of the artwork; decorative mascot images should not repeat that text to screen readers.

## Pose library

![Senko's sixteen poses](assets/character-poses-16.png)

Read left to right, top to bottom:

1. Thinking, Mad, Dizzy, Pointing.
2. Dancing, Relaxing, Sleeping, Waving.
3. Celebrating, Curious, Surprised, Shy.
4. Stretching, Walking, Waiting, Proud.

The sheet is a reference board, not a production sprite atlas. Produce separate transparent assets for selected UI states, preserving proportions and stroke weight from the approved character. Check each at its actual display size and against both light and dark surfaces before integration.

## App icon direction

![Senko app icon concept](assets/app-icon-concept.png)

The icon focuses on Senko's sleepy face and resting paws against warm paper. Preserve the white silhouette, peach accents, expressive brush outline, and readable face. Keep key features within platform masks and verify legibility at small sizes.

Choose **Settings → Appearance → App Icon → Senko** to use this artwork. Automatic remains the default. The iOS alternate icon includes opaque iPhone and iPad exports; Android uses a disabled-by-default launcher alias with an adaptive icon and inset artwork to leave room for launcher masks. Android retains the existing long-press shortcuts. Existing icon selections keep their identifiers, and the brand-mark generator skips the mascot exports.

## Asset inventory

| File | Purpose |
| --- | --- |
| [Character reference](assets/character-reference-sheet.png) | Approved identity, turnaround, expressions, palette, and brush treatment. |
| [Pose sheet](assets/character-poses-16.png) | Sixteen illustrated states for planning and future asset production. |
| [Standalone reclining cat](assets/white-cat-brush.png) | Approved brush-style mascot with transparent background. |
| [App icon concept](assets/app-icon-concept.png) | Square icon direction on an opaque paper background. |

Artwork was created with the built-in image generation tool and selected by the project owner. The character reference is based on the approved brush-style cat; the pose sheet and icon were generated from that reference. The earlier logo experiment and alternate stroke explorations are not part of this approved package. See [generation prompts](generation-prompts.md) for reproducibility context.
