<p align="center">
  <img src="docs/images/readme/senko-cat.png" width="120" alt="Senko's cat">
</p>

<h1 align="center">Senko</h1>

Senko is a personal AI computer for your phone, on iOS and Android. Tell it what
you need and it does the work: it writes and runs code in an on-device Linux
shell, browses the web, edits documents, sheets, slides, photos and videos, and
uses your calendar, contacts, reminders and other phone features. You choose
the model provider.

- [App Store](https://apps.apple.com/app/id6813225163)
- [Google Play](https://play.google.com/store/apps/details?id=com.usesenko.app)
- [senko.computer](https://senko.computer)

## Why Senko

We believe agents must run natively and locally, on the device you carry, not
in someone else's cloud. Senko provides the environment and the tools to make
that possible: a Linux computer, a browser, editors, files, memory and the
phone's own features, all running on the phone itself.

Our objective is to make the phone a complete computer for an agent, open to
anyone to read, change and build on. You choose the model: a provider you
trust, or a model that runs on the device, so the whole loop can stay on your
phone.

### Subscriptions are optional

The App Store and Google Play builds connect to Senko's backend and offer paid
subscriptions (Plus, Pro and Max) and credit refills. They give people an easy
way to start, with a ready-to-use model and no API keys to set up, and they
support the project.

They are completely optional and never required. The agent, its tools and the
apps work with your own provider keys or an on-device model, and a build from
this repository needs no Senko account or subscription. A few online services,
such as publishing a website, use the backend, which is not part of this
repository.

<table>
  <tr>
    <td align="center"><img src="docs/images/readme/home.jpg" width="250" alt="Senko's Home screen: an Ask Senko box, shortcuts to Camera, Browser, Files, Voice, Office and Production, and recent work"><br><b>Home</b><br>Ask for anything, or start from an app.</td>
    <td align="center"><img src="docs/images/readme/chat.jpg" width="250" alt="A chat where Senko draws a cartoon of three friends exploring Kyoto"><br><b>Chat</b><br>An agent that uses tools until the job is done.</td>
    <td align="center"><img src="docs/images/readme/office.jpg" width="250" alt="A budget sheet, a Docs travel guide and a photo being edited"><br><b>Office and Photos</b><br>Sheets, Docs, Slides and a photo editor.</td>
  </tr>
  <tr>
    <td align="center"><img src="docs/images/readme/voice-video.jpg" width="250" alt="Live translation between English and Spanish, and a video timeline editor"><br><b>Voice and Video</b><br>Translate a conversation, edit a video.</td>
    <td align="center"><img src="docs/images/readme/websites.jpg" width="250" alt="A three-day Kyoto itinerary website Senko built"><br><b>Websites</b><br>Small web apps you can pin to your Home Screen.</td>
    <td align="center"><img src="docs/images/readme/organize.jpg" width="250" alt="A trip card with a checklist, and a flight reminder"><br><b>Organize</b><br>Plans, checklists, reminders and live cards.</td>
  </tr>
</table>

## Features

- **An agent loop.** The model calls tools, reads the results and keeps going,
  with streaming replies, retries and fallback between models, and context
  compaction for long tasks.
- **Your models.** OpenAI-compatible APIs, Anthropic, Gemini, OpenRouter, xAI
  and others, plus custom endpoints and local models. Model groups add fallback
  and load balancing.
- **A Linux computer on the phone.** Alpine Linux runs on Senko's own Rust
  runtime: install packages, run scripts, use a terminal.
- **A browser the agent can use.** Tabs, clicks, typing, screenshots, page
  text and downloads.
- **Office, Photos, Videos and Code.** Native editors for documents, sheets,
  slides, photos, video and code, each with Ask Senko built in.
- **Phone features.** Calendar, contacts, reminders, photos, location,
  weather, notifications, NFC, sensors and more. Some are only on one platform.
- **Files, memory and skills.** Files that persist per chat, shared folders,
  daily memory, `SKILL.md` skills and MCP servers.
- **Voice.** Dictation, read-aloud, live translation and meeting notes.
- **Automations.** Scheduled tasks on Android, and on iOS automations started
  by places, Shortcuts and, with a Senko subscription, webhooks: you tap the
  notification for an event and Senko runs your prompt on it.
- **Backups and sync.** Encrypted `.senkobak` backups, and iCloud sync on iOS.

[FEATURE_MAP.md](FEATURE_MAP.md) lists every capability, where its code is,
and which platform has it.

## History: a rewrite of OpenMinis

Senko began as a fork of [OpenMinis](https://github.com/OpenMinis/OpenMinis),
an open-source AI agent app also licensed under GPL v3. From October to
November 2026 we rewrote it, area by area, on both platforms: chat, providers,
settings, the terminal, the browser, backups, sync, voice and the shared guest
tools. We replaced the Linux layer (iSH and PRoot) with our own Rust runtime.

We kept OpenMinis' copyright notices, and older OpenMinis backups (`.minisbak`)
still restore. Thank you to the OpenMinis contributors.

## Repository layout

| Path | What it is |
|---|---|
| `src/ios` | iOS, iPadOS and watchOS app (`src/ios/Senko.xcodeproj`) |
| `src/android` | Android app (Gradle project) |
| `src/shared` | Shared Rust core and guest files, from [senko-core](https://github.com/ajamaica/senko-core) as a git submodule |
| `deps` | Scripts that build native dependencies (FFmpeg, LAME, senko-core) |
| `scripts`, `tools` | Build, localization, style and debugging helpers |
| `docs/design` | Visual style and native UI specs |

## Building

```sh
git clone --recurse-submodules https://github.com/ajamaica/senko-apps.git
cd senko-apps
```

Then follow [BUILDING.md](BUILDING.md). To contribute, read
[CONTRIBUTING.md](CONTRIBUTING.md).

## License

Senko is free software under the [GNU General Public License v3](LICENSE).
It began as a fork of OpenMinis (GPL v3), whose copyright notices are kept.
Bundled components keep their own licenses: see
[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).
