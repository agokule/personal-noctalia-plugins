# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A personal collection of plugins for [Noctalia](https://noctalia.dev) v5, a Wayland desktop shell. Plugins are
Luau scripts the shell loads and calls; there is no build step and no compiled artifact. These are not published
to the plugin store, so the store's submission rules (see "Publishing" below) are optional here.

- `ticktick-integration/` (`agokule/ticktick-integration`) — the plugin under active development.
- `umbriel-scratchpads/` (`agokule/umbriel-scratchpads`) — bar chips for Umbriel scratchpads, which Noctalia's taskbar
  deliberately leaves out.
- `study-planner/` (`agokule/study-planner`) — the UI for the study planner in `~/.config/scripts/school_mail_events.py`
  (`--plan`), which plans homework and test-prep blocks around noctalia's calendars. The script reads those
  calendars itself now, straight from the sources in noctalia's config (`school/calendar_sources.py`). The service
  still exports `noctalia.calendarEvents()` for each run (`export-calendar <path>`, passed as `--calendar`), which the
  script deletes unread. The script also runs on a Raspberry Pi (ssh host `pi`), which serves the planner to the Claude
  app as a custom connector (`school/connector.py`). The Pi has no noctalia and doesn't run this plugin, but it does run
  the script. So when a change here goes with a change to the script (`~/.config/scripts/school_mail_events.py` and
  `school/`) or to noctalia's calendar accounts, run `~/.config/scripts/study-planner-deploy` afterwards to copy them to
  the Pi. The service runs the script detached for each request (`runAsync` callbacks time out after 60 s, and a
  run takes about a minute).
  It finds the result by `--request-id` in the plan file the script writes, or reads `last-run.log` if the process
  ended without one. The panel and `/study` launcher send `{ action = "replan", text, notify, requestId }` on the
  `command` state key. The service publishes only the parts of the plan file the other entries use, and only blocks
  that aren't over (`slimmed` in `service.luau`, so a new field has to be added there), and keeps its own copy
  (`published`) instead of getting it back from state: the whole file took ~5 ms per `get` on the laptop, which put
  calls over the CPU budget (see Isolation). The panel keeps its copy from the `watch`, and draws the first
  `FIRST_BLOCKS` as it opens and the rest at the next tick. The message being written lives in state, not in the panel
  (`draft`, written by the panel, and `compose`, owned by the service), because a panel is destroyed when it
  loses focus. The service also runs the file picker (`runStream`, as `runAsync` stops after 60 s) and reopens the panel
  afterwards. To replace the text in the box, set `draft` first and then bump `compose.rev`: `ui.input` only takes `value` when it's created.
  The `options` key (`{ model, effort }`, set by the panel's two menus and saved to `options.json` by the service)
  becomes the script's `--plan-model`/`--plan-effort` on every run the plugin starts. During a block the service shows
  the `timer` layer (`timer.luau`) in a corner, above every window; it ticks at each block's start and end to show and
  hide it on time, hides it while the panel is open, and moves it with `noctalia.layer.configure` from the
  `timer_corner`/`timer_output` settings. The service doesn't read the `plan` state key back, so to test with fake
  blocks, point the `plan_file` setting at a stand-in file instead. The timer's card is built in `timer_view.luau`,
  shared with the `mover` layer: the timer's move button has the service show `mover` over every screen
  (`exclusive_zone = -1`), a see-through `ui.graph` there reports the pointer, a copy of the card follows it, and a
  click sends `timer-place` with the screen, and anchors and margins from its nearest corner. Each screen's mover is a
  separate runtime that only hears the pointer while it's on that screen, so the one that has it sets `mover_output`
  and the others drop their copy. The mover's grid of spot buttons
  sends anchors too, two for a corner, one for the middle of an edge and none for the center, with `clear = true`.
  The service keeps the position in `timer-position.json` (with the corner setting at the time, so picking a corner
  later wins) and applies it with `exclusiveZone = -1`, or `0` (clear of the bar) when `clear`. It keeps the screen
  (`output`) only when the timer was put down on a different one than it was picked up from, so moving it around one
  screen still leaves the screen to `timer_output`; an unplugged screen falls back to `focused`. The timer's check mark
  sends `done`: the service puts the block in `done-blocks.json` and the `done_blocks` state key, which
  `shared.upcomingBlocks` leaves out (the plan keeps a finished block until its end time), and after `UNDO_MS` starts a
  run whose `--request` says so. `startRun` puts every untold block in front of whatever request goes next, so one that
  failed isn't lost. A block's start button in the panel sends `start`, and its two forms send `new` (a block of the
  student's own, starting now) and `edit` (new start and end times): the service adds the block as it is now to the
  `changes` state key, a list that `shared.upcomingBlocks` lays over the plan in order. After `UNDO_MS` it runs the
  script's `--start-block`, `--new-block` or `--edit-block <json>` for one at a time (`runStream`, as it can wait minutes
  for the script's lock), which changes the plan file without asking Claude. `withMoved` in `shared.luau` mirrors
  `make_way` in `school/planner.py` (blocks in the way are cut short or dropped), so change them together. The form
  that's open is in the `form` state key, for the same reason as the draft. In the plan file, `started_on` marks blocks
  the student started, `custom` their own and `set_by_student` ones whose times they changed, which automatic plans leave
  alone. Moving a block in the iPhone's Calendar does the same without the plugin: `sync_plan` in `school/planner.py`
  reads it from the event after a sync, and the panel just gets the new plan file. The script does the rest: it doesn't replan until the block is
  over, and has `study-activity-check.service` judge it five minutes after. To test this, point `planPath`, `donePath`
  and the script at stand-ins: a real run tells the planner something false. The panel's cloud button sends `sync`: the
  service runs the script's `--sync`, which only syncs with iCloud (where changes made in the Claude app come from), and
  puts how it went in the `sync` state key. That one is safe to run for real.
- `day-view/` (`agokule/day-view`) — noctalia's calendars (`noctalia.calendarEvents()`) as an Apple Calendar-style
  day view, as a panel (`panel`, the whole day in a `ui.scroll`) and a desktop widget (`day`, a fixed window of hours
  starting an hour before now). No service: each entry reads the events itself. The pure parts are in `lib/`
  (`time.luau` day math and strings, `events.luau` one day's events, `layout.luau` card positions and overlap
  lanes); `lib/view.luau` builds every tree for both entries. Clicking an event shows its details in place; with the
  widget's `details = "panel"` it sets the `open_event` state key and runs `noctalia msg panel-open` instead.
- `example/` — **not one of these plugins.** A copy of `noctalia/example` from the official-plugins repo, kept as
  read-only API documentation. Don't edit it, "fix" it, or copy its id or settings into a real plugin. It differs
  from upstream only cosmetically; upstream may have moved on, so check there for anything new.
- `noctalia.d.luau` — luau-lsp definitions for the whole host API, gitignored, refetched with
  `just fetch-plugin-api`. **It is the authoritative API reference**: read it before using any `noctalia.*`, `ui.*`,
  `barWidget.*`, `shortcut.*`, `launcher.*`, `desktopWidget.*` or `panel.*` member. Its header names the API level
  it describes, and members carry the level they arrived in ("API 26"). UI prop tables in it are exhaustive.
- `.nvim.lua` + `.nvim/lsp/luau_lsp.lua` — Neovim luau-lsp setup that loads `noctalia.d.luau` as `@noctalia`.
  `.luaurc` (the same as upstream's) sets nonstrict mode and turns off `FunctionUnused`, which would otherwise
  flag every host callback.

The running shell (`noctalia --version`) is v5.7.0, which supports plugin API levels up to 59.

## Where to look things up

Read in this order. Each layer covers what the one before it doesn't.

1. **`noctalia.d.luau`** — signatures, prop names, value shapes, API levels, the entry-callback list (at the
   bottom, as a comment: callbacks are deliberately not declared there).
2. **The docs, as source** — <https://github.com/noctalia-dev/noctalia-docs>, under
   `src/content/docs/noctalia/plugins/development/`: `manifest.mdx`, `entries.mdx`, `declarative-ui.mdx`,
   `runtime-api.mdx`, `plugin-api.mdx`, `workflow.mdx`. Fetch them raw from
   `https://raw.githubusercontent.com/noctalia-dev/noctalia-docs/main/<path>`; that's more complete than scraping
   docs.noctalia.dev. The per-level API ledger is `src/data/plugin-api.json`. **Ignore `noctalia-shell-legacy/`**:
   it documents v4's QML plugin system, which is unrelated.
3. **Official plugins** — <https://github.com/noctalia-dev/official-plugins>. Pick by what you're building:
   - `timer` — **the multi-entry reference**: one service owns state; bar widget, panel and desktop widget are
     thin clients over `noctalia.state`. Also the desktop-widget reference.
   - `example` — every entry type in miniature (also copied here); `panel.luau` exercises every interactive control,
     `dnd.luau` drag and drop.
   - `notes` — full-height panel, launcher, files on disk. `world_clock` — plugin- vs panel-level settings,
     `pluginDataDir` persistence. `bitwarden` — login/unlock panels (`keyboard_focus`, `dismiss_on_outside_click`),
     a network-backed launcher with `debounce_ms`. `wallhaven` — HTTP, downloads, image grid.
     `umbriel-companion` — a request channel from UI entries to a service.
   - `.github/workflows/validate-plugins.py` — the store's validator; it encodes every manifest rule CI enforces.
4. **Community plugins** — ~240 of them. The shell already keeps a clone at
   `~/.local/state/noctalia/plugins/sources/community/repo` (and `…/official/repo`). **Those clones belong to the
   shell: read only, never modify.** They have no working tree and are partial (`blob:none`) clones, so every file
   read may hit the network. Read them through git with single bulk commands, not per-file loops:
   ```sh
   C=~/.local/state/noctalia/plugins/sources/community/repo
   git -C $C show HEAD:catalog.toml                          # ids, descriptions, plugin_api, tags
   git -C $C grep -l '^\[\[desktop_widget\]\]' HEAD -- '*/plugin.toml'
   git -C $C show HEAD:vikunja/service.luau
   ```
   The ones worth knowing for TickTick work:
   - `omertahaoztop/vikunja` (dir `vikunja/`) — **the closest analog**: a token-authed REST task manager with today's
     and overdue tasks, quick add, complete and postpone. Its service is a model for an API client.
   - `fel/quill` — a desktop widget listing todos that opens a panel to edit them.
   - `nightwatch75/todo` and `redxtech/super-productivity` — task UIs.

## Development loop

This repo is registered with the running shell as the `path` source `my-local-plugins`, so it runs straight from
this checkout. There's no install step.

```sh
just fetch-plugin-api                          # refetch noctalia.d.luau from official-plugins
noctalia plugins lint ticktick-integration     # offline: declared settings vs. what the code reads
luau-lsp analyze --platform=standard --definitions:@noctalia=noctalia.d.luau <files>   # offline type check
noctalia msg plugins list                      # installed plugins, source, enabled state
noctalia msg config-reload                     # pick up plugin.toml changes
noctalia msg plugins disable agokule/ticktick-integration   # disable + enable: full restart of every entry
noctalia msg plugins enable  agokule/ticktick-integration
noctalia msg plugin agokule/ticktick-integration:<entry> all <event> [payload]   # -> onIpc(event, payload)
noctalia msg panel-toggle agokule/ticktick-integration:<panel-id> [context]     # -> onOpen(context)
noctalia msg settings-open-plugin agokule/ticktick-integration
grep '\[luau\]' ~/.cache/noctalia/noctalia.log | grep ticktick | tail -20      # script errors
```

- **`.luau` edits hot-reload by themselves.** The log confirms each one (`hot reload: reloaded service '…'`).
  That includes required modules that have already loaded. A module that *failed* to load isn't watched, so after
  fixing one, touch the entry script. Manifest changes need `config-reload`.
- **Write a `.luau` file once per test.** The reload reads the file at the first write, so a second edit right after it
  (`cp`, then `sed -i`) can go unnoticed. Changed translations load with a script's hot reload, not with
  `config-reload`.
- **In zsh, write `"${P}:service"`, not `$P:service`**: `:s` is a history modifier, so the entry name disappears and the
  call fails with `no plugin entry matched`. Don't send `noctalia msg` output to `/dev/null` in a test; check for `ok`.
- **IPC targets:** bar widgets take `focused`, a connector (`DP-1`), `<connector>:<bar>`, or `all`. Services,
  panels, launcher providers and other non-bar entries have no output and only match **`all`**.
- **The log is `~/.cache/noctalia/noctalia.log`** (rotated to `.1`). Script failures look like
  `[ERR] [luau] plugin <id>:<entry>: call to '<fn>' failed: <file>:<line>: <message>`. `chunk` means the top
  level failed at load, and `async http callback` means an error inside an HTTP callback. `luau_load failed` is a
  syntax error, often a bad type annotation. `noctalia.log(msg)` writes here too. Unknown UI props and undeclared
  `getConfig` keys appear as warnings and are skipped, not raised as errors. When something just doesn't show
  up, check the log first.
- **`luau-lsp analyze` reports false `Unknown require` errors inside `smart_recognition/init.luau`.** luau-lsp
  applies standard Luau `init` semantics and resolves that file's `./x.luau` from the *parent* directory. Noctalia
  resolves from the file's own directory, and Noctalia is what counts. Errors anywhere else are real.
- Anything that touches the host API can only be verified by letting it reload in the shell. Pure logic can be
  tested offline (see "Testing").

## How the plugin runtime works

**Entries.** `plugin.toml` declares one table per entry, each naming a `.luau` file:

| Table | What it is | Rendering |
| --- | --- | --- |
| `[[widget]]` | bar widget, one instance per placement | imperative `barWidget.setText/setGlyph/…` *or* `barWidget.render(ui tree)` |
| `[[desktop_widget]]` | tile on the desktop; the user places and sizes it | `desktopWidget.render(ui tree)` |
| `[[panel]]` | pop-up surface opened by id, takes keyboard focus | `panel.render(ui tree)` |
| `[[launcher_provider]]` | results behind a `/prefix` | `launcher.setResults` |
| `[[shortcut]]` | control-center toggle tile | `shortcut.setLabel/setIcon/setActive` |
| `[[service]]` | headless singleton, runs while the plugin is enabled | none |
| `[[layer]]` (API 36) | layer-shell surface (`top`/`overlay`/…) anchored to edges or a corner; shown and hidden by id with `noctalia.layer.show`/`hide` from any entry | `layer.render(ui tree)` |

An entry is addressed `author/plugin:entry-id`, which is what `togglePanel`, IPC and bar config use.

**Isolation.** Each entry runs in its own Luau VM, off the UI thread, with a CPU budget per call: 25 ms, and 100 ms for
the top level at load (5.8.0). A call that goes over is stopped partway (`exceeded its CPU budget` in the log), so set
"done" markers last. After 3 in a row, or 5 in a minute, noctalia turns the entry off until it's reloaded. Entries of
one plugin share **no Lua memory**. They talk through `noctalia.state` (in-memory, `get`/`set`/`watch`) or IPC
(`onIpc`). Durable data goes in files under `noctalia.pluginDataDir()`.

**Callbacks are globals.** The host calls global functions: `update`, `onClick`, `onRightClick`,
`onMiddleClick`, `onScroll`, `onHover`, `onQuery`, `onActivate`, `onOpen`, `onClose`, `onKey`, `onFrameTick`,
`onIpc`, `onConfigChanged`, `onEnable`, `onOutputsChanged`, `onExit`. They can't be `local`, and they must be
defined **in the entry file itself** (see Modules). The full list, with which entry gets which, is at the bottom
of `noctalia.d.luau`. The top level of an entry runs once at load; set up state and register
`noctalia.state.watch` handlers there.

**Modules** (`require`, API 22). The path must start with `./` or `../` and end in `.luau`. It resolves
**relative to the file containing the `require` call**: inside `api/`, `require("./types.luau")` means
`api/types.luau`, and `"./api/types.luau"` would look for `api/api/types.luau`. `init.luau` has no special meaning
and there are no search paths. A module must return one non-nil value. Each module gets **its own global
environment**: globals it assigns are private to it, so the host never sees a callback defined in a module.
Each entry keeps its own module cache, so the same module required from two entries is two separate instances.
Circular requires fail.

**Shared state.** `noctalia.state` values are copied between VMs, so they must be plain data (strings, numbers,
booleans, nested tables of those, never functions). Treat a `get` result as a snapshot: change it, then `set` it
again. Every `get` and `watch` callback parses the whole value from JSON, so keep big ones small and don't `get` them
repeatedly. `get` returns `nil` until some entry has set the key, and a launcher or widget can load before the service's
first publish, so always default (`noctalia.state.get("data") or {...}`). A `watch` also fires in the entry that
did the `set` (`timer/service.luau` relies on this). State is in-memory only: it survives a service restart, but
is cleared when the plugin stops or the shell exits.

**Settings.** `noctalia.getConfig(key)` reads only keys declared in the manifest. An undeclared key logs a warning
and returns `nil`. Scopes:
- Root `[[setting]]` is plugin-level, seeded into **every** entry, and edited in Settings → Plugins (the gear).
  Anything a service needs goes here.
- `[[widget.setting]]` belongs to one bar-widget instance and isn't visible to other entries.
  `[[panel.setting]]` / `[[desktop_widget.setting]]` are the panel and desktop-widget equivalents.
- A setting with no `default` is `nil` until the user sets it, so guard before concatenating it
  (`"Bearer " .. nil` throws).
- Types are `string`, `string_list`, `string_map` (API 6), `bool`, `int`, `double`, `select` (`options` =
  `{ value, label_key }`), `file` (`extensions`), `folder`, `glyph`, `color`. Fields are `min`/`max`/`step`,
  `visible_when = { key, values = ["…"] }` and `advanced = true`.
- Labels are always `label_key`/`description_key` lookups into `translations/en.json`. Literal labels are
  rejected. Nest the JSON as objects (`{"settings": {"api_key": {"label": …}}}`), with lowercase single-segment
  keys and no dots inside a key. Script strings use `noctalia.tr(key, subst)` / `noctalia.trp(key, n)`.
- **When settings change:** widgets, desktop widgets and panels are rebuilt. A service that defines
  `onConfigChanged()` keeps running and sees the new values. One that doesn't is **restarted** (its top level runs
  again). Either way state survives, so key any cache by the settings it was fetched with.

**`plugin_api`** is the *minimum* host API level the plugin needs. Raise it when you use something newer, and not
before. `noctalia.d.luau` annotates most members. Manifest options and behaviours it doesn't annotate: 5
`dragSource`/`dropZone`; 6 `string_map`; 8 `dismiss_on_outside_click`; 9 **function closures as UI callbacks**
(before 9, only global-name strings); 10 `keyboard_focus`; 11 `persistent` panels; 13 `capture_keys` + `onKey`;
14 `[widget.actions]`; 17 `onEnable`, the `onExit` reason, and services starting on enable; 18 panel frame ticks;
21 `ui.markdown`, `submitOnEnter`, scroll follow props; 22 `require`; 24 argv form of `runAsync`; 30 panel `layer`;
32 `tooltip` on box/row/column/image. The full ledger is `plugin-api.json` in the docs repo.

**Luau, not Lua 5.4.** You get `+=`/`-=`/`..=`, backtick interpolation (`` `{n} tasks` ``), `if c then a else b`
expressions, `continue`, `//`, generalized iteration (`for k, v in t`), type annotations and
`export type`/`--!nonstrict`. There is no `goto` and no integer subtype. `os.time()`, `os.date()` and
`noctalia.formatTime()` are whole-second; `noctalia.nowMs()` is the only sub-second clock.

## Declarative UI, by surface

`ui.*` trees are retained: the host diffs each render and updates native controls in place, so re-rendering an
unchanged tree is cheap. Give list children a stable `key`.

| | bar widget (`render`) | desktop widget | panel |
| --- | --- | --- | --- |
| `button`, clickable `row`/`column`/`box`/`image` | yes | yes | yes |
| `toggle`, `slider` | yes | not documented either way | yes |
| Keyboard controls (`input`, `select`, `scroll`) | **no** | **no**: can't take focus | yes |
| Tooltips | yes | **no** | yes |
| Drag and drop, `openContextMenu`, `onKey` | no | no | yes |
| Ticks | `setUpdateInterval` only | `setWantsSecondTicks`, `setNeedsFrameTick` | same as desktop, while open |
| Size | bar thickness on the cross axis; one control tall | user-owned | manifest `width`/`height` (px or `"fill"`) |

- **Callbacks** take a function (API 9+, render-scoped: replaced on every render) or the *name* of a global.
  Arguments always arrive as strings: toggles get `"true"`/`"false"`, selects get the index, sliders the number as
  text. A closure captures its row, which is the easy way to give each list row its own handler. Named handlers
  are needed where a callback must outlive the render (a graph's teardown `onPointerLeave`).
- **Controlled vs. uncontrolled:** `toggle`/`slider`/`select` are value-driven, so pass the current value on every
  render. `input` is uncontrolled: `value` seeds it once, the host owns the text afterwards, and edits come back
  through `onChange`/`onSubmit`. Keep its `key` stable. `focus = true` only applies when the input is created.
- **Layout:** column/row/scroll stretch children across the cross axis by default, so pass `align = "center"` for a
  row of centered items. `opacity` fades the whole group; for a translucent background with opaque text use a
  translucent `fill` (`"surface_variant/0.6"`). Colors are palette roles (`primary`, `on_surface`, `error`,
  `outline`, …), a role with alpha (`primary/0.6`), or hex.
- **Bar widgets:** branch on `barWidget.isVertical()` (row vs. column). Once `render()` has run,
  `setText`/`setGlyph`/… do nothing. Inline controls take their own clicks; the widget-level `onClick` gets the
  rest of the capsule. **Middle click opens the widget's settings by default**, so `onMiddleClick` never fires
  unless the manifest declares `[widget.actions] middle = "none"`, and a user's gesture bindings override any
  callback. The timer plugin notes that `clearTooltip()` with no tooltip set crashed the entry, so track whether
  one is set.
- **Panels:** render in `onOpen` and again after every state change. Size is fixed by the manifest, and there's
  no runtime `setSize`. Manifest keys: `placement` (`attached`/`floating`), `position` (`auto`, `center`,
  `top_left` … `bottom_right`), `open_near_click`, `keyboard_focus` (`on_demand`/`exclusive`/`none`),
  `dismiss_on_outside_click` (set it `false` for credential prompts), `persistent`, `capture_keys`, `layer`.
  Open one from code with `noctalia.togglePanel("author/plugin:panel")`, which **takes no context**, so pass "what
  to open" through a state key first (quill uses a `pending_action` key). `panel-open <id> <context>` over IPC does
  carry context into `onOpen`.
- **Overlap and placement.** There's no absolute positioning, but two tricks cover it (both used in `day-view`):
  - A column of children that are each `H` tall with `gap = -H` stacks them all on the same spot (the community
    `cookie-clock` plugin does this). Later children paint over earlier ones. Put the click targets in the last
    layer, as the layers below it are untested for click-through.
  - Inside a layer, place a node at a y by putting a transparent `ui.box({ height = y })` above it. Every height
    has to be computed, so give every placed node an explicit `height`.
  - API 52 adds paint-only `translateX`/`translateY`/`scale`/`rotation` on every node, and `clip` on
    column/row. The host accepts them although `noctalia.d.luau` doesn't declare them yet.
  - Siblings with `flexGrow = 1` and no width do split a row evenly, even with labels of different lengths in them.
  - A label inside a `row` overflows instead of ellipsizing; one stretched across a column respects `maxLines`.
- **Layers** are created on `noctalia.layer.show(id)` and destroyed, runtime and all, on `hide`, so keep anything
  that must outlive a hide in state. A layer can't be dragged: the compositor never moves one, and nothing but
  `ui.pixelStream` (which needs a frame-streaming companion process) reports a held button. Move one by changing its
  `margins` with `configure`; a full-screen layer with a `ui.graph` filling it gets the pointer's position (the graph
  takes no clicks, so they reach an enclosing `onClick`). `update()` with `noctalia.setUpdateInterval` works in a layer. With `width` and
  `height` 0 and a corner anchor, the surface sizes to its tree and resizes when the tree does. With exclusive zone 0
  it stays out of the bar's reserved space. Manifest keys and `configure` are in `noctalia.d.luau` (`LayerProps`).
- **Desktop widgets** can't type, so anything that needs a text field opens a panel (`timer` and `quill` both do
  this). `ui.image` loads local files only, so `noctalia.download` remote images first.

## Launcher providers

- Manifest: `prefix` is a bare word: the user types `/` + prefix, so don't include the slash. `glyph` is the
  default row glyph (a Tabler name). Also `include_in_global_search`, `debounce_ms` (set it for network-backed
  providers), and `[[launcher_provider.category]]` (`label`, `glyph`) for grouping rows by their `category`.
  There is **no `icon` field** on `[[launcher_provider]]`.
- `onQuery(text)` gets the text after the prefix. **`launcher.setResults(query, results)` must echo that exact
  `text`**: late answers are matched to their query, and the newest wins. Publish a placeholder synchronously,
  then call `setResults` again from the async callback.
- Result rows: `{ id, title, subtitle?, glyph?, icon?, badge?, query?, score? }`. **`glyph` is a Tabler/Nerd-Font
  name; `icon` is an XDG themed-icon name**, so `"circle-plus"` belongs in `glyph`. `badge` replaces both.
- `onActivate(id)` closes the launcher unless it calls `launcher.setQuery(text)` (or the row set `query`), which
  rewrites the input and keeps the launcher open for drill-down. Rank local lists with
  `noctalia.fuzzyScore(pattern, text)`.

## Patterns worth copying

**A service owns the remote data; UI entries are thin clients.** This is how `timer`, `vikunja`, `quill` and
`umbriel-companion` are all built:
- The service fetches on `setUpdateInterval`, normalises the data, and publishes one snapshot key (vikunja's
  carries a `revision` counter that only bumps when the data actually changed).
- Clients `watch` the snapshot and render it. They never call the API themselves.
- Clients send commands by setting a command key to a table with a **unique `requestId`**, e.g.
  `{ action = "complete", taskId = …, projectId = …, requestId = "panel-7" }`. The service `watch`es that key,
  runs the request, then publishes a result key carrying the same `requestId` and refreshes the snapshot.
  Whether re-setting an identical value fires a watch isn't documented; the unique id sidesteps the question.
- The service also exposes the same actions over `onIpc`, which makes them scriptable and testable from the shell.

**HTTP.** Wrap `noctalia.http` once, the way `vikunja/service.luau`'s `apiRequestBase` does:
- **`HttpResponse.ok` is transport success only.** A 401 or 500 arrives with `ok = true`, so success is
  `res.ok and res.status >= 200 and res.status < 300`.
- `noctalia.http` returns `false` when the request wasn't accepted. Treat that as a failure; vikunja synthesizes a
  failed response for it ("http queue full"). Requests honour `[shell] offline_mode`.
- Errors thrown inside a callback only reach the log (`call to 'async http callback' failed`), so `pcall` the
  callback if a failure has to be shown to the user.
- Set `Content-Type: application/json` whenever there's a JSON body. `noctalia.json.encode` returns
  `(nil, err)` on failure, not an error.
- Headers are full `"Name: value"` lines. Use `noctalia.string.urlEncode` for query parameters.

**Persistence.** `noctalia.pluginDataDir()` is `~/.local/state/noctalia/plugins/data/<author>/<plugin>/`. Write
JSON there with `writeFile` + `json.encode`. **Never write under `noctalia.pluginDir()`**: for this repo that's
the git checkout itself, and for git-installed plugins it's a copy that gets overwritten on update.

**Subprocesses.** Use the argv form `noctalia.runAsync({ "cmd", arg, … }, cb)` (API 24) whenever any argument is
dynamic. The string form goes through `sh -c` and needs quoting. Without a callback, `runAsync` is a detached
fire-and-forget.

## Gotchas this repo has already hit

Each of these appears in `~/.cache/noctalia/noctalia.log`:
- `invalid argument #2 to 'notify' (string expected, got table)`: `notify`/`notifyError` take strings only.
  `tostring` or `json.encode` anything else.
- `require: cannot open '…/api/api/types.luau'`: a require path written relative to the entry instead of to the
  module containing it.
- `require path must be relative and end in .luau`: missing `./` or extension.
- `luau_load failed … Expected type, got ')'` and other parse errors in a module: a malformed annotation. Any
  parse error kills the whole entry at load, and luau-lsp flags these before the shell does.
- `invalid argument #1 to 'insert' (table expected, got nil)`: reading a state key or decoded field before anything
  set it.
- `attempt to modify a readonly table`: the `noctalia` table (and the other host namespaces) can't be patched,
  for instance to fake `calendarEvents` in a test. Wrap the plugin's own module function instead.

## Publishing (only if a plugin is ever submitted)

The store is `noctalia-dev/community-plugins` (official-plugins takes no third-party plugins). Its CI runs
`validate-plugins.py` from official-plugins, which is plain file inspection and safe to run here:
`python3 -I <official-plugins>/.github/workflows/validate-plugins.py --root .`. The rules beyond the manifest
basics:
- The plugin directory name must equal the part of the id after `/` (`ticktick-integration` already does).
- Required files are `README.md`, `thumbnail.webp` (960×540 WebP, ≤ 512 KiB) and `translations/en.json`.
- The README needs `# Title`, an intro, and `## Plugin` naming the id, every entry id and `/<prefix>` in
  backticks. It also needs `## Usage`, plus `## Settings` and `## Requirements` when applicable. Every panel needs
  its `noctalia msg panel-toggle …` command. No raw HTML.
- Launcher prefixes must match `^[a-z]+$`. **`tt-new` would fail this**, though the host accepts it.
- Every setting needs a `default`. `description` is ≤ 120 chars. `tags` come from a fixed list (`productivity`
  is on it). `version` is plain `MAJOR.MINOR.PATCH`, bumped on every change. Ship no symlinks and no
  obfuscated, minified or downloaded code. List external commands in `dependencies` and the README.

## The TickTick plugin

TickTick is a todo app with a developer API. Intended features:

1. **Add tasks from the launcher** (`/tt-new`, entry `ticktick-new`, `new_task.luau`). The typed text is parsed with
   TickTick's Smart Recognition rules, previewed in `onQuery`, and created on `onActivate`. *Working.*
2. **Desktop widget**: today's tasks, or the tasks of a chosen list. Users mark tasks done and ideally edit them
   from the widget. Since desktop widgets can't take keyboard focus, editing means opening a panel. *Not started.*
3. **Bar widget**: up to 2 tasks; clicking one marks it done. Editing is deliberately out of scope there.
   *Not started.*

Layout:
- `ticktick-service.luau` (`ticktick-update`) — service; every 5 minutes it fetches `GET /open/v1/project`,
  today's undone tasks (`POST /open/v1/task/undone` over today's local 00:00–23:59:59) and overdue ones, and
  publishes state key `data`, shaped `{ projects, project_names, today_tasks, overdue_tasks }` (`utils/types.luau`'s
  `PluginData`). Both task lists are sorted by `comes_before`: day by day, all-day tasks first within a day, then by
  time, with ties going to the higher priority, then the lower `sortOrder`, then the id. Today is the machine's
  local day, not the TickTick account's time zone.
  - Overdue means undone and **ended** before today. `POST /open/v1/task/filter` (`status = {0}`, `endDate` =
    yesterday 23:59:59) only bounds `startDate`, so `ended_before` drops tasks that started earlier but still run
    today. A multi-day all-day task's `dueDate` is the midnight *after* its last day; a single-day one has
    `dueDate == startDate` or none. The filter returns at most 200 tasks.
