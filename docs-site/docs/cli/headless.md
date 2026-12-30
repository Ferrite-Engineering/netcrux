# The headless command line

From NetCrux 2.0, a second executable, `netcrux`, answers questions about a design without opening a window: what the top module is, which cells and nets have a given name, what a cell is wired to or what drives a net. From 2.1 it also draws part of a design to an SVG file, as the app draws it. It has no graphical interface and needs no display, so it runs in a terminal, a script, a CI job or an SSH session. The desktop application's own options are on [Command-line usage](usage.md); this page is the headless executable.

```text
netcrux info <design>... [--top <module>] [--json]
netcrux search <design>... <query> [--top <module>] [--kind <kind>] [--glob] [--limit <n>] [--json]
netcrux connections <design>... <name> [--top <module>] [--json]
netcrux render <design>... --svg <file> [--cone <name>]... [--net <name>]... [--instance <path>]... [options] [--json]
netcrux notes <design>... [--top <module>] [--open] [--json]
netcrux add-note <design>... --text <text> (--target <name> | --reply-to <id>) [--author <name>] [--title <title>] [--top <module>] [--json]
netcrux mcp [--root <dir>] [--license-file <path>]
netcrux --version
netcrux --help
```

`netcrux <command> --help` prints the flags of one command. The commands are free in every edition, and none of them reads a license. `notes` and `add-note` are from NetCrux 2.1.

## What a design can be

Every command takes a design as one or more positional arguments, before any query or name. A design is one of:

