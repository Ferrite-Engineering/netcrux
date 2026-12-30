# Cross-probe from a waveform

You are staring at a glitch in WaveCrux and you want to see the logic that produced it. This recipe connects the two apps and moves a selection in both directions.

| | |
|---|---|
| **Goal** | Go from a signal in WaveCrux to its logic in NetCrux, and back, and see the values at the WaveCrux cursor on the schematic. |
| **Time** | About 5 minutes |
| **Tier** | Open Core. From NetCrux 1.1, every way of cross-probing is free in every edition. |
| **You will use** | [Cross-probe & the suite](../integrations.md), the [CXP integration reference](../integrations/cxp.md) and [one-step tracing](../tracing.md#fanin-fanout). |

## Setup, once {#setup}

1. Leave `Settings → CXP Cross-Probe → Enable CXP server` on in both apps: it is on by default in both.
2. Set `Settings → Editors → Editor command (open source)` if you want source-open requests to land in your editor. The default is `code -g {file}:{line}`.
3. Start both apps on the same machine. Discovery is file-based and takes a couple of seconds.

Confirm it worked: open the Cross-Probe panel (++cmd+shift+x++ / ++ctrl+shift+x++, or the toolbar button, whose badge counts connected peers). You should see WaveCrux in the peer list and no **Cross-probe server is offline.** banner; `Settings → CXP Cross-Probe` reads **Running on port 54323**.

## Waveform → schematic {#to-schematic}

Load the design in NetCrux and the matching trace in WaveCrux, then ask WaveCrux to highlight the signal's scope or net. NetCrux:

- navigates the hierarchy to that scope, or selects the instance, port or net if it exists in the current scope: a bare signal name is matched against the current scope's nets, ports and cells;
- acks `honored: true`, or `honored: false` with a reason such as `Scope top.cpu.alu not found in current design` when the loaded design does not contain it.

Then press ++bracket-left++ in NetCrux to walk back to the driver: see [Trace a signal to its source](../cookbook-trace-a-signal.md).

## Schematic → waveform {#to-waveform}

Click a cell, port or net in NetCrux. With `Settings → CXP Cross-Probe → Broadcast selection automatically` on (the default), NetCrux broadcasts a `notify_selection` carrying the canonical element path and the scope path in `metadata`. Peers decide what to do with it.

You can also target one peer explicitly: in the Cross-Probe panel, press **Send selection to this peer** on that peer's row (free in every edition from NetCrux 1.1). That sends a `request_highlight` and waits for the peer's ack. Nothing is shown when the peer honors it; if the peer went away or did not answer you get a notice that it could not act on the cross-probe, and a refusal shows the peer's reason. With nothing selected, or with the server off, the button does nothing.

Or right-click the element and choose **Cross-probe to WaveCrux** instead (free in every edition from NetCrux 1.1). With Pro <span class="tier tier-pro">Pro</span>, you can also use **Open in WaveCrux** on an analysis panel's header.

## Values at the waveform cursor {#values}

From NetCrux 2.1 the schematic can show what each wire carries at the WaveCrux
cursor, so you read the glitch on the logic that made it.

1. Open the design in NetCrux and its waveform in WaveCrux. Keep the waveform
   in the design's folder: NetCrux follows only a WaveCrux cursor on the same
   design.
2. In NetCrux, choose `View → Show Values from WaveCrux`. It is off until you
   turn it on, and each tab keeps its own choice.
3. Place the cursor in WaveCrux. Each named wire on the schematic shows its
   value beside it: a single bit as `0`, `1`, `x` or `z`, a bus in the radix
   WaveCrux shows it in (`'h0f`, `'b0101`, `'o17`, or decimal). The status bar
   reads **Values from WaveCrux at 41250 ps**.
4. Drag the cursor. The values follow once it comes to rest, and the status bar
   always names the time of the values you see.
5. Push into an instance to see its values; press ++bracket-left++ to walk back
   to the driver of a wire whose value looks wrong.

A wire WaveCrux does not have in its waveform shows no value. When WaveCrux
quits or you remove its cursor, every value disappears at once, so what you see
is never left over from an earlier cursor. `File → Export SVG` keeps the values
and adds the caption **Signal values from WaveCrux at 41250 ps**. See the
[CXP reference](../integrations/cxp.md#signal-values) for the messages.

## When nothing happens {#troubleshooting}

| Symptom | Check |
| --- | --- |
| No peers in the panel | Is the server enabled in both apps? Is anything else holding port 54323? |
| Peer visible, selections do not follow | Is **Broadcast selection automatically** on in the app you are clicking in? |
| Highlight refused | Read the reason on the ack: usually the design is not loaded or the path is not in the current scope. |
| Status bar stays on **Waiting for a WaveCrux cursor on this design** | Is the cursor placed in WaveCrux, and is the waveform in the design's folder? Values need WaveCrux 2.1. |
| Nothing works in the browser | CXP is desktop-only. Web builds cannot open sockets. |
