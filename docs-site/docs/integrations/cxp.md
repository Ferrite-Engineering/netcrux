# CXP integration reference

**CXP**, the Cross-Tool eXchange Protocol, is how the EDACrux tools talk to
each other on your machine. Click a net in NetCrux and the matching
signal lights up in WaveCrux; ask WaveCrux to highlight a scope and
NetCrux navigates there. For the user-level overview, see
[Cross-probe & the suite](../integrations.md).

This page is the integration reference: the transport, the discovery
model, the exact message vocabulary NetCrux speaks, and the path formats
that make interop work. The protocol itself is specified at
[edacrux.app/cxp](https://edacrux.app/cxp).

## At a glance

| | |
| --- | --- |
| Transport | TCP, newline-delimited JSON, bound to `127.0.0.1` |
| Default port | `54323` (WaveCrux is `54322`, LintCrux `54324`, SimCrux `54325`) |
| Protocol version | `1.1` |
| Discovery | A shared per-peer manifest directory |
| Default state | **Enabled** |
| Scope | Localhost only. There is no remote or LAN mode. |

## Turning it on

`Settings → CXP Cross-Probe`:

- **Enable CXP server**, on by default. Cross-probe is a suite-defining
  capability and is meant to work without setup.
- **CXP port**: default `54323`, any value from 1 to 65535. The port is
  applied when you press Enter, and the server restarts on it. From
  NetCrux 1.2 the change takes effect at once, with no relaunch.
- **Request attention on cross-probe**, on by default. Bounces the dock
  icon (or flashes the taskbar) when a peer's cross-probe is acted on. It
  never steals focus.
- **Bring the target forward on a directed cross-probe**. When you
  cross-probe to one named app, that app comes to the front. Both apps need
  this on. A broadcast selection never brings an app forward.
- **Broadcast selection automatically**, on by default. Announces your
  selection to connected peers as you select. When off, only explicit
  sends from the Cross-Probe panel go out.

The last two are disabled while the server is off. The same section shows
the server status (**Running on port 54323** or **Stopped**) and the
connected-peer count.

`Settings → Editors → Editor command (open source)` is the command NetCrux
runs when a peer asks it to open a source location. Default
`code -g {file}:{line}`. Tokens `{file}`, `{line}` and `{column}` are
substituted (`{column}` defaults to 1). Leave it empty to refuse
source-open requests.

Turning the server off, or changing the port, stops the server and removes
NetCrux's discovery manifest.

## Discovery

There is no service registry and no broadcast. Every Crux tool writes a
small JSON manifest into a **shared directory** and watches that
directory for its peers.

| Platform | Manifest directory |
| --- | --- |
| macOS | `~/Library/Application Support/crux/cxp/peers` |
| Linux | `${XDG_DATA_HOME:-~/.local/share}/crux/cxp/peers` |
| Windows | `%APPDATA%\crux\cxp\peers` |

Each file is `<peer_id>.json`:

```json
{
  "identity": {
    "peer_id": "netcrux-4711-1758210000000",
    "product_name": "netcrux",
    "product_version": "0.1.0",
    "capabilities": []
  },
  "host": "127.0.0.1",
  "port": 54323,
  "started_at": 1758210000000
}
```

NetCrux rewrites its manifest every 30 seconds as a liveness heartbeat,
scans the directory every 2 seconds, and prunes peers whose manifest has
gone stale for 5 minutes. Quitting the app does not delete the manifest;
peers drop it as soon as they see the process is gone (on Linux and macOS),
or when it goes stale (on Windows).

NetCrux **dials manifests that already exist**. It does not launch peers.
If WaveCrux is not running, nothing happens: start it and NetCrux picks
it up within a couple of seconds. Failed dials are retried every 5
seconds with backoff.

## Message vocabulary

CXP defines: `hello`, `hello_ack`, `goodbye`, `subscribe`,
`unsubscribe`, `notify_selection`, `request_highlight`,
`request_highlight_ack`, `request_open_source`,
`request_open_source_ack`, `request_open_artifact`,
`request_open_artifact_ack`, `error_response`, and from revision 13
`notify_cursor`, `request_signal_values` and `request_signal_values_ack`
([values at the waveform cursor](#signal-values)).

Every message is one JSON object on one line:

```json
{"cxp_version":"1.1","message_id":"…","from":"netcrux-4711-…","kind":"notify_selection","payload":{…}}
```

A peer whose major version differs is refused: the server answers with an
`error_response` with code `unsupported_version` and closes the link. Minor
differences are accepted.

### What NetCrux sends

| Kind | When | Payload |
| --- | --- | --- |
| `hello` / `hello_ack` | Link setup | `identity` (plus `in_reply_to` on the ack) |
| `goodbye` | When NetCrux tears down a link it dialed | `reason` |
| `subscribe` | After the handshake on every link NetCrux dials | The non-control kinds: `notify_selection`, `request_highlight`, `request_open_source`, `request_open_artifact`, their acks, and `error_response` |
| `notify_selection` | Whenever the selection changes, while **Broadcast selection automatically** is on | `elements[]` (`{kind, path}`), `display_name`, and `metadata` carrying `netcrux.scope_path` and, with a design loaded, `crux.design_id` |
| `request_highlight` | When you press **Send selection to this peer** in the Cross-Probe panel | The selected element, `display_name`, `metadata` as above |
| `request_highlight_ack` | Reply to an inbound highlight | `in_reply_to`, `honored`, optional `reason` |
| `request_open_source_ack` | Reply to an inbound source-open | `in_reply_to`, `honored`, optional `reason` |
| `request_open_artifact_ack` | Reply to an inbound artifact-open | `in_reply_to`, `honored`, optional `reason` |

An empty selection is not broadcast, and a multi-select sends only the
primary element. NetCrux never sends `request_open_source`.

### What NetCrux receives and acts on

| Kind | Element kind | Effect |
| --- | --- | --- |
| `request_highlight` | `scope` | Walks the hierarchy tree and navigates to that scope. |
| `request_highlight` | `net` | Looks the net up by name in the current scope and selects the whole wire. |
| `request_highlight` | `instance`, `port` | Validated against the current scope's graph, then selected. |
| `request_highlight` | `signal`, or a `net` / `instance` / `port` that did not resolve exactly | Matches the last path segment against the current scope's nets, then boundary ports, then cells. |
| `request_highlight` | `source` naming a line or a range, `<file>:<line>[-<line>]` (from NetCrux 2.1) | Selects and frames the cells those lines became. See [Show in Schematic from a source line](#show-in-schematic). |
| `request_highlight` | `source`, any other form | Opens the location with your configured editor command. |
| `request_highlight` | `marker`, `rule`, `test`, `breakpoint`, unknown | `honored: false` with a reason. Never throws. |
| `notify_selection` | first `signal` / `instance` / `port` / `net` that resolves | Selected exactly as for `request_highlight`. No ack: `notify_selection` is fire-and-forget. |
| `request_open_source` | – | `{file_path, line, column?}` handed to the editor command. |
| `request_open_artifact` | – | `kind: source` loads that one HDL file into the active tab. `kind: project` (from NetCrux 1.1) opens a `.netcrux-project`, a `<design>.crux-project` manifest or a `.f` filelist through the project loader into the active tab, so a multi-file design arrives with its source list, top module, defines and include paths. Any other kind, and a `project` file NetCrux cannot read as a project, is `honored: false` with a reason. |

When an element does not resolve and the message carries a `crux.design_id`
that the suite's shared workspace maps to a design source, NetCrux opens
that design and acks `honored: true` with the reason
`opened design source from the shared workspace`.

Refusal reasons are returned verbatim, in English, and are worth knowing
when you are debugging an integration: `No active tab`, `No design loaded`
(scope requests only), `Scope <x> not found in current design`,
`Element <x> not found in current design`, `Could not resolve element
path`, `Unsupported element kind <kind>`, `No editor command configured.`,
`Editor exited with code <n>.`, `Failed to launch "<exe>": <message>`.
From NetCrux 1.2 no reason repeats a path: the two "not found" reasons read
`the scope was not found in the open design` and `the element was not found
in the open design`.

### Formal and implementation-flow results (from NetCrux 1.2) {#formal-flow}

From NetCrux 1.2, NetCrux also acts on what SimCrux's formal verification and
implementation-flow results send, and advertises the kinds as
`cxp.accepts:cell`, `cxp.accepts:property` and `cxp.accepts:timing_path`.

| Kind | Element kind | Effect |
| --- | --- | --- |
| `request_highlight` | `signal` or `net` whose path starts with the top module | Found in the scope the path names, which is then shown. It is never matched by its last segment in another scope; a name that is not there is `honored: false`. |
| `request_highlight` | `signal` or `net` naming the start or end register of the timing path received last, while that path is still selected | The path stays selected, the register becomes the primary selection, and the view is framed on it. Any change of selection in between makes it an ordinary highlight. |
| `request_highlight` | `signal` with `formal.property_kind` or `formal.property_label` | A formal property's failing signal: selected, and its one-step fanin drawn. NetCrux Pro's cone of influence widens it. |
| `request_highlight` | `cell` | Selected by its netlist name in its scope and centered. |
| `request_highlight` | `property` | The cone of every signal the property reads, a NetCrux Pro feature. Open core answers `honored: false` and says so in a message. NetCrux reads the property only from a source file of the design you have open. |
| `request_highlight` | `timing_path` | `honored: false`: a timing path's id is opaque, so NetCrux acts on the registers that travel beside it in a selection. |
| `notify_selection` | `timing_path` with `signal` and `source` elements | The path's registers are highlighted together in the endpoint's scope, and the Inspector shows **Timing path from SimCrux**: how the registers were mapped (nearest register, statement, always block or unmapped, exactly as sent), the start and end registers, which of them are in another scope or not in this design, and the statements. **Dismiss** removes it. It lands in the tab that is active when it arrives. |
| `request_open_artifact` | `flow_run`, `timing_report` | Read by NetCrux Pro. The path must be absolute and name a directory (a run) or a file (a report); open core answers `honored: false` and says so in a message. |

On a register, the schematic menu also offers **Show timing paths through
this register**, beside **Cross-probe to**. It sends SimCrux the register's
RTL name as a `signal`, and SimCrux shows the paths through it. It is free in
every edition. With no SimCrux running it is disabled and its tooltip says to
start SimCrux.

Each NetCrux window announces the name of the design in its active tab, so
another product's **Cross-probe to** menu can tell two NetCrux windows apart.

### Show in Schematic from a source line (from NetCrux 2.1) {#show-in-schematic}

A `request_highlight` whose element is a `source` naming a line or a range
asks NetCrux what those lines became:

```json
{ "kind": "request_highlight", "payload": { "element": { "kind": "source", "path": "rtl/alu.v:12-18" } } }
```

The path is `<file>:<line>[-<line>]`: the file relative to the project root,
or absolute, with `/` separators, lines counted from 1, both ends included.
`<file>:<line>:<col>` is read as that line. NetCrux selects every cell whose
Yosys `src` attribute (or, for a gate-level netlist, the line the native
reader recorded) covers one of the lines, shows the scope they are in and
frames them. A statement written over several lines is found from any of its
lines, and a cell synthesis merged from several statements from any of them.
It works in every edition. This is what VS Code's **Show in Schematic** sends,
and what the [source pane](../source-and-inspection.md#source-pane)
does inside NetCrux Pro.

The file is matched against the files the design's `src` attributes name: by
its trailing path segments, so `rtl/alu.v` finds `/work/rtl/alu.v`. NetCrux
opens no file for this request. A relative path is only ever compared with
the design's own sources; an absolute path has to lie inside a directory you
have open, as an editor path does; a path with `..` is refused.

| Answer | When |
| --- | --- |
| `honored: true` | The cells were selected. When the lines also became cells of another module, the reason says `some cells from those lines are in other modules`: one scope is shown at a time. |
| `honored: false`, `no cell of the open design comes from those lines` | Nothing on the schematic comes from those lines: a comment, a declaration, a file that is not part of the design. The selection is left as it was. |
| `honored: false`, `the file names more than one source of the open design` | The path matches two files of the design (two `alu.v` in different directories). Send a longer path. |
| `honored: false`, `No design loaded` or `No active tab` | Nothing to look the lines up in. |

A `source` sent as a `file://` URI, or as a path with no line, still opens in
your editor.

### Values at the waveform cursor (from NetCrux 2.1) {#signal-values}

`View → Show Values from WaveCrux` draws, on the schematic of the active tab,
the value each wire carries at the time cursor of a WaveCrux window showing
the same design's waveform. It is off until you turn it on, each tab keeps its
own choice, and it is free in every edition. It uses three messages of CXP 1.3
revision 13:

| Kind | Direction | What NetCrux does |
| --- | --- | --- |
| `notify_cursor` | WaveCrux → NetCrux | Follows the cursor of a WaveCrux that advertises `request_signal_values` and names this tab's design in `design_id`. A cursor that names another design, or none, is not followed. `time: null` removes it. |
| `request_signal_values` | NetCrux → WaveCrux | Asks, once the cursor comes to rest, for the named nets the schematic draws in the scope on screen: `net` elements with paths `top.<instance path>.<net>`, the nets on screen first, at most 256 per request and one request at a time. It sends back the cursor's `trace_id` and `design_id`, the `root` WaveCrux last answered with, and `radix_hint: hex`. |
| `request_signal_values_ack` | WaveCrux → NetCrux | Each `known`, `x` or `z` value is drawn beside its wire. A bus value is shown in the radix WaveCrux returned (`'h0f`, `'b0101`, `'o17`, decimal unmarked). `unknown_path`, `ambiguous_path` and `unavailable` draw nothing. |

The status bar reads **Values from WaveCrux at 41250 ps**, with the time
WaveCrux's answer names (not the time NetCrux asked for), or **Waiting for a
WaveCrux cursor on this design**. NetCrux never shows values that may be
stale: an answer to an older request is dropped, and every value disappears at
once when WaveCrux quits or removes its cursor, when you move to another scope,
or when WaveCrux declines a request. `File → Export SVG` includes the values
and the caption **Signal values from WaveCrux at 41250 ps**; `netcrux render`
has no WaveCrux to ask and draws no values.

## Path formats: the interop contract {#path-formats}

This is the part another tool has to get right.

| Element kind | Canonical path |
| --- | --- |
| `instance` | `top.parent.cellName` (inbound also accepts a trailing `:cell`) |
| `port` | `top.parent.cellName.portName`; a boundary port is `top.parent.portName` |
| `net` | `top.parent.netName`; an anonymous wire is `top.parent:net:<edgeId>` |
| `scope` | `top.parent.cellName` |
| `source` | `file:///abs/path.v#L<line>[:C<column>]`, opened in your editor |
| `source` (from NetCrux 2.1) | `<file>:<line>[-<line>]`, relative to the project root, or absolute: [shown on the schematic](#show-in-schematic) |
| `signal` (from NetCrux 1.2) | `top.parent.netName`, an RTL name |
| `cell` (from NetCrux 1.2) | `top.<flat cell name>`, as the netlist names the cell |
| `property` (from NetCrux 1.2) | `<file>:<line>[:<col>]`, relative to the project root |
| `timing_path` (from NetCrux 1.2) | `<run id>/<rank>`, opaque |

From NetCrux 1.2 a name with a `.` or `/` in it is written as a Verilog
escaped identifier, `top.\cnt.q ` (a backslash, the name, a space), and read
back as one name. A Yosys `$`-name is always the last segment, and a
generate-block index such as `gen_lane[1]` stays on its segment.

A selected register or flip-flop cell is sent as a `net` named after its
output (the RTL register name), because that is the name a waveform carries.

NetCrux always **emits** `.` as the hierarchy separator. It **accepts**
both `.` and `/` on the way in. `source` paths are exempt from separator
normalization.

`display_name` is the net name for a named wire or a register, the cell id
for an instance, the port name for a port, and `net_<netId>` for an
anonymous wire.

## Cross-probing from the canvas

From NetCrux 1.2 every suite product sends a cross-probe the same way.

- **Right-click an element** in the schematic and choose **Cross-probe to**.
  The submenu lists each running product (WaveCrux, NetCrux, LintCrux,
  SimCrux); a product running in several windows lists them as `WaveCrux 1`,
  `WaveCrux 2`, oldest first. The element you right-clicked is the one sent,
  not the current selection. With no peer running the entry reads
  **Cross-probe to (no peers running)** and is disabled.
- **`View → Cross-Probe Selection…`** (`Cmd/Ctrl+Shift+Enter`, or the command
  palette) sends the current selection. With one product running it sends at
  once; with several it opens the same list at the selection. The shortcut is
  ignored while a text field has focus, and plain `Enter` still pushes into the
  selected instance.

The result is reported as a short message and announced to screen readers: sent,
refused with the peer's reason, no answer, peer gone, or nothing selected. An
organization allowlist, when one is set, removes the products it excludes from
every one of these lists.

## The Cross-Probe panel

`View → Show Cross-Probe Panel` (`Cmd/Ctrl+Shift+X`, or the toolbar button)
toggles the **Cross-Probe** dock tab. It shows:

- **Cross-probe server is offline.** when the server is not running.
- **Connected peers**: every connected peer as product name and version over
  its peer id (from NetCrux 1.2 the toolbar badge counts connected peers, not
  discovered ones), each with a **Send selection to this peer** button that sends a
  `request_highlight` for whatever is selected right now. From NetCrux 1.1
  the targeted send is free in every edition and the button carries no tier
  badge.
- **Unreachable peers**: persistent warnings for peers that could not be
  reached.
- **Recent events**: a rolling log of the last 50 events: inbound messages,
  peer presence changes, and your panel sends. **Clear events** empties it.

!!! warning "What the event log does not show"
    Automatic `notify_selection` broadcasts are not logged. If a peer never
    appears, check `Settings → CXP Cross-Probe` for **Running on port 54323**
    and that nothing else holds that port.

## Walkthrough: NetCrux ↔ WaveCrux

1. Start both apps. Leave `Settings → CXP Cross-Probe → Enable CXP server`
   on in each.
2. In NetCrux, open the Cross-Probe panel (`Cmd/Ctrl+Shift+X`). Within a few
   seconds WaveCrux appears in the peer list.
3. Load a design in NetCrux and the matching trace in WaveCrux.
4. Click a net in the NetCrux canvas. NetCrux broadcasts a
   `notify_selection` with the canonical net path and the scope path in
   `metadata`.
5. From WaveCrux, ask NetCrux to highlight a scope. NetCrux navigates the
   hierarchy and acks `honored: true`; if the scope is not in the loaded
   design it acks `honored: false` with the reason.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No peers ever appear | Is the server enabled in both apps? Does the manifest directory exist and contain a `.json` per running app? |
| Peer appears, selections do not follow | Is **Broadcast selection automatically** on in the sending app? NetCrux acts on inbound `notify_selection` only when the element resolves in the current scope. |
| Highlight is refused | Read the `reason` on the ack: usually "No design loaded" or a path that does not exist in the current scope. |
| Source-open does nothing | `Settings → Editors → Editor command (open source)` is empty, or the command is not on `PATH`. The command is split on whitespace before `{file}` is substituted, and there is no shell or quoting: a file path with spaces is passed intact, but an editor executable path with spaces cannot be configured. |
| Works on desktop, not in the browser | Web builds cannot open TCP sockets. CXP is desktop-only. |
