# NetCrux for coding agents

NetCrux reads a hardware design the way Yosys elaborates it and answers
questions about its structure from the command line or over the Model Context
Protocol. This file is for an agent, and for the person who configures one:
when to call NetCrux, how to read what it returns, and how to cite it so a
person can check the answer.

## Starting the server

```
netcrux mcp --root <project directory>
```

The server speaks MCP over stdin and stdout. Every path a tool receives must be
inside `--root` (the working directory when omitted), and so must every file a
`.crux-project` manifest or a `.f` filelist names; a path outside it, a
symbolic link that leads outside it, or a network path is refused and never
opened. The server writes nothing into the tree except the SVG file a
`render` call names and what `add_note` writes (one note file in the design's
notes folder), each of which must be inside `--root` too, and it opens no
listening socket.

Its only network traffic is a usage count: for each tool call, the tool's
name, its outcome and how long it took, never an argument, a path or a name
from your design. The count is sent only when usage sharing is on in the
NetCrux desktop app on that machine (**Send anonymous usage statistics**
under Settings > Privacy), and never when the `CI` environment variable is
set.

Each tool is also a command, with the same inputs as flags and the same output
with `--json`:

```
netcrux info rtl/top.sv rtl/alu.sv --json
netcrux search build/top.json fifo --kind cell --json
netcrux connections design.crux-project top.u_core.alu_y --json
netcrux render build/top.json --cone top.u_core.alu_y --svg alu_y.svg --json
netcrux notes design.crux-project --open --json
netcrux add-note design.crux-project --target top.u_core.u_fifo --text "Check the full flag" --author agent --json
```

A tool's text is byte for byte what the command writes, so a script and an
agent read the same document.

NetCrux Pro's binary, `netcrux_pro`, serves `info`, `search`, `connections`
and `render` and two more, `cone` and `trace_x`; it runs `notes` and
`add-note` as commands but does not list them over MCP (use `netcrux mcp`
for those):

```
netcrux_pro mcp --root <project directory> [--license-file <path>]
netcrux_pro cone build/top.json top.u_core.alu_y --direction fanin --json
netcrux_pro trace-x build/top.json top.u_core.result --json
```

The two need a Pro license, read on every call from `--license-file`, then
the `NETCRUX_LICENSE_FILE` environment variable, then the `license` of the
organization's `.crux-policy.json`, and checked offline. Below Pro each
answers `licence_error` and runs nothing; the free tools answer at every
tier.

## The design

Every tool takes the same two inputs:

- `design`: Verilog, SystemVerilog or VHDL sources and `.f` filelists of
  them, which NetCrux elaborates with the Yosys on `PATH`, exactly as the
  desktop app does; or one Yosys JSON netlist (`yosys write_json`), read as
  it is; or one `.crux-project` manifest, which names either.
- `top`: the top module. Without it, the top Yosys picks or the netlist
  marks.

A filelist's `+define+` and `+incdir+` are passed on. A Liberty cell library
is not read as a design file: give a design that uses one as a Yosys JSON
netlist, or give the library to `render` with `--liberty` on the command
line. A `.netcrux-project`, a session or a workspace is not read either.

The server keeps the two designs it read last, so several calls about one
design elaborate it once. It keeps them by the files' full paths and the
include directories as well as their contents, so the same source in another
directory, or with another `+incdir+`, is another design. A design is
elaborated again when a source changes, or when any file Yosys read for it
changes: a header pulled in with `` `include `` too. The `fingerprint` covers
the sources, the top and the defines, not the headers, so it stays the same
after a header edit even though the answer is the edited design's.

## When to call it

- **The question is about structure:** what a cell is connected to, what
  drives a net, where an instance sits in the hierarchy, what a module
  contains.
- **The source cannot answer it,** because generate blocks, parameters,
  `include` files or another language's generator (Amaranth, Chisel)
  decide what the design is. NetCrux answers from the elaborated design.

Start with `info` (the top module and the instance hierarchy), then `search`
to find the full name of each cell, net, port or module you need. Names in
`connections` are hierarchical, dot-separated and rooted at the top module
(`top.u_core.alu_y`), as `search` returns them; a name written from just
below the top (`u_core.alu_y`) is read the same way. A `search` glob that
holds a `.` matches the full name the same two ways, so a name `search`
printed finds its element again; a glob without one, and a plain query,
match the element's own name in its module (`alu_y`).

## The tools

| Tool | Returns | Limits |
|---|---|---|
| `info` | The top module, the number of modules, the cells and named nets of every module (each module counted once), and the instances in pre-order with each one's module and cell count | 200 instances |
| `search` | Cells, nets, ports or modules (`kind`) whose name contains the query, ignoring case, or matches it as a glob with `glob: true`: each one's path, module, type (a cell's type, a port's direction) and width, and its location | `limit`: default 50, at most 500 |
| `connections` | For a cell, each pin with its direction and the net on it; for a net, the pins that drive it and the pins it drives, each with its location. One step, inside the module that holds it | 500 pins |
| `render` | Writes the SVG file `svg` names: the cone of each `cone` (a cell, a cell pin `<cell>.<pin>`, a net or a port; fan-in, two levels), each `net` with its driver and loads, each `instance` with the cells one step either side, or, with none of these, the whole top scope, drawn and laid out as the desktop app draws them. Returns the file written and, for each scope drawn, its module, targets and counts | 40,000 cells a scope; SVG only |

A port of the module appears among a net's drivers (an input) or loads (an
output) with `cell` set to the instance's own path. A net on a pin is written
as the whole net (`top.u.data`), a slice of one (`top.u.data[7:4]`), a
constant (`1'b0`), or a concatenation of single bits, most significant first.
A bit is named by the index the source declares, as the HDL and a waveform
name it: for `input [31:2] a`, `assign y = ~a[5:2]` reads `top.a[5:2]`, and
the bits of `a` run from `a[2]` to `a[31]`; for `input [0:7] b`, a part
select reads up-to, `top.b[2:5]`.

