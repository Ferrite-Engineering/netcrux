# The interface

NetCrux is an IDE-style multi-pane application: a hierarchy tree on the left, the schematic canvas in the center, the inspector on the right, and diagnostics across the bottom. This page names every surface exactly as the app does, so the rest of the guide can refer to them by the same names.

## Menu bar & toolbar {#menu-toolbar}

The menu bar carries the full command set under `File`, `View`, `Navigate`, `Search`, `Tools` and `Help`. On macOS it is the native menu bar, and the `NetCrux` application menu holds **About NetCrux**, **Check for Updates**, **Settings…** and **Quit NetCrux**; on Linux and Windows the menu bar is drawn inside the window, Settings and Exit sit at the bottom of `File`, and About and Check for Updates sit under `Help`. Menu entries for a Pro or Enterprise action carry their tier.

Below the menu bar, the **toolbar** surfaces the commands you reach for constantly: **Open Project…**, **Save Session As…** and **Close Project**; **Search…**, the **Cross-Probe Panel** toggle (with a badge counting connected peers) and **Settings…**; then **Open Source Files…**, **Open Netlist JSON…**, **Zoom In**, **Zoom Out**, **Fit All**, **Zoom to Selection**, **Jump to Top**, **Pop Out of Scope**, and a **Trace** split button whose menu offers **Show Fan-in**, **Show Fan-out** and **Clear Selection / Overlay**. When the window is too narrow for the whole strip, it scrolls, and an **Actions** button appears at its end listing every menu command. Buttons gray out until they have something to act on; most need a laid-out design.

## The schematic canvas {#canvas}

The canvas is the center of the app and renders the elaborated netlist for the current scope:

