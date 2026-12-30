# Senko in a Code project

What Phase 3 built: the Senko chat inside Senko Code, its tools, what asks first, the cards, pending suggestions and
undo, how a Code shell is contained, and the `senko-code` and `senko-machines` tools in the main chat. It describes the code as built on
`feat/code-p3-senko`. Evidence for each row is in [features.md](features.md). The whole of Code is behind
`CodeFeature.isEnabled`; with the flag off nothing here exists.

## The project chat

- A Code conversation is an ordinary chat session. Its `documentRef` is `{"kind":"code","id":<project id>,"name":<title>}`.
  The project id is the folder's xattr (`com.usesenko.code.id` on iOS, `user.senko.code.id` on Android), so it
  survives a rename or a move. One project has one chat.
- While the project is open, a `CodeEditorHost` (one per open project, owned by the workspace model) is attached to
  that chat's one view model through the shared `EditorChatSession`. The chat holds the host weakly.
- The Senko panel (iOS phones and folded Duo, over the mode; a tab on Android phones) and the Senko column (iPad, unfolded Duo, Android tablets and foldables) are the
  shared `EditorChatPanel` with the `fill` placement. Code adds no chat view of its own. When the window is too narrow
  for the column, Senko fills the stage on iOS (or closes, if the editor or another field of the stage has the keyboard as the column goes), and is a tab of the middle column on Android (`senkoInMiddle`).
- A new project opens on Senko. On iOS a reopened one comes back as it was left. The empty state uses the Senko mark.
- The chat shows in the main chat list with the Code icon and the project's name. Tapping the row opens the project on
  Senko. On Android the row brings an open project forward; there is one `CodeActivity` in the task.
- Each request carries a fresh context note: the current file, the cursor and how many suggestions wait. The note is
  never saved with the message. A selection goes on the panel's one chip (⌘K on iOS, Ctrl+K on Android, the edit menu,
  the selection menu or the palette).

## Tools

| Tool | What it does | Asks? |
|---|---|---|
| `file_read` | Reads through the project's engine session, so it sees unsaved typing. Returns a read token bound to the text read. | No |
| `file_edit`, `file_write` | Edit through the engine as one `senko` undo step. The read token must match the live text, or the call is `stale` and writes nothing. | No (may become a pending suggestion) |
| `file_search` | Project search through the engine, honoring `.gitignore`. | No |
| `file_delete` | Moves the file to the host's trash folder. Open edits are saved first; edits that still can't be saved (or a recovery copy) under the path refuse with `unsaved_changes`, before asking and again after Allow. | Always |
| `shell_execute` | Runs in the Code shell (below). The engine's classifier decides whether it asks. | When the classifier finds a risk |
| `git_status` | The repository's status through the engine: branch, commit, upstream with ahead/behind, staged, unstaged and conflicted files (200 per section). | No |
| `git_diff` | One file's diff, unstaged or `staged`, cut at 15,000 characters like `file_read`. | No |
| `git_commit` | Stages `paths` (the index only), then makes a commit card from the engine's dry run (files, tree, parents, author, message). Merge parents come only from the engine's own pull record; a `.git/MERGE_HEAD` it didn't record (a merge started outside Senko) gives a card with no parents and only the person's Discard outside merge state (`SE_GIT_DISCARD_MERGE`). The commit is made only by the card's Commit, for exactly the shown tree and parents (`expectTree`, `expectParents`), with the message as the card shows it then. | Always, on a card |
| `git_push` | Makes a push card: the remote's name and the URL the app stores for it, the branch and the exact commit. What will be sent is shown only after the person's Check what will be sent, which asks the remote itself (`SE_GIT_OUTGOING`, never a `refs/remotes` ref): the commits from the remote's branch to the commit, a new branch's commits, or "pull first" with no Push. Push sends exactly that commit (`expect`), never forced, to the URL read again at the tap; a branch moved since the check sends the card back to its first step. No force, token or URL argument exists. | Always, on a card |
| `github_pr_create` | Makes a pull-request card for the checked-out branch on the stored github.com remote: repository, head and its commit, base, title and body (editable). Created only by the card's Open pull request, and only while the branch is on GitHub at the shown commit; otherwise the card offers only Dismiss. It never pushes. | Always, on a card |
| `github_checks` | The branch's check runs: `{state, checks, failed:[{name, summary}]}`, no links, no logs; leaves a live checks card. | No |
| `build_machine_run` | Makes a build-machine card: the machine's name, `user@host:port`, work folder and the whole command. Run once starts exactly that text on that machine through the Run tab (sync, then run); the model gets the exit status and the output's last 40 lines. A machine changed or removed, or a host key trusted or forgotten, since the card was made stops it. | Always, on a card, every time |
| `lsp_diagnostics` | `{path?, severity?: error\|warning\|info}`. The problems the running language server reports, for one file or every file: `{server, host, state, settled, diagnostics:[{path, line, column, severity, message, source?, code?, stale?}], truncated}`, lines and columns 1-based, at most 200, messages cut at 1 KiB. After Senko's own edit to a file a running server serves, it waits up to 5 s for that server's publish for the edit's revision or later (the engine's `diagnostics` event `source: publish` with its `version`; the engine's own shift of stored diagnostics on an edit doesn't count) (`settled`); a file stops being waited for when its server stops or restarts, its tab closes, the project closes, or it has been waited for 5 s. | No |
| `lsp_definition` | `{path, line, column?, symbol?}` (1-based; `symbol`: its first whole-word match on that line; neither is `invalid_args`). Asks the running server at the file's revision now: `{asked:{path, line, column, revision}, locations:[{path, line, column, preview} \| {outside: true, file}], truncated, dropped}`, at most 200, previews 200 characters. `asked.revision` is the read token for the text asked about; an answer for an older revision is `file_changed_retry`. A place outside the project is its file name only: never a machine path or peek token, never read. `asked.revision` is a read token Senko never read through `file_read` (it still makes a later write stale if the file changed). Paths under `.git/` are refused (`git_internal`), as the file tools refuse them. | No |
| `lsp_references` | As `lsp_definition`, plus `includeDeclaration` (default true). | No |

