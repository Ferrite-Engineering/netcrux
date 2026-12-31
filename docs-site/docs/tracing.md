# Tracing signals

"What drives this?" is the most valuable question a schematic browser can answer. NetCrux answers it at three levels of depth: one-step fanin and fanout in Open Core, and the transitive Cone of Influence and the X-Trace driver chain in Pro. One-step fanin and fanout and X-Trace work within the current scope; from NetCrux 2.1 the Cone of Influence follows a signal across module boundaries.

## One-step fan-in & fan-out {#fanin-fanout}

Select a cell, port or net, then ask what touches it in one hop:

1. **Select a cell, port or net.**

    Click it on the canvas. The inspector confirms what you selected.

2. **Show fanin or fanout.**

    Press ++bracket-left++ (no modifier) for **Show Fan-in**, the cells that directly drive the selection, or ++bracket-right++ for **Show Fan-out**: its direct loads. The same commands are on the `Navigate` menu, the toolbar's **Trace** button, and the canvas context menu as **Trace Fan-in** / **Trace Fan-out**. The overlay includes the connected drivers (or loads), the edges that connect them, and the originating cell itself; everything else is dimmed, so the relevant subgraph reads at a glance.

3. **Frame the trace.**

    Press ++z++ (**Zoom to Selection**, also on the toolbar and the `Navigate` menu) to fit the view to the selection and everything the overlay highlights, so a trace whose drivers sit far apart is on screen at once. See [Zoom to Selection](navigating.md#zoom-to-selection).

4. **Clear the overlay.**

    Press ++escape++ (**Clear Selection / Overlay**) to remove the highlight and the selection. From NetCrux 2.1 a click on the canvas selects without clearing the trace, so you can select a second element and trace it beside the first: see [Several traces at once](#several-traces). Each trace is listed in the legend at the top left of the canvas, where its **×** button removes it.

Open Core tracing is one hop. Click a highlighted driver and press ++bracket-left++ again to walk back another level, and repeat until you reach a register, a module port or a constant. If the driver is a module port, pop out one scope (++cmd+bracket-left++ / ++ctrl+bracket-left++) and continue from the port on the parent side. If nothing highlights, the selection has no driver in this scope: check the boundary ports, and check the Diagnostics panel (++cmd+3++ / ++ctrl+3++) for Yosys warnings about the module.

## Cone of Influence <span class="tier tier-pro">Pro</span> {#cone}

Where the one-step overlay stops at the immediate neighbors, the **Cone of Influence** walks the whole transitive chain. From a selected cell or port it does a breadth-first traversal back through every driver (fanin cone) or forward through every load (fanout cone) until it runs out of connections, at the top module's ports, or at cells with nothing further to follow. Registers do not stop the walk.

1. **Run the cone from the selection.**

    Right-click a cell or port and choose **Show Cone of Influence (Fan-in)** or **Show Cone of Influence (Fan-out)**: the same commands are on the `Navigate` menu and the command palette. NetCrux paints the cone with an azure accent that stays visible at every zoom level, frames the view to the cone, and reports its size ("*N* cells in cone").

    From NetCrux 2.1 the cone follows the signal across module boundaries: through a submodule instance into the submodule, and through a port of the scope you are in into the module above. On the schematic of the scope you are in, NetCrux lights the cells of that scope the signal really reaches: a submodule instance it passes through is lit, but an input of that instance that does not drive the output you asked about is not followed. Each instance pin where the cone goes into a submodule or comes back out of one is ringed, and each port of the scope through which it carries on in the module above is outlined. The readout then says the cone continues through the marked pins and offers **Cone View, All Levels**, which draws the whole cone with the modules it passes through as frames (see [across module boundaries](#cone-view-across-modules)). To trace the scope alone, as NetCrux 2.0 did, turn on **Stay in this scope** in a cone view's bar: NetCrux remembers the switch for the tab, and the Cone of Influence then steps through each submodule instance as one cell. Inside a cone view the trace covers the cone on show.

2. **Show only the cone.**

    With a cone active, right-click again and choose **Show Only Cone**: the schematic hides everything *outside* the cone, turning a dense module into just the logic that participates in your question. **Show Full Design** brings the rest back, dimmed.

3. **Clear it.**

    Choose **Clear Cone of Influence** to drop the cones and return to the plain schematic, or press ++escape++ to clear every trace. From NetCrux 2.1, **Clear Cone of Influence** leaves a fan-in, fan-out or X-Trace trace on show beside the cones.

## Several traces at once, from NetCrux 2.1 {#several-traces}

Comparing two cones (the two flops of a divider, the two sides of a mismatch) no longer means running one, clearing it and running the other. From NetCrux 2.1 each trace is added beside the ones already on show:

1. **Trace the first element.**

    Select it and choose **Show Fan-in**, **Show Fan-out**, **Show Cone of Influence** <span class="tier tier-pro">Pro</span> or **Show X-Trace** <span class="tier tier-pro">Pro</span>. One trace looks as it always has: the traced cells and wires in the blue accent, everything else dimmed. A legend appears at the top left of the canvas, titled **Traces**, naming the trace, for example `q_reg: cone of influence, fan-in`.

2. **Trace a second element.**

    Click another element (the first trace stays) and trace it. Each trace now takes its own colour, in the order they were added; on the dark theme the first is sky blue, the second vermillion, then bluish green, reddish purple and yellow (on the light theme the first is a deeper blue and the fifth sky blue). The colours are chosen to stay apart for the common kinds of colour blindness. A wire both traces use is striped in both colours, and a cell both reach is outlined just outside its body in both. With more traces than colours, the colours repeat.

3. **Remove one, or all.**

    Each row of the legend has an **×** button that removes that trace; the others keep their colours, and the next trace you add takes the freed colour. When one trace is left it is drawn in the blue accent again. Press ++escape++ (on the canvas or with the focus in the legend) to clear every trace. **Clear Cone of Influence** and **Clear X-Trace** remove only their own traces. Tracing the same element in the same direction with the same command again replaces its trace rather than adding a second.

Traces belong to the scope they were made in: moving to another scope (pushing into a cell, popping out, the Hierarchy or the breadcrumb) clears them. They are not saved in a session or a workspace.

## Cone view, from NetCrux 1.2 {#cone-view}

From NetCrux 1.2 you can lay out just the neighborhood of an element instead of the whole scope. On a large flat netlist (a post-synthesis core with tens of thousands of cells in one module) the whole scope takes a while to lay out and is hard to read, while the question is usually local: what drives this pin. A cone view answers it with a small schematic of only the cells that matter.

A scope with more cells than the [layout limit](getting-started.md#layout-engine) (40,000 by default) is not laid out when you open it; the canvas says so and waits. A cone view is the way into such a scope: it needs nothing laid out first, so on a scope of hundreds of thousands of cells it still opens in a couple of seconds.

1. **Start from a cell, pin, port or net.**

    Select it, then choose `View > Cone View` (also in the command palette), or right-click it and choose **Cone View**. You do not have to wait for the whole scope to finish laying out: select the element in [Search Design](navigating.md#search) or with the Hierarchy filter and choose **Cone View**, and NetCrux stops the whole-scope layout and lays out the cone instead. On a scope that is too large to lay out whole, nothing is running to stop: the cone is the first thing drawn. You do not even have to choose it there: selecting a cell, pin, port or net in such a scope, from Search, the Hierarchy filter or a cross-probe from another tool, opens its cone (fan-in, two levels) as soon as it is selected.

2. **Read the cone.**

    The canvas shows the element and the cells that drive it, two levels deep, under their usual names. The bar above the canvas says what you are looking at, for example "Cone view of `u_alu`: 14 of 16384 cells". Selecting, tracing, Zoom to Selection, the Inspector and cross-probing work inside the cone as they do on the whole scope.

3. **Change the direction or the depth.**

    In the bar, choose **Fan-in** (what drives the element) or **Fan-in and fan-out** (what drives it and what it drives), and a depth of 1, 2, 3, 4, 6 or 8 levels. One level is the same set **Show Fan-in** lights. **All levels** <span class="tier tier-pro">Pro</span> lays out the whole cone, as far as [Cone of Influence](#cone) walks; it is also `View > Cone View, All Levels`. To start a new cone from another cell, right-click it in the cone and choose **Cone View**: the direction and depth stay as you set them.

4. **Go back to the whole scope.**

    Choose **Show Whole Scope** in the bar or `View > Show Whole Scope`. The whole scope comes back from the layout cache, framed on the element you started from, with your selection kept. A scope above the layout limit that you have not asked to lay out goes back to the message that it is too large instead, now naming what is selected and offering **Show Cone View** to open its cone again; choose **Lay out anyway** there to draw the whole scope. The cone does not reopen by itself until you select something again. Moving to another scope (pushing into a cell, popping out, the Hierarchy or the breadcrumb) also ends the cone view.

### Across module boundaries, from NetCrux 2.1 {#cone-view-across-modules}

From NetCrux 2.1 a cone view follows the signal across module boundaries. Where the cone reaches a submodule instance, it continues inside the submodule; where it reaches a port of the scope you are in, it continues in the module above. Each module it enters is drawn as a frame titled with the instance and its module, for example `u_mid (mid)`, around the cells the cone holds in it. A wire enters or leaves a frame through a pin on the frame's edge, inputs on the left and outputs on the right, each named just inside. A module the signal only passes through is drawn as an empty frame with the wire crossing it.

Crossing a port does not count as a level: one level is one cell, however many module ports lie between. Depth 1 of a flop's D pin is the cell that drives it, in whatever module that cell is.

Selecting, the Inspector, Copy Path and cross-probing name a cell inside a frame by its own path, such as `top.u_mid.g_and`. To start a new cone from a cell inside a frame, right-click it and choose **Cone View**: NetCrux moves to that cell's module and keeps the direction, the depth and the switch below.

To see the cone of the scope alone, as NetCrux 2.0 drew it, turn on **Stay in this scope** in the bar: the cone stops at the scope's ports, and each submodule instance is one cell again. **All levels** <span class="tier tier-pro">Pro</span> crosses module boundaries too, and the switch works the same way with it. NetCrux remembers the switch for the tab: the next cone view and the [Cone of Influence](#cone) use the setting you chose last.

The cone view is in NetCrux Open Core, at every depth up to eight levels, in the desktop app and the web viewer. Panning moves over the cone only: the rest of the scope is not drawn, and wires that leave the cone are not shown. A clock or reset net with more sinks than the [high fan-out limit](navigating.md#high-fanout) in the whole of its module draws its sinks in the cone up to the limit and gathers the rest into summary boxes; in a cone drawn across module boundaries the boxes of a module the cone entered sit inside its frame. With the limit **Off** such a net is not drawn in the cone, as in the whole scope with the limit **Off**. A cone view is not saved in a session or a workspace.

## X-Trace <span class="tier tier-pro">Pro</span> {#x-trace}

**X-Trace** walks the driver chain backward from a selected element, one step at a time, and reports *why* the walk stopped rather than just where. Results land in the **X-Trace** panel, which lists the chain step by step, each row naming the net and the cell or boundary port that drives it, and clicking a row selects that element and reveals it on the canvas. A name Yosys generated, which embeds the whole source path, shows as its cell type and `file:line` (`$add  dsp_mac.v:77`, or `$add  dsp_mac.v:77  (Y)` for the net it drives); hover the row for the full name. The whole chain is highlighted on the schematic at the same time.

Reach it by right-clicking a net, cell or port and choosing **Trace X Origin**, or from `Navigate → Show X-Trace` and the command palette. **Show X-Trace Panel** opens the panel on its own (useful empty, since it tells you what to select) and **Clear X-Trace** (or the panel's **Clear** button) empties the result while leaving the panel open. Closing the panel's tab keeps the chain, so reopening restores it.

X-Trace does not read simulation values yet: it follows the structural driver chain, so it answers "which path of drivers leads here", not "where did this X appear in my simulation".

### Which inputs the walk follows {#x-trace-inputs}

At each cell X-Trace follows **one** input, chosen by what the pin does:

- **Data inputs first.** A register's `D`, every input of a gate, an adder or a mux (the select included), and every input of a submodule instance count as data. The walk takes the first data input, in the cell's pin order, that leads somewhere it has not been.
- **Then control inputs.** A register's reset (`ARST`, `SRST`, async load, set and clear), then its enable, then its clock. These are followed only when no data route is left: when a register's data loops back on itself, as a counter's does, the reset is how an unknown would get in. This applies to Yosys's word-level and gate-level flip-flops and latches and to the iCE40 `SB_DFF` family.
- **Loops are stepped around.** When every input of a cell leads back onto the path, the walk backs up to the last cell that still has an untried input and continues from there. A register's hold loop (`q <= en ? d : q`) therefore leads on to `d`.

### What counts as an origin {#x-trace-origins}

The walk stops at the first cell that can produce an unknown by itself, and the panel says why:

| Reason shown | When |
|---|---|
| **undriven input** *pin* | An input of the cell is on a net nothing in the scope drives. The same pin draws the undriven stub on the canvas. |
| **input** *pin* **tied to x** | An input of the cell is tied to a constant with an `x` bit. A `case` with no `default` elaborates to one of these. |
| **register with no reset** | The cell is a flip-flop or latch with no reset on a net and no initial value, so it powers up unknown. A reset tied to a constant does not count; an initial value (`reg q = 1'b0;`) does, and iCE40 flops power up at 0. |
| **no driven inputs** | Nothing in the scope drives any input of the cell: a constant or other primary driver. |

An undriven or `x`-tied input wins over continuing up the cell's other inputs, because it is a certain source where a driven input is only a candidate. The last row of the chain names the origin cell.

### Why the walk stopped {#x-trace-status}

The status line at the top of the panel gives one of four reasons the walk stopped:

| Status | What it means |
|---|---|
| **Origin reached on this path** | The walk reached an origin, and the status adds the reason from the table above. |
| **Boundary reached** | The walk hit a boundary port of the current scope; the value comes from outside this module. |
| **Depth limit reached** | The chain was longer than the depth limit, and the walk stopped before an origin. |
| **Combinational cycle** | The driver chain loops back on itself with no other way out. |

A selection with nothing to trace from (a boundary *input*, which is itself a primary driver) offers no **Trace X Origin** entry, rather than running a walk that returns nothing. Selecting a cell starts the walk on the wire it drives, so the cell itself is checked first.

!!! note "A chain, not the chain"

    X-Trace reports *one* route back through a cone that usually has many. That is what makes it fast and readable, and it is worth knowing before you use a chain as evidence: it answers "where could this have come from", not "everywhere it could have come from". A fully reset design often has no origin in it at all, and the walk then ends at a boundary port. When you need the whole set, run [Cone of Influence](#cone) instead: it does not pick a path.

!!! note "Large designs trace in the background"

    On a big scope the cone and X-Trace walks run on a background isolate so the UI stays responsive: you keep panning and zooming while the trace computes, and the overlay appears when it is ready.

## Take the answer with you {#export}

[Export](files-and-projects.md#export) the view as PNG (++cmd+shift+e++ / ++ctrl+shift+e++): it captures the canvas as drawn, overlay and dimming included. SVG export draws the plain schematic without the dimming; from NetCrux 2.1, with two or more traces on show, it draws each trace in its colour over it, shared wires striped and shared cells outlined as on the canvas. The legend is not part of either export. On the command line, `netcrux render` with two or more `--cone` targets in one scope draws them the same way, and `--legend` names each in its colour (see [render](cli/headless.md#render)).

!!! tip "Recipe"

    The [Trace a signal to its source](cookbook-trace-a-signal.md) recipe walks the whole fanin → cone → X-Trace progression on a real example.