- `api/requests.luau` — HTTP calls (`get_projects`, `create_task`, `get_undone_tasks`, `filter_tasks`,
  `complete_tasks`) and `is_success(res)`, the 2xx check every caller should use instead of `res.ok`. Every
  request carries `Authorization: Bearer <api_key>`.
- `api/types.luau` — `Project`, `Task` (the Open API's Task schema; only `title` and `projectId`
  are required on create).
- `api/convert.luau` — `toTask(parsed, projects)`: `ParsedTask` → Task body. It resolves `~list` names to
  project ids and falls back to `"inbox"`. The docs only document the `inbox` alias on the filter/undone endpoints,
  so if no-list tasks ever go missing, look here.
- `smart_recognition/` — the parser (below). `plugin_api` is 22, for `require`.

The `api_key` plugin-level setting holds the user's TickTick API token and has no default. The service publishes
today's tasks (each keeps both `id` and `projectId`); for the widgets it still needs to grow the rest of the
"service owns the data" pattern above, a command key for complete/edit.

### TickTick Open API

Docs live at <https://developer.ticktick.com/docs#/openapi>, but that page is a docsify SPA: the server 404s every
path under `/docs`, so fetch the raw markdown at <https://developer.ticktick.com/docs/openapi.md>.

Base host `https://api.ticktick.com`, with every request carrying `Authorization: Bearer <token>`. The token is
either an OAuth2 access token (register an app at developer.ticktick.com/manage, then
`https://ticktick.com/oauth/authorize` → `/oauth/token`) or, for personal use, a token created in the TickTick
web app under avatar → Settings → Account → API Token. The `api_key` setting holds the latter.

