<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon_256x256@2x.png" alt="BetterConsole app icon" width="160">
</p>

# BetterConsole

**Console.app's log stream, with filters you can actually read, write, save and share.**

BetterConsole is a macOS log viewer for developers. It streams live logs from your Mac, booted
simulators, and iPhones and iPads over USB or Wi‑Fi, and opens log files too. It does one thing
Console.app does, streaming logs, and does it a lot better. It also keeps your Mac's crash
reports one click away, and an AI client like Claude Code can drive it for you.

![BetterConsole's main window: the device sidebar, the filter bar with bubbles, the log list and the message detail](screenshots/main_win.jpg)

## Why BetterConsole

I spend a lot of my day in Console.app, watching my Mac, a simulator and the phone on my desk.
Streaming works fine. Filtering is where the time goes: rebuilding the same queries by hand, a
one-line search field that scrolls out of sight, never knowing whether two tokens mean AND or OR,
saved searches I can't read or share, and rules like "this process and this subsystem, but no
debug messages" that are hard or impossible to express.

BetterConsole keeps what Console gets right (the token field and right‑click Show/Hide) and
fixes the rest.

![Right-clicking a message: Copy Process, and Hide or Show everything with the same process, PID, library, thread, subsystem, category, type or activity](screenshots/main_win_context_menu.jpg)

## Better than Console

### 🔎 Filtering

- **See how your filter combines.** Every pair of bubbles says **or**, **and** or **not**.
  No more guessing.
- **Filters that wrap, not scroll.** Long filters flow onto several lines, all visible at once.
- **A real filter editor.** Nested groups (All of, Any of, None of, Not all of) in a visual
  builder, side by side with the same filter as text. Edit either; the other follows.
- **Regex on any field.** Process, subsystem, message, PID, even Type.
- **Compare, don't just match.** `Type at least Error`, `PID > 500`, time ranges like
  `21:45:30–21:46:00`, even across midnight.
- **Switch conditions off** with a checkbox instead of deleting them.
- **Live preview.** "Would match 1,204 of 98,310 messages" updates as you type.
- **Reuse filters inside filters.** Link a saved "Noise" filter wherever you need it; edit it once,
  everything follows.
- **Undo everything.** ⌘Z works across the builder, the text and imports.

![The filter editor: nested groups in the builder on the left, the same filter as predicate text on the right, and the live match count at the bottom](screenshots/editor.jpg)

Everything the editor can do is in the [filter editor documentation](App/Resources/FilterEditorHelp.html),
also built into the app under **Help ▸ Editor Documentation**.

### 🤝 Speaks Apple's language

- **Xcode and `log` predicate syntax.** The editor's text is the predicate language
  `log stream --predicate` and Xcode's console use.
- **Copy as log predicate.** One click gives you a command‑line ready predicate; parts only
  BetterConsole understands are highlighted and left out.

### 💾 Save and share

- **Filters are files.** Export as readable predicate text (`.bcfilter`) or JSON, keep them in a
  repo, send them to a colleague. Linked filters travel in the same file.
- **Named filters, one click away.** A dropdown of saved filters, with "(Edited)" when what you
  see isn't what's saved.
- **Each device remembers its filter.** Mac, simulator and phone each keep their own, across
  relaunches.

### 📱 Devices

- **iPhone and iPad over USB or Wi‑Fi.** USB first; unplug the cable mid-stream and it carries
  on over Wi‑Fi, in the same list, with no gap.
- **Simulators appear on their own** as you boot them.
- **Unplugged isn't gone.** A device's row and logs stay; streaming resumes when it's back.

### 📄 Log files

- **Save Logs (⌘S)** writes what's on screen, filter applied, to a `.log` file. No need to
  select everything first.
- **Open `.log` files** in their own window with the full filter toolbox. BetterConsole's own
  format, `log show` output, syslog, JSON lines and plain text are parsed into process,
  subsystem, category and message on a best‑effort basis.

![Two saved .log files open in their own windows, each with its own filter, beside the main window](screenshots/multi_file_window.png)

### 💥 Crash reports

- **One row per app.** Diagnostics ▸ Crash Reports in the sidebar lists every app that has
  crashed on this Mac, with its crash count and last crash; expand a row for its reports,
  newest first, and select one to read it beside the list. Older reports macOS has moved to
  `Retired` are included; analytics and other noise are not.
- **Always current.** The folder is watched, so new reports appear and ones deleted elsewhere
  disappear within about a second.
- **A bell per app.** Turn it on and a new crash of that app posts a notification while
  BetterConsole is running; clicking it opens the report, even from a cold launch.
- **Clean up** an app's reports from the context menu; they go to the Trash, not into thin air.
- **Open `.ips` and `.diag` files** from Finder or File ▸ Open… in their own report window.

### 🤖 AI integration

- **Let Claude Code (or any MCP client) drive the app**: write and apply filters, start and
  stop streams, then hand it the logs you were looking at to analyse.
  [More below](#ai-integration-mcp).

### ⚡️ Fast, and honest under load

- **Tens of thousands of messages a second**, in an `NSTableView` built for it.
- **Filter changes never freeze the window.** Stored messages are re‑checked in the background,
  newest first, so what you're looking at appears first. Nothing is thrown away.
- **Dropped messages are counted**, never lost silently.
- **One memory cap you control** (default 4 GB); the oldest messages go first.

## AI integration (MCP)

BetterConsole can let an AI client, such as Claude Code, drive it over the
[Model Context Protocol](https://modelcontextprotocol.io). You stay in the app; the AI shapes
what it shows. For example:

> "Filter my iPhone to MyApp's errors and start listening."
> *(you reproduce the bug, then stop the stream)*
> "Grab the logs and tell me what happened."

The AI writes a predicate, saves and applies the filter, starts the stream and switches the
sidebar to that device (without bringing the window forward). At the end it saves the rows
you're looking at to a `.log` file and reads that file.

**Turn it on:** Settings ▸ AI Integration ▸ *Allow AI clients to control BetterConsole*, then
**Copy Connect Command** and run it in a terminal. It looks like this:

```bash
claude mcp add --transport http betterconsole http://127.0.0.1:47823/mcp --header "Authorization: Bearer <token>"
```

Any client that speaks MCP's Streamable HTTP transport works the same way: the URL above plus
the `Authorization` header.

**Tools:** `list_devices`, `start_stream`, `stop_stream`, `clear_logs`, `count_matches`,
`save_logs`, `list_filters`, `get_filter`, `create_filter`, `update_filter`, `rename_filter`,
`delete_filter`, `apply_filter`, `set_device_predicate`, `import_filters`, `export_filter`.
Log text never travels through MCP: `save_logs` writes a file (by default to
`~/Library/Application Support/BetterConsole/MCP Exports/`) and returns its path.

**Safety:** off until you turn it on; listens on `127.0.0.1` only, so other machines can't
reach it; every request needs the token, and requests from web pages (a foreign `Origin` or
`Host`) are refused. Idle connections are closed after 10 seconds, at most 32 at a time. **Regenerate Token** cuts off every client that has the old one. Your AI client
still asks you before it runs a tool, as usual.

`scripts/mcp-smoke.sh` exercises the whole flow from the command line
(`PORT=47823 TOKEN=<token> scripts/mcp-smoke.sh`).

## At a glance

| | Console.app | BetterConsole |
|---|---|---|
| How tokens combine | Implicit | Shown between every bubble |
| Long filters | One scrolling line | Wrapping bubbles, plus a full editor |
| Nested rules (A and B) or C | ✗ | ✓ |
| Regex on any field | ✗ | ✓ |
| Type, number and time comparisons | ✗ | ✓ |
| Live match count while editing | ✗ | ✓ |
| Saved filters you can read and edit | ✗ | ✓ |
| Share filters as files | ✗ | ✓ `.bcfilter` / JSON |
| `log` / Xcode predicate syntax | ✗ | ✓ |
| Save visible logs to a file | Select all first | ⌘S |
| Open and filter `.log` files | ✗ | ✓ |
| Crash reports | One mixed list | Per app, with alerts |
| AI client can drive it (MCP) | ✗ | ✓ |
| Memory limit | No setting | One cap you set |

## A filter, written down

```
// BetterConsole filter
// version: 1
// name: DDG Errors
process ==[c] "DuckDuckGo"
AND messageType >= error
AND NOT filter == "Noise"

// filter: Noise
subsystem BEGINSWITH[c] "com.apple."
```

Readable, diff‑friendly, and (apart from the `filter ==` link) ready for
`log stream --predicate`.

## Sources

- **The Mac**
- **Booted simulators**
- **iPhones and iPads**, over USB or Wi‑Fi
- **Log files**, from File ▸ Open… (⌘O), Open Recent, or Open With in Finder.
- **Crash reports** in `~/Library/Logs/DiagnosticReports`, and `.ips` / `.diag` files you open.

## Requirements

- macOS 26 or later
- Xcode 27 with the iOS platform installed (for simulators)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46 or later, if you change `project.yml`

## Privacy

BetterConsole sends nothing anywhere. It talks only to your own devices: to iPhones and iPads
over Wi‑Fi it connects directly on your local network, so macOS asks for Local Network access
the first time. USB‑only use never needs it. Logs stay in memory and are gone when you quit,
unless you save them. Crash reports are read where macOS keeps them. Saved filters live in
`~/Library/Application Support/BetterConsole/` and leave that folder only when you export them.

The MCP server is off unless you turn it on, and listens only on this Mac. Once it's on, the
AI client you connect can read the logs it saves, and those go wherever that client sends
them (for Claude Code, to Anthropic's API).

## Contributing

Anyone can contribute: fork the repo, make your change and open a pull request. Bug fixes, new
features, docs and ideas are all welcome.

## License

BetterConsole is licensed under the [Apache License 2.0](LICENSE). Use it, change it and share
it freely; copies and derivative works must keep the licence and the credit in [NOTICE](NOTICE).
