# Ask Senko in Photos (Images)

Ask Senko lets a person ask about the open image or ask for a change to it, without leaving the editor. It is the shared
`EditorChatPanel` on the normal chat engine, as in Slides, Sheets and Videos.
Glyphs and test ids: [icons.md](icons.md#ask-senko-panel).

Code: iOS `src/ios/Images/Ask/` (`ImagesAsk`, `ImagesAskLaunch`, `ImagesAskPictures`, `ImagesEditorHost`); Android
`src/android/app/src/main/java/com/usesenko/app/images/ask/` (`ImagesAsk`, `ImagesAskPanel`, `ImagesAskPictures`,
`ImagesEditorHost`, `ImagesEditorDocuments`). `ImagesEditorHost` is the image's `ChatEditorHost`: it offers the two tools,
the prompt section and the per-request note, and runs each call on the open image. The panel's ids use the prefix
`images.ask`. The prompt, the two tools, the first
message and every text the model reads come word for word from `src/shared/images/agent-prompts.json`, and the fill
geometry from `src/shared/images/ask-fill-cases.json`. Both apps' tests compare their copies with these files. Change
them there and in both apps together.

## Where it opens

- **Header:** on phones and tabletop, the Senko mark (`images.ask`). On wide windows, an "Ask Senko" pill.
- **Canvas context menu:** long press, then Ask Senko (`images.menu.askSenko`). It has its own last section.
- **Move bar:** the Senko mark beside the layer name (`images.move.ask`).

Every entry point opens the panel with the image's selection on its chip, when there is one. The field takes the
keyboard. Placement is the shared one: a sheet over the tool area on phones, a side panel on wide windows and on a
half-open fold, and, on the Duo outer screen, a sheet with its actions in the side rail. A window shorter than 480 pt/dp
uses the panel's compact rule.

While the sheet covers part of the canvas, the picture fits into what is left above it, at every sheet height, and grows
back when the sheet goes. However tall the sheet is, 64 pt/dp of the canvas stay in use, so a small picture still shows
what an edit did to its light and color. A zoom the person chose keeps its real scale.

The image's chat is a document chat. It shows in the main chat list with the Photos icon and the image's name, and its
row reopens the image with the panel at half (iOS through the store by id; Android `ImagesActivity.intent(context, id,
ask)`).

## The panel

1. **Header:** the model, the size toggle and Close, from the panel.
2. **Context line and selection chip:** the active layer's name, and "Selection · W × H px". Removing the chip means the
   request runs as if nothing were selected.
3. **The exchange:** the question, Senko's reply, and a status while a request runs.
4. **Result:** "Updated by Senko" and Undo, once the message has ended and changed the image. Undo turns off, with "The
   image changed since, so Undo is off.", as soon as anything else changes the image.
5. **Composer:** "Ask Senko about this image…", with Send. Send becomes an ember Stop while a request runs.

The image is held (`holdForAsk`) from Senko's first change until the message ends: the person's strokes, keys and menu
commands wait, and so does the autosave. A `senko-images` write to the open image, whether from this chat or its tools,
goes through the host, so it joins the message's one Undo step. On both platforms the file is saved once, when the message
lets the image go, never after each of Senko's steps. Undo, save, export and Ask first commit or cancel a pending
transform, crop or rename.

## Tools

The model gets two tools.

### `senko_images`

`action` is one of four values:

- **`look`:** the photo as the canvas shows it, as a JPEG at most 1024 px on its long side, with measurements of the same
  pixels: brightness, contrast, saturation, clipped black and white, the average color, warmth and tint
  (`src/shared/images/look-cases.json` pins them for both apps). Looking takes no lock.
- **`outline`:** the image's size; its layers, top first (id, name, kind, visible, locked); the active layer; and the
  selection box when the chip is on.
- **`commands`:** the editing commands Senko may use, with their parameters. `filter` narrows the list, as in "layer"
  or "adjust". A list too long for parameters gives every name, grouped. Commands a batch refuses aren't listed.
- **`edit`:** a JSON array of 1–100 PhotoCraft commands, each `{"id","params"}`. The batch applies all or nothing.
  The answer has the canvas size and each command's result, such as the box `select.subject` found, and the photo after
  the edit with its measurements, as `look` gives them. Senko compares it with the photo before and corrects its own edit,
  at most twice, before it replies.

A model that doesn't take pictures gets the measurements and a line saying that it can't see the picture, so it never
describes one it didn't get. Senko's own model takes pictures when the server says so (`vision` in its bootstrap).

To crop off the paper around a scanned photo, Senko uses `image.trim` with `{"basedOn":"border"}`. The engine finds the
photo's edges, allowing for scanner noise, so nobody has to draw a rectangle.

The `senko-images` agent tool contract is the engine's own and is unchanged. Ask refuses these ids before the engine
sees them:

- host-only commands (`senko.*`);
- file commands (`file.*`);
- history moves (`history.*`, `edit.undo`, `edit.redo`, the step commands, `edit.togglelaststate`);
- `edit.purge.*`.

### `senko_picture`

Makes a picture with the managed `senko-image` model and adds it as a new layer. It takes `prompt` (at most 4000
characters), `mode` and `quality` (`auto`, `low`, `medium` or `high`). It returns the layer's id and box.

- **`mode new`:** a new picture at the canvas aspect closest to the image's (1024×1024, 1536×1024 or 1024×1536),
  placed as a "Senko picture" layer.
- **`mode selection`:** fills the selection; see [the fill pipeline](#selection-fill) below. Without a selection, or
  with the chip off, this mode is refused (`noSelection`).

One call makes one picture. Nothing retries, so a picture is never requested, or billed, twice. A failed picture adds
nothing, and the model is told not to retry. A Stop while the picture is being made drops it.

A crop frame the person drew and hasn't applied is in the note as `crop`, until the message ends or the canvas size
changes. Senko's first change still takes the frame off the canvas.

## The selection chip

This is `_selectionRule` in agent-prompts.json. The chip follows the image: a selection made, changed or dropped while the
panel is open updates it for the next message. A chip the person removed stays off until they select again, and a running
message keeps the chip it was sent with.

- **Chip on:** the first message and `outline` give the selection box, and `mode selection` fills it.
- **Senko's own selection:** with the chip off, a selection Senko makes in a message can be read and filled until that
  message ends.
- **Chip off:** the request runs as if nothing were selected. The box is left out and `mode selection` is refused.
  Before Senko's first change, the host saves the selection and deselects. It puts the selection back when the request
  settles, inside the same undo step. The person's selection is unchanged afterwards. If nothing of Senko's is left (a
  picture that failed after the deselect), History goes back to the mark instead, so no empty step stays. If Smart
  Object contents Senko opened can't close, the editor puts the selection back and deletes the temporary channel as
  soon as the image is active again.

## One undo step

Everything one message changes becomes a single "Senko edit" step in History, shown with the Senko mark. The engine
has three host-only commands for this. They are absent from `commands()` and refused inside batches.

- **`senko.history.mark`:** sent right before Senko's first change. It records the history position.
- **`senko.history.squash`:** folds every step since the mark into one "Senko Edit" step. It runs on every way out:
  - success, Stop, an error or the turn limit;
  - the panel closing, the editor closing, or the app going to the background.

  A squash with no change restores the history as it was at the mark. The engine labels the step `"Senko Edit"`;
  History shows it as "Senko edit".
- **`senko.history.unmark`:** drops a mark that has nothing to squash, for example after a stale refusal that came
  before any change.

Senko edits at the revision it last read. If the image changed in between, the model reads "The image changed since
you last read it…" and gets one retry; a second change stops the request. Another writer's step anywhere between the
mark and the end (even one Senko re-read and then edited on top of) is never folded: the request settles without a
squash, so that step stays its own and the panel's Undo is off. The panel's Undo works only while the image is still at
the squash's revision.

## Selection fill

`/images/edits` has no mask field, and the server is unchanged. The device builds the reference and does the masking
itself.

1. **Plan** (`fillPlan`; both apps are checked against `ask-fill-cases.json`):
   1. Expand the selection's box by a margin: a quarter of its longer side, at least 16 px. Clamp the result to the
      canvas.
   2. Pick the closest reference size (1024×1024, 1536×1024 or 1024×1536).
   3. Grow the box to that aspect about its centre, and shift it to stay inside the canvas.
   4. Pad whatever the canvas cannot give, with transparent pixels.
   5. Set the feather to 3% of the selection's shorter side, from 1 to 32 px.
2. **Reference:** crop the composite to the plan's rect, pad it, and scale it to the plan's size (at most 1536 px on the
   long side). The PNG stays well under the service's 8 MB limit. It goes to the managed `/images/edits` with the
   prompt.
3. **Unpad:** cut the transparent pad back off the returned picture.
4. **Place:** add the picture as a Smart Object named "Senko fill".
5. **Mask, in one atomic batch on the placed layer:**
   1. Save the selection to a temporary alpha channel.
   2. Deselect, then `edit.transform` the layer onto the plan's rect.
   3. Load the selection back and feather it.
   4. `layer.layerMask.revealSelection`.
   5. Restore the person's selection and delete the temporary channel.

If the batch fails, the place is undone, so no unmasked layer is left. Results are always new layers; existing pixels
are never changed. Seam quality depends on the context the reference gives. A server-side mask is a possible follow-up.

## Consent and accounts

- **iOS:** the picture requests go through `SenkoManagedMedia.request`. That call asks for AI data-sharing consent
  (`AIDataSharingConsent`), which the runner also does when a provider sends data to a third party. Declining ends the
  request, and anything already changed is squashed.
- **Android:** there is no consent gate, the same as Slides.
- **No model set up:** the panel says "Set up a model in Settings to use Ask Senko." and offers Open AI Settings.
- **No Senko account with picture credits:** `senko_picture` is refused with `imageUnavailable`. The model tells the
  person and does not retry.

## Limits

| Limit | Value |
| --- | --- |
| Model turns per request, tool calls included | 8 (`maxTurns`). After that the panel says "Senko stopped before finishing. Ask again to continue." |
| Outline or command list sent to the model | 24,000 UTF-16 units (`readCap`). A cut list says so. |
| Commands in one `edit` | 1–100 |
| `senko_picture` prompt | 4000 characters |
| Layers named in the first message | 30, then "+N more" |
| Image and layer names in the first message | 100 UTF-16 units, cut at whole code points |
| Fill reference | at most 1536 px on the long side, PNG |

## Strings

Panel, chip, status, layer names, refusals shown in the UI and the pill are in all 17 languages:

- iOS: `src/ios/Localizable.xcstrings`, with the keys listed in `scripts/office/ios-images-keys.json`;
- Android: `images_strings.xml` (`images_ask_*`), plus the shared `deck_ask*` and `office_*` strings.

`python3 scripts/office/office_strings.py check` must report 0 problems. The texts the model reads are English on
purpose, marked `l10n-ok`.