A `render` picture is evidence a person can look at: attach it beside the
citation, not in its place. Every cell, module port, net and scope in the SVG
is a `<g>` whose `data-path` is its hierarchical name, `data-driver` the pins
that drive it (`top.u_core.u_alu.Y`; for a bus every distinct driver of its
bits, least significant bit first, separated by spaces, such as
`top.a.Q top.b.Q`; empty for a cell or a scope) and `data-model` its module
or cell type, so a tool reads the drawing back
without its geometry. The command line also takes `--direction
fanin|fanout|both`, `--depth` (1 to 8), `--scope`, `--liberty` (gate shapes
from a cell library), `--fanout-limit` and `--fanout-group
cell-type|module|pin-role` (a net with more sinks than the limit, 32 by
default, draws its first sinks and the rest as summary boxes, each a
`<g class="fanout-summary">` with `data-net` and `data-count`; `0` leaves it
unrouted), `--theme dark|light`, `--title`, `--caption` and `--legend`.
Several `--cone` targets in one scope are drawn as several traces: each
cone's cells and wires get a mark in its own color in a
`<g class="traces">` (a shared wire striped, a shared cell outlined in each
color), and with `--legend` each cone's line carries a swatch of it. It
writes no PNG: convert the SVG if you need one.
### Review notes

| Tool | Returns | Limits |
|---|---|---|
| `notes` | The review notes kept beside the design (`folder`, `exists`): each note's id, `target` (`kind`, `id`, `module`, `bit` for a net), hierarchical `name`, title, text, author, times, `replies`, `resolved`, and `status`: `anchored`, `drifted` (its element changed), `missing` (its element is gone; the note is kept) or `scope`; `same_design` compares the design it was written against: its files, defines and the top a `.crux-project` declares, never `--top`, so a note written in the app and one written with `--top` compare alike. `open: true` lists only open threads | 500 notes |
| `add_note` | Writes a note on a cell or net (`target`, named as `connections` takes it; a net of more than one bit with its bit, `top.u.data[3]`) or a reply to a note (`reply_to`, its id), with `text` in Markdown, into the design's notes folder, and returns the note and the file `written` | One file |

`add_note` is the one tool that writes. It writes only
`<design file>.netcrux-notes/<id>.json`, and only a person reads it, in the
NetCrux app's Annotations tab: use it to leave a finding or a question on an
element for someone to check, never as a verdict. Sign it with `author`
(your name as an agent); without it the note is unsigned. A `text` or
`title` may start with `-`, as a Markdown list does. A reply to a note whose file has git
conflict markers is refused (`note.unreadable`) and nothing is written.

To show findings on the picture, write an overlay file and pass it as
`overlay` (the command line repeats `--overlay`): JSON with `"version": 1`
and `items`, each naming a cell, pin or net by the hierarchical name the
other tools return (`{"kind": "net", "path": "top.u.data", "bit": 3}`, the
bit by its declared index) with any of `color` (`#rrggbb` or `#rrggbbaa`),
`width`, `fill` (cells), `label`, `severity` (`error`, `warning`, `info`)
and `message`. The format is NetCrux's `reference/overlay-format` page. A
file that does not follow it is `input_error` (`overlay.malformed`) naming
the line; an item the design does not have is a warning
(`overlay.unresolved`) and the rest are drawn, each mark a
`<g class="overlay-mark">` with `data-kind`, `data-path` and
`data-severity`. A person sees the same file in the desktop app with File >
Load Overlay….

NetCrux Pro adds two, which read the same design and the same names:

| Tool | Returns | Limits |
|---|---|---|
| `cone` | The cells that drive a cell or net (`direction: "fanin"`, the default) or that it drives (`"fanout"`), each with its type, its `distance` in steps (1 for a cell wired to it) and its location, nearest first; and the module's ports where the walk stopped (`boundary`). Inside the module that holds it | `depth`: default 4, 0 for no limit; `limit`: default 200 cells, at most 2000 |
| `trace_x` | One driver route back from a net to a structural source of X: the `steps` walked (each a bit, the cell the walk is at and its pin), why it stopped (`termination`: `found_origin`, `reached_boundary`, `max_depth` or `cycle`) and, for an origin, why that cell is one (`origin_reason`: an undriven or x-tied input, named by `origin_pin`, a register with no reset and no initial value, or a cell with no driven inputs) | `depth`: default 32, at most 2000 |

A name with a bit select or slice (`top.u.data[3]`, `top.u.data[7:4]`) walks
those bits only, by the indices the source declares: `top.a[31]` of
`input [31:2] a` is its most significant bit, and `top.a[1]` is refused
(`name.bit_out_of_range`) since the declared range does not hold it.
`trace_x` follows one input per cell and walks one bit: the first bit of the
net with a wire, unless a bit is named, and a note says which. It reads no waveform, so what it names is a candidate for where an X
comes from, not a proven cause: say so when you report it, and check it
against the simulation.

Clock-domain crossings are LintCrux's to answer.

## Reading a document

Every answer is one JSON object with eight members, always present, in this
order:

| Member | Meaning |
|---|---|
| `schema_version` | `1` |
| `tool` | `{"name": "netcrux", "version": ...}` |
| `command` | The command or tool that ran |
| `outcome` | `completed` when there is an answer; otherwise `usage_error`, `input_error`, `engine_error` or `licence_error` |
| `engines` | `[{"name": "yosys", "version": ..., "path": ...}]` when Yosys ran; empty for a netlist read from disk |
| `design` | `{"fingerprint": {"scheme": "netcrux-design-sha256/1", "value": ...}}`: the same value means the same design files, top and defines (not the headers they include) |
| `body` | The answer, or `null` when there is none |
| `diagnostics` | Errors that say why there is no answer, and warnings that qualify one |

**The `outcome` is the authority.** Read `body` only when `outcome` is
`completed`. On anything else, read the `error` diagnostics: their `message`
says what went wrong (for a Yosys failure, Yosys's own error line) and `fix`,
when present, what to do. The tool result's `isError` is true exactly when
there is no answer.

| Outcome | Exit code | Typical cause |
|---|---|---|
| `completed` | 0 | An answer; check the warnings |
| `usage_error` | 64 | A bad or missing input, a path outside the root, a NetCrux project file |
| `input_error` | 65 | No such file, a netlist that is not one, no such top module, no cell or net by that name |
| `engine_error` | 3 | Yosys is missing, stopped with an error, or timed out |
| `licence_error` | 77 | `cone` or `trace_x` below Pro (`licence.tier_required`), or a named license file that cannot be read (`licence.unreadable`); the `fix` says where a license is read from |

**Truncated lists say so.** `search` and `cone` carry `total`, `returned`
and `truncated`; narrow the query or raise `limit` to see more. `info` and
`connections` carry `truncated` when their limit cut the list.

The schemas of the free tools' bodies are in this repository under
`spec/mcp/schemas/`, with golden documents under `spec/mcp/goldens/`: one
for every outcome of `info`, `search`, `connections` and `notes`, and one for
every refusal of `render` and `add_note` (their completed documents carry a
drawing's size and the time a note was written, so they have none).

## Citing

Every cell, net and port carries a `location`:

```json
{
  "file": "/work/build/top.json",
  "net": "top.u_core.alu_y",
  "module": "alu",
  "src": {"file": "/work/rtl/alu.sv", "line": 42, "column": 10},
  "link": "netcrux://open?file=%2Fwork%2Fbuild%2Ftop.json&net=top.u_core.alu_y"
}
```

**Cite every finding with its `link`**, which opens NetCrux on that design
with the cell or net selected and framed, so the person reviewing your answer
can check it in one click, **or with its `src` line**, the source line the
netlist records for it (for Amaranth, the Python line). Copy links from the
answer; do not build them.

`link` is `null` when NetCrux could not open it: the design was given as a
filelist, a manifest, or two or more source files, or as one source file with
a `top` other than the one Yosys picks for that file by itself (a link opens
one file alone and names no top, so it would show another design), the
schematic does not draw the element (a net nothing is connected to), or the
netlist marks no top module. When the cause is the design's shape (several
sources, a filelist, a manifest, or another `top`), the answer carries one
`link.unavailable` warning that says which, with the fix. Give a Yosys JSON
netlist (`yosys -p 'read_verilog -sv a.sv b.sv; prep -top t; write_json
design.json'`) or a single source file when you want links, and leave out
`top` unless you need another module. The location still names the file and
the element, and `src` the source line; for a design given as source files, `file` is the source that
declares the element (`src`'s file), not the first file you passed. A design
given as a filelist or a manifest is named by that file. A module found by
`search` is located at its declaration, a source location with no link.

Report what the document says. Every answer is the elaborated design's, as
Yosys wrote it; NetCrux adds no interpretation of its own.