| Purpose | Call |
| --- | --- |
| Create a task | `POST /open/v1/task` — `title` and `projectId` both required; returns the Task |
| List projects | `GET /open/v1/project` — `id`, `name`, `color`, `sortOrder`, … |
| One project + its undone tasks | `GET /open/v1/project/{projectId}/data` → `{project, tasks, columns}` |
| Tasks in a date range | `POST /open/v1/task/undone` — `startDate`/`endDate` required, range ≤ 14 days, `projectIds` optional (`inbox` for the inbox) |
| Richer queries | `POST /open/v1/task/filter` — project/date/priority/tag/kind/status filters, max 200 tasks |
| Complete | `POST /open/v1/project/{projectId}/task/{taskId}/complete`, no body; batch `POST /open/v1/task/completeTasks` (≤ 50, one project, defaults to the inbox) |
| Edit | `POST /open/v1/task/{taskId}`; delete `DELETE /open/v1/project/{projectId}/task/{taskId}` |
| User's time zone | `POST /open/v1/preference` → `{ timeZone }` (IANA), for the Task's `timeZone` field |

Also available: `/task/move`, `/task/batch`, `/task/completed`, `/task/search`, comments, and
project/group/column CRUD.

`ParsedTask` was built against the Task schema and maps onto it field for field: `priority` (None `0`, Low `1`,
Medium `3`, High `5`), `reminders` as a `TRIGGER:` array, `repeatFlag` as an RRULE, `tags`, `isAllDay`, and
`dueDate`/`startDate` in `yyyy-MM-dd'T'HH:mm:ssZ`, which is exactly what `momentToIso` emits. Task `status` is `-1`
abandoned, `0` normal, `2` completed. `repeatFrom` (`0` original date, `1` completion date, `2` calendar; the
server defaults to `2`) only matters alongside `repeatFlag`.

