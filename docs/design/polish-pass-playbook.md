# App polish pass playbook

How the Videos (#1375) and Photos (#1376) professional polish passes were run, written so the same pass
can be repeated for another Senko app (Docs, Sheets, Slides, Vectors, Code, Files…). It is a process
document: what ships for each app lives in that app's own doc (`docs/design/videos.md`,
`docs/design/images.md`). The look itself is not decided here: native UI follows
[Senko Style 1.0](senko-style.md), the binding spec for tokens, components and named exceptions.

A pass takes one app from "works" to "feels like a professional tool" on iOS and Android together, in one
PR, without changing its engine.

## How to start one

Say which app, and that you want the same pass as Photos, for example:

> Do the professional polish pass on the Sheets editor, the same way as Photos (#1376). Follow
> `docs/design/polish-pass-playbook.md`.

Then expect five short check-ins and nothing else until the PR:

| Step | What you get | What you answer |
|---|---|---|
| 1. Weak spots | The five things that most make the app feel unfinished, found by reading the code and using the app | "correct", or which ones are wrong |
| 2. Mockups | A page of mockups for the main screens (phone and wide, empty and in use) | "looks good", or what to change |
| 3. Spec | A design doc | "yes" |
| 4. Build | Twelve or so tasks built and reviewed one by one, with a short status after each | nothing |
| 5. PR | The PR, screenshots on both platforms, the decisions taken on your behalf, and what is still open | review and merge |

## The steps in detail

### 1. Find the weak spots

Read the app's code on both platforms and walk it on the simulator and the emulator. Name at most five
weak spots, each one a thing a person would notice in the first minute. The two passes so far found the
same kinds:

- **The work area has no frame.** The document, timeline or canvas floats on the same colour as the chrome.
- **The empty state is a dead end.** A new document shows a hint sentence and nothing to tap.
- **The most common action is buried.** Adding a photo, or the six adjustments everyone uses, sat three
  levels down in a command list.
- **Every tweak is its own undo step,** or has no live preview.
- **Lists are walls of text,** and the two platforms differ in small ways.

Getting agreement on this list first keeps the pass small. Anything not on the list is out of scope.

### 2. Mockups before words

Mock the two or three screens that change most, in the app's real colours, at phone and wide sizes, with
an empty document and one in use. Mockups settle the look in minutes; a written description does not.
Approve the direction, not every pixel: the build will differ where a real screen is tighter than a mockup.

### 3. Spec

One design doc: why, goals, non-goals, anti-goals (for example "canvas gestures must not get slower"),
the rules for each new piece of behaviour, and what is left to the builder. Keep the engine out of scope:
both passes added only thin adapter actions over the pinned engine and never changed its revision.

### 4. Plan

A task list where each task ends in something testable and one platform at a time. The order that worked
twice:

1. Shared engine adapter additions, if any.
2. iOS, piece by piece (look, then structure, then the new behaviour's model, then its UI).
3. The Android twin of each iOS task, porting the rules and the tests.
4. One task for shared tidy-up and parity (list rows, icons, ids).
5. Strings in every locale, and removal of strings the pass orphaned.
6. Design doc, performance check, full test runs, final screenshots.

Put app values both platforms must agree on (icon tables, labels, content colours) in a shared JSON file
under `src/shared/<app>/ui/` with a test on each platform that its constants equal the file. Chrome colours,
type, spacing and controls come from [Senko Style 1.0](senko-style.md), not from the app's file.

### 5. Build, one task at a time

Each task goes to a fresh builder agent with only that task's brief, then to a separate reviewer agent that
sees the brief, the builder's report and the diff. Findings go back to the same builder; a small re-review
checks the fix. A ledger file records every task, commit and decision so the run survives a long session.

Rules that carried the quality:

- **The builder must look at the screen.** Every UI task ends with screenshots the builder reads, in dark
  and light, at phone size. Photos' phone Adjust panel passed its tests while leaving the picture a
  thumbnail; only the screenshot showed it. That led to a rule with a test: the canvas keeps a minimum
  height with the panel open.
- **A failing test is never re-baselined to pass.** If the approved design breaks an old layout budget,
  the test stays failing and the owner is told.
- **Decisions are written down, not asked.** When the spec and the plan disagree, or the spec is silent,
  the controller rules, records `Ruling: what — why — cost if wrong`, and carries on. All rulings are
  listed in the final message.
- **Pending edits commit first.** Any new "live" control (dials, sliders) keeps its values pending and
  lands them as one named undo step. Every other way of editing or leaving must commit them first. Write
  one test per exit.
- **Concurrency-heavy tasks get the stronger reviewer.** The Android commit path had a main-thread wait
  and a lost-values race that only the stronger review found.

### 6. Whole-branch review

After the last task, one review of the entire branch by the most capable model, told to look hardest at
the seams between tasks, platform parity, and regressions. Then exactly one fix wave and one re-review.
In Photos this found the only bug no per-task review could: a panel added in one task opened stale after
the commit path added in another.

### 7. PR and hand-over

- Run `python3 scripts/style/check_style.py` before pushing: any raw colour, size, radius, font or system
  control without a `// style: exception (<class>: <reason>)` marker of a named class fails CI.
- Run `python3 scripts/rtl/check_direction.py --summary` before pushing: new icons with "left" or "right"
  in their names fail CI unless marked `// direction: absolute (why)`.
- The PR body says what shipped, what was tested with numbers, and what was not verified.
- Send screenshots from both platforms: new document, the main new feature in dark and light, wide
  layout, largest text.
- The final message lists the rulings and the open items. Open items are honest: things only seen through
  forced layouts, tests that fail on main, anything not checked on a device.

## What to decide per app

Fill these in during steps 1 to 3; they are the only parts that differ between apps.

- **The work area's frame.** What the document sits on, and its edge.
- **The empty state.** The one action a new document should offer.
- **The everyday controls.** The five or six things most edits use, to pull out of the command lists.
- **What one undo step is.** Which group of tweaks lands together, and its History name.
- **Eligibility.** Which selections the new controls work on, and what the others show instead.
- **The performance anti-goal.** The gesture that must not get slower, and how it will be measured
  against the starting commit.

## Standing rules

These are already project rules; a pass breaks most easily on them.

- Xcode 27.1 and iOS 27.1 simulators only; a dedicated simulator and emulator per app.
- Work in a separate git worktree.
- Buttons with text carry an icon; on the Duo, close and top icons go in the side rail.
- Senko Style 1.0 tokens and components only ([senko-style.md](senko-style.md)); a missing control is added
  to the Style components, never styled locally. Content colours (a canvas, a clip) need a shared JSON file
  and a named exception.
- Never rewrite `Localizable.xcstrings` whole; edit by key.
- Every new string in every shipped locale, in the same PR.
- No screenshots, logs, measurements or other evidence committed.
- Rust tests run in CI, not locally.

## What a pass does not cover

Each pass ended with the same things still owed, so plan for them:

- A check on a real device: unfolded and tabletop layouts, VoiceOver and TalkBack, hardware keyboard.
- A native speaker's review of the new translations.
- Performance on real hardware; simulator and emulator numbers only compare like with like.
