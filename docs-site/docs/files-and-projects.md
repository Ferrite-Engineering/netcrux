# Sources, projects & sessions

NetCrux distinguishes between the *sources* it elaborates and the *state* it saves about how you are looking at them. This page covers every input format, the project and filelist loaders, the auto-reload modes, and how sessions, workspaces and exports work.

| Artifact | Extension | What it holds |
|---|---|---|
| **Project** | `.netcrux-project` | A named source set for a design: sources, top module, include paths, defines, cell libraries and cell models. |
| **Suite manifest** | `<design>.crux-project` | The design, described once for every EDACrux product. |
| **Session** | `.netcrux` | One tab's view state, where you were and what you were looking at. |
| **Workspace** | `.netcrux-workspace` | A named set of tabs and panes. |

## Input formats {#inputs}

| Format | Extension | How it loads |
|---|---|---|
| Verilog / SystemVerilog | `.v`, `.vh` / `.sv`, `.svh` | Elaborated by Yosys `read_verilog` (IEEE 1364-2005 / IEEE 1800). A gate-level `.v` netlist is read directly by the [native gate-level reader](#native-reader) instead, from NetCrux 1.2. |
| Compressed Verilog netlist | `.v.gz` | From NetCrux 1.2: a gzip-compressed gate-level netlist, read as a stream by the [native gate-level reader](#native-reader). |
| VHDL | `.vhd`, `.vhdl` | Lowered to Verilog by `ghdl --synth`, then read by Yosys (IEEE 1076). |
| NetCrux project | `.netcrux-project` | JSON describing sources, top module, include directories and defines. |
| Suite manifest | `<design>.crux-project` | YAML naming the design's sources or a pre-built netlist. See [below](#crux-project). |
| Vivado-style filelist | `.f` | Imported with `File → Import Vivado Filelist…` (++cmd+i++ / ++ctrl+i++). |
| Liberty cell library | `.lib`, `.liberty`, `.lib.gz`, `.liberty.gz` | Read for its cells' interfaces, which Yosys sees as black boxes. A gzip-compressed library is read as it is. See [Cell libraries](#cell-libraries). |
| Verilog cell model | `.v`, `.v.gz` listed as `cellModelFiles` or `-v` | From NetCrux 1.2: only the module headers are read, for the pin directions of the cells a gate-level netlist instantiates. See [Cell model files](#cell-models). |
| Yosys JSON netlist | `.json` | Read directly: no Yosys run. See [below](#json). A netlist exported by ROHD is read the same way; see [ROHD netlists](#rohd). |

A netlist your own flow already wrote with Yosys `write_json` opens without elaboration: choose `File → Open Netlist JSON…` (also on the toolbar), pass it on the [command line](cli/usage.md) (`netcrux build/top.json`), or name it under `artifacts.netlist` in a [design manifest](#crux-project). It is also the only thing the [web viewer](web-mode.md) opens. NetCrux parses it and renders the top module exactly as if it had run Yosys itself, and the netlist file is watched for changes like any source. A single `.json` file is always read as a netlist, never handed to Yosys. From NetCrux 1.2 the file is read from disk in chunks rather than loaded whole, so its size is not limited (before 1.2 a netlist over 2 GB could not open): a netlist of several gigabytes opens, and the memory it takes is that of the design once parsed, about 4 to 5 GB for every million cells. (The [web viewer](web-mode.md) receives the document as text, so very large netlists belong in the desktop app.)
{: #json }

From NetCrux 1.2, a netlist read this way gets the same pin direction inference as the [black boxes](#black-boxes) option. A flow that reads a cell library with `read_liberty -lib` and runs `hierarchy` without `-check` leaves the library's power and ground pins out of each cell's module but keeps the instances' connections to them, and Yosys writes every such connection as an output, so a supply net looks driven by every cell on it. NetCrux takes the direction of each connection to a pin its cell's module does not declare from the wiring, keeps the directions of the pins the module does declare, and lists the pins as `CELL.PIN` in the Diagnostics panel. A cell whose type no module in the netlist defines is handled the same way, with all its pins inferred. Directions are inferred, so a pin the wiring does not decide is shown as an input.

## ROHD netlists {#rohd}

[ROHD](https://github.com/intel/rohd), the hardware framework written in Dart, exports a netlist as a superset of Yosys JSON. From NetCrux 1.2 such a file opens like any other netlist (`File → Open Netlist JSON…`, the command line, a design manifest, or the [web viewer](web-mode.md)), with no Yosys run and no Dart toolchain, and what ROHD adds to the format is used rather than skipped. Every route reads it the same way, including the chunked file reader and the text reader the browser uses. [ROHD + EDACrux](rohd-and-edacrux.md) is the guide for ROHD users, from the export to the other EDACrux apps.

**Exporting from ROHD.** Build the design, then write the JSON with `NetlistService`. Turn source tracing on to record where in your Dart code each signal and instance was created, and activate the tracer before the design is constructed:

```dart
import 'dart:io';
import 'package:rohd/rohd.dart';

Future<void> main() async {
  SourceTracer.activate();
  final top = MyDesign(Logic(), Logic());
  await top.build();
  final netlist = NetlistService(
    top,
    configuration: NetlistSynthesizerConfiguration(
      trace: true,
      packageRoot: Directory.current.path,
    ),
  );
  File('build/my_design.json').writeAsStringSync(netlist.json);
}
```

`NetlistService` and the format version it writes are described in the `doc/netlist_json_format.md` file of the ROHD repository; use a ROHD release that includes it. Without `trace: true` the netlist opens the same way, minus the source locations.

**What NetCrux uses:**

| ROHD extension | In NetCrux |
|---|---|
| `rohd.src_trace` and the top-level `files` array | The Dart file, line and column that created each signal and instance become the element's source location, the same `src` attribute a Yosys netlist carries. A sub-module instance is located at the line that instantiated it. [Show Source for this Element](source-and-inspection.md#source-pane) <span class="tier tier-pro">Pro</span> opens that Dart file at that line. |
| `logic_type` on ports and netnames | A structure or array port or net shows its type in the [inspector](source-and-inspection.md), for example `Sample{data:16, valid:1}` or `array[4]x8`. |
| `$struct_pack` and `$struct_unpack` cells | Drawn as boxes with one pin for each field, plus the whole value on one side. |
| `Combinational` and `Sequential` cells | Drawn as boxes with a pin for each signal the block reads or writes. They are ROHD's own procedural block types, so they are not reported as modules with no definition. |

ROHD writes a source path relative to the package root you gave it, and the netlist does not record that root. NetCrux looks for the file beside the netlist and in each directory above it, up to eight levels, and uses the first match; a path it cannot find stays as ROHD wrote it. The browser has no file system, so there the path is left as it is. A location inside ROHD's own library code is possible for something a ROHD component creates for you, and opens only where that library is on disk under the recorded path.

Anything else in the file is ignored: a field NetCrux does not know, a newer ROHD format version, a malformed source trace. None of them stops a netlist from opening, and a plain Yosys netlist is read exactly as before.

## Opening a design with `<design>.crux-project` {#crux-project}

A design usually spans more than one EDACrux product: the dump in WaveCrux, the RTL in NetCrux, the lint project in LintCrux, the regression suite in SimCrux. Without help that is four file-open rituals, each with its own recents list and its own chance of picking a stale file.

A design manifest at the root of your design replaces all four. It is a small YAML file named after the design, such as `uart_tx.crux-project`, that you write once and check in alongside the RTL:

```yaml
# uart_tx.crux-project
version: 1
name: uart_tx

design:
  top: uart_tx
  sources:
    - rtl/uart_tx.v

artifacts:
  waveform:   sim/uart_tx.vcd
  lint:       project.lintcrux
  simulation: simcrux.yaml
```

Open it with `File → Open Project…`, or pass it on the [command line](cli/usage.md) (`netcrux path/to/uart_tx.crux-project`), and NetCrux opens the part it owns. On the command line you can also pass the design directory itself (`netcrux path/to/uart_tx`) and NetCrux opens the manifest inside it. A design directory holds exactly one manifest: if it holds two, NetCrux names them and opens neither. That is either half of the manifest:

- **A pre-built netlist.** When `artifacts.netlist` names a Yosys JSON file, NetCrux renders it directly, without running Yosys. It wins over `design.sources`; if the file it names is missing, NetCrux says so rather than quietly elaborating the sources instead, which would hide a stale build.
- **The RTL.** Otherwise NetCrux elaborates every file under `design.sources`, in the order listed, with `design.top` as the top module.

Every path is relative to the manifest's own directory, so the file travels with the repository. The tab takes the manifest's `name`, and the manifest is what the recent-projects list remembers, so reopening it picks up any edits. All four products derive the same design identity from the manifest, which means cross-probing between them works exactly as it does when you open each file by hand.

A manifest from an earlier release is named just `.crux-project`, which file pickers hide; NetCrux still opens it and tells you the name to rename it to, and a later release stops reading the bare name.

**Everything except `version` is optional**, and keys a newer release understands but an older one does not are ignored, so a manifest never becomes unopenable. A manifest holds no view state and no personal settings: it says what the design *is*, not how you last looked at it. That is what sessions are for, and it is why a manifest is comfortable to share while a session generally is not.

## Gate-level netlists: the native reader {#native-reader}

A gate-level netlist, the structural Verilog a synthesis or place-and-route flow writes, has nothing left to elaborate: it is modules, nets and instances of library cells. Running it through Yosys only to read the result back is slow and memory-hungry, so from NetCrux 1.2 NetCrux reads such a file itself and builds the netlist model directly, with no Yosys run and no JSON document in between. The file is read as a stream on a worker, a block at a time, never as one string, so its size is not limited, and closing the tab or opening something else stops the read. A `.v.gz` file is decompressed as it is read; `File → Open Source Files…` lists every `.gz` file for it, and only a name ending in `.v.gz` is read as a Verilog netlist. The `src` location of each instance and net is the line in the netlist file, so an editor opened on a location (`Settings → Editors`) needs the plain file: it cannot show a line of a `.v.gz`.

The native gate-level reader is **on by default**, for the files it can read. Turn it off, or force either reader, in any of these ways, from the strongest to the weakest:

1. `--netlist-reader=yosys` or `--netlist-reader=native` on the [command line](cli/usage.md), for that launch.
2. `"netlistReader": "yosys"` or `"native"` in a [project file](reference/project-format.md). The default, `"auto"`, follows the setting.
3. `Settings → Engines → Native gate-level reader`, saved for the user.

`native` means "try the native reader"; a file it cannot read is still read by Yosys, with the reason in Diagnostics. To compare the two routes on one file, open it twice, once with each flag.

### What it reads

- `module` and `endmodule`, with ANSI or non-ANSI port lists.
- `input`, `output` and `inout` declarations, `wire` and `tri` nets, and `supply0` and `supply1` nets, with constant ranges (`[7:0]`, `[0:3]`).
- Instances of library cells and of other modules, with named (`.A(n1)`) or positional connections, including empty connections (`.A()`) and nets that are only named in a connection.
- Bit selects and part selects, concatenations and replications of them, sized constants such as `1'b0` and `4'hA`, and escaped identifiers such as `\u1/n[3] `.
- `assign` between nets, bits, slices and constants, which merges the nets as Yosys does.
- Comments, `(* attributes *)`, and the directives `` `timescale ``, `` `celldefine ``, `` `endcelldefine `` and `` `resetall ``.

The model is the one the Yosys route builds: the same modules, instances, cell types, nets, connections and `src` locations (so the Source pane and cross-probing go to the netlist line), the same sorted order, and the same pin direction inference for black boxes. An instance of a cell no source, library or cell model defines is a black box automatically, and Diagnostics lists them and the pins whose direction was guessed, as the [black boxes](#black-boxes) option does.

### What it leaves to Yosys {#native-fallback}

The reader never guesses. For anything else it stops, Yosys reads the design instead, and Diagnostics names what it met with the file and line: `always` and `initial` blocks, `generate`, `function` and `task`, `parameter` and `defparam`, a parameter list on a module or an instance override, primitives and gate instances such as `and`, `reg` and other variables, expressions in an `assign` or a connection, unsized numbers, arrays of instances, SystemVerilog, and compiler directives such as `` `define `` and `` `include ``. A construct the reader does not read is ordinary RTL, so Diagnostics shows it as an Info row, not a Warning. A file that is truncated, malformed or inconsistent (a module defined twice, an instance named twice, a net tied to both 0 and 1, an identifier longer than 64 KB) also goes to Yosys, which reports it in its own words; the reader's note about it is a Warning, because a file that looks like a netlist but cannot be read is worth a look. The native reader is only used for Verilog (`.v`, `.vh`, `.v.gz`) sources, and not when the project runs extra Yosys commands or lowers the design.

The status strip's Elaboration figure and the first lines of Diagnostics say which reader ran:

```text
Info: Netlist read by the native gate-level reader: 91 modules, 100085 cells, top module top, 0.6 s. Yosys was not run.
```

```text
/path/top.v:42: Info: The native gate-level reader uses an `always` block, which it does not read; Yosys reads this design instead.
Info: Netlist read by Yosys (the native gate-level reader declined).
```

Measured on generated netlists of one flat module and a three-level hierarchy, on a 64 GB Apple-silicon desktop, the native reader opened 1 million cells in 7.5 s using 2.8 GB, 3 million in 25 s using 8.6 GB, and 5 million cells (a 660 MB file) in 44 s using 12.1 GB. The Yosys route took 65, 225 and 403 s to write the same designs as JSON, and then 13, 43 and 102 s to open the JSON, using up to 15 GB of memory to write it and 19 GB to open it.

A difference from the Yosys route you can see: Yosys keeps every cell of a Liberty library as a black-box module, while the native reader adds the library cells the design instantiates. The pins and their directions are the same.

### Pin directions {#native-directions}

The reader takes the direction of each pin of a library cell from, in this order:

1. A module in the sources, if the netlist defines the cell itself.
2. The project's [Liberty cell libraries](#cell-libraries), plain or gzip-compressed.
3. The project's [cell model files](#cell-models).
4. The wiring, as for [black boxes](#black-boxes): a pin the definitions do not declare, and every pin of a cell nothing defines, is inferred and listed in Diagnostics.

### Cell model files {#cell-models}

A vendor ships its standard cells as Verilog simulation models too, full of user-defined primitives, `specify` timing and tasks that no netlist viewer needs. When there is no Liberty file at hand, list those models as cell model files and the reader takes the pin names, directions and bus widths from each module's header and skips everything up to `endmodule`, so the body need not even be valid for it. A port whose range is not a number (`[WIDTH-1:0]`) has an unknown width. Unknown compiler directives in these files are skipped to the end of their line.

Name them under `cellModelFiles` in a [project file](reference/project-format.md), or as `-v <file>` in a [filelist](#filelist). They are not sources and are not elaborated, and Yosys does not read them: a design that falls back to Yosys needs a Liberty library or the models as sources for its cells.

## Opening sources directly {#open-sources}

1. **Choose the files.**

    Use `File → Open Source Files…` (++cmd+shift+o++ / ++ctrl+shift+o++) and select one or more HDL files. NetCrux detects the language from the extensions. The files open together in a new tab.

2. **Elaborate.**

    NetCrux runs Yosys (and GHDL for VHDL), reads the resulting netlist, and renders the top module. A gate-level Verilog netlist is read by the [native reader](#native-reader) instead, without Yosys. Close the tab with **Close Tab** (++cmd+w++ / ++ctrl+w++) or **Close Project** (++cmd+shift+w++ / ++ctrl+shift+w++).

Any `.lib` or `.liberty` file selected with the sources becomes one of the tab's [cell libraries](#cell-libraries) rather than a source.

## Opening a design from a link, from NetCrux 2.0 {#links}

From NetCrux 2.0 the desktop app opens `netcrux://` links. A link names one design file on your machine and, if you like, a cell or a net in it, so a lint report, a CI log, a review comment or a chat message can take the reader straight to the element instead of describing where it is.

```text
netcrux://open?file=/home/me/uart/rtl/uart_tx.v&cell=top.u_tx.state_reg
netcrux://open?file=/home/me/uart/rtl/uart_tx.v&net=top.u_tx.busy
```

| Key | Required | Meaning |
|---|---|---|
| `file` | Yes | The full local path of the design file. |
| `cell` | No | The hierarchical name of a cell, with dots between levels. |
| `net` | No | The hierarchical name of a net, with dots between levels. |

A link names a cell or a net, never both.

### Naming the element {#links-names}

Write the name as NetCrux shows it in the Hierarchy panel, with dots between the instances. Either form works:

- Rooted at the top module: `top.u_cpu.pc_reg`.
- Written from just below the top: `u_cpu.pc_reg`.

The last part is the cell or net itself and the parts before it are the instances that lead to it, so the name picks out one place. A name is never matched by its last part alone in some other scope: a link that names one place opens that place or nothing. A bit select on a net, such as `data[3]`, selects the whole net. A cell must be one the schematic draws, and a net is found as a net, never as a cell.

### What a link does {#links-does}

When a link arrives, NetCrux:

- brings the design's tab to the front if the design is already open (a tab holds a file when it is one of the tab's sources or its project file, so a link to one source of a multi-file design focuses that design's tab), and otherwise opens it in a new tab;
- shows the scope the name leads to, in the Hierarchy panel and on the canvas;
- selects the cell or net and frames it, as **Zoom to Selection** does, once the schematic is laid out.

A link to a name the design does not have still opens the design, and a message says there is no cell or net with that name.

If the scope is over the [layout limit](getting-started.md#layout-engine) (`Settings → Engines`, "Largest scope laid out automatically"), NetCrux does not lay the whole scope out. It shows the element in a [Cone View](tracing.md#cone-view) instead, as it does for any selection in such a scope.

### Which files a link opens {#links-files}

A link opens these kinds of file, judged by the name and again after symbolic links are followed:

- Verilog and SystemVerilog sources: `.v`, `.sv`, `.vh` and `.svh`.
- VHDL sources: `.vhd` and `.vhdl`.
- A Yosys JSON netlist: `.json`.

A source is elaborated exactly as it is with `File → Open Source Files…`: NetCrux runs its own Yosys (or GHDL) invocation, and the link chooses no engine, argument or script.

A link refuses everything else, because the file either runs extra commands or names further files that the confirmation would not show you: a `.netcrux-project`, a `.netcrux` session, a `.netcrux-workspace`, a `.crux-project` manifest, a `.f` filelist and a compressed `.v.gz` netlist. A file that is a symbolic link to one of those, such as `top.v` pointing at some other file, is refused as well. Nothing is opened in place of a refused file.

### The first time a file is opened {#links-confirm}

If you have not opened the file in NetCrux before (it is not in an open tab and not in the recent lists), NetCrux asks first. The dialog "Open a design from a link?" names the file and its **Full path**, with any symbolic links resolved, because that is the file that will open. **Cancel** has the focus, so pressing Enter or Space opens nothing.

A design opened from a link is not added to the recent lists, so your answer is not remembered: the next link to the same file asks again unless its tab is still open, or you have since opened the file yourself.

### When a link is refused {#links-refused}

NetCrux opens nothing, and says why, when a link is not exactly in this form: another action than `open`, a key it does not know, the same key twice, both `cell` and `net`, a link or value that is too long, a path that is relative or on a network share, a file that is not there, or a file that is not one of the kinds above. A link never runs anything and never downloads anything. When a launch carries a link, NetCrux drops every other command-line argument, so a link cannot add options such as `--yosys-path`.

### Writing a link {#links-writing}

Percent-encode each value. A space in a path is `%20`, and any character outside plain ASCII is encoded as its UTF-8 bytes. A `+` is a plus sign, not a space, so `/work/c++/top.v` needs no encoding. Names such as `data[3]` or an escaped identifier are encoded the same way.

```text
netcrux://open?file=/home/me/my%20design/top.v&cell=u_cpu.pc_reg
netcrux://open?file=C:/work/soc/netlist.json&net=top.u_cpu.u_alu.y
```

On Windows, write the path with forward slashes as above, or encode the backslashes as `%5C`. A script can build a link with Python's `urllib.parse.quote(path, safe="/:")`.

To try one from a terminal, run `open 'netcrux://open?file=...'` on macOS, `xdg-open 'netcrux://open?file=...'` on Linux, or `start "" "netcrux://open?file=..."` in a Windows command prompt.

### Where links work {#links-platforms}

| Platform | Registered by | A link while NetCrux is running |
|---|---|---|
| macOS | The app bundle, once the app is installed | Opens in the running NetCrux. |
| Windows | The installer (`.exe`) or the `.msi` package | Opens in the running NetCrux window, which comes to the front. |
| Linux | The `.deb` and `.rpm` packages, and the AppImage the first time it runs | Opens in the running NetCrux window, which comes to the front. |

The scheme is registered by installing NetCrux, so a copy started from a build folder does not open links. The web build does not handle links.

## Cell libraries {#cell-libraries}

RTL that instantiates standard cells directly, such as an analog top level or hand-placed buffers, needs a definition for every cell, because NetCrux elaborates with `hierarchy -check`. The vendor's simulation models are the wrong place to get one: they are written for simulators and use constructs Yosys cannot read, such as UDPs and `specify` blocks. Leave them out of the source list and add the library's Liberty file instead.

From NetCrux 1.1.3, a project carries a list of Liberty (`.lib`) files. NetCrux reads each cell's pins with their directions, its buses with their widths, and its power and ground pins (`pg_pin`), which become `inout` ports so an instance that connects `VDD` and `VSS` elaborates. Each cell reaches Yosys as a black box. If your sources define a module with a cell's name, that definition is used instead. When two libraries define the same cell, the first in the list is used and the Diagnostics panel says so.

Add cell libraries in any of these ways:

- `File → Cell Libraries (Liberty)…` lists the active tab's libraries, with **Add…** and a remove button for each. **Apply** re-elaborates the design.
- `File → Open Source Files…` accepts `.lib` and `.liberty` files alongside the sources.
- A `.f` filelist entry ending in `.lib` or `.liberty` is a cell library.
- A `.netcrux-project` lists them under `libertyFiles`.

From NetCrux 1.2, each of these also takes a gzip-compressed library, named `.lib.gz` or `.liberty.gz`, so a library does not have to be unpacked first. NetCrux decompresses it as it reads, a block at a time, and never holds the decompressed text, so it needs no more memory than the plain file would. The file pickers show every `.gz` file (the platform file dialogs match only the last part of a name), but only a name ending in `.lib.gz` or `.liberty.gz` is treated as a cell library. A `.gz` file that is not valid gzip data is skipped with a warning in Diagnostics like any unreadable library.

A list changed with `File → Cell Libraries (Liberty)…` stays with the tab across restarts, even when the tab's project file does not list it; `File → Save Project As…` writes it into the project.

Liberty files run to hundreds of megabytes, almost all of it timing tables. NetCrux reads only the cell interfaces and keeps the result in its app-support folder, keyed by each file's path, size and modification time (for a compressed library, those of the `.gz` file), so a library is read once until it changes. A library that is missing or is not valid Liberty is skipped, and the Diagnostics panel shows a warning with the file name, the line for a syntax error, and the reason. Before NetCrux 1.2 such a library stopped the elaboration instead. The design still elaborates with the other libraries, and the cells of the skipped one count as missing modules: with [black boxes](#black-boxes) on they are drawn as black boxes, and otherwise the elaboration stops with "is not part of the design" for the first cell it cannot find. Fix or remove the file in `File → Cell Libraries (Liberty)…` and apply.

From NetCrux 1.2 NetCrux also reads, for each cell, the few data-sheet attributes a schematic shows: each output pin's `function`, the `clock` flag on clock pins, the `pg_type` of each power and ground pin, the cell's `ff` or `latch` group and its `area`. It still skips every timing and power table.

### Standard cells as gate symbols (from 1.2) {#cell-symbols}

From NetCrux 1.2, a cell from the project's cell libraries is drawn as the gate its Liberty description says it is, instead of a labeled box, so a gate-level or post-route netlist reads like a schematic without a symbol library made by hand. NetCrux works out each output's function from its truth table, so `!(A&B)`, `!A+!B` and `(A B)'` are all a NAND:

| The cell's Liberty description | Drawn as |
|---|---|
| One output, `function` is its one input (`A`) | Buffer: a triangle |
| One output, `function` inverts its one input (`!A`) | Inverter: a triangle with a bubble |
| One output, the AND, OR or XOR of all its inputs | AND, OR or XOR gate |
| One output, the inverted AND, OR or XOR of all its inputs | NAND, NOR or XNOR gate, with a bubble on the output |
| One output, one input choosing between the other two (`(A0&!S)+(A1&S)`) | Two-input multiplexer |
| An `ff` group, outputs reading only its state (`Q : IQ`) | Flip-flop, with a clock wedge at each clock pin |
| A `latch` group, outputs reading only its state | Latch |

A clock pin is one marked `clock : true` or named in the flip-flop's `clocked_on`, whichever edge it clocks on (`"!CLK"` is a clock pin too). Its wedge sits beside the pin, wherever the layout put it on the left edge. Only flip-flops have wedges: a latch's enable is level-sensitive and gets none, and neither does a `clock : true` pin on a gate such as a clock buffer.

In a `function`, `!` before and `'` after an operand invert it, `^` is XOR, `*`, `&` and two operands side by side are AND, and `+` and `|` are OR. Inversion binds tightest, then XOR, then AND, then OR, so `A+B&!A` is `A+(B&!A)`, an OR.

Every other cell keeps its box: a compound gate such as an AOI or OAI, a cell with more than one output such as a full adder, a cell with an inverted input such as `and2b`, an inverting multiplexer, a cell with a tri-state enable (any output with a `three_state` attribute, even when its `function` reads every input), a cell with no `function` or one NetCrux cannot read, a tie cell (an output with a constant function and no inputs), a cell with a bus or a bidirectional signal pin, and a cell that stores state through a bank, a `statetable` or more than one `ff` or `latch` group. A gate of more than six inputs keeps its box too.

On every cell from a library, power and ground pins keep to the top and bottom edges: a `pg_pin` whose `pg_type` is `primary_power`, `backup_power`, `internal_power`, `nwell` or `deepnwell` on the top, and one that is `primary_ground`, `backup_ground`, `internal_ground`, `pwell` or `deeppwell` on the bottom, whatever its name. A `pg_pin` with no `pg_type` goes by its name, in upper or lower case: `VPWR`, `VPB` and any name starting with `VDD` or `VCC` on the top, `VGND`, `VNB` and any name starting with `VSS` or `GND` on the bottom. Any other `pg_pin` stays where its direction puts it. The gate's inputs and output then have the left and right edges to themselves, and the cell is no taller than its signal pins need.

Whether the power and ground pins are drawn at all depends on the scope you are looking at. A netlist straight out of synthesis, before place and route, connects no supplies, so in a scope where no instance connects any power or ground pin, the unconnected ones are left off every gate symbol and every library box: a sky130 cell shows its signal pins, not four unconnected `VPWR`, `VGND`, `VPB` and `VNB` pins besides. In a scope where at least one instance connects a power or ground pin, such as a routed netlist or one written for power-aware simulation, every power and ground pin is drawn, connected or not, so a missing supply connection stands out. Signal pins are always drawn. The rule is the same in both layout engines and in the SVG export, and the inspector's data sheet lists every power and ground pin of the cell either way.

A [custom symbol](customizing.md) <span class="tier tier-pro">Pro</span> made for a cell type still takes precedence. If one of your sources defines a module with a cell's name, that module is the definition and its instances are drawn as before. The SVG export draws the same symbols as the canvas. Selecting a cell shows its library data in the inspector, and the hierarchy tree shows each scope's cell area; see [A standard cell's data sheet](source-and-inspection.md#cell-data-sheet).

### Missing modules as black boxes {#black-boxes}

Without a library at hand, a design that instantiates a module nothing defines stops with "is not part of the design". From NetCrux 1.1.3 the error view offers **Show missing modules as black boxes**, which turns the option on for the tab's project and elaborates again. The same option is a checkbox in `File → Cell Libraries (Liberty)…`, and a `.netcrux-project` stores it as `"blackBoxMissingModules": true`.

With the option on, each instance of a missing module is drawn as a box with the pins its instance connects. A positional connection has no pin name to show, so its pins are `$1`, `$2` and so on, in the instance's order. Nothing says which way a pin points, so NetCrux infers it from the wiring:

- A pin on a net that something else drives (a module input, a constant, another cell's output) is an input.
- A pin that is the only possible driver of a net that other cells or a module output read is an output.
- A pin the wiring does not decide is shown as an input.

A power pin tied to a supply or a constant therefore shows as an input. The Diagnostics panel lists the module types drawn this way and how many pins were guessed. Directions are inferred, so use this for viewing; a [cell library](#cell-libraries) gives the exact pins. The vendor's simulation models still have to be left out of the source list, since Yosys cannot read them either way.

From NetCrux 1.2 the option also covers a pin that an instance connects but its cell's definition does not declare, such as a bulk or well-tie pin that one variant of a cell library leaves out. Before, Yosys drew that pin as an output, so a ground net looked driven by every such cell. Now the pin's direction is inferred from the wiring in the same way, the pins the definition does declare keep their declared directions, and the Diagnostics panel lists the pins as `CELL.PIN`. With the option off, an instance that connects a pin its cell lacks still stops the elaboration.

From NetCrux 1.2, black boxes apply to the built-in reader only. When a design uses SystemVerilog that the built-in reader refuses and NetCrux reads it with yosys-slang instead (see [which SystemVerilog it reads](getting-started.md#systemverilog-subset)), yosys-slang cannot leave a module undefined. It stops at the first module nothing defines, the error view names that module, and the black-box option is not offered, because turning it on would fail the same way. A design read by yosys-slang needs a definition for every module it instantiates: add the source file that defines the module, or a [cell library](#cell-libraries), whose cells reach yosys-slang as black boxes with their exact pins.

## Projects {#projects}

A `.netcrux-project` file captures everything needed to re-elaborate a design: the source list, the chosen top module, include directories, `define` macros, and optionally extra Yosys commands, per-file language overrides and [cell libraries](#cell-libraries). Relative paths resolve against the project file's own directory, so a committed project works from any checkout. Open one with `File → Open Project…` (++cmd+o++ / ++ctrl+o++), or pass it on the [command line](cli/usage.md). Use a project when a design needs more than a bare file list: defines, an explicit top, or a fixed include path. Every field is listed in the [project file format](reference/project-format.md), which a script can also write. A project is the durable definition of a design; a session is a transient view of it.

`File → Save Project As…` (from NetCrux 1.1) writes the active tab's project as a `.netcrux-project`: the source list, top module, include directories, defines, cell libraries and Yosys options the tab elaborates with, whether they came from a project file, a filelist import or files opened one by one. Source, include and cell-library paths are written relative to the project file's directory when they share a root with it, so the file can be committed and opened from another checkout, and always with `/` as the separator, so one file opens on Windows, macOS and Linux; a path on another drive stays absolute. The tab then treats the new file as its project file, so a restore re-reads it, and the file joins **Recent Projects**.

## Importing a Vivado filelist {#filelist}

If you already maintain a `.f` filelist for a vendor flow, import it with `File → Import Vivado Filelist…` (++cmd+i++ / ++ctrl+i++). NetCrux reads the source paths, `+incdir+` directories, `+define+` macros and [cell libraries](#cell-libraries) out of the filelist, following nested `-f` includes, expanding `$VAR` / `${VAR}` environment variables and reporting include cycles, and elaborates from there in a new tab. `-v <file>` names a [cell model file](#cell-models). `-y`, `+libext+` and `--top` are not supported.

An imported filelist is listed under **Recent Projects** on the welcome screen and reopens from there, and `netcrux <design>.f` opens one from a shell. A tab opened from a filelist re-reads it when the workspace is restored, the same way a `.netcrux-project` tab does, so its defines and include directories apply at the next launch too.

Source paths and `+incdir+` directories may contain spaces. A `+define+` value may not: Yosys has no way to accept one, so NetCrux reports the define as an error instead of elaborating without it. The same holds for the defines and include paths in a `.netcrux-project`.

Import it from inside NetCrux rather than double-clicking it. On Linux a `.f` file belongs to Fortran, and NetCrux leaves that association alone rather than taking `.f` from Fortran editors; a double-clicked `.f` therefore opens in whatever your desktop already uses for Fortran. Every other format on this page (projects, sessions, workspaces, design manifests and HDL sources) opens on a double-click.

## Auto-reload {#auto-reload}

NetCrux watches the source files behind the current schematic. What happens when they change on disk is set in `Settings → General → Auto-reload on source change`:

| Mode | Behavior |
|---|---|
| **Prompt me** *(default)* | Notify you that the source changed and offer to re-elaborate. From 1.1 this is a banner across the top with **Ignore** and **Reload**, which stays until you choose. |
| **Reload automatically** | Re-elaborate on save: the file-watching pattern of a modern editor. |
| **Don't reload** | Ignore changes; re-elaborate only when you reopen. |

From NetCrux 1.2 the three segments read **Prompt**, **Auto** and **Off**, in that order, and mean what the rows above say: **Prompt** is **Prompt me**, **Auto** is **Reload automatically** and **Off** is **Don't reload**.

## Sessions {#sessions}

A `.netcrux` **session** saves your view of a design. `File → Save Session As…` (++cmd+shift+s++ / ++ctrl+shift+s++) writes one once a design is laid out; it records the source files and top module, the current scope, the zoom and pan, the selection and trace-overlay mode, the expanded hierarchy-tree nodes, and any annotations. `File → Open Session…` (++cmd+l++ / ++ctrl+l++) loads one back into the active tab; `File → Open Project…`, `netcrux --session <file>` and `netcrux <file>.netcrux` open it in a tab of its own. The format is documented in [Session file format](reference/session-format.md).

Opening a session re-elaborates its sources and waits for the design before putting the view back: the scope you were in, the expanded hierarchy rows, the selection, and the zoom and pan. If a saved scope no longer exists in the design, the tab opens at the top, fitted to the view.

Sessions reference source *paths*; they do not embed your RTL, so a session is only meaningful on a machine that can see those files.

## Workspaces {#workspaces}

The workspace, every open tab and pane, is saved automatically and restored at launch while `Settings → General → Restore tabs on launch` is on. A tab opened from a `.netcrux-project` re-reads that file when it is restored, so its defines, include paths and extra Yosys commands apply, including any edits made since. Turning that off keeps the saved workspace on disk, so turning it back on brings your tabs back. A tab saved on a scope of more than 40,000 cells comes back showing the message that the scope is too large to lay out whole, instead of laying it out again, so restoring a workspace of very large designs stays quick; the [layout limit](getting-started.md#layout-engine) is in `Settings → Engines`. To keep several sets of tabs, save a named `.netcrux-workspace` with `File → Save Workspace As…` and reopen it with `File → Open Workspace…` or `netcrux --workspace <file>`. `File → New Workspace` and `File → Reset Workspace…` close every tab after a confirmation. The welcome screen lists recent workspaces alongside recent projects and source files.

If the auto-saved workspace is corrupt at launch, NetCrux sets the file aside, tells you, and starts with a clean workspace rather than failing.

## Export {#export}

NetCrux exports the **current scope** in three formats. Each opens a save dialog and reports success or failure when the write completes; none of them exports the whole design.

| Format | Menu item | Key | Default file name | Contents |
|---|---|---|---|---|
| **PNG** | `File → Export as PNG…` | ++cmd+shift+e++ / ++ctrl+shift+e++ | `schematic.png` | A 2× raster of the visible canvas exactly as drawn, including the trace overlay and any dimming. |
| **SVG** | `File → Export as SVG…` | ++alt+e++ | `schematic.svg` | Vector geometry for the whole current scope (cells as labeled boxes, boundary ports and wires) on a dark background. No overlay or dimming. |
| **JSON** | `File → Export as JSON…` | ++alt+j++ | `schematic.json` | The netlist slice for the current scope: `{"creator": …, "modules": {"<name>": …}}`, pretty-printed. |

Under an [educational license](licensing.md#education), PNG and SVG exports carry a small non-commercial mark in their bottom-right corner. JSON exports are never marked.

Use **PNG** for a bug report, chat message or slide (frame the view first, only what is inside the canvas is in the image), **SVG** for documentation where someone will zoom into the full scope, and **JSON** to hand the scope to another tool. If you need the whole netlist, run Yosys yourself with `write_json`.

!!! tip "Keymaps and themes travel as files too"

    Keyboard customizations export as a `.crux-keymap.json` file and color themes as `.crux-theme.json`. See [Keyboard & mouse reference](keyboard-mouse.md#customizing) and [Appearance & themes](appearance-and-themes.md#packs).