Two consequences: creating a task **requires a project id**, so `~list` resolves through the cached name → id map;
and completing a task needs its `projectId` as well as its id, so whatever the widgets cache must keep both.

### The Smart Recognition parser

`ticktick-integration/smart_recognition/` parses quick-add text the way TickTick's Smart Recognition does: dates,
times, ranges, repeat rules as RRULEs, early and postponed reminders. It also handles three markers TickTick's help
page doesn't document: `!priority`, `#tag`, and `~list` / `^list`. `init.luau` is the parser's entry point
(required by its full path; the name is not special to the host). The service also requires `calendar.luau`
directly, for `isoToEpoch` and the local-day bounds. Its header comment is the syntax reference, because the
help page's own tables are images.

- `calendar.luau` — the `Moment` type and all date math. It deliberately avoids `os.time(table)`, whose local-vs-UTC
  reading is host-dependent; everything goes through days-from-civil instead. Moments are local wall time.
- `scanner.luau` — the working text. Recognising a token blanks its span out of both the original-case and
  lowercased copies **with spaces of the same width**, so every extractor's indices stay valid and whatever
  survives becomes the task title. Don't change this to deletion.
- `vocabulary.luau` — word tables. `markers.luau`, `dates.luau`, `times.luau`, `repeats.luau`, `reminders.luau` —
  one module per family of rules.
