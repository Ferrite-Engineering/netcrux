# Overlay file format

From NetCrux 2.1. An overlay file puts another tool's findings on the schematic: an equivalence checker's failing cells, a lint run's flagged nets, a CDC report's crossings, or anything a script finds. Each item names a cell, pin or net of the design and says how to mark it: a colour, a stroke width, a fill, a label, and a severity with a message that the Inspector shows.

NetCrux reads an overlay from four places:

- **File → Load Overlay…** in the desktop app, into the active tab. **File → Clear Overlay Files** removes them.
- `netcrux render --overlay <file>` on the [headless command line](../cli/headless.md#render), which draws the marks into the SVG.
- The `overlay` field of the `render` tool of [`netcrux mcp`](../agents.md).
- A peer of the [cross-probe protocol](../integrations.md#receive-overlay) sending the file as an `overlay` artifact.

## An example

```json
{
  "version": 1,
  "source": "eqy run 2026-12-30",
  "items": [
    {"kind": "cell", "path": "top.u_ctrl.state_reg",
     "color": "#d62728", "width": 2, "fill": "#d6272840", "label": "FSM",
     "severity": "error", "message": "not equivalent to the golden netlist"},
    {"kind": "pin", "path": "top.u_ctrl.state_reg.D", "color": "#ff7f0e"},
    {"kind": "net", "path": "top.data", "bit": 3, "width": 3,
     "severity": "warning", "message": "crosses from clk_a to clk_b"}
  ]
}
```

## Fields

| Field | Meaning |
| --- | --- |
| `version` | Required: the integer `1`. A larger number is refused as newer than this NetCrux reads. |
| `source` | Optional: the tool or run that wrote the file. The Inspector shows it with each finding. |
| `items` | Required: the list of items, which may be empty. |

Each item:

| Field | Meaning |
| --- | --- |
| `kind` | `cell`, `pin` or `net`. |
| `path` | The hierarchical name of the element (see [Names](#names)). |
| `bit` | Optional: one bit of a net or a pin, by the index the source declares (see [Bits](#bits)). |
| `color` | `#rrggbb` or `#rrggbbaa`: the outline of a cell or module port, the wires of a net, the dot of a pin. |
| `width` | A number above 0 and at most 16: the stroke width, in the drawing's units. |
| `fill` | `#rrggbb` or `#rrggbbaa`, cells only: a tint over the cell's body. An alpha of `40` gives a light tint. |
| `label` | Text of at most 200 characters, drawn as a small tag beside the element. The element's own name stays. |
| `severity` | `error`, `warning` or `info`: a badge on the element, coloured red, orange or blue, and the mark's colour when it gives no `color`. |
| `message` | The finding in words, shown in the Inspector beside its severity. |

An item must set at least one of `color`, `width`, `fill`, `label` and `severity`. Fields NetCrux does not know are ignored, so a newer writer's extra keys do not stop an older NetCrux reading the file.

## Names {#names}

An item names its element as every NetCrux name is read, and as a `netcrux://` link names it:

- Rooted at the top module (`top.u_cpu.pc_reg`), or written from just below it (`u_cpu.pc_reg`). The rooted reading is tried first.
- Each segment that names a child instance goes one level down; the rest is the element's name in that scope, so a flattened name (`u_cpu.u_alu.y_reg` as one cell of `top`) is found too.
- A name is never matched by its last segment alone in another scope.

For each kind:

- `cell`: a cell of that scope that the schematic draws.
- `pin`: `<cell path>.<pin>`, such as `top.u_ctrl.state_reg.D`; or `<scope path>.<port>`, such as `top.clk`, a port of that scope's module, marked on its module port.
- `net`: a net of that scope. When no net has the name, `<cell path>.<pin>` names the net that pin carries. At least one of its bits must have a wire on the schematic.

## Bits {#bits}

A bit is the index the source declares, as the HDL and a waveform write it. For `input [31:2] a`, `"bit": 2` is the least significant bit of `a` and `"bit": 1` is outside it; for `input [0:7] b`, `"bit": 0` is the most significant. A select in the path (`top.data[3]`, `top.data[7:4]`) is read the same way. A path with a select and a `bit` field names the bit twice and is not placed.

A net with a bit marks only that bit's wires. A pin's bit is checked against the pin's width (by the child module's declared range for an instance of a module of the design), and the pin's dot is drawn whole.

## What NetCrux does with each item

Every item is placed before anything is drawn:

- **A file that does not follow this format** is refused whole, naming the line of the problem: `line 7: "width" is -1, expected a number above 0 and at most 16`. In the app that is an error message and the tab's overlays stay as they were; on the command line and over MCP it is an input error (`overlay.malformed`) and nothing is drawn.
- **An item the design does not have**, or does not draw, is listed with the reason (no such element, not drawn on the schematic, a bit outside the declared range, the bit named twice) and the rest are drawn. In the app each one is a warning in the **Diagnostics** view, at the file and line of the item; on the command line and over MCP it is a warning (`overlay.unresolved`).

Several items on one element are combined in order, a later file's after an earlier one's: each field a later item sets replaces the earlier one, the badge shows the highest severity, and the Inspector lists every message.

## How the marks are drawn

- A marked cell or module port is outlined just outside its body, beyond the selection outline, so a selected, marked cell shows both. A marked net's wires are drawn in its colour and width, except a selected wire, which keeps the selection colour. A marked pin is a dot.
- While a fan-in, fan-out or cone trace dims the rest of the schematic, marks on dimmed elements are drawn faint, so the trace still reads.
- Labels and badges are drawn once the schematic is zoomed in far enough to read cell names.
- **Export as SVG…** and `netcrux render` write the marks with the file's own colours: one `<g class="overlay">` element, holding a `<g class="overlay-mark">` for each marked element with `data-kind`, `data-path` and `data-severity`. **Export as PNG…** shows them as the canvas does.
- A [cone view that crosses module boundaries](../tracing.md#cone-view-across-modules) shows the marks of every module it is drawn over: a mark on a cell, pin or net of a module the cone entered is drawn inside that module's frame, and a mark on a port of such a module is drawn on the pin of the frame where the cone uses it.

## Kept with the tab

The app keeps an overlay's path, not its contents: in the workspace, so the tab has it after a restart, and in a saved session (`overlays`, see the [session file format](session-format.md)). Each time it reads the file again, so a report the tool wrote again shows as it is now, and a file that is gone is listed in **Diagnostics**. When the design is elaborated again, after its sources change, the overlay stays and is placed again in the new netlist.

## Style files of another schematic viewer

A file with no `version` is read as the style file of another schematic viewer: an object with `items`, or a bare list of items, where each item has:

| Field | Meaning |
| --- | --- |
| `kind` | `instance` (the default), `term` or `net`. |
| `target` | A string: `u1/u2` (an instance), `u1/u2:A` or `u1/u2:A[3]` (a terminal of an instance), `y` or `d[1]` (a top-level port). Or a list: `[instance path, terminal, bit]`, with `[]` as the instance path for the top. |
| `path`, `terminal`, `bit` | The same target as a list of instance names, a terminal name and a bit. |
| `color`, `width`, `fill`, `label` | As above. |

An `instance` is read as a `cell`, a `term` as a `pin`, and a `net` naming a terminal as the net that terminal carries. Its paths are written from just below the top module, and NetCrux reads them only that way. An item that names instances by number (`id_path`) is listed, not placed: those numbers mean something only to the tool that wrote them. A name holding `/` or `:` inside an escaped identifier may not be found, and is listed if it is not.