- **Sources.** Verilog, SystemVerilog or VHDL files, and `.f` filelists of them, in any mix. NetCrux elaborates them with the Yosys found on `PATH`, the way the desktop app does. A filelist's `+define+` and `+incdir+` lines are passed on.- **One Yosys JSON netlist,** as written by `yosys write_json`. It is read as it is, with no elaboration, so Yosys need not be installed.
- **One `.crux-project` manifest,** which names either sources or a netlist. See [design manifests](../files-and-projects.md#crux-project).

A netlist or a manifest is the whole design: give it alone. Mixing one with other files is refused.

The command line does not read everything the app does. These are refused with a message that says what to give instead:

| Given | Outcome | What to do |
| --- | --- | --- |
| A `.netcrux-project`, a `.netcrux` session or a `.netcrux-workspace` | Usage error | Give its sources, a Yosys JSON netlist, a `.crux-project` or a `.f` filelist. |
| A Liberty cell library (`.lib`, `.liberty`) as a design file, alone or named by a filelist or a manifest | Input error | Give the design as a Yosys JSON netlist, or open it in the app. `render` takes cell libraries with its own `--liberty` flag. |
| A directory | Input error | Give the manifest file inside it. |

`--yosys-path` and `--netlist-reader` belong to the desktop app and are not flags of the headless commands: the headless executable runs the Yosys on `PATH`, plus the engine directories the app adds. The native gate-level reader is the app's, so a gate-level Verilog netlist is elaborated by Yosys here.

`--top <module>` chooses the top module. Without it, the top is the manifest's declared top, or the one Yosys picks or the netlist marks. A netlist that marks a different top from the `--top` you gave is an input error rather than being re-rooted.

## The commands

### info

`netcrux info <design>...` elaborates the design and reports the top module, the number of modules, the cells and named nets of every module (each module counted once), and the instances in pre-order with each one's module and cell count. The instance list stops at 200 instances and says so with `truncated`.

### search

`netcrux search <design>... <query>` finds cells, nets, ports and modules whose name contains the query, ignoring case. Each hit carries its path, module, type (a cell's type, a port's direction), width and location. The query is always the last argument.

Without `--json`, each hit is one line: its kind, path, type and width, then, for a hit declared at a source line, two spaces and `<file>:<line>` (for example `net  uart_tx.tx_start  [1]  t.v:2`). The file is relative to the current directory when it lies under it, and absolute otherwise. A hit with no source line has no suffix. The `--json` document is unchanged.

| Flag | Effect |
| --- | --- |
| `--kind <kind>` | Only this kind of element: `cell`, `net`, `port` or `module`. Any other value is a usage error. |
| `--glob` | Match the whole name with `*` and `?` instead of a substring. |
| `--limit <n>` | Hits to return, a whole number from 1 to 500. The default is 50. A larger number is a usage error, not clamped. |

The answer carries `total`, `returned` and `truncated`. Narrow the query or raise `--limit` to see more. A search counts at most 100,000 cells and nets, and a warning says so when `total` is only a floor.

### connections

`netcrux connections <design>... <name>` takes the hierarchical, dot-separated name of a cell or a net, rooted at the top module (`top.u_core.alu_y`), as `search` returns it. A name written from just below the top (`u_core.alu_y`) is read the same way. For a cell it lists each pin with its direction and the net on it. For a net it lists the pins that drive it and the pins it drives. It is one step, inside the module that holds the cell or net, and stops at 500 pins. A name that is both a cell and a net resolves to the cell, with a warning. A name that is neither is an input error.

### render

`netcrux render <design>... --svg <file>` draws part of the design to an SVG file, laid out and drawn as the desktop app draws it: the same layout engine, the same symbols, and Liberty gate shapes when you give the libraries. With no target it draws the whole top scope, and the file is the one **Export as SVG…** writes for that scope in the app. Names are read as `connections` reads them.

| Flag | Effect |
| --- | --- |
| `--svg <file>` | The SVG file to write, required. Its directory is made when missing. |
| `--cone <name>` | The cone of a cell, a cell pin (`<cell>.<pin>`, such as `top.q_reg.D`), a net or a module port, as the app's cone view shows it. Repeatable. |
| `--net <name>` | A net with its driver and its loads. Repeatable. |
| `--instance <path>` | An instance with the cells one step before and after it. Repeatable. |
| `--direction <way>` | Which way a cone walks: `fanin` (its drivers, the default), `fanout` (its loads) or `both`. |
| `--depth <n>` | How many levels a cone walks, from 1 to 8. The default is 2. |
| `--scope <path>` | The instance path of the scope to draw whole when no target is given (the top by default). A target name that does not start at the top is also looked for here. |
| `--liberty <file>` | A Liberty cell library, repeatable: its cells are drawn as the app draws them, and sources are elaborated with its cells as black boxes. A library that cannot be read is an input error. |
| `--fanout-limit <n>` | From NetCrux 2.1: a net with more sinks than this draws its first sinks and gathers the rest into [summary boxes](../navigating.md#high-fanout), as the app does. The default is 32, the app's; `0` leaves such a net undrawn, as the app's **Off**. |
| `--fanout-group <key>` | How the summary boxes are grouped: `cell-type` (the default), `module` or `pin-role`. |
| `--theme <theme>` | The app theme's colours, `dark` (the default) or `light`. |
| `--overlay <file>` | From NetCrux 2.1: an [overlay file](../reference/overlay-format.md) of cells, pins and nets to colour, label and flag, drawn as **File → Load Overlay…** draws it. Repeatable. A file that does not follow the format is an input error naming its line, and nothing is drawn; an item the design does not have is a warning and the rest are drawn. |
| `--title <text>` | A title above the drawing. |
| `--caption <text>` | A caption below the drawing; `\n` in the text starts a new line. |
| `--legend` | A legend below the drawing: the marks (module port, pin, undriven pin, constant input), then what each part shows. |

Targets in one scope are drawn together, as one part of that scope laid out on its own. Targets in several scopes are drawn one scope under another, each under a line naming the scope and its module. A part larger than 40,000 cells is refused: draw a cone, net or instance of it instead.

From NetCrux 2.1, two or more `--cone` targets in one scope are drawn as [several traces](../tracing.md#several-traces), as the app draws them: each cone in its own colour, a wire two cones share striped in both colours and a cell they share outlined in both. With `--legend`, each cone's line in the legend starts with a short line in its colour. One cone in a scope is drawn plain, and so are `--net` and `--instance` targets. The marks are in a `<g class="traces">` element, after the rest of the drawing.

Every cell, module port, net and scope in the file is a `<g>` element with three attributes, so a script can read the drawing back without its geometry: `data-path`, its hierarchical name; `data-driver`, the pin that drives it (`top.u_core.u_alu.Y`, or a port such as `top.a`), and for a bus every distinct pin driving one of its bits, least significant bit first, separated by spaces (`top.a.Q top.b.Q`), empty for a cell or a scope; and `data-model`, the module or cell type it belongs to. The app's **Export as SVG…** writes the same attributes. A summary box is a `<g class="fanout-summary">` element whose `data-net` is the net's id and `data-count` the number of sinks it holds.

`render` writes SVG only. A picture drawn without the app would differ from the one the app draws, so `--png` is refused: convert the SVG with a tool such as `rsvg-convert` or Inkscape, or use **Export as PNG…** in the app.

The answer lists the file written (its path, format and size in bytes) and, for each scope drawn, its path, module, targets and the number of cells, module ports and nets drawn. The layout engine ships in the `lib/` directory beside `bin/netcrux`, and `render` loads it from there only, never from the directory it runs in; if it is missing, `render` is an engine error that names the file.
### notes {#notes}

`netcrux notes <design>...` lists the review notes kept in the design's [notes folder](../reference/notes-format.md), oldest first: each note's id, element, title, text, author, times, replies, whether its thread is resolved, and its `status` against the design as elaborated now: `anchored` (the element is there and matches what was recorded), `drifted` (it is there but changed), `missing` (the design no longer has it; the note is kept and listed) or `scope` (a note on a whole scope). `same_design` says whether the note was written against a design with the same fingerprint. Each note on a cell or net has a `location` with its link, as `search` gives. `--open` lists only notes whose thread is open. A design without a folder has no notes (`exists` is `false`). A note file that cannot be read is a warning naming the file and the line; the other notes are still listed. It writes nothing.

### add-note

`netcrux add-note <design>... --text <text>` writes one note into the design's notes folder, creating the folder when needed, and names the file it wrote in `written`. With `--target <name>` it is a new note on that cell or net, named as `connections` takes it; a net of more than one bit needs its bit (`top.u_core.data[3]`), since a note is on one bit. With `--reply-to <id>` it is a reply appended to that note's thread, and only that note's file is rewritten. `--author` signs it; without it the note or reply is unsigned. `--title` gives a new note a title. A target that is not in the design, a note that does not exist, or a note whose file cannot be read (a reply would overwrite it) is an input error, and nothing is written.

## Reading the answer

Without `--json`, a command writes a short summary to standard output and any warnings and errors to standard error, each error with a `fix` line when there is one.

With `--json`, a command writes one JSON document to standard output and nothing else. It always has the same eight members: `schema_version`, `tool`, `command`, `outcome`, `engines`, `design`, `body` and `diagnostics`. `design.fingerprint` is the same value for the same design files, top and defines, so two runs can be compared. `body` is the answer, or `null` when there is none.

**The `outcome` is the authority.** Read `body` only when `outcome` is `completed`. On any other outcome, read the `error` diagnostics: the message says what went wrong (for a Yosys failure, Yosys's own error line). The exit code follows the outcome:

| Outcome | Exit code | Typical cause |
| --- | --- | --- |
| `completed` | 0 | An answer. Check the warnings. |
| `usage_error` | 64 | A missing or bad argument, an unknown command or flag, a project, session or workspace file, a flag value out of range. Running `netcrux` with no arguments also exits 64. |
| `input_error` | 65 | No such file, a Liberty library given as a design file, a netlist that is not one, no such top module, no cell or net by that name, an unusable manifest; for `render`, an unknown target or scope, a target with nothing drawn, an unreadable `--liberty` library, a part too large to lay out, or an SVG file that cannot be written. |
| `engine_error` | 3 | Yosys is missing, stopped with an error (including an error in the HDL), or timed out; for `render`, the layout engine library is missing or the layout failed. |

`--help` and `--version` exit 0.

Every cell, net and port carries a `location` with its file, its element and, where the netlist records one, the `src` line it came from. A `netcrux://` link is there when NetCrux can open that element; `link` is `null` when it cannot: when the design was given as two or more source files, a filelist or a manifest of sources, or as one source file with a `--top` other than the one Yosys picks for that file, or when the schematic does not draw the element. A Yosys JSON netlist, or one source file with no `--top`, gives links. For the first group the answer carries one `link.unavailable` warning that names the reason; to get links, synthesize to JSON (`yosys -p 'read_verilog -sv a.sv b.sv; prep -top t; write_json design.json'`) and give that file, or give one source file and leave out `--top`. See [Cross-probe & the suite](../integrations.md) for links.

## Examples

```bash
# The top module and hierarchy of a design
netcrux info rtl/top.sv rtl/alu.sv

# The same, from a filelist, as JSON
netcrux info rtl/files.f --json

# Every cell with "fifo" in its name, from a netlist your flow already wrote
netcrux search build/top.json fifo --kind cell --json

# Cells whose whole name matches a pattern, at most 20
netcrux search design.crux-project 'fifo*' --kind cell --glob --limit 20

# What drives a net, and what it drives
netcrux connections design.crux-project top.u_core.alu_y --json

# A picture of what feeds a register, three levels deep, with a title
netcrux render build/top.json --cone top.u_core.acc_q --depth 3 --title "acc_q fan-in" --svg acc_q.svg

# Two cones compared, each in its own colour, with a legend
netcrux render build/top.json --cone top.u_core.q_a --cone top.u_core.q_b --legend --svg compare.svg

# A gate-level net with its driver and loads, in the library's gate shapes
netcrux render build/top_gl.json --net top.u_core.n42 --liberty pdk/sky130_fd_sc_hd__tt_025C_1v80.lib --svg n42.svg

# Leave a note on a cell for a reviewer, then list the open threads
netcrux add-note design.crux-project --target top.u_core.u_fifo --text "Check the full flag" --author ci
netcrux notes design.crux-project --open
```

In a script, test the exit code, then read `body`:

```bash
netcrux info build/top.json --json > info.json
case $? in
  0)  echo "answer in info.json" ;;
  64) echo "bad command line" ;;
  65) echo "bad input" ;;
  3)  echo "Yosys failed" ;;
esac
```

## netcrux mcp

`netcrux mcp --root <dir>` serves the same commands as tools over the Model Context Protocol (`add-note` as the tool `add_note`), on standard input and output (newline-delimited JSON-RPC), for an MCP client such as an editor or an assistant that you configure to start it. Each tool takes the same inputs as its command's flags and returns, as its first text content, the same document the command writes with `--json`, byte for byte.

| Flag | Effect |
| --- | --- |
| `--root <dir>` | Every path a tool receives must be inside this directory, and so must every file a `.crux-project` or `.f` filelist names. The default is the working directory. A path outside it, a symbolic link that leads outside it or a network path is refused and never opened. |
| `--license-file <path>` | Accepted for compatibility with the editions that serve licensed tools. The tools here read no license. |

The `render` tool takes `design`, `top`, `cone`, `net`, `instance` and `svg`; its other flags are for the command line only. The server writes nothing into the directory except the SVG file a `render` call names and what `add_note` writes: the design's notes folder and one note file in it, all of which must also be inside `--root` (a notes folder that is a symbolic link out of it is refused), and the answer names the file. It opens no listening socket. Over MCP a note text that starts with `-` is refused as a usage error, as every text argument that could read as a flag is; begin it with another character. It keeps the two designs it read last, so several calls about one design elaborate it once, and elaborates a design again when a source changes. A root that does not exist is a usage error and exits 64. The server exits 0 when its input closes.

Its only network traffic is a usage count: for each tool call, the tool's name, its outcome and how long it took, never an argument, a path or a name from your design. The count is sent only when usage sharing is on in the NetCrux desktop app on that machine (`Settings → Privacy → Send anonymous usage statistics`), and never when the `CI` environment variable is set. See [Updates, issues & privacy](../user-guide/updates-and-feedback.md).

For what to configure in a client, how an assistant should cite what it finds and how to read a document, see the NetCrux agent page in the EDACrux documentation.