- `init.luau` — the `ParsedTask` type, the shared `plan` contract (documented above `resolve`), `resolve`, and
  `parseTask`.

Two invariants to know before editing rules:
- **Extractor order is load-bearing** and lives in `parseTask`: markers → repeats → reminders → dates → times →
  resolve. Early reminders must run before delays ("remind 3 mins earlier" would otherwise read as "3 mins later"),
  and repeats before dates ("every 6 march" before "6 march").
- **Rule tables are ordered specific → general.** A rule's `fn` returns `true` only when it consumed something;
  returning `false` lets the scan continue with the next match or rule. That's how a pattern like
  `every%s+(%d+)%s*(%a+)` rejects "every 6 march" and lets the yearly rule have it. Adding a rule usually means
  inserting it in the right place, not appending.

Resolution is "next effective", matching TickTick: a time already past today rolls to tomorrow, a weekday rolls a
week, a day-and-month rolls a year, and a date the user spelled out in full stays put. `plan.dateKind` carries
that distinction.

## Testing

There is no test runner and no `luau` binary on this machine; `lua5.4` and `luac5.4` are installed. Pure logic
(the parser, `api/convert.luau`) can still be exercised:
1. Strip the Luau-only syntax: `export type` blocks, `: T` annotations (including function types like
   `(HttpResponse) -> ()` and annotated loop variables `for i, p: T in`), and `+=` / `-=` / `..=`.