- **Cells** are drawn as symbols. AND, OR, NOT, multiplexer, flip-flop and latch primitives get recognizable gate symbols; submodule instances and every other cell type are labeled rectangles. From NetCrux 1.2, standard cells from the project's [cell libraries](files-and-projects.md#cell-symbols) are drawn as gate symbols too, read from each cell's Liberty function: buffers, inverters, AND, NAND, OR, NOR, XOR and XNOR gates, two-input multiplexers, flip-flops and latches. A cell name too long for its symbol keeps its end and loses its start behind an ellipsis, the same as in the hierarchy tree. From NetCrux 1.2, two kinds of cell are left out of the drawing because no wire reaches them: memory-initialisation cells (`$meminit`, `$meminit_v2`), which record a memory's initial contents, and any cell whose every pin is tied to a constant. **Search** still finds them, and selecting one there shows it in the inspector. From NetCrux 2.0, the comparators of a wide `case` statement, sixteen or more cells that all feed the select input of one multiplexer, are drawn as a compact grid beside it instead of one long column. Their wires leave the grid on its right side and run on to the multiplexer's select input together, the way the bits of a bus share one line.
- **Wires** route between ports; the enclosing module's own ports sit on the boundary.
- **Pins** keep to their faces: a cell's inputs are always on its left edge and its outputs on its right, even on a feedback loop or a pin with no wire. Every port the cell's module or primitive declares is drawn, so a port the netlist leaves unconnected shows as a bare pin rather than going missing. See [Pin stubs](#pin-stubs).
- **Hierarchical instances** represent submodules: double-click one to push into it.
- A **three-band level-of-detail** system simplifies the drawing as you zoom out, so a large module stays legible. See [Navigating the schematic](navigating.md#lod).
- The **breadcrumb bar** above the canvas shows your scope path, for example `top › cpu › alu`, and each crumb is clickable to jump straight to that level.

**Pan** by dragging empty canvas, with the middle mouse button, with the scroll wheel or a two-finger trackpad scroll, or with the arrow keys; **zoom** with ++cmd++ / ++ctrl++ + scroll wheel or a pinch. Vertical and horizontal scrollbars flank the canvas, so off-screen cells are always reachable without a gesture. Selecting a cell, port or net highlights it and surfaces its details in the inspector. Right-click an element for its context menu: **Copy Path**, **Trace Fan-in**, **Trace Fan-out**, **Find in Hierarchy** and **Open in Inspector** (called **Properties** from NetCrux 1.2, where it also moves the keyboard focus into the inspector), plus the Pro entries described elsewhere in this guide. From NetCrux 1.2 the menu also has **Cone View**, which lays out just the element's neighborhood (see [Cone view](tracing.md#cone-view)). Each Pro entry carries the same **PRO** badge as the menu bar and the command palette, so you can tell it apart before you choose it.

### Pin stubs {#pin-stubs}

A pin with no wire is marked by what it is tied to, so a dangling input stands out from a constant tie:

| Pin | Drawn as |
|---|---|
| Tied to a constant | A short stub labeled with the value: `0`, `1`, `x` or `z`, or the bits most significant first when they differ. |
| Undriven: on a net nothing in this scope drives | A stub in the theme's error color ending in an open ring. |
| Unconnected: declared by the cell but connected to nothing | A bare pin. |

Stubs show from zoom 0.25 up; the constant labels need zoom 0.75 or more, like the other labels (see [level of detail](navigating.md#lod)). The inspector names each pin's tie in words.

## Hierarchy tree {#hierarchy}

The left panel is the **hierarchy tree**: an expandable view of the module hierarchy. Each row shows the instance name and its module type, for example `cpu_core (cpu)`, and the number of cells in that scope. Type in **Filter scopes and cells…** to narrow the tree, use the chevrons to expand and collapse, and click a row to show that scope on the canvas. Toggle the panel with ++cmd+1++ / ++ctrl+1++.

From NetCrux 1.2, when the project has [cell libraries](files-and-projects.md#cell-libraries), each row also shows the scope's cell area, such as `area 1,234.5`: the Liberty `area` of every standard cell under it, summed down the hierarchy. The row says `partial` when some cell under it has no area in any library, such as a Yosys primitive or a black box, and the sum then counts only the others.

The filter matches scopes by instance or module name, and lists the cells that match it, by cell name or cell type, under their scope. A cell row has a chip icon and shows the cell type beside its name. A name too long for the panel is cut at the start, not the end, so `servant.servile.cpu.alu.add_cy_r_SB_LUT4_I3_1` reads `…alu.add_cy_r_SB_LUT4_I3_1` and the part that tells the cells apart stays in view; hover the row to see the whole name. Clicking it shows its scope, selects the cell and centers the canvas on it, the same as choosing a cell in [Search](navigating.md#search). Each scope lists its first 100 matching cells, then a **Show more** row that lists the next 100. An instance of one of your own modules stays a scope row, and clicking it shows that scope. On a flat post-synthesis netlist, where the whole design is one scope, the filter is the quickest way to find a cell by name: filtering for `add_cy` in a SERV core synthesized for iCE40 lists eleven cells, one `SB_DFF` and ten `SB_LUT4`. Nets are not listed; find them with Search.

## Inspector {#inspector}

The right panel is the **inspector**, showing the details of whatever is selected:

- **Cell**: instance name, type, kind, parameters, and its ports with their directions and what each is tied to. From NetCrux 1.2, a standard cell from the project's cell libraries also shows its [data sheet](source-and-inspection.md#cell-data-sheet), and an instance of one of your modules shows the area of the cells inside it.
- **Port**: the instance, port name, direction, width and **Tied to**: the net it is on, a constant, `x`, undriven or unconnected. A module boundary port shows `(boundary)` as its instance.
- **Wire**: net name, net ID, driver and sinks.

The **Go to source** button above the details, badged <span class="tier tier-pro">Pro</span>, opens the RTL behind the selection in the Pro [RTL source pane](source-and-inspection.md#source-pane); in Open Core it says it requires NetCrux Pro. Toggle the inspector with ++cmd+2++ / ++ctrl+2++.

From NetCrux 1.2 the inspector also holds the selected element's [annotations](annotations.md#inspector), each editable in place, and a cell's **Custom symbol** status and Symbol Editor buttons <span class="tier tier-pro">Pro</span>. Open it with the keyboard focus in it by right-clicking an element and choosing **Properties**, with `View → Properties`, or with ++alt+enter++ (++option+enter++ on macOS); double-clicking a cell still steps into its module. Tab moves through its buttons and fields only; the detail rows can be selected and copied. Press ++escape++ to return to the schematic, and ++escape++ again there to clear the selection.

The inspector is the pinned tab of the right dock. Other tabs open beside it on demand, each closed with the **×** on its tab: **Cross-Probe**, **X-Trace**, the [**Annotations**](annotations.md) list (free from NetCrux 1.1), and in Pro the analysis panels and the **Source** view.

## Diagnostics panel {#diagnostics}

The bottom **Diagnostics** panel lists the warnings and errors Yosys reported while elaborating. Severity filter chips (**Errors** / **Warnings** / **Info**) narrow the list, the **Copy Report** button on the panel's tab strip puts the whole list on your clipboard, and clicking a row copies its `file:line` so you can paste it into your editor's go-to-file dialog. Toggle the panel with ++cmd+3++ / ++ctrl+3++, or reveal it with `Tools → Tab Diagnostics…` (++cmd+shift+i++ / ++ctrl+shift+i++).

## Search & command palette {#finding-actions}

The **Search Design** dialog (++cmd+f++ / ++ctrl+f++) searches instance, cell and net names in every scope of the design, in **Substring**, **Glob** or **Regex** mode; choosing a result jumps to it on the canvas. The **command palette** (++cmd+shift+p++ / ++ctrl+shift+p++) is a fuzzy-filtered list of the actions available right now, each with its keyboard shortcut: every command on the menu bar is reachable from here without the mouse.

## Dialogs belong to their tab {#tab-dialogs}

Before NetCrux 1.2, every dialog covered the whole window. From NetCrux 1.2, a dialog that works on a tab's own design opens over that tab only: **Search Design**, and the element picker that **Add Annotation** opens when nothing is selected. The toolbar, the tab strip and the menus stay usable while one is open, and with two panes split side by side a dialog covers only the pane it belongs to, so the other pane keeps working.

A tab's dialog stays with its tab. Switch to another tab and the dialog is hidden along with the tab it belongs to; switch back and it is where you left it. The other tab can open its own copy of the same dialog meanwhile. Closing a tab closes its dialog. ++escape++ closes only the dialog, and the keys you type in it, including ++alt+enter++ and the command palette's shortcut, stay in the dialog instead of acting on the schematic behind it.

Dialogs that are about the whole app still cover the window: **Settings**, **About**, **App Diagnostics**, the command palette, and confirmation prompts.

## Tabs & split panes {#workspace}

NetCrux is a **multi-tab workspace**: every design you open gets its own tab with its own scope, zoom, selection and overlay. ++cmd+w++ / ++ctrl+w++ closes the active tab (**Close Tab**) and ++cmd+shift+w++ / ++ctrl+shift+w++ is **Close Project**, which does the same. ++ctrl+tab++ and ++ctrl+shift+tab++ cycle tabs on every platform. Drag a tab to reorder it, or drop it on the other pane. **Split Pane Right** (++cmd+backslash++ / ++ctrl+backslash++) puts two canvases side by side, so you can compare two revisions at once. It needs two or more tabs in the one pane, so neither pane starts empty: the active tab moves to the new pane on the right. The same command is the **Split Pane Right** button at the right end of the tab strip, which appears while there is a second tab to split off and goes once the workspace is split.

Drag the divider between the two panes to give one more room; neither pane shrinks below a minimum width. Double-click the divider to return to an even split. The divider is for the pointer: it is not a Tab stop. The proportion you leave is saved with the workspace and comes back at the next launch, until you close a pane, which forgets it. The workspace is saved automatically and its tabs come back at the next launch.

## Status bar, Settings & About {#status-settings}

The **status bar** along the bottom of each tab shows the first source file, the top module and the design's total cell count, the "what am I looking at" context, plus **Yosys not found** when the engine is missing and a busy indicator while elaboration runs.

**Settings** (++cmd+comma++ / ++ctrl+comma++) is organized into:

- **General**: **Auto-reload on source change** (**Prompt me** / **Reload automatically** / **Don't reload**; from NetCrux 1.2 **Prompt** / **Auto** / **Off**), **Restore tabs on launch**, **Automatically check for updates**, and, in release builds, **Enable diagnostics**.
- **Appearance**: the **Language** picker (English, 中文, 日本語, 한국어), color presets, per-token color overrides and theme packs. See [Appearance & themes](appearance-and-themes.md).
- **Privacy**: **Send anonymous usage statistics**. See [Updates, issues & privacy](user-guide/updates-and-feedback.md#usage-statistics).
- **Engines**: the Yosys binary path, from NetCrux 1.2 **Native gate-level reader**, which reads a gate-level Verilog netlist directly instead of through Yosys (see [Gate-level netlists](files-and-projects.md#native-reader)), the **Yosys time limit** (**Automatic**, **Extended** or **No limit**; see [The Yosys time limit](getting-started.md#yosys-time-limit)), **Largest scope laid out automatically**, the number of cells above which a scope waits for **Lay out anyway** instead of laying out when it opens (see [The layout engine](getting-started.md#layout-engine)), and from NetCrux 2.1 **High fan-out nets**, the number of sinks above which a net draws its first sinks and gathers the rest into summary boxes (16, 32, 64, 128 or **Off**), with **Group hidden sinks by** **Cell type**, **Module** or **Pin role** (see [High fan-out nets](navigating.md#high-fanout)).
- **Editors**: **Editor command (open source)**, the command NetCrux runs when a cross-probe peer asks it to open a source location.
- **CXP Cross-Probe**: the cross-probe server. See [Cross-probe & the suite](integrations.md#cxp-settings).
- **Keyboard Shortcuts**: view, edit, reset, import and export key bindings. See [Keyboard & mouse reference](keyboard-mouse.md#customizing).

The downloaded app adds **License** and **Collaboration**. From NetCrux 1.1, `Settings → Collaboration` is open to everyone, because a guest joining somebody else's session needs a display name and, where their organization runs its own relay, the relay address; hosting is gated where hosting happens, at **Share Session…**.

The **About box** (++f1++) shows the name and tagline, version, build and commit, platform details, the edition, Ferrite Engineering branding, and the **Eclipse Layout Kernel** attribution (elkrs, EPL-2.0), plus **Visit Website**, **Documentation**, **Submit Issue…**, **Check for Updates**, **Privacy Policy**, **Terms of Service**, **Acknowledgments** (the full open-source license list) and **Copy Version Info** actions.

!!! note "Next steps"

    Now that you can name every surface, learn [navigating the schematic](navigating.md) and [tracing signals](tracing.md).