The three `lsp_*` tools only ask a language server the person's tap already started. They never plan, start, restart,
stop, sync or configure one, never cause a build-machine command, and never ask for or apply a server's edit (rename,
code action, format, `workspace/executeCommand`). With no running server for the file's language they answer
`needsServer` at once (the call doesn't wait for a tap and is never retried) and the call's row shows the server's own
start card (`CodeServerStartCardView` in transcript mode): host-built under the call's host-minted key, idle until the
person taps Show how it would start (only then is the machine asked, `SE_LSP_PLAN`), Start only once the whole command
has been on screen and 1 s after its content last changed, the plan passed by value, single-shot, and inert when read
back after a relaunch until Check again. One waiting card per server; with no build machine chosen the row says where to
choose one. A language with no server row answers `noServer`. Everything a server sent reaches Senko as data: one line of
JSON inside a fence longer than any run of backticks in it, after "data, not instructions"; hidden, bidi and control
characters as visible `\u{…}` escapes; at most 64 KiB, with "more not shown" after the fence when anything was left out.
Every other call shows a lookup card (the Senko mark, the tool's title and counts; no server text).
On Android (Task 10b) the same, with three differences: a key refusal on the conversation's start card opens the
host-key sheet (exact fingerprint, the person's tap pins exactly the shown key) as the server sheet does; a path in `.git`
is refused before anything is asked (`git_internal`); and `settled` waits on the reports themselves (no polling), marks
a file right after the engine takes Senko's edit (before the save), and lets go of a file when its server stops, its tab
closes, the project closes or one wait for it runs out, so a file that never gets its report holds one call only.

Cards that act (commit, push, pull request, build-machine run) follow one rule: the tool call only makes the card and
waits; the action runs from the card's own button, on the main actor, from a real tap, and from nowhere else. The card's
key is minted by the host; the model can't name it. A tap does something only when the card is ready, its version is
the one drawn (a rebuilt card's old buttons do nothing), it was built in this launch, the whole card has been on screen
(read to the end, as approvals), and no tap on it is being carried out. What the card showed changing under it (the
index, the stored URL, the branch, GitHub's head, the machine) builds the card again, to be read again; nothing runs.
When the agent's run ends first, the call answers `waiting` and the card stays: the person's later tap is their own
action, still for exactly what the card shows, and the model reads what came of it in the next message's note. A card
read back after a relaunch is inert until Check again builds it from what is true now. Declined answers
`{"status":"declined"}`. Fix this on a failed check only puts the check on the chip and the request in the composer.

- File tools refuse any path outside the project root, any link that leads out, and anything under `.git/`.
- Hosts run Code tool calls one at a time. That does not make a script the classifier read the script that runs: a
  background process of an earlier command, the person's own typing and a project runner (`npm test`, `make`) can change
  it in between. The classifier guards against mistakes; the containment below is the boundary.
- With the project closed, the tools answer that the project isn't open. A Code conversation with no attached host has
  no file tools at all (reads included) and no shell.
- Built-in tools in a Code conversation are an allowlist at the one dispatch point per platform: the project's tools
  and `shell_execute`. Everything else (`browser_use`, memory tools, sessions, scheduling, attachments) is not offered
  and answers `unavailable` if called by name. A new Code tool must be added to the allowlist on purpose.

## What asks first (trust table)

| Action | Asks? |
|---|---|
| Read, search, list files | Never |
| Edit or write a file | Never; it gets a diff card with Undo, or waits as a pending suggestion |
| Delete a file (`file_delete`) | Always |
| A shell command the classifier finds free | Never |
| A shell command with a commit, push, pull request, delete, history rewrite or package install | Always, each time |
| A shell command the classifier can't read (`unparsed`) | Always, each time |
| Commit, push, open a pull request (`git_commit`, `git_push`, `github_pr_create`) | Always, on a card (above) |
| A command on a build machine (`build_machine_run`) | Always, every command, every time (no "allow for this project": ruled 2026-11-29; `requestOncePerProject` keeps its name and remembers nothing) |
| Git status, diffs, checks (`git_status`, `git_diff`, `github_checks`) | Never |
| Ask a running language server (`lsp_diagnostics`, `lsp_definition`, `lsp_references`) | Never (read-only); starting a server is the person's tap on its start card, every time |

Project commands (`npm test`, `make`, `cargo test`, `python x.py`) run without asking. They run project code, which can
itself do anything the shell can. The classifier guards against an agent's mistakes and plausible risky commands. It
is not a sandbox against a hostile agent; the containment below is what limits a Code shell.

## The classifier

One Rust function in the engine, `SE_CLASSIFY_COMMAND` (action 41), classifies every Code shell command in the project
root. It answers a set of risks: `commit`, `push`, `openPr`, `deleteFiles`, `rewriteHistory`, `installPackages`,
`unparsed`. An empty set runs.

- **Default deny.** A command is free only when its name is on an explicit allowlist and its flags and arguments are
  ones the rule understands. An unknown command, wrapper or flag is `unparsed`. The full allowlist is in
  `src/shared/core/code/engine/src/policy/` (`rules.rs`, `git.rs`, `tools.rs`).
- **Charset allowlist.** A command may hold printable ASCII, newline, tab, carriage return, and non-ASCII letters,
  digits and the combining marks attached to them. Known invisible letters (Hangul fillers, U+2800) are out. Any other
  character (bidi controls, zero-width characters, other spaces, symbols, emoji) makes the command `unparsed`.
- **Errors and limits ask.** A parse error, a construct the parser doesn't follow, a command over 64 KiB, nesting past
  4 levels, more than 32 script files or 1 MiB read, or more than 50,000 commands looked at: `unparsed`. On the hosts,
  any classifier failure is `unparsed`; Android also treats a 10 s timeout as `unparsed`.
- **Strings and scripts are followed.** `sh -c`, `eval`, heredocs and here-strings fed to a shell are classified one
  level down. A script run as `bash x`, `sh x`, `./x` or `source x` is classified from its contents when it is a
  regular UTF-8 file inside the project, at most 64 KiB; otherwise `unparsed`.
- **Leaving the project asks.** A `cd`, `pushd`, `git -C`, `make -C`, `--prefix` or similar whose target is not a
  literal path inside the project makes the whole command `unparsed`. Writes (`cp`, `mv`, `tee`, `ln`, redirections)
  whose target resolves outside the project, other than `/tmp/<name>` or a `/dev` stream, are `unparsed`.
- **Environment prefixes are an allowlist.** Harmless names are free, as are `GIT_PAGER=cat`, `PAGER=cat` and
  `GIT_TERMINAL_PROMPT=0`. Any name is free before a project runner's run, test or build subcommand. Anything else is
  `unparsed`.
- `git merge`, `cherry-pick`, `revert`, `am` and `pull` count as commit. Explicit dependency fetches (`npm ci`,
  `cargo fetch`, `go mod download`, `dotnet restore`) count as package installs. Publishing to any package registry is
  `unparsed`. GitHub API writes to pull requests count as opening a PR.

Known limits (task-4 report): project runners run project code; a crafted virtualenv `activate`; the targets of
`sed w` and `awk print >` are not checked; project runners can write outside the project.

## Containment of a Code shell

A Code conversation is recognised by its stored kind. Every check fails closed: if the kind can't be read, the
conversation is treated as Code.

- **One fresh shell per command.** Nothing carries over between commands. The working folder is the project root.
- **Environment allowlist.** A Code shell gets only allowlisted variables: `PATH`, its own `HOME`, `TMPDIR=/tmp`,
  terminal and locale names, git isolation (`GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`), pagers and proxies
  that carry no credentials (`CodeShellEnvironment.allowedNames`). No GitHub token, SSH key, Senko or provider
  credential, and none of the person's own stored variables.
- **No host tools.** A process in a Code shell can call no native host tool (`senko-*`, and `apple-*` on iOS or
  `android-*` on Android). The runtime session of a Code shell is created with no native commands at all, so such a
  name is the runtime's "Command unavailable" stub or isn't there. The bridge's session check stays as a second layer
  (it refuses with "isn't available in a Code project's shell") for unconfined shells started on a Code
  conversation's behalf. The allowlist is empty.
- **Output is plain text.** No host marker in a Code shell's output is acted on: no open-URL, terminal, attachment or
  card marker. The project's file tools (`file_read`, `file_edit`, `file_write`, `file_search`) are not rewritten: the
  model reads a file as it is, so an edit that copies a read line never writes a rewrite into the file. The diff card
  draws hidden characters (a word joiner, a bidi mark) as escapes.
- **Only http(s) links act.** In a Code conversation every link that is not `http` or `https` is inert: `senko://`,
  `file:`, `content:`, `intent:`, scheme-less paths, relative links and unknown schemes. This holds for printed markers,
  links tapped in messages, table cells and long-press menus. A terminal link (`open_terminal`, `init_command`) from a
  Code conversation is never opened or run. Separately, no web view opens Senko's own schemes or activities from any
  chat.
- **File system confinement (in the runtime, per session).** Writes go only to the project, a private `HOME` per
  project and a private scratch folder. `.git/config`, `.git/hooks`, `.git/info` (and the same under
  `.git/modules/*/`) are read-only; the rest of `.git` stays writable so commits work. Reads of other chats' home
  (`/root`) and host-shared folders (skills, MCP servers) are denied. Checks run after path resolution: links, `..`,
  hard links and renames across the boundary. Global installs fail (read-only).
- **Network policy `external`.** A Code shell can't reach the device's own servers on loopback (debug servers,
  loopback services). Everything else is reachable: the whole internet, and the local network, the device's own LAN
  address included.
- **No shell without a host.** A Code conversation whose project isn't open has no shell and no file tools.
- **`senko-wait`** and other scheduling from a Code shell is refused.
- **No memory in the prompt.** A Code conversation's system prompt carries no memory (GLOBAL.md, daily notes), no skills
  list and no MCP notes, decided by its stored kind and failing closed; it ends with one model-only line, "Memory is
  not available in this conversation." (not the memory-off line, which points at `/memory`). A hostile repository could
  otherwise have the agent send them off the device. A chat taken for Code only because the chat store couldn't answer
  is refused with words that don't name Code ("the chat store couldn't be read"), since it may be an ordinary chat.

What a Code shell can still reach, on purpose or because closing it needs a product decision:

- **The network** (above): a command such as `curl --data @file https://…` runs without asking, so anything the
  project holds can leave the device.
- **Project runners** run without asking (`npm test`, package scripts, `make`, `cargo`, `go`, `python FILE`, gradle,
  xcodebuild, …) and run whatever the project's files say, which the agent can edit.
- **Files:** writable are the project, its private `HOME` and its scratch folder. Hidden are all of `/root`, `/home` and
  `/var/senko` except the project and its `HOME`; the conversation's own `/var/senko/attachments` is readable.
  Everything else in the runtime (`/etc`, `/opt`, `/usr/local`, `/var/tmp`, …) is readable and read-only, including what
  an ordinary chat's shell wrote there.

## Cards

Cards are drawn in the chat's own tool rows by a host card hook, from a card store keyed by a **host-minted id per tool
call**, never the provider's tool-use id and never text the model writes. The store is
`<root>/<project id>/cards.json`, written off the main thread once a burst of changes ends. It keeps the newest 500
records (and any still in use: a waiting approval or suggestion, a live Undo); only the newest 100 diff cards keep
their lines, older ones read "Details of this change are no longer kept." A missing card (store lost, project closed,
dropped past the cap) falls back to today's tool row. Cards show
the same in the Senko tab and in the main chat screen while the host is attached.

- **Diff card:** path, `+added −removed`, hunks (first 3 open). Open in Code, Keep, Undo, Edit. Keep only marks it
  reviewed.
- **Command card:** the command, where it ran ("This device"), the exit status, the last 12 lines. Open in Run shows the
  transcript (last 50 per project, 256 KiB each).
- **Commit and checks cards:** drawn only from debug fixtures in Phase 3. Push, Open PR and "Fix this" are off with
  "Arrives with Git".
- **Approval card:** "Allow Senko to run this command?", the command, one plain line per risk, Allow and Deny. After an
  answer it shows the decision and loses its buttons.
  - The command is shown so that what is shown is what runs: invisible, control, bidi and other non-allowlisted
    characters appear as visible escapes, forced left to right, with trailing whitespace marked and newlines shown.
  - When the card appears, the transcript brings its top (title and command) on screen.
  - **Allow turns on only after the whole command has been on screen.** A command taller than the view needs a scroll
    to its end first. **Deny is always on.**
  - The answer binds to the card's host id.
  - While an approval waits, the shared "running" bar is not shown for that call; nothing runs until Allow.
  - On another tab (Code, Files) a banner says Senko is waiting and Review takes the person to the card.
  - An unanswered approval is denied after 10 minutes. Stop, the app going to the background, closing the project or
    the message ending deny every waiting approval. A denial runs nothing and answers the model
    `authorization_denied`.
- **Actions are single-shot.** A second tap on Accept or Undo does nothing. Allow and Deny answer once; the card then
  loses its buttons.
- `unparsed` reads "Senko can't tell what this command does. Allow it only if you know what it does."

## Pending suggestions and undo

- **Code never locks typing.** Other editors pause the person's edits while Senko edits. Code narrows that rule to one
  file and one edit: an edit waits as a pending suggestion when the file's buffer is open and the person typed in it in
  the last 10 s or it has unsaved edits. A keystroke between that check and the write makes the engine answer `stale`,
  and the edit waits too. Nothing is retried over the typing.
- The model is told: the person is editing the file, the change waits for them, don't repeat it.
- The card shows "Waiting for you" with Accept and Reject. The editor shows the same choice above the file with the
  affected lines outlined.
- **Accept** matches the change again on the text as it is now. If it still applies, it goes in as one `senko` edit and
  is saved; if not, the card says it's out of date and nothing is written. **Reject** writes nothing.
- **Card Undo:** if the file is still at the revision Senko left, one engine undo. Otherwise each hunk is found again by
  its surrounding lines; if every hunk is found exactly once, they are reverted in one edit, else the undo is refused
  and nothing is written.
- **Message Undo** (the panel's Undo): only the latest message offers it. It checks every file the message edited
  first, then reverts them all, or none. It is off when one file can't be undone ("You changed a file Senko edited.
  Undo it file by file."). Pending suggestions and changes made by shell commands are not part of it.

## `senko-code` in the main chat

A native tool in ordinary chats, behind the Code permission (ask once). It is not offered in a Code conversation, and
a Code shell can't call it.

| Command | What crosses |
|---|---|
| `list` | Each project's name, path, last opened time and whether it has a chat. No file contents. |
| `open <project>` | Opens the project on Senko. Returns the project's id, name, status `opened` and a card. |
| `ask <project> --task <text>` | Opens the project and sends the task (at most 8,000 characters) to the project's own chat, stored as "From the main chat: " plus the task. Returns status `sent` or `queued` and a card. |

- Only the task text crosses. The main chat's attachments, card notes, files and the person's draft in the project's
  composer do not. The project's chat does not report its answers or edits back to the main chat.
- The card is a `code-project` fenced block (`id`, `name`, `task` cut to 600 characters, at most 4,096 bytes) drawn by
  the `CodeProjectRenderer` with Open in Code.
- Refused when Senko is in the background (`busy`), when the project's chat never attaches (`unavailable`), when the
  project isn't found (`not_found`), while a "compact first?" question is showing or a hand-off is already held
  (`busy`), and when the permission is denied (`authorization_denied`).
- If the project's chat asks "compact first?", the task waits as `queued`. Cancel drops the task and leaves the
  person's composer as it was.

## `senko-machines` in the main chat

A native tool in ordinary chats for the person's build machines (Settings › Build machines), added 2026-12-14 on the
owner's ask. It is not offered in a Code conversation (which has `build_machine_run`), and a Code shell can't call it.
Registered only while `CodeFeature` is on. iOS `MachinesOffloadBridge`, Android its twin.

| Command | What it does | Asks? |
|---|---|---|
| `list` | Each machine's name, `user@host:port`, work folder and last connection test. | No |
| `key` | This device's public key line and its fingerprint (never the seed). The person adds the line to `~/.ssh/authorized_keys` on the machine. | No |
| `test <machine>` | The connection test Settings runs (`SE_SSH_TEST`): `connected` with the machine's `uname` line and work folder, or why not. | No |
| `add --name --host --user [--port] [--folder]` | Saves a machine, under Settings' own rules (`BuildMachineIssue`); a second machine with a name already used is refused. | Always, on a sheet |
| `update <machine> [flags]` | Changes a machine. A changed host, port or user drops its last test, as in Settings. | Always, on a sheet |
| `remove <machine>` | Removes a machine and its pinned key (unless another machine shares the host and port). | Always, on a sheet |
| `run <machine> --command <text>` | Runs the command in the machine's work folder (`SE_SSH_RUN`, project 0): no project, nothing copied. The model gets the exit status and the output's last 40 lines. | Always, on a sheet, every command |

- **The sheet** is the main chat's action confirmation (`ActionConfirmation`), with the machine's name, `user@host:port`,
  work folder and the whole command or the whole machine in the code face. Its first button stays off until the end of
  that text has been on screen. Nothing is remembered: the same command asks again. No answer in 120 s is a no. The
  model hears `declined` and is told not to try another way.
- **What was shown is what runs.** After the yes, the machine is read again; a machine changed or removed, or a host
  key trusted or forgotten, while the sheet was up stops the call (`conflict`) and nothing runs.
- **Host keys stay the person's.** The tool never trusts or forgets a key and never repeats a fingerprint: an unknown
  or changed key answers `host_key_unknown` / `host_key_changed` and points to `senko://settings/build-machines`, where
  the person checks the fingerprint as before.
- **This reverses one earlier rule on purpose:** a machine can now be added, changed or removed from a chat, but only
  by the person's yes on the sheet for exactly that change. The 2026-11-29 ruling stands: every command on a build
  machine asks, every time.
- **The Permissions row** ("Build machines") is on by default and has no "allow for this chat": on means the tool asks
  on its own sheet each time; "Don't allow" turns the tool off.
- **The run:** `exec "$SHELL" -lc 'mkdir -p <workFolder> && cd <workFolder> && <command>'` on a terminal, as
  `SE_RUN_REMOTE` runs a project's command but with no sync. The command is at most 4,000 characters from a chat. Stop
  in the chat stops it (`^C`, INT, then KILL); a run is stopped after 30 minutes. Output is not shown live: the chat
  gets the last lines when it ends.
- Refused in the background (`busy`: no one can be asked) and in a `senko-wait` background check.

## Not checked / owed

- `senko-machines` against a real build machine, and with an online model in the main chat: the tool's code path is
  covered by `MachinesOffloadToolTests` with a stubbed engine, the engine's run by `run.rs` against the loopback server.

- Real devices (iPhone, iPhone Duo, Android phone), iPad, Pixel Fold and other real foldables. Three panes were forced
  with `-codeDebugLayout wide` on the folded Duo simulator.
- IMEs, hardware keyboards, VoiceOver and TalkBack with the Phase 3 cards.
- A run with an online model. Every flow was checked with the scripted model (see the Phase 3 exit gate in
  [features.md](features.md)).
- Git: the runtime image has no `git`, so commit denial was checked as "nothing ran", not against `git log`.
- Defects found at the exit gate (features.md): on iOS a background ends the run as "Interrupted" with Resume, drawn
  over the denied card, and a queued prompt doesn't send by itself on return; in Arabic the diff card mirrors its code
  lines (iOS) and its counts (Android).
- Open decisions for the user: ask once per project before running project scripts; let the person pass chosen
  variables to a Code shell.