2. Run the result under `lua5.4` with a `require` shim that resolves `./x.luau` **relative to the requiring
   file's directory** (as the host does) to the stripped `.lua`, plus empty `launcher` and `noctalia` globals.
3. Backtick strings and `if … then … else` expressions have no Lua 5.4 equivalent. A module that uses them needs
   those spots rewritten in the stripped copy.

`luac5.4 -p` on a stripped file is a cheap syntax check. Anything that touches the host API has to be verified by
reloading in the shell.

Faster for Luau-heavy modules: test them in the shell's own runtime. Add a temporary `[[service]]` entry (say
`selftest.luau`) that requires the modules, checks results and `noctalia.log`s a summary. `config-reload` and
enabling the plugin run it, and the summary lands in the log. Give it an `onIpc` to drive the UI entries through state
keys too. Remove the file and the manifest entry before committing.

To see a change, open the entry and screenshot it: `noctalia msg panel-open <id>`, `grim -g "0,0 1920x1080" out.png`
(the left output; the right is at x 1920), `panel-close`, then crop with `magick`. A desktop widget can be previewed the
same way through a temporary `[[panel]]` whose entry is `sed 's/desktopWidget\.render/panel.render/'` of the widget
script. There's no way to click from here (no `ydotool`), so clicks have to be checked by hand.

## Conventions

**Prefer several small commits over one large one.** Split work along its natural seams — a formatting or data fix,
a new feature, and a docs change are three commits, not one — and commit them in an order where each stands on its
own. History here is linear on `main`; a topic branch just gets rebased and fast-forwarded back, so that is where
commits end up.

Luau files start with `--!nonstrict`, indent with 2 spaces, and separate sections with `-- ── name ───` banners.
Requires are explicitly relative **and include the extension** (`require("./calendar.luau")`), resolved from the
requiring file's directory.

Names say whether something is shaped by the TickTick Open API or is the plugin's own. `api/types.luau` is
required as `api_types` and `utils/types.luau` as `internal_types`, never as a bare `types`. A variable holding API
data carries an `api` prefix (`api_task`, `api_projects`; `apiTask` in camelCase files). Internal values are named
for what they are (`parsed` for a `ParsedTask`, `plugin_data` for `PluginData`).
