# NetCrux (Open Core) — Verification Guide

> **Purpose.** Pre-release end-user verification reference for every Open Core NetCrux feature. Run the relevant sections before any tagged release. For a major release, run all sections.
>
> **Companion documents.**
> - `VERIFICATION_CHECKLIST.md` (sibling, this folder) — quick sign-off bullet list.
> - The Pro overlay's own verification guide. Pro builds **inherit every Open Core check**; that guide covers only the Pro/Enterprise delta.
>
> **Discipline.** This document grows alongside the implementation. Every user-visible open-core feature has a populated section here, and writing that section is a mandatory part of the same commit set that ships the implementation — see `CLAUDE.md` → "Verification Documentation Required."

---

## 1. How to use this document

### 1.1 Pre-release flow

1. Run §2 (fixture inventory) — confirm every fixture is present and current.
2. Run the per-feature sections corresponding to the features that changed since the last release.
3. Cross-check tier-gate scenarios for any feature that has been promoted into / out of a tier.
4. Sign off via §99.

### 1.2 Per-test format

Each test follows this structure:

- **What it does** — plain-language description of the feature, written for someone who is not yet an expert.
- **Setup** — what test data, configuration, or pre-conditions are needed.
- **Steps and expected behavior** — exact actions and what correct output looks like.
- **Diagnostics-assisted verification** — what to cross-reference in the diagnostics panel (once it exists per WaveCrux ARCHITECTURE.md §8.8).
- **Edge cases / break-it tests**.
- **Automation Assessment** — integration test / widget test / hybrid / manual. Reuse the WaveCrux coverage taxonomy.

### 1.3 Coverage status legend

Identical convention to WaveCrux's `wavecrux/verification/VERIFICATION_GUIDE.md` §1.4:

| Marker | Meaning | Pre-release human action |
|---|---|---|
| `[Coverage: UNIT]` | `flutter_test` unit test (models, services, providers, painters, golden snapshots) | Skip unless test file changed |
| `[Coverage: WIDGET]` | `flutter_test` widget/unit test with full `ProviderScope` | Skip unless test file changed |
| `[Coverage: INTEGRATION_TEST]` | Flutter `integration_test/` against a running app | Skip per platform once the integration test is green |
| `[Coverage: INTEGRATION_TEST — pending]` | Should be `integration_test/`, not yet implemented | **Run manually until the test lands** |
| `[Coverage: WIDGET — pending]` | Should be widget-tested, not yet implemented | **Run manually until the test lands** |
| `[Coverage: MANUAL]` | Inherently requires human judgement (UX, accessibility, visual polish) | **Always run during sign-off** |
| `[Coverage: HYBRID]` | Direction/threshold automated; absolute value requires human judgement | **Run the human portion at sign-off** |

---

## 2. Fixture inventory

All fixtures live under `verification/fixtures/` and are committed to the repo. Generation scripts live under `tool/`.

| Folder | Files | Purpose |
|---|---|---|
| _(none yet)_ | | A feature adds its fixture rows here when it lands |

---

## 3. Foundation

The foundation is the pipeline spine everything else stands on: the `NetlistModel` domain types, the Yosys elaboration pipeline (availability probe → runner → JSON parser → diagnostics), the ELK layout foundation, the theme system, and the app-shell scaffolding (keyboard shortcuts, command palette, file-open + recent files, CLI parsing, desktop hardening). Several runtime pieces have since migrated into the cross-suite `crux_yosys` package; the NetCrux-side providers are thin Notifiers over that API. The workspace shell superseded the original Welcome screen with the empty-canvas state (§4.1.6) — the file-open / recent-files / CLI plumbing verified here still backs it.

### 3.1 NetlistModel domain types — JSON round-trip and top detection

- **What it does.** The immutable domain layer (`lib/domain/models/netlist/`) that every downstream feature reads: `Module`, `Cell`, `Net`, `Port`, `BitRef` (sealed `NetBit` / `ConstantBit`), `PortDirection`, and `HierarchyNode`. Value equality, `copyWith`, and `fromJson`/`toJson` round-trip. Both Yosys top-attribute encodings (`'1'` and `'00000001'`) are detected as the top module.
- **Setup.** None — pure Dart, no Yosys.
- **Steps and expected behavior.**
  1. Load a design (any fixture) and inspect the hierarchy. Expected: the top module is auto-rooted (the `(* top *)` attribute is honored regardless of its bit-encoding).
  2. Round-trip a design through export-JSON → re-open (§4.8). Expected: identical module / cell / net / port structure.
- **Edge cases.** A `modules`-less JSON root surfaces a `FormatException`, not a crash. Constant bits (`ConstantBit`) and named net bits (`NetBit`) are distinguished in port bindings.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `NetlistModel` fromJson / topModule (both encodings) / toJson round-trip / value equality / copyWith | `[Coverage: UNIT]` (`test/domain/models/netlist/netlist_model_test.dart`) |
  | `Module` / `Cell` / `Net` / `Port` / `BitRef` / `PortDirection` / `HierarchyNode` per-type round-trip + equality | `[Coverage: UNIT]` (`test/domain/models/netlist/{module,cell,net,port,bit_ref,port_direction,hierarchy_node}_test.dart`) |
  | `modules`-missing → `FormatException` | `[Coverage: UNIT]` (`test/domain/models/netlist/netlist_model_test.dart`) |

### 3.2 Yosys elaboration pipeline — availability probe, runner, JSON parser, diagnostics

- **What it does.** The four-stage HDL→netlist pipeline. `YosysAvailabilityService` probes `yosys -V` through an injectable `ProcessRunner` and returns structured reason codes (`not_on_path` / `exec_failed` / `banner_unparsed`), surfaced to the UI via the keep-alive `yosysAvailabilityProvider`. `YosysRunner` spawns yosys with `-q -p <script>`, writes `write_json` to a temp file (avoiding log interleaving on stdout), and returns a sealed `YosysRunResult`; empty/missing JSON is a failure even at exit 0. `YosysJsonParser` decodes into `NetlistModel`, mapping every decode failure to a `YosysJsonParseException` with a one-line message and retained `cause`. `yosysErrorDiagnosticProvider` parses stderr into structured `YosysDiagnostic` records. The runtime for the probe / runner / diagnostic parser now lives in cross-suite `crux_yosys`; NetCrux keeps the Riverpod wrappers and the netlist-specific `YosysJsonParser`.
- **Setup.** A host with `yosys` on PATH for the live end-to-end path; the parse-only path needs no Yosys.
- **Steps and expected behavior.**
  1. Launch with Yosys absent from PATH. Expected: the availability provider reports unavailable with the `not_on_path` reason; the UI shows the elaboration-unavailable envelope (§4.1.7), never a raw exception.
  2. Open `test/fixtures/verilog/and2.v` with Yosys present. Expected: it elaborates, parses to a `NetlistModel`, and lays out.
  3. Open a design that emits Yosys warnings. Expected: the warnings reach the Tab Diagnostics drawer (§5.7) as structured rows.
- **Edge cases.** Exit-0-with-empty-JSON is treated as failure. Malformed / non-object / nested-type-error JSON surfaces as `YosysJsonParseException` (never a raw `toString`). Unparseable version banners return the `banner_unparsed` reason rather than throwing.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Availability provider resolves the service result; not-found probe does not throw | `[Coverage: UNIT]` (`test/services/yosys/yosys_availability_provider_test.dart`) |
  | Runner provider wiring (spawn, temp-file JSON, empty-JSON-as-failure) | `[Coverage: UNIT]` (`test/services/yosys/yosys_runner_provider_test.dart`) |
  | JSON parser happy path + malformed-input → `YosysJsonParseException` | `[Coverage: UNIT]` (`test/services/yosys/yosys_json_parser_test.dart`); fuzz corpus `test/services/yosys/yosys_json_fuzz_test.dart` |
  | stderr → structured `YosysDiagnostic` record parsing | `[Coverage: UNIT]` (`test/services/yosys/yosys_diagnostic_provider_test.dart`) |
  | Full Verilog → yosys → parse → layout end-to-end | `[Coverage: INTEGRATION_TEST]` (`test/integration/verilog_pipeline_test.dart`, real-yosys group; skipped with a reason when yosys is absent) + `[Coverage: MANUAL]` (live open on a real host) |

### 3.3 ELK layout foundation: the elkrs solve, buildElkInput, disk cache

- **What it does.** The layout half of the pipeline. `NetlistLayout` domain types (`BoundingBox`, `LayoutPoint`, `NodePosition`, `EdgeRoute`, `NetlistLayout`) mirror ELK's coordinate system so the renderer paints without axis flips. `ElkLayoutService` drives the one layout engine, the vendored elkrs port of ELK (`native/elk_ffi` on desktop, `native/elk_wasm` in a Web Worker on web); the pure `buildElkInput` converts a `Module` into ELK input JSON; the `solverFactory` seam (an in-process `ElkSolver`) keeps the service unit-testable; all failures surface as `LayoutException`. From 2.0 there is no elkjs and no `flutter_js` in any build, and no `NETCRUX_LAYOUT_ENGINE` switch. Solves run on a background isolate and are served from two content-hash caches: a bounded in-session memory cache (LRU, capped at 16 entries / 64 MB of result-JSON size proxy, never evicting the entry just stored) and a disk cache that survives restarts.
- **Setup.** Desktop build (the isolate + native engine path); a design with a handful of cells.
- **Steps and expected behavior.**
  1. Open a design and navigate a scope. Expected: cells become boxes, ports become boundary nodes, nets route as edges; the schematic reads correctly with no flipped axes.
  2. Re-open the same scope (in-session or across restart). Expected: the cached layout returns instantly (no re-solve); `layout-cache/*.json.gz` appears under app-support.
  3. Walk a deep hierarchy, visiting more than 16 distinct scopes, then return to the scope you are currently viewing. Expected: it is still instant — the current scope is never the eviction victim. Returning to a long-ago scope may re-solve (evicted from memory) but is still served from the disk cache.
  4. **Fixed pin faces.** Open the iCE40 SERV netlist (unpack `test/fixtures/netlist/serv_ice40/captured/serv_ice40.netlist.json.gz` with `gunzip -c` and use **Open Netlist JSON…**) and zoom into any `SB_LUT4` and any flip-flop. Expected: every input pin is on the left edge of its box and every output on the right, including LUTs on a feedback loop (a flop's Q feeding back to its own D) and pins with no wire. `buildElkInput` sets `elk.portConstraints: FIXED_SIDE` on every cell and `elk.port.side` on every pin (`elkPortSideFor`: inputs and pins with no recorded direction `WEST`, outputs and inouts `EAST`); the engine honours it, and so do the stored ELK references it is held to. Repeat in the web viewer, which runs the same port as WebAssembly (§5.1).
  5. **Port names (from 1.2).** Open a small gate-level design whose module has `vdd` and `vss` inout supply ports beside `clk`, `d` and `en` inputs (for example four standard cells with their power pins on the supplies) and zoom to the detail band. Expected: every port's name is fully readable; no neighbouring port, cell or other name covers it; each name sits on the side of its box away from its wire (inputs and supply ports that drive their nets on the left, outputs on the right). `buildElkInput` gives each port node its name as a sized label outside the box (`BoundaryPortLabel`), so both engines leave room for it, and the canvas and the SVG export draw it on the same side.
  6. **High fan-out nets (from 2.1).** Open picorv32 (`test/fixtures/netlist/picorv32/captured/picorv32.netlist.json.gz`, unpacked) on the `picorv32` scope. Expected: the clock and reset nets are drawn dashed to their first 32 sinks in name order (`ff2` before `ff10`), with a stack of summary boxes beside each net such as `DFF ×812`; no box overlaps a cell. Click a box: a list of `cell.pin` rows opens; choose one: that pin is selected and its cell framed. From the keyboard, press Alt+Down until the screen reader says `Summary box DFF ×812. Press Enter to list its sinks.`, then Enter: the same list opens, the arrow keys move between its rows and Enter chooses one. In `Settings > Engines > High fan-out nets` choose **Off**: the nets are unrouted as in 2.0; choose **Pin role** under **Group hidden sinks by**: the boxes read Clock, Reset, Enable or Data. Save as SVG: the boxes and the dashes are in the file. Enter a Cone View of a flop: the clock's cone sinks are drawn up to the limit.
- **Edge cases.** A malformed / empty ELK input raises `LayoutException` (the same type on web, §5.1). A net above the high fan-out limit routes its first sinks and gathers the rest into summary boxes rather than exploding the solve; with the limit **Off** it is skipped whole, as before 2.1, and the ELK input is unchanged. The fixed-side options change every ELK input, so layouts cached before them are solved again once.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `buildElkInput` conversion + `ElkLayoutService` solve + isolate offload + layout cache (incl. LRU entry-cap + byte-bound eviction and the never-evict-the-newest rule) + `LayoutException` mapping | `[Coverage: UNIT]` (`test/services/layout/elk_layout_service_test.dart`) |
  | `NetlistLayout` / `NodePosition` / `EdgeRoute` (modern `sections` + legacy `bendPoints`) / `BoundingBox` round-trip + equality | `[Coverage: UNIT]` (`test/domain/models/layout/*_test.dart`) |
  | The production path: a real native solve on the worker isolate, reused warm | `[Coverage: UNIT]` (`elk_layout_service_test.dart`, "isolate offload (production path)"; fails under `CI=true` without the built library) + `[Coverage: MANUAL]` (§9.9 live render) |
  | `buildElkInput` emits `FIXED_SIDE` per cell and the side per pin, with no `properties` map beside them; `elkPortSideFor` (step 4) | `[Coverage: UNIT]` (`test/services/layout/elk_layout_service_test.dart`) |
  | The native engine keeps a feedback loop's pins and a wireless pin on their faces; the test fails against `FREE` (step 4) | `[Coverage: UNIT]` (`test/services/layout/native_elk_solver_test.dart`) |
  | elkrs matches the stored ELK references (elkjs 0.9.3 output, made outside the app) coordinate for coordinate on NetCrux inputs, serv_ice40 included, and every pin of the references sits on its fixed face (step 4) | `[Coverage: UNIT]` (`test/services/layout/native_elk_parity_test.dart`, references under `test/fixtures/layout/`) |
  | No elkjs bundle, no `flutter_js` in `pubspec.yaml` or `pubspec.lock`, and no plugin registrant or build rule naming `flutter_js` or QuickJS (netcrux#86) | `[Coverage: UNIT]` (`test/static/bundled_license_assets_test.dart`, "no elkjs and no flutter_js") + `[Coverage: CI]` (the web build asserts no `elk.bundled.js` in the bundle) |
  | Pin faces on a real FPGA netlist, desktop and web (step 4) | `[Coverage: MANUAL]` |
  | Port names: the label side rule, sized labels in the ELK input, and a native layout where no name is covered or crosses its own wire; the canvas draws a driving inout's name on its west side (step 5) | `[Coverage: UNIT]` (`test/services/layout/boundary_port_label_layout_test.dart`, `test/features/viewer/rendering/schematic_painter_test.dart`) + `[Coverage: MANUAL]` |
  | High fan-out nets (step 6): 32 sinks routed and 33 boxed at the limit of 32, `0` byte for byte off, each grouping in natural order, grouping by module on a design Yosys flattened (`test/fixtures/netlist/flatten_fanout/captured/`), the pin-role rule (Yosys, Liberty, names), cone view, selector banks kept, stack expansion, the native engine's boxes; the Liberty clock, reset and enable pins, a clock gate's clock read from the sky130 data sheet; the click list in every locale and the wire click; a box lit by a trace keeps its wire lit, in filter view too; the SVG boxes and dashes; the golden; the setting's tile, codec and provider wiring; solve time both ways | `[Coverage: UNIT]` (`test/services/layout/fanout_summary_plan_test.dart`, `test/services/liberty/liberty_pin_roles_test.dart`, `test/services/export/svg_exporter_fanout_test.dart`, `test/services/settings/netcrux_settings_codec_test.dart`, `test/features/project/providers/current_laid_out_graph_provider_test.dart`, `test/features/viewer/rendering/fanout_summary_trace_test.dart`) + `[Coverage: WIDGET]` (`test/features/viewer/widgets/fanout_summary_menu_test.dart`, `test/features/viewer/rendering/fanout_summary_golden_test.dart`, `test/features/settings/screens/settings_screen_categories_test.dart`) + `[Coverage: PERF]` (`test/benchmarks/fanout_summary_bench_test.dart`) + `[Coverage: MANUAL]` (step 6) |
  | High fan-out nets by keyboard and screen reader: reaching a summary box and its sink list without a pointer | `[Coverage: UNIT]` (`test/features/viewer/widgets/schematic_fanout_keyboard_reach_test.dart`: Alt+Down visits every box after the cells and ports and wraps, each announced by its label in every locale and pinned in `test/features/viewer/widgets/goldens/fanout_summary_keyboard_walk.txt`; Enter or the Menu key opens the sink list, the arrow keys walk its rows, Enter chooses one and Escape returns focus to the canvas) |

### 3.3a Layout progress and Cancel, no time limit (from 1.2)

- **What it does.** While a scope lays out, the canvas shows its cell count, a progress bar, the phase the engine is in and the time so far, and a **Cancel** button. The vendored elkrs reports each pipeline step as one of ELK Layered's five phases with the share of steps done, and checks a cancel token at every step, at each layer of a crossing-minimization sweep and in the network simplex pivot loop (`native/vendor/elkrs/VENDORED.md` change 5). On desktop `native/elk_ffi` runs each solve as a job (`elk_job_start` / `elk_job_poll` / `elk_job_cancel` / `elk_job_finish`) on its own thread; the worker isolate polls it (`driveElkSolveJob`, 1 ms doubling to 8 ms, so collecting the result adds at most 8 ms), forwards progress to `ElkLayoutService.progress`, and passes a cancel on, so the solve stops within a pipeline step and the worker stays warm. On web the wasm worker posts progress messages from inside the solve, and Cancel terminates the worker. From 2.0 elkrs is the only engine on desktop and web: the elkjs escape hatch (`NETCRUX_LAYOUT_ENGINE=elkjs`), its interrupt path and its fallbacks are gone (netcrux#86). When the engine itself does not load (the native library missing from the bundle, or the wasm worker, glue or module missing from the deployment), the layout fails with **Layout failed** and a body that names the file, and the next layout tries again. Cancel shows **Layout stopped.** with **Lay out again**; a scope change, entering or leaving a cone view, or closing the tab cancels through the same `cancelInFlightLayout`. `layoutTimeoutFor` and its two-to-twenty-minute limit are gone: every engine can be stopped by the user, and a timer could not stop a hung native thread in any case (killing the isolate leaves the engine's thread running), so the user's Cancel is the whole safety net. From 2.1 the work around the solve stays off the UI thread too: `ElkLayoutService.layout` builds the ELK input of a large whole scope on a worker isolate, sending the module across in slices of about 4 ms each, and parses a large result on another isolate (`lib/services/layout/elk_layout_prep.dart`); the scene index collects its sections one event-loop turn at a time; and elkrs checks the cancel while it reads the input, hands the layout back and writes the result, not only at pipeline steps (`native/vendor/elkrs/VENDORED.md` change 6), so a Cancel frees the core within a fraction of a second wherever it lands.
- **Setup.** Desktop build (native engine); the captured `picorv32` and VexRiscv designs, and `grid_100k` (`test/fixtures/netlist/grid_100k/generated/grid_100k.netlist.json.gz`, opened with **Open Netlist JSON…** after `gunzip -c`). For step 5a, a copy of the desktop build with the native library removed: `NetCrux.app/Contents/Frameworks/libelk_ffi.dylib` on macOS, `bundle/lib/libelk_ffi.so` in the Linux build, `elk_ffi.dll` beside `netcrux.exe` on Windows.
- **Steps and expected behavior.**
  1. Open `grid_100k` (a few seconds of layout). Its 100,000 cells are above the 40,000-cell size gate (§3.3b; the estimate reads about 12 GB, the peak measured about 2.7 GB), so the canvas first shows the size gate; choose **Lay out anyway**. Expected: the line under the bar reads **Preparing the layout** until the engine reports its first phase, then moves through **Breaking feedback loops**, **Assigning cells to columns**, **Reducing wire crossings**, **Placing cells** and **Routing wires**, with the elapsed seconds after the phase; the bar fills from left to right and sweeps, not full, while the wires are routed; the line under it says to select a cell and choose **View > Cone View** to look at part of the scope; Search stays enabled; the window stays responsive. A phase is never shown twice.
  2. Open it again in a new tab and press **Cancel** halfway. Expected: **Layout stopped.** and **Lay out again** at once, and the CPU falls back to idle within a moment (Activity Monitor or `top`: no `elk-layout` thread busy). Press **Lay out again**. Expected: the progress view comes back and the scope lays out.
  3. While a large scope lays out, select a small scope in the Hierarchy. Expected: the small scope paints at once and the abandoned solve stops (no CPU left on it); returning to the large scope lays it out again.
  4. While `grid_100k` lays out, select a flop in **Search** and choose **Cone View** (§4.7a step 7). Expected: the whole-scope solve stops and the cone appears, and its elapsed time starts from zero, not from the whole-scope run's.
  5. Open VexRiscv and let it finish. Expected: the bar fills phase by phase, the schematic paints in a few seconds, and nothing ever reports "layout timed out". Setting `NETCRUX_LAYOUT_ENGINE=elkjs` (the 1.x escape hatch) changes nothing: the same engine lays it out.
  5a. In the copy without the native library, open any design and select a scope (from 2.0). Expected: the canvas reads **Layout failed** with "The layout engine did not load: `libelk_ffi.dylib` is missing or damaged…" (the platform's file name), never **Elaboration failed**, and the Hierarchy stays populated; **Details** holds the loader's own message. Selecting another scope shows the same. Before 2.0 the app switched to elkjs silently.
  5b. A layout failure of any kind reads **Layout failed** on the canvas, never **Elaboration failed**, and the Hierarchy stays populated.
  6. In the web viewer, load VexRiscv (§5.1 step 8). Expected: the bar fills with phase names as on desktop; Cancel stops it.
  7. Responsiveness on a 100,000-cell scope (from 2.1; on Windows this is the hand check for the three figures measured before it). Use a profile build (`flutter build windows --profile`, or `--profile` for macOS or Linux) and open DevTools' Performance view. (a) Open `grid_100k` and choose **Lay out anyway**: the longest UI frame between the press and the first phase name is the first figure (it was 1.3 to 1.5 s on Windows before this change). (b) Let the layout finish: the longest UI frame between the last phase name and the schematic on screen is the second figure (about 1.9 s before). (c) Open it in a new tab, wait until **Reducing wire crossings** or a later phase shows, and press **Cancel** while watching the `elk-layout` thread in Process Explorer (Windows) or the process in Activity Monitor or `top`: the time until no core is busy is the third figure (about 2.7 s before, 1.2 s when cancelled while **Preparing the layout** showed). Expected: (b) and (c) well under a quarter of a second, and (a) at most about a quarter of a second (the schematic graph is built in steps of a few milliseconds between frames; what remains is the garbage collector's pauses while the input is built on another isolate), the window moving and repainting throughout, and the schematic the same as before.
- **Edge cases.** Polling shows the latest report, so a fast layout may skip phases on screen; the bar never goes backwards within one scope (`monotonicLayoutProgress` drops a report of an earlier phase and holds the share done). A cancel after the solve finished changes nothing. A solve that ends after a newer one started leaves the newer one's progress alone (`_solveGeneration`). If the native engine ever hung inside a loop with no check, Cancel would still return the canvas at once; the stuck thread would keep a core busy until the app quits, which a watchdog could not change either.
- **Measured** (Apple M4 Pro, 2026-10-22, before and after this change, two runs each). The engine: `cargo bench --bench netlist_layout` in `native/vendor/elkrs` (criterion, unmonitored path), picorv32 385.5 / 381.7 ms, VexRiscv 2.347 / 2.309 s, its DataCache 94.5 / 92.8 ms and InstructionCache 24.3 / 24.1 ms. The app path, native job polled in process: `flutter test test/benchmarks/cone_layout_bench_test.dart --dart-define=RUN_BENCHMARKS=true --dart-define=CONE_BENCH_FIXTURES=picorv32,chain_10k`, whole scope picorv32 530 and 536 / 527 and 526 ms, chain_10k 443 and 449 / 443 and 446 ms, every cone within the run-to-run spread (about 15 ms). `elk_layout_bench_test.dart` (the Dart side on a stub engine) is unchanged at 20 / 21 ms for chain_1k and 77 / 78 to 88 ms for chain_10k. Output is byte-identical to `2651159` on the netlist corpus and 5,000 random graphs.
- **Measured, 2.1** (Apple silicon Mac mini, other builds running, `grid_100k`, before and after the change, two runs each). `flutter test test/benchmarks/layout_pipeline_bench_test.dart --dart-define=RUN_BENCHMARKS=true` (test VM, so slower than a release build): the longest stretch the calling isolate was blocked while `layout()` ran with an instant engine was 885 to 971 ms with the input built and the result parsed inline (the pre-2.1 path; building the input took 557 ms, encoding it 317 to 349 ms, hashing it 249 to 257 ms, decoding the result 450 to 533 ms), and 120 to 231 ms with the default off-isolate path, about what an isolate that only decodes the same result and shares nothing back costs it (114 to 153 ms: pauses of the garbage collector the isolates of one group share). Sending the module to another isolate in one message blocked the sender 507 to 513 ms, which is why it goes in slices. The scene index warm blocked 48 to 55 ms before and 22 to 29 ms after; the first frame of the scope paints in 14 to 16 ms against 3 to 10 ms for the frames after it, so the painter has no whole-scope work left in it. The engine, release build, `grid_100k` (solve about 2.6 s), at the same machine load: before, a Cancel in the opening stretch stopped the job after 361 to 659 ms, and one after the last pipeline step was not seen at all (the job ran on for 0.14 to 1.1 s and completed); after, every Cancel tried, from 600 ms to 2.2 s into the solve, stopped it in 67 to 164 ms. Under a load average above 140, Cancels in the opening stretch took up to 964 ms, most of it the JSON parse and freeing the parsed input, both slowed by the load. Parsing the input text, about 200 to 250 ms here, is the one step a Cancel waits for.
- **Measured, 2.1, the schematic graph** (Apple silicon Mac mini, 2026-12-31, other builds running, `grid_100k`, the same bench, rows `steps`, `offIsolateSteps` and `slicedSteps`). Built in one piece, the scope's graph took 297 to 413 ms (`graphMs`), the largest block left after the input moved off the UI isolate. Built in steps (`ElkLayoutService.schematicScope`), the longest stretch the calling isolate was blocked was 9 to 15 ms with the desktop kind's 4 ms steps (one run saw 217 ms, a garbage-collector pause after the run before's input worker, against 224 ms for the control in the same run) and 10 to 18 ms with the web kind's 8 ms steps, the build taking 177 to 247 ms in all. Sending the module to a worker isolate in slices to build the graph there instead blocked it 137 to 226 ms, the pauses of the heap the isolates share, which is why desktop builds it in steps too. Those figures were taken while five walks still ran over the whole scope in one step (the nets' initial values, two walks over the ports, and the two copies of the cells made when any cell gains a declared pin or loses a supply pin); each of them now runs in steps of 512 too, and no step reads more than two steps' worth of the scope's cells, ports or nets (the step-bound test in `test/services/layout/elk_layout_prep_schematic_test.dart`). Run again the same day under far heavier load (load average 87 to 127), the bench's control alone was blocked 12 to 28 ms and the schematic rows 67 to 319 ms before and after that change alike, so the figures above are the last measured on a quiet enough machine; step 7 is the check.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | The input built and the result parsed off the calling isolate (per-isolate work counters stay at zero), the same input text, cache key, selector banks and layout as the inline build for a chain and the case decoder, in slices too; a cone view and a small module built inline; an abandoned build or parse ends in `LayoutCancelledException`; a Cancel while the input is built, or right after `layout()` is called, ends the call at once and nothing is solved; the production default with the native engine | `[Coverage: UNIT]` (`test/services/layout/elk_layout_prep_test.dart`) |
  | The scope's schematic built in one piece, in steps as on desktop and in steps as on web gives, on eight designs (hand-built, fsm, adder4, the case decoder, serv_ice40, picorv32 and two sky130 designs with their cell library), the graph and laid-out module recorded before it was built in steps, every scope of each, as a SHA-256 of their text; a large scope is built in steps with the event loop free between them, a small one on desktop in one piece, and no step reads more than two steps' worth of the scope's cells, ports or nets; abandoned, or cancelled through the service, it stops with `LayoutCancelledException`. The laid-out graph provider builds it once through the service, lays out the graph and module that build gives, and Cancel or closing the tab during the build ends it with nothing laid out | `[Coverage: UNIT]` (`test/services/layout/elk_layout_prep_schematic_test.dart`, `test/features/project/providers/current_laid_out_graph_provider_test.dart`) + `[Coverage: PERF]` (`test/benchmarks/layout_pipeline_bench_test.dart`) |
  | A cancel lands promptly wherever it falls in a 60,000-node chain's solve: within an eighth of the solve time (200 ms at least) at eight points from opening to closing | `[Coverage: CI]` (`native/elk_ffi` test `a_cancel_stops_a_large_chain_promptly_wherever_it_lands` in the `rust` job) |
  | The three Windows figures of step 7 | `[Coverage: MANUAL]` (step 7) |
  | `LayoutPhase` codes and names; `driveElkSolveJob` passes each new report on once, returns the result, a cancelled job throws `LayoutCancelledException`; an in-process job solver publishes progress on `ElkLayoutService.progress` and clears it, and `cancelInFlightLayout` stops it with the next layout running | `[Coverage: UNIT]` (`test/services/layout/elk_layout_service_test.dart`) |
  | The native job: same bytes as `solve`, phases never revisited, share done only grows, last report edge routing; a cancelled 20,000-cell loop stops with `LayoutCancelledException` in well under its layout time | `[Coverage: UNIT]` (`test/services/layout/native_elk_solver_test.dart`, skips without the built library) |
  | The isolate path with the native engine: cancel completes the call with a cancel and the next layout runs | `[Coverage: UNIT]` (`elk_layout_service_test.dart`, "cancelInFlightLayout abandons a running solve") |
  | The progress view: phase name and determinate bar, Cancel to Layout stopped, Lay out again shows progress again, labels for every phase in all five locales | `[Coverage: WIDGET]` (`test/features/workspace/widgets/project_tab_content_test.dart`, "layout progress and Cancel") |
  | The job ABI: same bytes as `elk_layout_json`, status 2 for a cancelled job, a late cancel changes nothing, a rejected input is status 1 | `[Coverage: CI]` (`native/elk_ffi` tests in the `rust` job) |
  | elkrs: a monitored run gives the bytes of an unmonitored one on every golden and two corpus cases; cancel up front, from the callback and from another thread; network simplex and the layer sweep stop on a cancel | `[Coverage: CI]` (`native/vendor/elkrs/tests/progress_cancel.rs` and unit tests in the `rust` job) |
  | Web: the worker posts every phase in order and the layout equals an unwatched one | `[Coverage: CI]` (`test/services/layout/elk_wasm_web_test.dart`) |
  | Byte identity of the monitored engine on the netlist corpus and 5,000 random graphs against `2651159` | `[Coverage: MANUAL]` measurement (VENDORED.md change 5) |
  | A native library that does not load is a `LayoutFailureKind.engineUnavailable` `LayoutException` naming the platform's file (`libelk_ffi.dylib`, `libelk_ffi.so`, `elk_ffi.dll`), through the service, with the next layout trying again; the failure crosses the worker isolate with its kind and file (step 5a) | `[Coverage: UNIT]` (`test/services/layout/native_elk_solver_test.dart`, "a library that does not load"; `elk_layout_service_test.dart`, `LayoutException` group) |
  | A missing worker script, glue or wasm module is the same failure naming that file, logged on the console, not latched (§5.1 step 10) | `[Coverage: CI]` (`test/services/layout/elk_wasm_web_test.dart`) |
  | Layout failed versus Elaboration failed, and the engine-unavailable body naming the file, in all five locales (steps 5a and 5b) | `[Coverage: WIDGET]` (`test/features/workspace/widgets/schematic_error_view_test.dart`) |
  | CPU after Cancel, a scope change and a cone view switch on a live canvas; a build without its native library (steps 2 to 5a) | `[Coverage: MANUAL]` |

### 3.3b A scope too large to lay out whole (from 1.2)

- **What it does.** A scope with more cells than the layout limit (`Settings > Engines > Largest scope laid out automatically`, 40,000 by default, `No limit` turns it off) is not laid out when it is opened, entered or restored. The canvas shows **This scope is too large to lay out whole**, the scope's name and cell count, the way forward (select a cell in the Hierarchy or find one with Search, then `View > Cone View`), **Lay out anyway** and the estimated memory of the whole layout (130 KiB a cell). The schematic graph and the ELK input are not built for the scope, so opening a scope of 844,208 cells costs nothing. The Hierarchy, Search, the Inspector and cone views work while it waits; a cone view of the scope is laid out at once. **Lay out anyway** lays the scope out with the usual progress view and **Cancel**, and the choice lasts until the tab closes. A restored tab asks again.
- **Setup.** Desktop build. A generated gate-level netlist of about a million cells (`tool/gen_gate_netlist.py` with `--gates 1000000`, then `yosys -p "read_liberty -lib cells.lib; read_verilog design.v; hierarchy -top top; proc; write_json design.json"`), opened with **Open Netlist JSON…**. Its flat scope is `u_core`.
- **Steps and expected behavior.**
  1. Open the netlist and choose `u_core` in the Hierarchy. Expected: at once, the message with 844,208 cells, **Lay out anyway** and an estimate of about 105 GB; no progress bar, no memory growth in the stats strip.
  2. Type part of a cell's name in the Hierarchy filter, choose the cell, and open the Inspector. Expected: the cell is selected and described; there is no stall.
  3. Choose `View > Cone View`. Expected: a cone of about two levels appears within a few seconds, with the bar above the canvas. Choose **Show Whole Scope**. Expected: the message comes back, not a layout.
  4. Open Search Design, find a cell in `u_core` from the top scope, and choose the result. Expected: the scope opens held back with the cell selected.
  5. Choose a scope under the limit, then `Settings > Engines`, choose `No limit`, and return to `u_core` on a small generated design of 50,000 cells (not the million-cell one). Expected: it lays out without asking.
  6. With the million-cell netlist open on `u_core`, quit and relaunch with **Restore tabs on launch** on. Expected: the tab returns to the message; the app does not hang.
  7. On a 50,000-cell design, choose **Lay out anyway** and then **Cancel**. Expected: **Layout stopped.** and **Lay out again**.
- **Edge cases.** A setting saved by hand that is not one of the offered numbers is shown as one more choice. A negative saved value loads as the default. The estimate is the largest figure measured, so the layout usually needs less. How long a layout takes depends on the wiring: on generated netlists 42,000 cells took 2.4 s with local wiring and 16 s with long wires, and 84,000 cells took 5 s and 59 s.
- **Measured** (Apple M4 Pro, 64 GB, native engine, whole-scope layout). Local wiring: 2,468 cells 0.27 s and 0.32 GB, 10,148 cells 0.61 s and 0.72 GB, 21,148 cells 1.2 s and 1.3 GB, 42,232 cells 2.4 s and 2.4 GB, 84,444 cells 4.9 s and 4.6 GB. Long wires: 5,084 cells 0.74 s and 0.56 GB, 10,148 cells 1.9 s and 0.95 GB, 21,148 cells 5.3 s and 1.9 GB, 42,232 cells 16 s and 4.3 GB, 84,444 cells 59 s and 11.4 GB (peak resident memory of the test process, which includes the design). Deciding that the 844,208-cell scope is held back reads one number and takes under a millisecond.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `ScopeLayoutGate`: at, over and under the limit, no limit, approved, cone, the memory estimate, equality | `[Coverage: UNIT]` (`test/domain/models/schematic/scope_layout_gate_test.dart`) |
  | The gate provider and the layout pipeline: a scope over the limit reaches the layout service zero times, an approved scope and a cone view reach it once, leaving the cone returns to the held-back state, a change of the limit applies at once; the same on a flat scope of 844,208 cells, and on a generated netlist when `NETCRUX_BIG_NETLIST` names one | `[Coverage: UNIT]` (`test/features/project/providers/scope_layout_gate_provider_test.dart`) |
  | The held-back view in all five locales with digit grouping, **Lay out anyway** approving the scope, a focus walk with one named stop; the canvas shows it and lays out on the button | `[Coverage: WIDGET]` (`schematic_layout_deferred_view_test.dart`, `project_tab_content_layout_guard_test.dart`) |
  | The held-back scope counts as a loaded netlist for the action flags | `[Coverage: UNIT]` (`active_tab_action_flags_layout_guard_test.dart`) |
  | The setting: default, round trip, negative value, the Engines control and its saved choice | `[Coverage: UNIT/WIDGET]` (`app_settings_test.dart`, `netcrux_settings_codec_test.dart`, `app_settings_provider_test.dart`, `settings_screen_categories_test.dart`) |
  | `cellOf` describes each drawn cell as the graph does, on repeated calls | `[Coverage: UNIT]` (`schematic_scope_module_test.dart`) |
  | The million-cell steps 1 to 4 and 6 | `[Coverage: MANUAL]` |

### 3.3c Native gate-level reader (from 1.2)

- **What it does.** A structural (gate-level) Verilog netlist is read straight into the netlist model by the native gate-level reader (`lib/services/verilog/`), on a worker isolate and through a fixed buffer, with no Yosys run and no JSON document. It reads `module`/`endmodule` with ANSI or non-ANSI ports, `input`/`output`/`inout`, `wire`/`tri`/`supply0`/`supply1` with constant ranges, named or positional instances, empty connections, bit and part selects, concatenations and replications, sized constants, escaped identifiers, `assign` between nets and constants, comments and attributes, and `.v.gz`. Pin directions come from the sources' own modules, then the project's Liberty libraries, then its cell model files (module headers only), then the wiring. Anything else (`always`, `generate`, expressions, parameter overrides, primitives, SystemVerilog, `` `define ``) is not guessed: Yosys reads the file and Diagnostics names the construct and its line. `Settings > Engines > Native gate-level reader` (on by default), the project key `netlistReader` and `--netlist-reader=yosys|native` choose the reader; Diagnostics and the statistics strip say which one ran.
- **Setup.** A gate-level netlist and the Liberty file of its cells (`tool/gen_gate_netlist.py` with `--gates 100000 --out d.v --lib-out cells.lib`), or `test/fixtures/gate_level/`.
- **Steps and expected behavior.**
  1. Open `d.v` with `File > Open Source Files…` together with `cells.lib`, with no Yosys on the `PATH`. Expected: the design opens in about a second; the Elaboration figure in the statistics strip ends at **Idle (native)**; the first Diagnostics line is `Info: Netlist read by the native gate-level reader` with the module and cell counts.
  2. Open the same files with `--netlist-reader=yosys`. Expected: the Elaboration figure ends at **Idle (Yosys)**, the first Diagnostics line says the native reader was turned off with `--netlist-reader`, and the schematic of every scope matches the first.
  3. Turn `Settings > Engines > Native gate-level reader` off, open the file again, and then restore the switch. Expected: Yosys reads it, and the line names `Settings > Engines`.
  4. Open an RTL file with an `always` block. Expected: Yosys reads it; the first Diagnostics line is `file:line: Info: The native gate-level reader uses an `always` block…`, it is an Info row (no Warning appears), and choosing it opens the file at that line.
  5. Open a netlist that instantiates cells no library defines. Expected: they are black boxes; Diagnostics lists the types and the pins whose direction was guessed, as for the black-box option.
  6. Cross-probe a cell to the Source pane. Expected: the pane shows the instance's line in the netlist file.
  7. Open a `.v.gz` copy. Expected: the same design, with memory no larger than for the plain file.
  8. Close the tab while a large netlist is being read. Expected: the read stops at once.
- **Edge cases.** A truncated file, a malformed token, an identifier longer than 64 KB, a module defined twice, an instance named twice, and a net tied to both 0 and 1 all go to Yosys with a message; none hangs or crashes. A project with `extraYosysCommands`, `lowerToStructural` or a non-Verilog source never uses the native reader. Yosys keeps every library cell as a black-box module and the native reader the cells the design instantiates; the pins are the same. Cell model files are read by the native reader only.
- **Measured** (64 GB Apple-silicon desktop, generated netlists with one flat module holding about 85% of the cells, ahead-of-time `tool/bench_netlist_parse.dart`). Native reader, open time and peak memory: 1 M cells 7.5 s and 2.8 GB, 3 M 25 s and 8.6 GB, 5 M 44 s and 12.1 GB. Yosys route, Yosys then Open Netlist JSON: 65 s + 13 s (9.2 GB, 4.9 GB), 225 s + 43 s (14.7 GB, 14.8 GB), 403 s + 102 s (15.4 GB, 18.7 GB). `tool/compare_netlist_readers.dart` reports the models of the 100 k, 1 M and 3 M cell netlists equivalent (the 5 M comparison, about 30 GB at once, was not run).
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | The scanner: tokens, positions, comments, attributes, directives, escaped names, every buffer and chunk size, over-long tokens, unterminated constructs | `[Coverage: UNIT]` (`test/services/verilog/verilog_scanner_test.dart`) |
  | The native model equals the Yosys JSON model (modules, ports, nets, cells, types, pins, directions, `src`, order, bit connectivity) for the fixtures in `test/fixtures/gate_level/`; the repository's RTL fixtures all fall back with a named construct | `[Coverage: INTEGRATION_TEST]` (`test/integration/native_vs_yosys_test.dart`, `test/support/netlist_equivalence.dart`; needs Yosys, skipped without it) |
  | Cell model headers; the pipeline's choice, fallback, cache, cancellation and Diagnostics lines; precedence of the command line, the project and the setting | `[Coverage: UNIT]` (`verilog_cell_model_reader_test.dart`, `native_read_pipeline_test.dart`, `loaded_netlist_native_reader_test.dart`, `netlist_reader_choice_test.dart`) |
  | The setting, the project keys, the filelist `-v`, the command-line flag, the statistics strip text | `[Coverage: UNIT/WIDGET]` (`app_settings_test.dart`, `netcrux_settings_codec_test.dart`, `settings_screen_categories_test.dart`, `netcrux_project_native_reader_test.dart`, `filelist_reader_test.dart`, `cli_arg_parser_yosys_path_test.dart`, `netcrux_stats_strip_reader_test.dart`) |
  | Equivalence at scale, fuzzing, and open time and memory at 1 M, 3 M and 5 M cells | `[Coverage: MANUAL]` (`tool/compare_netlist_readers.dart`, `tool/bench_netlist_parse.dart`) |

### 3.3d Netlists from real flows: cell libraries, undeclared pins, ROHD, long Diagnostics (from 1.2)

- **What it does.** What a post-route or generated netlist needs on the way in, each fixed from the large-design evaluation. A cell library that is missing or not valid Liberty is skipped with a Warning naming the file, the line of a syntax error and the reason, and the design elaborates with the others (before 1.2 it stopped the elaboration). A library named `.lib.gz` or `.liberty.gz` is read as it is, decompressed a block at a time, in the project, the filelist, the file pickers and the command line. A pin an instance connects but its cell's module does not declare (the power and ground pins `read_liberty -lib` leaves out) gets its direction from the wiring, in an elaborated design and in an opened JSON netlist alike, and Diagnostics lists them as `CELL.PIN`. A module yosys-slang finds undefined is named in the error view, with no black-box action, because yosys-slang cannot draw one. ROHD's extended Yosys JSON opens with its Dart source locations as the standard `src` (so the Pro Source pane opens the Dart line), a net's structure or array type in the Inspector as **ROHD type**, and `Combinational` and `Sequential` cells not reported as undefined modules. Numeric cell parameters read as numbers, not Yosys bit strings. The Diagnostics list keeps a fixed row height, so tens of thousands of rows scroll without freezing.
- **Setup.** `test/fixtures/liberty/cells.lib` and `cells.lib.gz`; `test/fixtures/prebuilt/supply_pins/` (a `read_liberty -lib` flow's JSON with supply pins); `test/fixtures/netlist/rohd/generated/` (real ROHD and ROHD-HCL output, generator and `PROVENANCE.md` beside it); a design that instantiates a missing module and needs yosys-slang.
- **Steps and expected behavior.**
  1. Add `cells.lib.gz` with `File → Cell Libraries (Liberty)…` and apply. Expected: the cells elaborate as with the plain `cells.lib`.
  2. Add a text file renamed `broken.lib` beside a good library and apply. Expected: a Warning in Diagnostics names `broken.lib` with the reason; the design elaborates; the cells of the skipped library count as missing modules.
  3. **Open Netlist JSON…** on `test/fixtures/prebuilt/supply_pins/top.json`. Expected: the supply nets are not driven by every cell; Diagnostics lists the inferred pins as `CELL.PIN`.
  4. **Open Netlist JSON…** on `test/fixtures/netlist/rohd/generated/demo_top.json`. Expected: it opens with no Yosys run; select a port with a structure type and the Inspector shows **ROHD type**; in Pro, **Show Source for this Element** on an instance opens the Dart file at the line that created it.
  5. Open a design with tens of thousands of Yosys warnings. Expected: the Diagnostics drawer opens and scrolls without a stall.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | An unreadable or missing library is skipped with a Warning and the design elaborates | `[Coverage: UNIT]` (`test/features/project/providers/loaded_netlist_liberty_skip_test.dart`, `test/services/liberty/liberty_stub_service_test.dart`) |
  | `.lib.gz` in the parser, the project, the filelist and the cache key | `[Coverage: UNIT]` (`crux-shared/packages/crux_liberty/test/liberty_parser_test.dart`, `test/domain/models/project/netcrux_project_liberty_test.dart`, `test/services/filelist/filelist_reader_test.dart`) |
  | Undeclared pins take their direction from the wiring, elaborated and opened | `[Coverage: UNIT]` (`test/services/yosys/black_box_port_inference_test.dart`, `test/features/project/providers/loaded_netlist_undeclared_pin_test.dart`, `test/features/project/providers/loaded_netlist_prebuilt_undeclared_pin_test.dart`, `test/services/yosys/prebuilt_netlist_loader_test.dart`) |
  | The yosys-slang missing module is named and no black-box action is offered | `[Coverage: UNIT/WIDGET]` (`test/features/project/providers/loaded_netlist_provider_test.dart`, `test/features/workspace/widgets/schematic_error_view_test.dart`) |
  | ROHD source traces, types and procedural cells, in both readers and on the web | `[Coverage: UNIT]` (`test/services/yosys/rohd_netlist_extensions_test.dart`, `test/services/yosys/rohd_netlist_extensions_web_test.dart`) + `[Coverage: WIDGET]` (`test/features/inspector/widgets/inspector_panel_test.dart`) |
  | Parameter values as numbers | `[Coverage: UNIT]` (`test/features/inspector/services/parameter_value_text_test.dart`) |
  | The Diagnostics list at tens of thousands of rows | `[Coverage: WIDGET]` (`test/features/diagnostics/tab_diagnostics_drawer_scale_test.dart`) |
  | Steps 1 to 5 on the desktop build | `[Coverage: MANUAL]` |

### 3.3e SystemVerilog the built-in reader refuses: yosys-slang detected, retried, explained (from 2.1)

- **What it does.** `Settings > Engines` shows, under the Yosys path, whether the configured Yosys has the yosys-slang front end: present, absent (naming the OSS CAD Suite), or that Yosys did not run; a new path is probed again. When Yosys's built-in reader stops in one of the design's own Verilog or SystemVerilog sources, for any reason (not only the three constructs the error view names), NetCrux reads the design again with yosys-slang if the Yosys has it, in the app and in `netcrux` headless alike. If it has none, Diagnostics leads with a Warning that names the OSS CAD Suite, `Settings > Engines > Yosys binary path` and sv2v. No such Warning for a missing module, a timeout, a GHDL failure, an error in a file the project does not list, or yosys-slang's own failure.
- **Setup.** Homebrew Yosys (no yosys-slang) and an OSS CAD Suite (with it); OpenTitan's `uart` sources (`hw/ip/uart/rtl`, the `prim` packages it imports), whose `prim_alert_pkg.sv` stops the built-in reader at an assignment pattern.
- **Steps and expected behavior.**
  1. Point `Settings > Engines > Yosys binary path` at Homebrew's `yosys`. Expected: the line under it says this Yosys has no yosys-slang front end and names the OSS CAD Suite.
  2. Open the `uart` sources with top `uart`. Expected: the elaboration fails and the Diagnostics drawer's first row is the Warning naming the OSS CAD Suite.
  3. Choose **Custom** and the OSS CAD Suite's `bin/yosys`. Expected: the line says this Yosys has the yosys-slang front end; elaborate again: the design opens.
  4. Type a path that does not exist. Expected: the line says it could not check, because this Yosys did not run.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | The line in each state, and a new path probed again | `[Coverage: WIDGET]` (`test/features/settings/widgets/yosys_slang_status_tile_test.dart`) + `[Coverage: UNIT]` (`test/services/yosys/yosys_slang_support_test.dart`) |
  | What counts as the built-in reader stopping | `[Coverage: UNIT]` (`test/services/yosys/sv_frontend_gap_test.dart`) |
  | The retry and the Diagnostics Warning only when the built-in reader stopped and yosys-slang is absent | `[Coverage: UNIT]` (`test/features/project/providers/loaded_netlist_provider_test.dart`) |
  | Headless reads retry as the app does | `[Coverage: UNIT]` (`test/headless/net_design_test.dart`) |
  | Steps 1 to 4 on the desktop build | `[Coverage: MANUAL]` |

### 3.4 Theme system — Material 3 light/dark on the muted-amber seed

- **What it does.** `NetcruxTheme.dark()` / `NetcruxTheme.light()` build Material 3 `ThemeData` from the documented brand seed (`NetcruxColors.brandSeed = 0xFFD4A017`); `lib/core/theme/`. (The color-theme presets/overrides/packs surface lives in Settings → Appearance via `crux_theme`; see the suite-wide Color Theming section, §8.)
- **Setup.** Any build.
- **Steps and expected behavior.**
  1. Pick **Crux Light**, then **Crux Dark**, under Settings → Appearance → Presets; then press **View → Toggle Theme** (Cmd/Ctrl+Shift+K) twice. Expected: scaffold, panels, and chrome flip brightness live each time (`MaterialApp.themeMode` follows the active preset's brightness through `themeModeFromBrightness`); Toggle Theme switches any dark preset to Crux Light and Crux Light to Crux Dark.
  2. Confirm both themes derive from the amber seed (accent color family is consistent light↔dark).
- **Edge cases.** CJK locale sweep on chrome text must not overflow (covered per-widget elsewhere; §4.1.8).
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Dark/light are M3 with the correct brightness; both derive from `brandSeed`; `brandSeed` is the documented amber | `[Coverage: UNIT]` (`test/core/theme/netcrux_theme_test.dart`) |
  | Toggle Theme activates the built-in preset of the opposite brightness (Crux Dark ↔ Crux Light, any other dark preset → Crux Light) | `[Coverage: WIDGET]` (`test/features/workspace/services/workspace_action_dispatcher_test.dart`) |
  | Live brightness flip repaints every surface | `[Coverage: MANUAL]` — see §8 (suite-wide theming). |

### 3.5 App-shell scaffolding — shortcuts, command palette, file-open, CLI parsing

- **What it does.** The interaction spine. `NetcruxAction` (implements `crux_shortcut_action`'s `CruxAction`) with platform-aware `defaultBindings()` (Cmd on mac/iOS, Ctrl elsewhere), driven through the text-input-aware `ShortcutManagerWidget`; `CommandPaletteDialog` wraps the cross-suite `CommandPalette<NetcruxAction>` and resolves labels via `L10N`; `FileOpenService` wraps `file_picker` (`.netcrux-project` / `.netcrux` for projects/sessions, HDL extensions for sources) and `AppSettings` records recent projects / sources (cap 12, dedupe-on-insert); `CliArgParser` returns a sealed `CliLaunchIntent`. Later sections extend each of these (multi-file CLI §4.1.5, palette reachability §4.1.11, shortcut conflicts §4.1.10).
- **Setup.** A desktop build; a few HDL files on disk.
- **Steps and expected behavior.**
  1. Press Cmd/Ctrl+Shift+P. Expected: the command palette opens and lists localized actions with per-row shortcut hints.
  2. Open a source file via the picker. Expected: it opens and is recorded in the recent-sources list (capped at 12, de-duplicated).
  3. Launch `netcrux path/to/design.v`. Expected: the CLI intent routes to opening that file.
- **Edge cases.** A picker failure surfaces a localized `filePickerFailed` snackbar (never a silent swallow). `--flag value` and `--flag=value` pairs are stripped from positional args.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `NetcruxAction` labels / categories / default bindings | `[Coverage: UNIT]` (`test/core/shortcuts/netcrux_action_test.dart`, `action_category_test.dart`, `shortcut_bindings_provider_test.dart`) |
  | `ShortcutManagerWidget` runtime dispatch (text-input aware) | `[Coverage: WIDGET]` (`test/core/shortcuts/shortcut_manager_widget_test.dart`) |
  | Command palette renders localized rows + tier badges | `[Coverage: WIDGET]` (`test/features/command_palette/widgets/command_palette_dialog_test.dart`) |
  | `CliArgParser` intent classification + flag stripping | `[Coverage: UNIT]` (`test/core/cli/cli_arg_parser_test.dart`) |
  | `FileOpenService` picker wrapping + recent-files record/dedupe/cap | `[Coverage: UNIT]` (`test/services/file_open/file_open_service_test.dart`) |

### 3.6 Desktop hardening — minimum window, UTIs, modal rule, menu bar

- **What it does.** The desktop-correctness bundle shared across the Crux suite: an 800×500 logical-pixel minimum window on all three desktop runners; macOS `CFBundleDocumentTypes` + `UTExportedTypeDeclarations` for every product extension (`.netcrux-project`, `.netcrux`, `.netcrux-workspace`, HDL sources, `.f`) so `file_picker`'s custom-extension flow and Finder Open-With work; the `openAdaptive` desktop-modal rule (no sliding-window full-screen routes on desktop); and `DesktopMenuBar` with platform-correct Quit/About placement.
- **Setup.** Native desktop builds on macOS, Windows, and Linux.
- **Steps and expected behavior.**
  1. Shrink the window to its minimum. Expected: it stops at 800×500; the multi-pane chrome stays usable.
  2. On macOS, double-click a `.netcrux-project` / `.v` in Finder (or use Open With…), once with NetCrux quit and once with it running. Expected: NetCrux opens the file in a tab, exactly as `netcrux <file>` on the command line would; a project whose `extraYosysCommands` name an unvetted command is refused with the same message. Select two files and open them together: each gets its own tab, in order. The Apple Event reaches Dart through `application(_:open:)` in `macos/Runner/AppDelegate.swift` and `IncomingDocumentService`; the document types alone only make Finder launch the app, which is how it once opened empty.
  3. Open Settings / About. Expected: a sized, scrollable modal over the visible workspace — not a sliding full-screen route.
  4. Inspect the menu bar. Expected: on macOS, About is in the application menu and Quit sits below a separator; on Windows/Linux, Quit is at the bottom of File and About is in Help.
- **Edge cases.** Two-finger trackpad scroll must reach inner scrollables inside the modal (ScrollConfiguration opts every `PointerDeviceKind` in). `allowedExtensions` passed to the picker must be a subset of the `Info.plist`-declared extensions or macOS silently rejects the file.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Minimum window size / native UTIs | `[Coverage: MANUAL]` — native runner config; no Flutter-side test surface. |
  | Finder Open-With: an opened document is routed as the same path on the command line, cold and warm, and a refused project stays refused | `[Coverage: UNIT/WIDGET]` (`test/core/cli/cli_arg_parser_opened_document_test.dart`, `test/services/file_open/incoming_document_service_test.dart`, `test/features/workspace/screens/workspace_opened_document_test.dart`) + `[Coverage: STATIC]` (`test/static/macos_document_open_test.dart` — the runner still hands the event over) + `[Coverage: MANUAL]` step 2 — the Swift half runs only in a real app. |
  | `openAdaptive` renders a modal (not a route) on desktop; Settings shell | `[Coverage: WIDGET]` (`test/features/settings/screens/settings_screen_test.dart`) |
  | `DesktopMenuBar` category grouping + platform Quit/About placement | `[Coverage: WIDGET]` (`test/features/menu_bar/widgets/desktop_menu_bar_test.dart`) |
  | Live trackpad-scroll-through-modal + Finder integration | `[Coverage: MANUAL]` — inherently platform/human. |

## 4. Core Schematic Viewer

The "good enough to replace `yosys show`" milestone. Coverage is spread across the workspace shell (§4.1, which subsumed the original single-file viewer + Welcome screen), the seeded-design journey (§4.2, hierarchy + selection + inspector end-to-end), the elaboration cache (§4.3), and the per-feature sections below: schematic canvas navigation (§4.4), selection + inspector (§4.5), design search (§4.6), one-step tracing (§4.7), export (§4.8), session save/load (§4.9), the settings screen (§4.10), and auto-reload (§4.11). The command palette is covered under §4.1.11 and the empty-canvas welcome surface under §4.1.6.

## 4.1 Workspace + Multi-Tab + Split-Pane

NetCrux's adoption of the cross-suite `crux_workspace` package replaces the single-file viewer + Welcome screen pattern with the workspace-aware multi-tab + split-pane model.

### 4.1.1 Workspace auto-save and restore on launch

- **What it does.** The set of open tabs + panes + active selection auto-persists to `{appSupportDir}/workspace.json` on every mutation (debounced ~2 s) plus on `AppLifecycleState.paused` / `detached`. The next launch restores exactly that state — there is no "unsaved changes?" prompt class anywhere. The restore is gated on the **Restore tabs on launch** preference (§4.1.17), and a design already present in the restored document is not re-opened as a second tab (§4.1.16).
- **Setup.** Run a fresh build with no existing `workspace.json`.
- **Steps and expected behavior.**
  1. Launch NetCrux. Expected: empty-canvas state, "Welcome to NetCrux" headline.
  2. Open Project (or pick a recent project). Expected: a new tab appears in the active pane; the schematic canvas renders.
  3. Open a second project. Expected: a second tab appears alongside the first.
  4. Quit the app cleanly (or send it to background on Linux DE). Expected: no save prompts.
  5. Relaunch. Expected: both tabs are restored to the exact same state (active tab, scope, selection, viewport).
- **Diagnostics-assisted verification.** Inspect `{appSupportDir}/workspace.json` — `tabs` array has two entries with the correct `sourceFiles` payload; `activePaneId` points at the visible pane.
- **Edge cases.** A `workspace.json` with a future `version` integer is rejected via `WorkspaceSchemaVersionException`; the load path falls back to an empty workspace and logs the version mismatch. A tab opened from a `.netcrux-project` re-reads that file on restore, so its defines, include paths and extra Yosys commands apply (open `examples/cdc-capture/cdc-capture.netcrux-project`, relaunch, and confirm the elaboration matches a fresh open); if the file is gone, the tab falls back to its saved sources and top module.
- **Automation Assessment.** Project-file settings surviving a restore: `[Coverage: WIDGET]` (`test/features/workspace/screens/workspace_open_design_test.dart`). `[Coverage: INTEGRATION_TEST]` — `integration_test/workspace/restore_round_trip_test.dart` boots the real app, opens two tabs through the live notifier, forces the debounced auto-save to flush, and re-reads the persisted `workspace.json` through a fresh `WorkspaceService` to prove the next cold start restores both tabs. The per-mutation + corruption-recovery paths remain covered at the unit level by `test/services/workspace/netcrux_workspace_notifier_test.dart`. (The Flutter framework forbids a second `runApp` per process, so the literal quit/relaunch is approximated by the flush + fresh-service re-read — see `integration_test/PENDING.md`.)

### 4.1.2 Named workspace save / load

- **What it does.** `File → Save Workspace As…` writes the active workspace to a chosen `.netcrux-workspace` file. `File → Open Workspace…` (or `--workspace <path>` on CLI) reads one and replaces the active workspace after a single confirmation.
- **Setup.** Open two source-file tabs with distinct designs.
- **Steps and expected behavior.**
  1. From the command palette: Save Workspace As…, choose `/tmp/example.netcrux-workspace`. Expected: file written; no other state changes.
  2. Reset Workspace (palette command). Expected: empty-canvas state; both tabs gone.
  3. Open Workspace… → pick `/tmp/example.netcrux-workspace`. Expected: confirmation dialog (`workspaceLoadFromCliConfirm` string) → accept → both tabs return with the same active selection.
- **Diagnostics-assisted verification.** The recent-workspaces section on the empty-canvas state should now list the file. Workspace JSON is human-readable; opening it in a text editor shows the two tab payloads.
- **Edge cases.** A `.netcrux-workspace` with a corrupt payload silently falls back to `Workspace.empty()` and the framework logger surfaces the parse failure.
- **Automation Assessment.** `[Coverage: INTEGRATION_TEST]` — `integration_test/workspace/named_workspace_test.dart` drives the live `saveAs` → `resetWorkspace` → `loadFrom` notifier path (the same code the `File → Save/Open Workspace…` actions invoke) and asserts a `.netcrux-workspace` file round-trips both open tabs back into the workspace. The recent-list refresh UI remains `[Coverage: WIDGET — pending]`; CLI flag parsing is covered by `test/core/cli/cli_arg_parser_workspace_test.dart`.

### 4.1.3 Tab export as `.netcrux` session

- **What it does.** `File → Export Tab as Session…` writes the active tab as a single-tab session file (`.netcrux`). Opening a `.netcrux` adds it as a new tab in the current workspace.
- **Setup.** Open a project tab, then run the export action.
- **Steps and expected behavior.**
  1. Open a project. Expected: tab opens with the design.
  2. Export Tab as Session… → choose destination. Expected: file written.
  3. Open the exported `.netcrux` (via Open Project… picker which accepts both `.netcrux-project` and `.netcrux` extensions, or via CLI `--session <path>`). Expected: a new tab opens with the same payload.
- **Automation Assessment.** `[Coverage: INTEGRATION_TEST]` — `integration_test/session/session_export_round_trip_test.dart` boots the real app, seeds a design, navigates a real scope + cell selection + camera zoom/pan, exports through `SessionController.saveToPath` (the picker-free counterpart to `saveAs()` — the OS save dialog isn't automatable, see that method's doc comment), mutates the live state away from what was saved, re-opens through `SessionController.openByPath` (the same path-taking method `Open Session…` calls once the picker resolves a path), and asserts the scope / selection / camera state all come back exactly as saved.

### 4.1.4 Split-pane drag — tab between panes

- **What it does.** With two panes open, dragging a tab chip from one pane's tab bar onto the other pane reassigns the tab's `WorkspaceTab.paneId` and updates active-pane / active-tab pointers.
- **Setup.** Open two tabs in the active pane.
- **Steps and expected behavior.**
  1. Cmd/Ctrl+\ to Split Pane Right. Expected: the active tab moves into the new right pane; the left pane retains the remaining tab.
  2. Drag the right pane's tab back onto the left pane's tab bar. Expected: the tab returns to the left pane; the right pane is now empty.
  3. (Right pane empty → continue dragging.) Expected: the empty pane collapses back to single-pane after the next mutation that empties it (`closeTab` on the right pane's only tab, or per workspace invariants).
- **Automation Assessment.** `[Coverage: INTEGRATION_TEST]` for the `splitPaneRight` + `moveTabToPane` mutation contract end-to-end — `integration_test/workspace/split_pane_test.dart` boots the app, splits a pane, moves both tabs into the new pane, and asserts the emptied source pane collapses back to single-pane. The pointer-drag *gesture* mechanics (dragging a tab chip between tab bars) remain `[Coverage: WIDGET — pending]`. Unit contract still covered by `test/services/workspace/netcrux_workspace_notifier_test.dart`.

### 4.1.5 CLI multi-file open

- **What it does.** `netcrux a.v b.v c.vhd` opens each file as a **separate tab** in the active pane. `netcrux --session <path>` opens the session as a single new tab. `netcrux --workspace <path>` opens a named workspace, replacing the current one after a single confirmation.
- **Setup.** Build the desktop binary; have three small HDL files on disk.
- **Steps and expected behavior.**
  1. `netcrux a.v b.v c.vhd`. Expected: three tabs appear; the leftmost is the active tab; each tab's payload references one source file.
  2. `netcrux --session /tmp/example.netcrux`. Expected: one new tab opens at the existing workspace's active pane.
  3. `netcrux --workspace /tmp/example.netcrux-workspace`. Expected: single confirmation prompt before the workspace replaces the current one.
- **Edge cases.** Passing both `--workspace` and `--session` — workspace wins (CLI parser precedence). Passing a non-existent path — the open path surfaces a snackbar and the workspace is unchanged.
- **Automation Assessment.** `[Coverage: WIDGET]` for the parser precedence (`test/core/cli/cli_arg_parser_workspace_test.dart`). `[Coverage: INTEGRATION_TEST]` for the launch → multi-tab open path — `integration_test/tabs/cli_multi_file_test.dart` boots the real app with three source-file paths on the CLI and asserts three tabs open, one per file (Yosys-free; tab structure is asserted independent of elaboration).

### 4.1.6 Empty-canvas state

- **What it does.** When `workspace.tabs.isEmpty`, the app renders the empty-canvas state — recent projects + recent sources + recent workspaces lists + Open Project / Open Source Files / Open Workspace / New Tab buttons. Toolbar, status bar, menu bar, command palette, and Settings remain interactive.
- **Setup.** Fresh launch (or Reset Workspace).
- **Steps and expected behavior.**
  1. Launch. Expected: empty-canvas state renders. Settings is reachable via Cmd/Ctrl+,.
  2. Click Open Source Files. Pick two files. Expected: two tabs open (the empty-canvas state vanishes once `workspace.tabs.isEmpty` flips to false).
  3. Reset Workspace from command palette. Expected: a confirmation prompt → accept → return to empty-canvas state.
  4. **Recent lists.** Open a project, a source file and a workspace, then reset to the empty canvas. Expected: "Recent projects", "Recent files" and "Recent workspaces" each list what was opened, most recent first, one row per file with its path under it; the workspaces section appears only once that list has an entry. Move a recorded file away and reopen the app. Expected: its row is greyed and reads "Project file not found" (or "File not found"); opening it removes it and a toast names the file. A row whose file opens but fails to load (a malformed project) keeps reporting its own load error and is not dropped as missing. Click a row's remove button. Expected: the row goes. Click **Clear Recent Projects**. Expected: the list empties and "Recent projects cleared." appears. Choose File > Clear Recent Projects (or the palette entry, which has no shortcut). Expected: the same. A project that fails to open is never recorded: open a corrupt `.netcrux-project` and check Recent. Recents saved by an earlier release (`netcrux.recentProjectPaths`, `netcrux.recentSourceFilePaths`, `netcrux.recentWorkspacePaths`) show unchanged.
- **Locale sweep.** Switch between `en`, `zh_CN`, `ja`, `ko` via Settings. Expected: the title and section headers re-render in the target language with no overflow.
- **Automation Assessment.** `[Coverage: WIDGET]` (`test/features/workspace/widgets/empty_canvas_content_test.dart` covers all 4 locales + the layout + the recent lists: every row, remove, Clear Recent, a missing file greyed and dropped when opened) + `[Coverage: UNIT]` (`test/features/workspace/providers/recent_lists_test.dart`: a list saved by an earlier release is read as it is, an open is recorded through the settings, the cap and the order) + `[Coverage: WIDGET]` (`test/features/workspace/screens/workspace_open_design_test.dart`: an open records itself once it succeeded) + `[Coverage: WIDGET]` (`test/widget_test.dart` covers the boot → empty-canvas render) + `[Coverage: INTEGRATION_TEST]` (`integration_test/workspace/empty_canvas_boot_test.dart` boots the real app via `bootstrap` with no args and asserts zero tabs + `EmptyCanvasContent` renders — also the harness smoke test).

### 4.1.7 Missing-file / missing-engine recovery on workspace restore

- **What it does.** If a tab's `sourceFiles` reference a path that has since been deleted or moved — or yosys itself is missing from PATH — the elaboration pipeline surfaces the failure across three surfaces simultaneously:
  - **Schematic canvas:** `SchematicErrorView` renders a **localized "Elaboration failed" envelope** — an error icon, the localized `elaborationErrorTitle`, and a localized per-failure body keyed off `LoadedNetlistException.kind` (`elaborationErrorYosysUnavailable` / `elaborationErrorTimeout({seconds})` / `elaborationErrorNonZeroExit({code})`, or `elaborationErrorGeneric` for anything unclassified — including a `LayoutException`). The raw detail (Yosys stderr, an unclassified error's text) is tucked into a collapsed **"Details"** expander (`elaborationErrorDetailsLabel`), so the envelope **never** renders `error.toString()` or leaks an exception class name. `currentLaidOutGraphProvider` rethrows `loadedNetlistProvider`'s error rather than swallowing it as `LaidOutGraph.empty`.
  - **Hierarchy panel:** when `state.model == null` AND `loadedNetlistProvider.hasError`, the panel renders a red `(!)` icon + `hierarchyEmptyElaborationFailed("<message>")` — distinct from the bare-empty `hierarchyEmptyNoDesign` placeholder, so the user can tell "I haven't opened anything" apart from "I opened something but it didn't elaborate."
  - **Diagnostics drawer (Cmd+3):** a top fatal-error banner shows `elaborationDiagnosticsFatal` + the exception's message + cause. Surfaces *before* any stderr-parsed Yosys diagnostics — used for failures where Yosys never ran at all (binary missing, source file absent, parse error before stderr existed).
- **Setup.** Two reproduction paths:
  - Missing source file: open a tab against `/tmp/test.v`, quit, delete `/tmp/test.v`, relaunch.
  - Missing engine: ensure `yosys` is NOT on PATH (`which yosys` returns empty), open any tab with valid sources.
- **Steps and expected behavior.** The tab restores → all three surfaces above light up with the failure message. The user can then File → Open Source Files… to replace the path, or Settings → Engines → Yosys to point at a custom binary.
- **Automation Assessment.** `[Coverage: WIDGET]` — `test/features/hierarchy/widgets/hierarchy_tree_panel_test.dart::surfaces elaboration error` covers the hierarchy banner; `test/features/project/providers/current_laid_out_graph_provider_test.dart::propagates LoadedNetlistException` covers the error propagating to the canvas; and `test/features/workspace/widgets/schematic_error_view_test.dart` covers the localized envelope itself — a 5-locale sweep (en / zh_CN / zh / ja / ko) asserting each `LoadedNetlistErrorKind` (yosysUnavailable / timeout / nonZeroExit) renders its localized body, the generic envelope covers unclassified errors, the class name never leaks, and the stderr detail stays collapsed until the "Details" expander is tapped. `[Coverage: INTEGRATION_TEST]` — `integration_test/tabs/missing_engine_recovery_test.dart` boots the real app, pins `yosysAvailabilityProvider` to `YosysAvailability.notFound` (deterministic on any host — no dependency on whether the CI/dev machine has Yosys on PATH) so `loadedNetlistProvider` settles on the real `LoadedNetlistException(kind: yosysUnavailable)`, then asserts all three surfaces recover cleanly in the same run: the canvas renders `SchematicErrorView` with the localized message, the hierarchy panel falls back to `hierarchyEmptyElaborationFailed`, and (after making the collapsed-by-default diagnostics pane visible via `panelLayoutProvider`) the Tab Diagnostics drawer's fatal-error banner shows the raw exception message. Exercises the identical fatal-error rendering path a missing-source-file failure (`LoadedNetlistErrorKind.nonZeroExit`) would hit downstream of the same `loadedAsync.hasError` branches.

### 4.1.8 Empty-canvas locale sweep

- **What it does.** All workspace strings — empty-canvas titles + section headers, tab-bar chip labels, split-pane menu items, workspace File menu items — round-trip cleanly through the en / zh_CN / zh / ja / ko ARB files.
- **Automation Assessment.** `[Coverage: WIDGET]` — `test/features/workspace/widgets/empty_canvas_content_test.dart` and `test/features/workspace/widgets/netcrux_viewer_tab_bar_strings_test.dart` cover all four supported locales.

### 4.1.9 Workspace-screen action dispatcher coverage

- **What it does.** Every entry in `NetcruxAction` routes through `_dispatchAction` in `lib/features/workspace/screens/workspace_screen.dart`. The dispatcher is the single source of truth for keyboard shortcuts, command-palette activation, and menu-bar selection — all three call the same handler.
- **Wired actions:** toggle panels, open settings / project / source files / workspace / search / about, zoom-in/-out, fit-all, pop-out/jump-to-top scope navigation, clear overlay, all six Pro openers (CoI fanin/out + clear, X-trace + clear), single-step fanin / fanout via `TraceOverlayController.fromContainer`, save / open session via `SessionController` (per-tab container), exportPng / exportSvg / exportJson via `SchematicExportController.fromContainer` (PNG reads per-tab `schematicCanvasKeyProvider`), importFilelist via the screen's open-by-path route (the one Recent Projects and the command line take, which expands the `.f` through `FilelistReader.readAsProject`), all annotation / source-pane / diff / FSM / CDC / reset-domain / activity-heatmap / waveform / custom-cell-symbol openers, command palette, close-tab, quit, cross-probe panel, split-pane operations.
- **Setup.** Open a tab with a real Yosys-elaborable design (e.g. the and2 fixture). Open the command palette (Cmd+Shift+P) and exercise every entry. Confirm no entry returns the legacy `"<action> is not yet implemented."` snackbar — that helper has been removed; if you ever see it again, an action was added without a handler.
- **Per-tab-scope guarantee.** Every handler that mutates per-tab state uses `ref.activeTabContainerOrNull(context)` to resolve the active tab's `ProviderContainer` and reads/writes through it. Dispatching from a workspace-screen ref (root scope) into a per-tab provider directly would mutate root-scoped state and miss the actual tab — the canvas would paint blank even though "the action ran." Don't reintroduce that bug.
- **Automation Assessment.** `[Coverage: WIDGET]` for the individual controllers (`session_controller_test`, `schematic_export_controller_test`, `trace_overlay_controller_test`, `filelist_reader_test`). `[Coverage: MANUAL]` for the dispatcher routing — every action's path runs through the same `_dispatchAction` switch, and the enum's exhaustiveness check would surface a missing case at compile time.

### 4.1.10 Keyboard-shortcut conflict resolution & warnings

- **What it does.** Settings → Keyboard Shortcuts lets the user rebind any `NetcruxAction`. When a rebind makes two actions share a chord, NetCrux surfaces the conflict and resolves precedence **deterministically** via `resolveShortcutConflicts` (`lib/core/shortcuts/shortcut_conflicts.dart`), which feeds both the editor warnings and the runtime `ShortcutManagerWidget`.
- **Setup.** Open Settings → Keyboard Shortcuts. Pick two actions with distinct chords (e.g. Zoom In and Zoom Out).
- **Steps.**
  1. Rebind **Zoom In** onto **Zoom Out**'s chord. The binding applies (a warning, not a block).
  2. Verify the warning is **asymmetric**: the remapped row (Zoom In, the customized "interloper") shows an amber **"Takes precedence over Zoom Out"**; the other row (Zoom Out, the default "owner") shows a red **"Won't fire — shadowed by Zoom In"**.
  3. Verify a red **summary banner** ("N shortcut conflict(s) need attention", singular at 1) appears at the top of the section and stays visible when the affected rows are scrolled off-screen; it clears when the conflict is resolved.
  4. Press the contested chord in the app: the **remapped** action (Zoom In) fires — not the default owner. This is the customized-wins rule, independent of `NetcruxAction` declaration order. The shadowed action stays reachable via the command palette / menu bar.
- **Automation Assessment.** `[Coverage: UNIT]` (`test/core/shortcuts/shortcut_conflicts_test.dart` — precedence + count). `[Coverage: WIDGET]` (`test/core/shortcuts/shortcut_manager_widget_test.dart` — runtime precedence; `test/features/settings/widgets/shortcuts_settings_section_test.dart` — asymmetric warning + summary banner). Core resolution algorithm covered cross-suite in `crux_keybindings`.

### 4.1.11 Command palette is always reachable

- **What it does.** The command-palette opener appears in the **View** menu of the desktop menu bar, but **not** inside the command palette's own searchable list (self-referential). Previously it was hidden from every browsable surface, so its keyboard shortcut (Cmd/Ctrl+Shift+P) was the only way in — unbinding it left the palette permanently inaccessible.
- **Steps.**
  1. Open Settings → Keyboard Shortcuts and **unbind** Open Command Palette (backspace icon).
  2. Verify the palette can no longer be opened by Cmd/Ctrl+Shift+P, but **View → Command Palette** still opens it (recovery path — no "reset all" needed).
  3. Open the palette and type "command palette": it does **not** list itself.
- **Automation Assessment.** `[Coverage: UNIT]` (`test/core/shortcuts/netcrux_action_descriptors_test.dart` — the menu surface contains / the palette surface excludes openCommandPalette; grouped under View; the recovery path stays enabled on the empty canvas). `[Coverage: INTEGRATION_TEST]` — `integration_test/command_palette/menu_reachability_test.dart` boots the real app, unbinds `openCommandPalette`'s shortcut via the live `shortcutBindingsProvider`, then dispatches the action through the live `DesktopMenuBar.onAction` callback — the exact call a native View-menu item's `onSelected` makes (`PlatformMenuBar` itself isn't tappable via `WidgetTester`, see the test file's header comment) — and asserts the palette opens and does not list itself.

### 4.1.12 Workspace shell — per-tab IDE layout, chrome-free empty canvas, persisted panels

- **What it does.** NetCrux now mounts its IDE chrome (hierarchy tree left, inspector right, diagnostics drawer bottom) **per-tab**, inside each tab's `ProjectTabContent` via `NetcruxIdeLayout`, rather than as a single outer `IdeLayout` wrapping the whole workspace. This brings NetCrux in line with the WaveCrux / LintCrux / SimCrux workspace-shell model and fixes two defects that fell out of the old outer-chrome model:

  `NetcruxIdeLayout` is a **thin adapter over the shared `crux_ide_layout` package** (`CruxIdeLayout`) — the same widget WaveCrux/SimCrux/LintCrux render. The per-app `IdeController` build/sync boilerplate is gone; NetCrux supplies only `_NetcruxIdePanelLayout` (read: hierarchy→left, inspector→right, diagnostics→bottom; pixel sizes) + `_NetcruxIdePanelLayoutSink` (write: persist visibility/size via `PanelLayoutNotifier`). All user-visible behavior below is unchanged by the lift.
  1. **Chrome-free empty canvas.** On a fresh launch (or after Reset Workspace), `PaneHost` renders the empty-canvas state with **no** side panels and **no** pane separator. Previously the always-mounted left hierarchy panel rendered empty before any design loaded, drawing a stray vertical separator and pushing the "Open Project" actions into a right-hand pane.
  2. **Persisted panel visibility.** Hierarchy / inspector / diagnostics visibility and pane sizes now live in `PanelLayoutState`, are driven by the shared `panelLayoutProvider`, and round-trip to disk via `NetcruxSettingsCodec` under the `netcrux.panelLayout.*` keys. Defaults preserve the historical launch experience: hierarchy **docked**, inspector + diagnostics **collapsed**.
- **Setup.** Fresh build with no existing `workspace.json` and an empty settings store.
- **Steps and expected behavior.**
  1. Launch with zero tabs. Expected: the empty-canvas "Welcome to NetCrux" content fills the full window width — **no** left panel, **no** vertical pane separator, actions centered across the whole canvas (not squeezed into a right pane).
  2. Open a project. Expected: the tab opens with the hierarchy tree docked on the left, inspector + diagnostics collapsed. A pane separator between the hierarchy and the schematic is now expected — this is an *open* tab with chrome.
  3. Toggle the Inspector (View menu / command palette / `Cmd/Ctrl+2`) and the Diagnostics drawer (`Cmd/Ctrl+3`). Expected: each pane shows/hides; the splitter is drag-resizable.
  4. Drag the hierarchy splitter to resize it; toggle the hierarchy off and on.
  5. Quit and relaunch (or open a second window). Expected: the panel visibility + sizes from step 3–4 are restored. Inspect `{appSupportDir}` settings — the `netcrux.panelLayout.inspectorVisible` / `…hierarchyTreeWidth` keys reflect the last state.
  6. Open a second tab and toggle a panel. Expected: panel layout is **shared** across tabs (toggling in one tab moves the same panel in the others) — matching the single-`IdeController` behavior NetCrux had before, and matching LintCrux / SimCrux.
- **Edge cases.** A freshly-opened "+" tab with no source files still shows the IDE chrome (it is an open tab) with the "Open Project" hint in the center — only the **zero-tabs** workspace is chrome-free. Null persisted pane sizes fall back to the `panes` package's own pane-size defaults (the codec removes the key rather than writing a stale pixel value).
- **CXP note.** The CXP outbound emitter (`request`/`NotifySelection` broadcaster) stays mounted at the workspace level, scoped to the **active** tab via `ActiveTabScope`, independent of which panels are open. It is no longer attached to the bottom diagnostics pane (which is now per-tab and collapsible), so hiding the diagnostics drawer no longer stops selection broadcasts. Background tabs do not broadcast.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `PanelLayoutState` equality / copyWith / clear-flags / defaults | `[Coverage: UNIT]` (`test/domain/models/panel_layout_state_test.dart`) |
  | `panelLayoutProvider` toggles + set + persistence + reload-in-fresh-container | `[Coverage: UNIT]` (`test/features/viewer/providers/panel_layout_provider_test.dart`) |
  | `NetcruxIdeLayout` renders + programmatic toggle propagation + seeded state + locale sweep | `[Coverage: WIDGET]` (`test/features/viewer/widgets/netcrux_ide_layout_test.dart`) |
  | `ProjectTabContent` mounts the per-tab `NetcruxIdeLayout` | `[Coverage: WIDGET]` (`test/features/workspace/widgets/project_tab_content_test.dart`) |
  | Panel-layout codec round-trip + null-size key removal | `[Coverage: UNIT]` (`test/services/settings/netcrux_settings_codec_test.dart`) |
  | `AppSettingsNotifier.updatePanelLayout` persistence | `[Coverage: UNIT]` (`test/features/settings/providers/app_settings_provider_test.dart`) |
  | Chrome-free zero-tabs empty canvas (visual — no separator) | `[Coverage: MANUAL]` — the empty-canvas widget test (`empty_canvas_content_test.dart`) asserts the content renders; the *absence of outer chrome* is structurally guaranteed by `PaneHost` returning `emptyCanvasContent` directly when `tabs.isEmpty`, but the "no stray separator on launch" visual is a manual check. |

### 4.1.13 Design status bar — file, top module, cell count

- **What it does.** Each open project tab now pins a thin **status bar** to the bottom of the tab, below the IDE panels (the same design-identity status bar every suite app carries). It shows the loaded design's identity: the primary **source file** (bare filename), the **top module** name, and the **design-wide cell count** (summed across every elaborated module — the flattened total, e.g. ~1 980 for VexRiscv, not just the top scope's direct children). `NetcruxStatusBar` is **app-local** (per-tab, reading this tab's `currentProjectProvider` / `loadedNetlistProvider` directly) — deliberately *not* a shared `crux_workspace` shell, because status-bar content is app-semantic across the suite. Live performance metrics (layout time, FPS, memory) are **not** here — those live in the collapsible live-statistics strip, which docks above this bar.
- **Setup.** A build with Yosys on PATH. Open a real fixture, e.g. `test/fixtures/netlist/vexriscv/captured/vexriscv.v`.
- **Steps and expected behavior.**
  1. Launch with zero tabs. Expected: **no** status bar (the empty canvas is chrome-free; the bar is per-tab).
  2. Open a `+` (empty) tab with no source files yet. Expected: the status bar reads **"No design loaded"**.
  3. Open `vexriscv.v`. Expected, once elaboration completes: the bar reads `File: vexriscv.v · Top: VexRiscv · 1980 cells` (separators are thin vertical dividers; the exact cell count tracks the design).
  4. Open a second design in another tab (e.g. `picorv32.v`). Expected: each tab's status bar reflects **its own** design (the bar is per-tab, not global) — switching tabs swaps the file/module/cell readout.
  5. Narrow the window until the segments would overflow. Expected: the bar scrolls horizontally rather than clipping or wrapping.
- **Edge cases.** A design whose elaboration marks no top module shows the file + cell count and **omits** the "Top:" segment. A project with multiple source files shows the **first** file's basename (the breadcrumb / inspector carry per-file detail). A single-cell design renders the singular **"1 cell"** plural form. A Windows-style source path (`C:\…\foo.v`) still renders the bare `foo.v`.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Renders file + top module + design-wide cell count from seeded providers | `[Coverage: WIDGET]` (`test/features/viewer/widgets/netcrux_status_bar_test.dart`) |
  | Basename stripping (incl. Windows `\` separator); singular `=1` vs plural `other` cell-count form | `[Coverage: WIDGET]` (same file) |
  | No-design placeholder; file-segment omitted when project has no sources; top-segment omitted when no top module | `[Coverage: WIDGET]` (same file) |
  | Four-locale sweep (en / zh_CN / ja / ko) renders without exceptions | `[Coverage: WIDGET]` (same file) |
  | `ProjectTabContent` mounts the status bar below the IDE layout | `[Coverage: WIDGET]` (`test/features/workspace/widgets/project_tab_content_test.dart`) |
  | Live cell count against a *real* elaborated design (Yosys-dependent end-to-end) | `[Coverage: MANUAL]` — step 3 above; the unit tests seed a synthetic `NetlistModel` rather than run Yosys. |

### 4.1.14 Action toolbar — tier-1 action surface

- **What it does.** A thin **toolbar** spans the full width above the tab strip, completing the three-tier action-discovery model (toolbar + native menu bar + command palette). `NetcruxToolbar` is a "dumb" surface: each button dispatches through the **same** `_dispatchAction` the menu bar and palette use, so action behaviour lives in one place. The curated button set is **open-core only**: Open Project, Open Source Files | Search | Jump to Top, Pop Out Scope, Fit to View. Tooltips reuse each action's localized label (no toolbar-specific ARB keys). Pro features are intentionally **not** on the toolbar (they live in panels / menu / palette with their `FeatureTierBadge`s) — if a Pro action is ever added here it must render a tier badge.
- **Setup.** Any build (no design needed to verify the file-open buttons).
- **Steps and expected behavior.**
  1. Launch with zero tabs. Expected: the toolbar is visible above the empty canvas; **Open Project** / **Open Source Files** work from here (useful before any design is loaded).
  2. Hover each button. Expected: a tooltip shows the action's localized name (the same label the menu bar uses).
  3. Click **Open Source Files**, pick a `.v`. Expected: same behavior as File menu → Open Source Files / the palette entry (one dispatch path).
  4. With a design open, click **Search** (opens the design search dialog), **Jump to Top** (hierarchy → root scope), **Pop Out Scope** (navigate to parent), **Fit to View** (the schematic fits the viewport). Each matches its menu/palette equivalent.
  5. Narrow the window. Expected: the toolbar scrolls horizontally rather than clipping.
- **Edge cases.** On the empty canvas the design-dependent buttons (Search / Jump to Top / Pop Out / Fit) render **greyed out** per the descriptor enablement layer (§4.1.15) and cannot dispatch. Rebinding or removing a keyboard shortcut does not affect the toolbar (the toolbar dispatches the action directly, not via the chord).
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Renders the curated six-button set | `[Coverage: WIDGET]` (`test/features/viewer/widgets/netcrux_toolbar_test.dart`) |
  | Each button dispatches its matching `NetcruxAction` via `onAction` | `[Coverage: WIDGET]` (same file — taps each icon, asserts the dispatched action) |
  | Every button exposes its action label as a tooltip | `[Coverage: WIDGET]` (same file) |
  | Four-locale sweep (en / zh_CN / ja / ko) renders without exceptions | `[Coverage: WIDGET]` (same file) |
  | Toolbar mounted above the tab strip; workspace body still fills (no Stack-collapse regression) | `[Coverage: WIDGET]` (`test/widget_test.dart`) |
  | Toolbar dispatch reaches the real action behaviour end-to-end (e.g. Open Source Files opens a tab) | `[Coverage: MANUAL]` — steps 3–4; dispatch wiring is unit-covered, the downstream flows have their own entries. |

### 4.1.15 Action enablement layer — descriptor table, greyed states, upgrade dialog

- **What it does.** Every `NetcruxAction`'s surface membership and enabled/disabled state comes from one descriptor table (`descriptorFor` in `lib/core/shortcuts/netcrux_action_descriptors.dart`, ARCHITECTURE §6.5) evaluated over a shared context snapshot (open tab, laid-out design, selection, overlays, analysis results, comparison, waveform, pane count — the per-tab facts mirrored to the root by `activeTabActionFlagsProvider`). Presentation: the **menu bar** greys out disabled items; the **command palette** omits them; the **toolbar** disables their buttons; the **keyboard** refuses to dispatch a disabled action's chord. Tier-gated (PRO/ENT-badged) actions stay enabled and badged regardless of tier; post-beta an insufficient-tier *activation* shows the **upgrade-required dialog** (`NetcruxUpgradeDialog` — tier badge, the activated feature's name, the required product tier) instead of silently doing nothing.
- **Setup.** Any build. For the enablement walk, start with zero tabs; for the tier scenarios, a Pro-tier action (e.g. Run CDC Analysis) and control over the beta flag.
- **Steps and expected behavior.**
  1. **Empty-canvas walk.** With zero tabs, open the File / View / Navigate / Tools menus. Expected: Open Project / Open Source Files / Import Filelist / Settings / About / Quit / Symbol Manager / Import Symbol / Cross-Probe Panel / Command Palette are enabled; everything design- or tab-dependent (zoom, fit, exports, sessions, close project, pane management, every analysis run/pane, every clear action) is greyed out. The toolbar's Search / Jump to Top / Pop Out / Fit buttons are disabled; Open Project / Open Source Files stay live.
  2. **Palette omission.** Open the palette with zero tabs. Expected: only the enabled subset is listed (no greyed rows); typing "Zoom" finds nothing.
  3. **Keyboard inertness.** With zero tabs press a design-gated chord (e.g. `[` fanin). Expected: nothing happens — the chord is inert, not a hidden no-op.
  4. **Progressive enablement.** Open a design: zoom / fit / exports / search / session save / analysis runs enable. Select a cell: fanin/fanout, cone-of-influence, add annotation, per-selection analysis scoping enable. Run a CDC analysis: Clear CDC Analysis Selection enables. Load a comparison netlist: next/prev divergence + clear comparison enable.
  5. **Tier gate — beta (`kBetaPeriod = true`, shipping default).** Activate any PRO-badged action at any tier. Expected: it activates normally; the upgrade dialog never appears (the badge is communication, not enforcement).
  6. **Tier gate — post-beta (`kBetaPeriod = false`).** At open-core tier, activate a PRO-badged action from the menu or palette. Expected: the action stays enabled + badged; activation shows the upgrade dialog naming the feature and "NetCrux Pro"; OK dismisses; nothing else happens. With a Pro/EDU license the same activation proceeds normally.
- **Edge cases.** Split the workspace: Split Pane Right greys out (already split) while Close Pane / Focus Other Pane / Move Tab enable. `showXTrace` / `showXTracePanel` appear on **no** surface until the X-trace result panel ships (their descriptors declare no surfaces); Clear X-Trace stays discoverable and enables only with a result present. The cross-probe panel stays enabled at zero peers — it is the surface that explains peer status.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Descriptor table invariants (surfaces, empty-canvas walk, selection-seeded gating, migrated hidden-set pins) | `[Coverage: UNIT]` (`test/core/shortcuts/netcrux_action_descriptors_test.dart`) |
  | Menu / palette / toolbar render exactly the table's presence + enablement across a five-context matrix | `[Coverage: WIDGET]` (`test/core/shortcuts/action_surface_conformance_test.dart`) |
  | Keyboard chord of a disabled action does not dispatch; enabled chord does; production resolver wiring | `[Coverage: WIDGET]` (`test/core/shortcuts/shortcut_manager_widget_test.dart`, `test/features/workspace/screens/workspace_screen_gating_test.dart`) |
  | Root mirror tracks the active tab + rebinds on tab switch (two-tab isolation) | `[Coverage: UNIT]` (`test/features/workspace/providers/active_tab_action_flags_provider_test.dart`) |
  | Upgrade dialog on post-beta denial; never during beta; both dispatch-gate ways | `[Coverage: WIDGET]` (`test/features/workspace/services/workspace_action_dispatcher_test.dart`, `workspace_screen_gating_test.dart`) |
  | Upgrade dialog rendering + dismissal, 4-locale sweep | `[Coverage: WIDGET]` (`test/shared/widgets/netcrux_upgrade_dialog_test.dart`) |
  | Live end-to-end enablement walk with a real design | `[Coverage: MANUAL]` — steps 1–4. |

### 4.1.16 Tab identity — a CLI open of an already-open design focuses it

- **What it does.** Opening a design NetCrux already has open — from the command line, the file picker, a recent-files entry, or a filelist import — activates the existing tab instead of appending a second copy of it. Identity is computed by `NetcruxWorkspaceCodec.identityOf` and consumed by `crux_workspace`'s `WorkspaceNotifier.openTab(dedupe:)`. Before this, a project passed on the command line at every launch accumulated one tab per launch, without bound, because the restored tab and the CLI tab were never compared.
  Identity is a **canonical path key** (`canonicalPathKey` from `package:crux_io`): absolute, `..`-collapsed, trailing-separator-stripped, symlink-resolved, and case-folded on macOS/Windows. A project tab is keyed on its `.netcrux-project` path; a source-file tab is keyed on the **set** of its source paths, order-independent. Deliberately *not* deduped: a project tab against a source-file tab naming the same file (different views of the design), an overlapping-but-unequal source set (a different design), and blank "+" tabs (no path, so no identity — the second blank tab stays openable).
- **Setup.** A `.netcrux-project` on disk, plus two loose HDL sources. A terminal, so the same path can be handed over in several spellings.
- **Steps and expected behavior.**
  1. Launch NetCrux with the project path: `netcrux /abs/path/demo.netcrux-project`. Expected: one tab.
  2. Quit and relaunch with the **same** command. Expected: still **one** tab — restored, focused, not duplicated.
  3. Relaunch from the project's own directory with a relative path (`netcrux ./demo.netcrux-project`), then with a trailing separator, then via `sub/../demo.netcrux-project`, then (macOS/Windows) with the file name's case changed. Expected: one tab each time.
  4. With the project tab open, use Open Project… and pick the same file. Expected: no new tab; the existing tab takes focus (and its pane becomes the active pane if it was in the other one).
  5. Open two loose sources as one tab (`netcrux a.v b.v` opens one tab per file, so instead use Open Source Files… and multi-select both). Relaunch and re-open the same two files with the picker's selection order reversed. Expected: one tab.
  6. Open the same two sources **plus** a third. Expected: a **new** tab — a different source set is a different design.
  7. With the project tab open, open one of the project's own source files directly via Open Source Files…. Expected: a **new** tab. These are two different views and are not merged.
  8. Press "+" twice on the tab bar. Expected: two blank tabs.
- **Diagnostics-assisted verification.** `{appSupportDir}/workspace.json` holds exactly one `tabs` entry per distinct design after any number of relaunches. If a duplicate does appear, compare the two entries' `projectFilePath` / `sourceFiles` strings — they will differ in spelling, and that spelling is the missing canonicalization case.
- **Edge cases.** A payload whose path no longer exists on disk still dedupes: `canonicalizePath` fails soft and falls back to the absolute-normalized form, so a tab whose design was deleted still compares equal to itself. Symlink resolution is best-effort for the same reason. Case folding is a platform heuristic — a case-*sensitive* macOS volume would merge two genuinely distinct files; the trade is documented on `filesystemIsCaseInsensitive` in `crux_io`.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `identityOf` across relative / trailing-separator / `..` / symlink / case spellings; project-vs-source namespaces; set order and set inequality; view state excluded | `[Coverage: UNIT]` (`test/services/workspace/netcrux_workspace_identity_test.dart`) |
  | `openTab` focuses the existing tab, `dedupe: false` still opens a second view, two blank tabs stay independent | `[Coverage: UNIT]` (same file) |
  | Dedupe against a tab **rehydrated from disk** — the actual bug shape, which a same-session-only test would pass without canonicalization | `[Coverage: UNIT]` (same file, `a CLI open dedupes against a tab rehydrated from disk`) |
  | The live launch path (real CLI argument → real `WorkspaceScreen` auto-launch handler → one tab) | `[Coverage: INTEGRATION_TEST — pending]` — run steps 1–4 manually until it lands |
  | Picker / recent-files / filelist re-open focusing the existing tab | `[Coverage: MANUAL]` — steps 4–7 |

### 4.1.17 Restore tabs on launch — the preference, and where the state actually lives

- **What it does.** Settings → General → **Restore tabs on launch** (default **on**) decides whether the persisted workspace document is rehydrated at launch. `NetcruxWorkspaceNotifier.shouldRestoreOnLaunch` is consulted **before** `WorkspaceService.load` runs, so declining never pays for the load and never emits a scope reconcile for tabs it is about to discard. Declining **leaves `workspace.json` on disk untouched** — the file is only overwritten once the user mutates the fresh workspace — so turning the preference back on brings the previous session back. The preference had been persisted (as the suite-shared `settings.restoreTabsOnLaunch` key) since the workspace landed, but nothing read it and no product surfaced it, so the only way to set it was `defaults write`.
- **Where NetCrux's workspace state lives.** Deleting the wrong file is the standard way to conclude that a preference "does not work", so:

  | Path | Owner | Contents |
  |---|---|---|
  | `{appSupportDir}/workspace.json` | `crux_workspace`'s `WorkspaceService` | The open tabs and panes — **this is the one that matters** |
  | `{appSupportDir}/workspace.json.corrupt-<timestamp>` | same | Quarantined copy of an unreadable document |
  | `{appSupportDir}/workspace.json.<n>.tmp` | same | Transient atomic-write sibling; swept by `clear()` |
  | The `SharedPreferences` store | `crux_settings` | `settings.restoreTabsOnLaunch` and every other setting |

  `{appSupportDir}` is `~/Library/Containers/com.ferriteengineering.netcrux/Data/Library/Application Support/com.ferriteengineering.netcrux/` on sandboxed macOS (`…netcruxPro…` for the Pro build), `~/.local/share/com.ferriteengineering.netcrux/` on Linux, and `%APPDATA%\com.ferriteengineering\netcrux\` on Windows. The `SharedPreferences` store is `~/Library/Preferences/com.ferriteengineering.netcrux.plist` on macOS (readable with `defaults read com.ferriteengineering.netcrux`), and prefixes every key with `flutter.` — the preference is therefore `flutter.settings.restoreTabsOnLaunch`.

  Two things NetCrux **does not** have, which sibling products do: there is no second `{appSupportDir}/<product>/workspace.json` (NetCrux does not consume `crux_projects`, so nothing re-seeds the tab document from a project registry) and no `{appSupportDir}/sessions/<tabId>.<ext>` sidecars. Deleting `{appSupportDir}/workspace.json` is sufficient to reset a NetCrux session.
- **Setup.** A build with at least two tabs open and quit cleanly, so a populated `workspace.json` exists.
- **Steps and expected behavior.**
  1. Open Settings → General. Expected: a **Restore tabs on launch** row, on, above **Automatically check for updates**.
  2. Turn it off. Expected: the toggle flips immediately; `defaults read com.ferriteengineering.netcrux flutter.settings.restoreTabsOnLaunch` reads `0`; `workspace.json` is unchanged on disk.
  3. Quit and relaunch. Expected: the empty-canvas state — **no** restored tabs. `workspace.json` is still on disk with both tabs in it.
  4. Open Settings → General and turn it back on, quit, relaunch. Expected: both tabs come back exactly as they were.
  5. Repeat step 3, then open a project before quitting. Expected: the fresh session's single tab is what relaunch #2 would restore — the old document was overwritten only once the workspace was mutated.
  6. **Restore on + CLI argument.** With restore on and a two-tab session saved, relaunch with one of those two projects on the command line. Expected: exactly two tabs — both restored, the CLI one focused, nothing appended. Repeat five times: still two tabs.
  7. Set the preference from outside the app (`defaults write com.ferriteengineering.netcrux flutter.settings.restoreTabsOnLaunch -bool false`) and relaunch. Expected: same as step 3 — the UI and `defaults` write the same key.
- **Diagnostics-assisted verification.** After a declined restore, `workspace.json`'s modification time must be unchanged until the first workspace mutation.
- **Edge cases.** An unreadable preferences store defaults to **restoring** — losing a session because a *preference* could not be read is the worse failure. The gate reads the settings **service** (a plain future), never `appSettingsProvider.future`: awaiting a second async provider there hands the launch path to Riverpod's failure retry, and a settings load that throws then leaves the workspace future pending across every retry, so the app never renders. That trap is recorded on the seam's doc comment in `crux_workspace`.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Gate honours the persisted preference both ways; declining leaves the document byte-identical on disk and a later "on" restores it | `[Coverage: UNIT]` (`test/services/workspace/netcrux_workspace_restore_gate_test.dart`) |
  | An unreadable settings store defaults to restoring **and the workspace future still completes** (the deadlock guard) | `[Coverage: UNIT]` (same file) |
  | Settings → General row: default on, reflects a persisted off, writes through to the suite-shared key, 44 dp touch target, 4-locale sweep | `[Coverage: WIDGET]` (`test/features/settings/screens/settings_restore_tabs_tile_test.dart`) |
  | `settings.restoreTabsOnLaunch` survives a `NetcruxSettingsCodec` round-trip and defaults to on | `[Coverage: UNIT]` (`test/services/settings/netcrux_settings_codec_test.dart`) |
  | Real quit/relaunch with the preference off | `[Coverage: MANUAL]` — steps 3–7 (the framework forbids a second `runApp` per process, so a literal relaunch cannot be automated in-process) |

### 4.1.18 Command palette — Enter executes the highlighted action

- **What it does.** With the palette open and a row highlighted, Enter runs that action and closes the palette; ↑/↓ move the highlight without moving the query field's caret; Escape closes without dispatching. This was dead in shipped desktop builds — only a pointer click executed — which removed the palette's keyboard flow entirely, and with it the only surface for several pane actions (Move Tab to Other Pane).
  The cause was in the shared `crux_command_palette` package, not in NetCrux: on every platform whose engine owns the focused field's text-input connection, Enter is translated into a `TextInputAction.done` on the **text-input channel** and the framework never sees a key event, so an ancestor key listener alone can never see it. NetCrux inherits the fix through the `crux-shared` pin; `CommandPaletteDialog` is a delegating wrapper and needed no change.
- **Setup.** Any build, any tab state.
- **Steps and expected behavior.**
  1. Cmd/Ctrl+Shift+P, type `split pane`. Expected: **Split Pane Right** highlighted.
  2. Press Enter. Expected: the palette closes and the pane splits. (Before the fix: the palette stayed open and nothing happened.)
  3. Repeat with `move tab`. Expected: the tab moves to the other pane.
  4. Open the palette, type a query with several matches, press ↓ twice. Expected: the highlight moves two rows; the text caret stays where it was and the query text is unchanged.
  5. Press Escape. Expected: the palette closes; **only** the palette closes — the window underneath is untouched.
- **Edge cases.** A platform that delivers *both* an Enter key event and a done action must dispatch once and pop once; a double pop would take the route underneath the palette with it. An empty result list swallows Enter (nothing to run) and leaves the palette open.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Enter delivered as a **text-input done action** executes the highlighted row (the delivery path a real keypress takes; `tester.sendKeyEvent` cannot reproduce it, which is why the defect shipped past a green suite) | `[Coverage: WIDGET]` (`test/features/command_palette/widgets/command_palette_enter_test.dart`) |
  | Enter delivered as a framework key event executes it too; both signals together dispatch exactly once and pop exactly once | `[Coverage: WIDGET]` (same file) |
  | ↑/↓ move the highlight without the field absorbing them; Escape closes without dispatching | `[Coverage: WIDGET]` (same file) |
  | 4-locale sweep of the Enter path | `[Coverage: WIDGET]` (same file) |
  | Live keyboard-only palette drive in a release build | `[Coverage: MANUAL]` — steps 1–5 |

### 4.1.19 Shipped `examples/` open from a clean checkout

- **What it does.** [`examples/`](../examples/README.md) holds two committed `.netcrux-project` files a first-run user can open without hunting through `test/fixtures/` — `adder4` (five ports, two `$add` cells; the "does my Yosys work" smoke test) and `cdc-capture` (the suite's shared two-clock-domain demo design; 18 cells, 7 `$adff` flops). Both reference RTL under `test/fixtures/verilog/` with paths **relative to the project file**, which is what makes them portable across checkouts.
  Two defects had to be fixed for a committed project to work at all, and both are what this section actually guards. (1) `.netcrux-project` source paths were never anchored to the project file's directory — they reached Yosys verbatim and were resolved against the *process* working directory, which for a Finder/launcher launch is unrelated to the project, so any relative path failed with "No such file" naming a path the user can see is present. `resolveProjectPaths` now anchors them. (2) Opening a project discarded its `defines`, `includePaths`, `extraYosysCommands` and per-file language overrides — only `sourceFiles` and `topModule` survived into the tab. The resolved project is now pushed whole.
- **Setup.** A clean checkout and `yosys` on `PATH`. Deliberately verify from a working directory that is **not** the repo root (e.g. `cd /` first, or launch from Finder) — the anchoring bug is invisible when the CWD happens to be the repo root.
- **Steps and expected behavior.**
  1. **File → Open Project…** (`Cmd/Ctrl+O`), pick `examples/adder4/adder4.netcrux-project`. Expected: a tab named `adder4` opens and a schematic with ports `a`, `b`, `cin`, `sum`, `cout` renders. No "No such file" diagnostic.
  2. Repeat for `examples/cdc-capture/cdc-capture.netcrux-project`. Expected: a schematic with the flops and muxes of both clock domains; the Hierarchy dock (left) lists `cdc_capture`; the status bar reports the top module and a non-zero cell count.
  3. Select the `req_a` net, then **Navigate → Show Fan-in** (`[`). Expected: the overlay dims everything that is not a driver; **Navigate → Clear Selection / Overlay** (`Esc`) restores.
  4. **Search → Search…** (`Cmd/Ctrl+F`), query `req`. Expected: matches for the request pulse and the flops sampling it.
  5. From a terminal in an unrelated directory: `netcrux /abs/path/examples/adder4/adder4.netcrux-project`. Expected: opens as a **project** tab, not as an HDL source. (Before the extension fix, `p.extension` returned `.netcrux-project`, missed the `.netcrux` equality test, and routed the JSON to Yosys as if it were Verilog.)
  6. With `yosys` off `PATH`, **File → Open Netlist JSON…** and pick `examples/cdc-capture/cdc-capture.json`. Expected: the same schematic as step 2, with the hierarchy, the inspector, search and one-step tracing working, and no "Yosys not found" error.
- **Edge cases.** With Yosys absent the project examples must **degrade, not look broken**: the tab still opens and the canvas shows "Elaboration failed" over "Yosys was not found on your PATH. Install Yosys, or set a custom path in Settings.", with the persistent `Yosys not found` status-bar segment. An example that names a source nobody committed, or a `topModule` no source declares, must fail the guard suite rather than reach a user.
- **The toolchain-free example.** `examples/cdc-capture/cdc-capture.json` is the `cdc-capture` design as a pre-built Yosys `write_json` netlist (18 cells, 7 `$adff`; the command that wrote it is in `examples/README.md`). **File → Open Netlist JSON…** opens it with nothing installed, on the desktop and in the web viewer, so it is the one example that needs no Yosys. Step 6 checks it.
- **Known limitation — VHDL.** A mixed-language (VHDL) example is **not** shippable today — `vhdlTopUnit` is derived from `topModule`, so GHDL is asked to elaborate the Verilog top as a VHDL entity and fails before Yosys runs; the guard suite asserts no shipped example contains VHDL so this cannot be reintroduced by accident.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Every example decodes through the real `NetcruxProjectFileReader`, anchors through the real `resolveProjectPaths`, and each declared source resolves to a committed file | `[Coverage: UNIT]` (`test/examples/examples_test.dart`) |
  | Each example's `topModule` is actually declared in one of its sources | `[Coverage: UNIT]` (same file) |
  | The real `LoadedNetlist.buildRequest` names every source in the right language, and no example ships VHDL | `[Coverage: UNIT]` (same file) |
  | Anchoring: relative → project-dir, absolute untouched, `..` collapsed, language-override keys rewritten in step, elaboration knobs preserved, idempotent | `[Coverage: UNIT]` (`test/services/project/netcrux_project_path_resolver_test.dart`) |
  | A positional `.netcrux-project` CLI arg routes to `openProject` | `[Coverage: UNIT]` (`test/core/cli/cli_arg_parser_test.dart`) |
  | The pre-built `cdc-capture.json` parses with the real reader into the 18-cell design | `[Coverage: UNIT]` (`test/examples/examples_test.dart`) |
  | Real elaboration of both examples through a real Yosys, from a non-repo working directory, and the JSON example with no Yosys | `[Coverage: MANUAL]` — steps 1–6 |
  | Yosys-absent degradation wording | `[Coverage: MANUAL]` — edge cases |

## 4.2 Seeded-design journey — load → navigate hierarchy → select → inspect

- **What it does.** Proves the core viewer loop against a *loaded* design without requiring Yosys on the test host: a committed hierarchical netlist-JSON fixture is parsed through the real `YosysJsonParser` and injected into the active tab's per-tab `loadedNetlistProvider`; the user-visible journey is then driven through the real UI — hierarchy tree renders the design, tapping a scope row navigates the schematic into that scope, selecting a cell populates the Inspector with instance / type / kind / ports.
- **Setup.** None beyond the repo: the design-seed harness lives in `integration_test/helpers/app_driver.dart` (`designSeedBootOverrides()` + `seedDesignIntoNewTab()`), and the fixture is `integration_test/fixtures/design_seed_netlist.dart` — a generated Dart-const mirror of `test/fixtures/netlist/design_seed/generated/design_seed.netlist.json` (regenerate both with `dart run tool/generate_design_seed_fixture.dart`; a sync test pins them together). The fixture is a 3-level hierarchy `top` → `u_cpu` (`cpu`) → `u_alu` (`alu`) with primitive siblings at each level.
- **Steps and expected behavior.**
  1. Boot with `designSeedBootOverrides()` (pins the Yosys probe to unavailable — the pipeline settles deterministically and never spawns a subprocess) and seed the fixture. Expected: hierarchy panel shows root `top`; the top scope lays out with cells `u_cpu` and `dma_reg`; the schematic center is mounted (non-empty project).
  2. Programmatically select cell `u_cpu`. Expected: Inspector renders the cell card — instance `u_cpu`, type `cpu`, plus the per-port direction table.
  3. Tap the `u_cpu` hierarchy row. Expected: the selected scope becomes `u_cpu`; the canvas re-lays-out to the `cpu` module (cells `u_alu`, `pc_reg`).
  4. Select cell `u_alu`. Expected: Inspector shows instance `u_alu`, type `alu`.
- **Diagnostics-assisted verification.** Not applicable — the journey asserts through providers and rendered widgets directly.
- **Edge cases / break-it tests.** The harness itself guards its two failure modes: booting without `designSeedBootOverrides()` throws (a live Yosys elaboration could race the injected model), and the injected model is stable because the elaboration providers no longer auto-retry — `loadedNetlistProvider` / `currentLaidOutGraphProvider` opt out of Riverpod's exponential-backoff retry (`noElaborationRetry`), since elaboration failures are deterministic and each retry re-spawned Yosys and churned every listener (this was a live product defect, not just a test problem; the error view's Retry button still re-runs explicitly).
- **Automation Assessment.** `[Coverage: INTEGRATION_TEST]` — `integration_test/design/seeded_design_journey_test.dart` (macOS). Fixture-shape guardrails: `[Coverage: UNIT]` — `test/fixtures/design_seed_fixture_sync_test.dart` (Dart-const ↔ JSON sync + 3-level hierarchy parse) and the parser golden sweep (`test/services/yosys/netlist_golden_test.dart`, design `design_seed`). Real-Yosys elaboration end-to-end remains `[Coverage: MANUAL]` per §4.1.13.

---

## 4.3 Elaboration cache — re-open the same design without re-running Yosys

- **What it does.** An in-memory LRU (`ElaborationCacheService`, root-scoped) keyed on each source file's path + size + mtime plus the Yosys version and the full request options (top module, defines, include paths, extra commands). A re-elaboration with unchanged inputs returns the previously **parsed** `NetlistModel` and that run's stderr instantly — no Yosys spawn, no re-parse (the sub-50 ms cache-hit round-trip budget). Bounded by entry count (32) and total bytes (256 MB of raw-JSON-length proxy); the newest entry is exempt from eviction since its model is alive in the provider anyway.
- **Setup.** Any host with Yosys on PATH and a small Verilog project.
- **Steps and expected behavior.**
  1. Open a project; note the elaboration duration in the status strip.
  2. Close the tab and re-open the same project (or trigger a re-elaboration without touching the sources). Expected: the schematic appears near-instantly; the Tab Diagnostics drawer shows the SAME Yosys warnings as the first run (stderr is cached alongside the model).
  3. Touch a source file and re-open. Expected: a real re-elaboration (the fingerprint changed).
  4. Change the Yosys binary (Settings → Engines). Expected: a real re-elaboration (the version is in the key).
- **Edge cases.** Editing only an `include`d header does not change the key (the include dirs are fingerprinted, their contents are not) — the same accepted blind spot as the per-tab source watcher; a manual re-open after touching the top-level sources always misses. Cancelled or failed runs are never cached; a parse failure is not cached either.
- **Automation Assessment.** `[Coverage: UNIT]` — `test/services/yosys/elaboration_cache_service_test.dart` (LRU + byte-budget + fingerprint semantics, including the version-only miss) and `test/features/project/providers/loaded_netlist_provider_test.dart` (pipeline-level: unchanged inputs are served from the cache with the same model instance and restored stderr; a touched source misses and re-spawns). The <50 ms wall-clock budget itself is `[Coverage: MANUAL]`: wall-clock budgets are soft and are not asserted on shared runners.

---

## 4.4 Schematic canvas navigation — push-in / pop-out, breadcrumb, LOD, pan/zoom

- **What it does.** The core "walk the design" loop. `SchematicGraphBuilder` turns the current scope into a layout-ready `SchematicGraph` (paired with the `CellKind` taxonomy); `SchematicPainter` is a direct-paint `RenderBox` honoring selection + trace-overlay state; `SchematicGestureHandler` handles Cmd/Ctrl+wheel zoom, trackpad/middle-button pan, arrow-key pan, `+`/`-` zoom, `0` fit-all, clamped to 10%–1000%. Double-click on an instance pushes in; double-click on empty canvas / Backspace / Cmd+[ pops out; `BreadcrumbBar` renders `top.cpu.alu` with clickable segments. `LodBandRouter.bandFor(zoom)` selects one of three LOD bands per frame (detail ≥0.75 = symbols + labels; mid 0.25–0.75 = drop labels; overview <0.25 = family-colored rectangles). The cell-symbol library (AND/OR/NOT/MUX/FF/latch/generic box) is golden-pinned per `CellKind`.
- **Setup.** A loaded design — either the seeded-design harness (§4.2) or a real fixture with Yosys on PATH (e.g. `test/fixtures/verilog/fsm.v`).
- **Steps and expected behavior.**
  1. Cmd/Ctrl+scroll to zoom. Expected: zoom clamps at 10% / 1000%; the LOD collapses labels then cells as you zoom out.
  2. Double-click an instance cell. Expected: the canvas pushes into that scope; the breadcrumb appends the segment.
  3. Backspace (or double-click empty canvas, or Cmd+[). Expected: pop out one level; breadcrumb drops the last segment.
  4. Click a breadcrumb segment. Expected: jump directly to that ancestor scope.
  5. Press `0`. Expected: the whole schematic fits the viewport (centered, not cornered).
  6. **Zoom In on every layout.** On a US layout press Cmd/Ctrl+`=`, then Cmd/Ctrl+Shift+`=` (Cmd/Ctrl+`+`), then Cmd/Ctrl+numpad `+`. Expected: each zooms in one step. Switch the OS keyboard layout to Swedish or German and press Cmd/Ctrl+`+` (the key right of `0`). Expected: zoom in. Cmd/Ctrl+numpad `-` zooms out and Cmd/Ctrl+numpad `0` fits. The View menu still shows Cmd/Ctrl+`=` beside Zoom In. Rebind Zoom In in Settings > Keyboard Shortcuts to another chord: Cmd/Ctrl+`+` no longer zooms, the new chord does; reset the binding and Cmd/Ctrl+`+` works again.
  7. **Focus follows the pointer onto the canvas.** Click a row in the Hierarchy tree (focus is now in the tree), move the pointer onto the schematic without clicking, press `=` and `-`. Expected: the canvas zooms in and out; `0` fits. Click into the Hierarchy filter field, type a few characters, move the pointer across the schematic and keep typing. Expected: the text keeps going into the filter, `=` typed there appears in the field and does not zoom. Right-click empty canvas (or middle-drag), then press `=`. Expected: the canvas has focus and zooms, even when the filter field had focus before.
- **Edge cases.** An empty / missing scope produces an empty graph, not a crash. Very small zoom (sub-0.1) is clamped and still renders the overview band. High-fanout nets are elided by the layout policy. In the overview band the cells on screen are filled with one `drawVertices` call (`OverviewRectBatch`, the dim veils of an active overlay in a second) and the wires stroked with one `drawRawPoints` call per paint (`OverviewLineBatch`), so a 100,000-cell scope fitted to the window pans at interactive frame rates where the per-cell `drawRect` path spent tens of milliseconds a frame; the device-pixel floor, the overlay dimming and filter mode, the cone accents and the selection overlay are unchanged. The scene index (`SchematicSceneIndex`) that the painter, hit-tester and keyboard navigator read is built when the laid-out graph resolves, on another isolate for a large scope (`SchematicSceneIndex.warm`), so the first frame and the first click of a scope pay nothing for it. `[Coverage: UNIT]` `test/features/viewer/rendering/overview_batch_test.dart`, `test/features/viewer/rendering/schematic_painter_test.dart` (the overview pass is one batched call, the mid band none) and `test/features/viewer/scene_index_equivalence_test.dart` (a warmed index answers exactly as one built on first use, on random scenes and on picorv32 through the isolate path); `[Coverage: PERF]` `test/benchmarks/schematic_spatial_bench_test.dart` under `--dart-define=RUN_BENCHMARKS=true`. With two panes split, moving the pointer from one canvas onto the other moves keyboard focus with it, so the bare zoom keys act on the canvas under the pointer. An open in-window menu (Windows / Linux) keeps keyboard focus while the pointer crosses the canvas.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `SchematicGraphBuilder` builds correct graphs for and2 / adder4 / fsm + empty/missing scope | `[Coverage: UNIT]` (`test/services/schematic/schematic_graph_builder_test.dart`) |
  | `SchematicPainter` paint + selection/overlay honoring; LOD threshold golden | `[Coverage: UNIT]` (`test/features/viewer/rendering/schematic_painter_test.dart`) + `[Coverage: UNIT]` (`schematic_painter_golden_test.dart`) |
  | `LodBandRouter.bandFor` band boundaries | `[Coverage: UNIT]` (`test/features/viewer/rendering/lod_band_test.dart`) |
  | Gesture handler: scroll-wheel zoom, auto-fit, keyboard pan/zoom, middle-button drag | `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_gesture_handler_test.dart`) |
  | `ViewportTransformNotifier` pan / setZoom / zoomAt / reset / fitToBounds (incl. sub-0.1) | `[Coverage: UNIT]` (`test/features/viewer/providers/viewport_transform_notifier_test.dart`) |
  | `BreadcrumbBar` renders clickable segments + locale sweep | `[Coverage: WIDGET]` (`test/features/viewer/widgets/breadcrumb_bar_test.dart`) |
  | Cell-symbol library per `CellKind` | `[Coverage: UNIT]` (`test/features/viewer/symbols/symbol_painters_test.dart`) |
  | Hierarchy push-in / pop-out state transitions | `[Coverage: UNIT]` (`test/features/hierarchy/providers/hierarchy_tree_notifier_test.dart`, selectScope/expand paths) |
  | Double-click push-in / empty-canvas pop-out *gesture* on a live canvas | `[Coverage: MANUAL]` — steps 2–3; the notifier transitions are unit-covered, the pointer gesture is not. |
  | Zoom In on Cmd/Ctrl+`=`, Cmd/Ctrl+`+` (with and without Shift) and Cmd/Ctrl+numpad `+`; numpad `-` / `0` with the modifier; the aliases follow the default binding and never take another action's chord (step 6) | `[Coverage: UNIT]` (`test/core/shortcuts/shortcut_bindings_test.dart`) + `[Coverage: WIDGET]` (`test/core/shortcuts/shortcut_manager_widget_test.dart`, "zoom aliases and Zoom to Selection" group, which simulates the Swedish / German `+` key) + `[Coverage: MANUAL]` (a real Swedish or German OS layout) |
  | Pointer entering the canvas takes focus from a panel so bare `=` zooms; a text field mid-edit keeps focus; a right-click takes focus even from a text field (step 7) | `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_gesture_handler_test.dart`, "focus follows the pointer" group) + `[Coverage: MANUAL]` (step 7 on a real window, split panes, an open in-window menu) |

---

## 4.5 Selection & inspector — hit-testing, sealed selection, inspector panel

- **What it does.** Clicking an element selects it and populates the right-pane inspector. `SelectedElementNotifier` holds a sealed `SelectedElement` (none / cell / port / boundaryPort / wire); `SchematicHitTester` resolves a pointer to an element in the order port → cell → boundary → wire (with touch-slop on wires); `InspectorPanel` renders the type / instance / parameters / port-bindings for the selection. The `Selection` model additionally supports multi-select (plain click = single, Shift = additive, Cmd/Ctrl = toggle, Esc = clear) with a `primary` anchor, and the canonical hierarchical path helper backs Copy-Path / cross-probe.
- **Setup.** A loaded design (§4.2 harness or a real fixture).
- **Steps and expected behavior.**
  1. Click a cell. Expected: it highlights; the inspector shows instance + type + kind + per-port direction table.
  2. Click a port, then a wire. Expected: the inspector swaps to the port / wire surface; hit priority resolves a port over the cell under it.
  3. Shift-click a second cell, then Cmd/Ctrl-click one to toggle it off. Expected: additive / toggle multi-select; `primary` tracks the anchor.
  4. Press Esc / click empty canvas. Expected: selection clears; inspector shows the none surface.
  5. **Click latency.** Every click above must take effect the instant the mouse button is *released* — no perceptible pause between the click and the highlight / inspector update. Click a cell, then immediately click a different cell: both register, and the second is not swallowed. (Before the 2026-07 fix, selection hung off `GestureDetector.onTapUp`, which cannot fire until the tap recognizer wins the gesture arena — and the double-click-to-push-in recognizer holds that arena open for the whole `kDoubleTapTimeout`, ~300 ms. The canvas felt unresponsive and a quick second click was eaten as a double-click. Selection now runs off the raw pointer stream, outside the arena.)
  6. **Drag-to-cancel.** Press the left button on a cell, drag more than ~20 px, release. Expected: the canvas **pans** and the selection is **unchanged** — selection fires on release-without-drag, never on press, precisely so a pan that starts on top of an element does not select it.
  7. **Double-click still works.** Double-click a cell: it pushes into that scope (breadcrumb advances) and the selection clears behind the scope change. Double-click empty canvas: pops out.
  8. **Keyboard reach.** With the canvas focused and no mouse: Alt+Down / Alt+Up select the cells and module ports top to bottom then left to right; Alt+Right / Alt+Left step through the pins of the cell the walk is on, each followed by the net on it (a module port: its net), and the inspector follows each pin and net; Shift with either adds to the selection; Enter pushes into a selected instance; Shift+F10 or the Menu key opens the same context menu a right-click does, anchored on the element, and Esc returns focus to the canvas. With NVDA or VoiceOver running, each step is spoken ("u_alu, $alu cell", "Pin A of u_alu", "Net data_out", "Port clk"); with nothing selected the menu key says "Nothing is selected". In a Pro build the menu's cross-probe entries dispatch to a connected peer exactly as from a right-click.
  9. **Hierarchy tree from the keyboard.** Tab into the Hierarchy: focus lands on one row — the selected scope, ringed — and a second Tab leaves the tree. Up / Down move between rows, Home / End to the ends; Right expands a collapsed row and, pressed again, moves to its first child; Left collapses an expanded row and, on a collapsed or leaf row, moves to its parent; Enter or Space selects the scope and the canvas follows. Move far down a long tree with End: the row scrolls into view with focus on it. The expand arrows still respond to the mouse but are never a Tab stop. A screen reader reads each row as "u_cpu (cpu), 3 cells, button, collapsed" and adds "selected" on the current scope.
  10. **A clicked wire resolves on a flat netlist.** Open serv_ice40 (decompressed, File > Open Netlist JSON…), find `servant.servile.cpu.alu.add_cy_r_SB_LUT4_I3_1` with Search Design and click the wire into its `I3` pin. Expected: the wire highlights and the inspector shows **Wire** with the **Net** name `servant.servile.cpu.alu.add_cy_r`, its net ID, the **Driver** and the **Sinks**; never *No selection*. Press `[`. Expected: the `SB_DFF` that drives the net stays lit with the LUT and the wire between them; the rest dims. Press `Z`. Expected: the view frames the driver, the LUT and the wires of that net, not most of the design.
- **Edge cases.** A wire hit only registers within the touch-slop band. Selecting nothing renders the "no selection" inspector state, not an empty panel. A trackpad pinch (two pointers) never leaves a stray selection behind when the fingers lift.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `SelectedElementNotifier` select / clear / per-tab isolation | `[Coverage: UNIT]` (`test/features/viewer/providers/selected_element_notifier_test.dart`) |
  | Sealed `SelectedElement` variants + `Selection` multi-select model | `[Coverage: UNIT]` (`test/features/viewer/selection/selected_element_test.dart`, `selection_test.dart`) |
  | `SchematicHitTester` order (port→cell→boundary→wire) + wire slop | `[Coverage: UNIT]` (`test/features/viewer/selection/schematic_hit_test_test.dart`) |
  | Canonical element-path helper | `[Coverage: UNIT]` (`test/features/viewer/selection/element_path_test.dart`) |
  | `InspectorPanel` renders cell / port / wire / none surfaces | `[Coverage: WIDGET]` (`test/features/inspector/widgets/inspector_panel_test.dart`) |
  | End-to-end select-cell → inspector-populates on a driven canvas | `[Coverage: INTEGRATION_TEST]` (`integration_test/design/seeded_design_journey_test.dart`, §4.2) |
  | Click selects the hit cell on the **first frame** after the click, with no clock advance (plain, empty-canvas-clears, shift-additive) | `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_gesture_handler_test.dart` — "click selection" group). Asserting after a `pump(300 ms)` would hide the arena defect entirely; these cases were verified to fail against the pre-fix handler. |
  | Drag past the tap slop pans without selecting (drag-to-cancel) | `[Coverage: WIDGET]` (same group — "a drag past the tap slop pans without selecting") |
  | Keyboard selection order: cells and ports in reading order; each pin followed by its net, a shared net once; pin / wire anchoring | `[Coverage: UNIT]` (`test/features/viewer/selection/schematic_keyboard_navigator_test.dart`) |
  | Alt+Arrow selection and its announcements, Shift to add, Enter push-in, Shift+F10 / Menu key opens the element menu and returns focus (step 8) | `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_gesture_handler_keyboard_reach_test.dart`) + `[Coverage: MANUAL]` (the spoken result with a real screen reader; Pro cross-probe dispatch from the keyboard-opened menu) |
  | Hierarchy tree is one Tab stop; Up/Down/Home/End, Right expand-then-enter, Left collapse-then-parent, Enter selects; the stop follows arrows and outside selection; an unbuilt row scrolls into view (step 9) | `[Coverage: WIDGET]` (`test/features/hierarchy/widgets/hierarchy_tree_panel_test.dart` — keyboard group) |
  | A hierarchy row is one named button with expanded / selected state and a focus ring; the chevron is out of the Tab order (step 9) | `[Coverage: WIDGET]` (`test/features/hierarchy/widgets/hierarchy_tree_row_test.dart`, `test/accessibility/screen_reader_test.dart` design-open transcript) |
  | Double-click still pushes into the scope and clears the selection | `[Coverage: WIDGET]` (same group — "a double click still pushes into the scope and clears") |
  | Perceived responsiveness on a real design (no dead zone, second click not swallowed) | `[Coverage: MANUAL]` (steps 5–7) |
  | Every routed edge of serv_ice40 `service` and vexriscv `DataCache` has the same id and endpoints in the schematic graph; a hit-tested wire resolves in the inspector and gives a non-empty fanin (step 10) | `[Coverage: WIDGET]` (`test/services/layout/edge_id_agreement_test.dart`), failing on the build before the shared enumeration (2,451 of 2,452 serv_ice40 edges disagreed) |
  | One edge enumeration for the graph and the layout input, numbered per net, high-fanout nets filtered without renumbering | `[Coverage: UNIT]` (`test/services/schematic/net_edge_enumeration_test.dart`) |
  | The inspector, the fanin and the framing on the live serv_ice40 canvas (step 10) | `[Coverage: MANUAL]` |

## 4.5a The Inspector — Properties, focus, Escape, held drafts

- **What it does.** The right dock's Inspector tab (`InspectorPanel`) is the suite's shared `CruxInspector` from `crux_dock`. It shows the primary selection under a heading naming it ("Cell u_alu"): the cell, port or wire rows (read-only value rows, one screen-reader node each, selectable for copying, never a Tab stop; a wire's sinks and a cell's ports are built lazily), the Pro overlay's sections (its cell "Custom symbol" section, in the overlay's guide), then the element's annotations (§7.5). It opens with focus from the schematic's **Properties** context-menu entry (which replaced Open in Inspector), from `View > Properties` and the command palette, and from **Alt+Enter** (Option+Return on macOS). Double-click on a cell is not an opener: it still pushes into the cell's module. Escape inside the Inspector returns focus to the canvas; a second Escape there clears the selection. While an annotation form holds unapplied edits the Inspector keeps showing that element when the selection moves, and says so.
- **Steps.**
  1. Open `fsm_lock`. Right-click `$procdff$17` and choose **Properties**. Expected: the right dock opens (if collapsed) on the Inspector, the heading reads **Cell $procdff$17**, and keyboard focus is on the first control (**Go to source**, which carries the PRO badge in an open-core build).
  2. Click empty canvas, select another cell with the mouse and press **Alt+Enter**. Expected: the same, for that cell. `View > Properties` does the same and is greyed with nothing selected.
  3. Press Tab through the Inspector. Expected: Go to source, Edit Symbol for This Module (open core, badged), Add Annotation, then each annotation's Title, Body, Author, Revert and Save; no value row is a Tab stop. NVDA reads each stop by its label.
  4. Press Escape. Expected: focus returns to the schematic; the cell stays selected. Press Escape again: the selection clears and the Inspector shows "No selection".
  5. Double-click a cell that is a module instance. Expected: the schematic pushes into it, as before; the Inspector does not take focus.
- **Coverage.**

  | Test | Coverage |
  |---|---|
  | Sections, lazy wire sinks, pin ties, Go to source badge and gate, five locales | `[Coverage: WIDGET]` (`test/features/inspector/widgets/inspector_panel_test.dart`) |
  | The Tab walk through a cell with an annotation | `[Coverage: WIDGET]` (`test/features/inspector/widgets/inspector_focus_walk_test.dart`, transcript `test/features/inspector/widgets/goldens/inspector_cell_annotation.txt`) |
  | Properties entry, `showProperties` dispatch and shortcut, the annotation openers, per-tab bindings, no annotation dialog left | `[Coverage: STATIC]` (`test/static/inspector_reachability_test.dart`) + `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_context_menu_controller_test.dart`) |
  | Escape returns focus, a second Escape clears; the held draft (steps 4 and §7.5 step 13) | `[Coverage: WIDGET]` (`test/features/inspector/widgets/annotation_inspector_section_test.dart`) |
  | Focus landing and the double-click push-in on the live canvas (steps 1, 2, 5) | `[Coverage: MANUAL]` |

---

## 4.6 Design search — substring / glob / regex over the elaborated design

- **What it does.** Cmd+F opens `SearchDialog`; `DesignSearchService` matches substring / glob / regex over the elaborated design (module / instance / net / port names); selecting a result navigates to the owning scope. The dialog debounces keystrokes. The dialog is **tab-modal**: `SearchDialog.show` pushes it on the active tab's own navigator (`ActiveTab.navigatorFor`), so it is built under that tab's one scope and the search reads and applies against the tab's `hierarchyTreeProvider` / `selectedElementProvider` / `traceOverlayProvider`, not the empty root scope. It covers the tab's area (one pane in a split), not the window: the toolbar and the tab strip stay clear of its barrier. It stays with its tab when you switch tabs, a second tab opens its own copy, and closing the tab closes it. Keys typed in it are the dialog's: window shortcuts and the canvas's keys do not fire behind it. The result list is keyboard-drivable: ArrowUp / ArrowDown move a tinted highlight while focus stays in the query field, and Enter activates the highlighted row (Enter pressed inside the 200 ms debounce window runs the pending search instead, so a fast typist never activates a stale row).
- **Setup.** A loaded design.
- **Steps and expected behavior.**
  1. Cmd/Ctrl+F. Expected: the search dialog opens. (The chord is the platform default for `openSearch`; the toolbar magnifier and the palette entry open the same dialog.)
  2. Type a substring. Expected: results populate (debounced); each result names its owning scope; the first row is highlighted.
  3. Switch to glob / regex mode and enter a pattern. Expected: matching set updates.
  4. Select a result with the pointer. Expected: the canvas / hierarchy navigates to the result's scope.
  5. **Keyboard-only run.** Cmd/Ctrl+F, type a substring, press ArrowDown twice, press Enter — without touching the pointer. Expected: the highlight moves down two rows (scrolling the list when it moves past the visible rows), Enter closes the dialog and navigates to that row's scope exactly as a click would.
  6. **Two-tab check.** Open two designs in two tabs. In tab B, Cmd+F and search a symbol that exists only in tab B. Expected: tab B's results appear (never tab A's), and selecting one applies the selection to tab B. (Before the tab-scope fix the dialog read the empty root model and always returned zero results.)
  6a. **Tab-modal dialog.** With two tabs open, press Cmd/Ctrl+F in tab A and leave the dialog open. Expected: the dialog covers tab A's area only; the toolbar, the menu bar and the tab strip are not under its barrier, and the tab strip is still readable by a screen reader. Click tab B's chip. Expected: the dialog goes with tab A (it is gone from view), tab B shows its design. Press Cmd/Ctrl+F in tab B. Expected: a second search dialog opens over tab B only. Click tab A's chip. Expected: tab A's dialog is back, where you left it. Close tab A with its x. Expected: its dialog closes with it and Search works in tab B once its own dialog is closed. With the dialog focused, press Tab repeatedly. Expected: focus stays inside the dialog. Press Alt+Enter and Cmd/Ctrl+Shift+P in its query field. Expected: neither opens the Inspector or the palette behind it. Repeat the tab switch with the element picker that Add Annotation opens from the command palette when nothing is selected: it behaves the same way.
  7. **Cells in the hierarchy filter.** Open `test/fixtures/netlist/serv_ice40/captured/serv_ice40.netlist.json.gz` (decompress it to a `.json` first, then File > Open Netlist JSON…). The field above the Hierarchy tree reads **Filter scopes and cells…**. Type `add_cy`. Expected: under the single `service` scope, eleven cell rows, each with a chip icon and its type beside the name: one `SB_DFF` and ten `SB_LUT4`. Click one. Expected: the cell is selected (its row and the canvas highlight it), the inspector shows it and the canvas centers on it, the same as choosing it in Search. Arrow down onto another cell row and press Enter. Expected: the same for that cell. Type `SB_LUT4`. Expected: the first 100 matching cells, then a **Show more** row counting the rest; activating it lists the next 100. Type `zzz_nothing`. Expected: "No scopes or cells match the filter", pointing at Search for nets. In a hierarchical design (e.g. `design_seed`), filter for an instance name: the instance stays a scope row, and clicking it shows that scope. Clear the filter: no cell rows remain.
  8. **Long cell names keep their tail.** On serv_ice40, filter `add_cy` and narrow the Hierarchy panel until the names no longer fit. Expected: each cell row reads like `…alu.add_cy_r_SB_LUT4_I3_1`, cut at the start, with its type still beside it; the rows stay distinguishable. Hover a row. Expected: a tooltip shows the full name. With a screen reader, the row is read once with the full name and type ("Cell servant.servile.cpu.alu.add_cy_r_SB_LUT4_I3_1, type SB_LUT4"), never the cut text. Widen the panel: more of the name returns, and a name that fits shows whole. The **Show more** row is cut at the end as before. On the canvas, zoom to 0.75 or more on a cell: its label also keeps the end of the name (`…I3_1`), not the start.
- **Edge cases.** An invalid regex does not crash the dialog (falls back / reports no match rather than throwing). An empty query yields no results, not a full dump. With no tab open, Cmd+F is a no-op (no active-tab container to scope to). Enter with an empty result list is inert (the dialog stays open). ArrowUp on the first row / ArrowDown on the last row keeps the highlight where it is rather than wrapping.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `DesignSearchService` substring / glob / regex matching | `[Coverage: UNIT]` (`test/services/search/design_search_service_test.dart`) |
  | `SearchDialog` debounce + locale sweep + active-tab scoping | `[Coverage: WIDGET]` (`test/features/search/widgets/search_dialog_test.dart` — the "is scoped to the tab it opens on" group proves the dialog, pushed on a tab's navigator, searches and applies against that tab's container, not the ambient root scope) |
  | A tab dialog covers only its tab, reads and writes its tab, takes a per-tab write while open without dirtying the tab mid build, stays with its tab across a switch (a second tab opens its own copy, per-tab `ModalGuard` key), completes its future and frees its key when the tab closes, falls back to the window with no tab, and does not let a workspace chord through (step 6a) | `[Coverage: WIDGET]` (`test/features/workspace/services/active_tab_dialog_test.dart`, the real app through `WorkspaceAppHarness`) + `[Coverage: MANUAL]` (the screen reader and a real window) |
  | Non-empty results for a real design (instance / cell / net) | `[Coverage: WIDGET]` (`test/features/search/widgets/search_dialog_test.dart`, "over a loaded fixture netlist" — parses `test/fixtures/netlist/design_seed/generated/design_seed.netlist.json` through `YosysJsonParser` and asserts hits for the instance `u_cpu`, the cells `dma_reg` / `pc_reg`, and the net `clk`; the locale sweep repeats the search in every supported locale) |
  | ArrowUp / ArrowDown highlight + Enter activation | `[Coverage: WIDGET]` (`test/features/search/widgets/search_dialog_test.dart`, "keyboard activation") |
  | Cmd/Ctrl+F bound to `openSearch` | `[Coverage: UNIT]` (`test/core/shortcuts/netcrux_action_test.dart`, "design search binding is Ctrl/Cmd+F") |
  | Result-select → live scope navigation | `[Coverage: MANUAL]` — driven navigation is exercised via the toolbar/palette Search opener; the end-to-end jump is not yet in an integration test. |
  | Hierarchy filter lists matching primitive cells (by name or type) under their scope, never an instance; a page of 100 then a counting Show more row; no cell rows without a filter; serv_ice40 `add_cy` gives eleven cells (one `SB_DFF`, ten `SB_LUT4`) in `service` (step 7) | `[Coverage: UNIT]` (`test/features/hierarchy/widgets/hierarchy_tree_panel_test.dart`, "filtered cell rows" group) |
  | A cell row shows its type and is one named node; click or Enter selects the cell and requests the reveal; Show more lists the next page; the new no-match message (step 7) | `[Coverage: WIDGET]` (`test/features/hierarchy/widgets/hierarchy_tree_panel_test.dart`, "filtered cell rows in the panel" group; `test/features/hierarchy/widgets/hierarchy_leaf_row_test.dart`) + `[Coverage: MANUAL]` (the canvas centering on the chosen cell in a live window) |
  | A cell row cuts its name at the start and keeps the type column; a tooltip carries the full name; the row stays one node named in full; the Show more row keeps the end cut (step 8) | `[Coverage: WIDGET]` (`test/features/hierarchy/widgets/hierarchy_leaf_row_test.dart`, "a long cell name" group; `test/features/hierarchy/widgets/hierarchy_tree_panel_test.dart`, "filtered cell rows in the panel" group) |
  | The fitting tail: the longest suffix behind the ellipsis that fits, never wider than the box, cut on character boundaries, re-fit on resize (step 8) | `[Coverage: UNIT]` + `[Coverage: WIDGET]` (`test/shared/widgets/start_ellipsis_text_test.dart`) |
  | The canvas cell label keeps its tail (step 8) | `[Coverage: MANUAL]`. The painter calls the same `startElidedText`; the test font draws every glyph as a box, so a golden cannot show which end was cut. |

---

## 4.7 One-step tracing — fanin / fanout overlay

- **What it does.** With an element selected, `[` traces fanin and `]` traces fanout; the overlay dims everything off the traced cones and Esc clears it. Each trace is added beside the ones already on show, so two cones can be compared: with two or more on show each is drawn in its own colour, wires they share striped and cells they share outlined, and a legend over the canvas's top-left corner lists them with a remove button each. `TraceService` computes the one-step neighbor set; `TraceOverlayNotifier` holds the per-tab list of traces; the painter renders the dim path and the colours. (This is the open-core one-step tracer; the Pro cone-of-influence multi-hop trace is a separate seam, §7, and its cones and the X-Trace join the same list.)
- **Setup.** A loaded design with a cell or net selected.
- **Steps and expected behavior.**
  1. Select a cell, press `]`. Expected: the fanout neighbors stay lit in the blue cone accent; everything else dims. The legend shows one row, `<cell>: fan-out`.
  2. Press `[`. Expected: the fanin trace is added beside the fanout one. The two now take the trace palette's colours (on the dark theme sky blue, then vermillion), a wire both reach is striped in both, the cell itself has a striped outline, and the legend lists both rows, oldest first.
  2a. **Several traces (netcrux#107).** Click a second cell (the traces stay) and press `[`. Expected: a third row and a third colour (bluish green). Click the remove button on the first row. Expected: that trace goes, the others keep their colours, and the next trace added takes the freed colour. With one trace left the canvas looks exactly as a single trace always has. Export as SVG with two traces on show. Expected: the file draws both colours. With focus on a legend button, press Esc. Expected: every trace clears.
  3. Press Esc. Expected: the overlay clears; the schematic returns to full brightness.
  3a. **Esc also clears a painted crossing (Pro build).** Run CDC analysis, select a crossing so it paints on the schematic, then trace fanin from a cell. Press Esc once, with the canvas focused and again with focus in the CDC panel. Expected: the one press clears the selection, the trace and the crossing paint together, and the panel still lists every crossing. With only a crossing selected (no schematic selection, no trace), **Navigate > Clear Selection / Overlay** is enabled. Rebind Clear Selection / Overlay in Settings > Keyboard Shortcuts: the new key clears all three too. Repeat with a reset-domain crossing.
  4. **Zoom to Selection.** With nothing selected, open the Navigate menu and the toolbar. Expected: **Zoom to Selection** is greyed out, and the command palette does not list it. Select a cell, pan it off screen and press `Z` (or the toolbar button beside Fit All, or Navigate > Zoom to Selection). Expected: the canvas centers on the cell at a readable zoom. Shift-click a second cell far from the first and press `Z`. Expected: both are in view. Select a cell with a wide fanout, press `]`, then `Z`. Expected: every highlighted cell and wire is on screen. Choose a cell in Search (or in the filtered Hierarchy tree), pan away, press `Z`. Expected: the canvas returns to it. Click into the Hierarchy filter and type `z`. Expected: the letter goes into the field and the camera does not move. On Windows / Linux the Navigate menu shows `Z` beside the item; on macOS the menu bar shows no key there (bare keys are not macOS menu accelerators), and the toolbar tooltip and the palette show it. Rebind it in Settings > Keyboard Shortcuts: the new key works.
  5. **Traces on a flat netlist.** On serv_ice40, select `servant.servile.cpu.alu.add_cy_r_SB_LUT4_I3_1` and press `[`, then `]`. Expected: each time exactly the wires into (fanin) or out of (fanout) that cell are lit, with the cells at their other ends, and `Z` frames that neighborhood. Repeat on a Yosys-named cell of a behavioural design (a name such as `$and$alu.v:42$7`): its neighbours light up too.
- **Edge cases.** Tracing with nothing selected is a no-op. The overlay is per-tab (switching tabs does not carry the overlay across). Zoom to Selection on a lone straight wire still frames it (the box is widened to a minimum size). A clock, reset or enable net with more than 32 connections is not routed on the canvas, so a trace through it lights the cells at its ends but draws no wire for it.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `TraceService` fanin / fanout neighbor computation; `TraceOverlay` state; a Yosys cell name with colons is lit by its whole name | `[Coverage: UNIT]` (`test/services/schematic/trace_service_test.dart`) |
  | A cell trace lights exactly the routed edges touching that cell's pins, every lit cell is drawn, and Zoom to Selection stays local, on serv_ice40 and vexriscv (step 5) | `[Coverage: UNIT]` (`test/services/layout/edge_id_agreement_test.dart`) |
  | Per-tab overlay isolation | `[Coverage: UNIT]` (`test/services/workspace/netcrux_tab_overrides_test.dart`, `traceOverlayProvider` group) |
  | Several traces: add keeps the traces on show, the same trace replaces itself, slots are the lowest free, remove / the narrower clears / clear; the palette's order; a click keeps the traces; one layer paints the pixels one overlay paints; two overlapping traces (golden); the legend's rows, remove buttons and Esc; the SVG export and `render` with two `--cone` carry both colours (step 2a) | `[Coverage: UNIT]` (`test/features/viewer/providers/trace_overlay_notifier_test.dart`, `test/domain/models/trace/trace_palette_test.dart`, `test/services/export/svg_exporter_traces_test.dart`, `test/headless/render_command_test.dart`) + `[Coverage: WIDGET]` (`test/features/viewer/widgets/trace_legend_test.dart`, `test/features/viewer/widgets/schematic_gesture_handler_test.dart`, `test/features/viewer/rendering/multi_trace_golden_test.dart`) + `[Coverage: MANUAL]` (step 2a, on a live canvas) |
  | `[` / `]` / Esc key wiring on a live canvas + dim-path render | `[Coverage: MANUAL]` — the service + state are unit-covered; the keyboard-to-paint round-trip is a visual check. |
  | Esc clears the selection, the trace and a focused CDC or reset crossing in one press, from the canvas and through the `clearOverlay` action, and `clearOverlay` is enabled by a focused crossing alone (step 3a) | `[Coverage: UNIT]` (`test/features/cdc/providers/crossing_selection_lifecycle_test.dart`, `test/core/shortcuts/netcrux_action_descriptors_test.dart`, `test/features/workspace/providers/active_tab_action_flags_provider_test.dart`) + `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_gesture_handler_keyboard_reach_test.dart`) + `[Coverage: MANUAL]` (step 3a, the paint going away) |
  | The CDC and reset-domain panes: a signal filter narrows the list, and a reveal request scrolls a far row into view, flashes it and is acknowledged, in every locale | `[Coverage: WIDGET]` (the Pro overlay's pane tests) |
  | Zoom to Selection bounds: one cell, a multi-selection, a pin's host cell, a boundary port, every routed segment of a selected net, everything an overlay highlights, a minimum extent (step 4) | `[Coverage: UNIT]` (`test/features/viewer/selection/selection_bounds_test.dart`) |
  | Zoom to Selection camera: a lone cell at the comfort zoom, a trace fitted in view, no-op with nothing selected or no canvas (step 4) | `[Coverage: UNIT]` (`test/features/viewer/services/zoom_to_selection_controller_test.dart`) |
  | Zoom to Selection on the toolbar, Navigate menu and palette, open core, disabled without a selection; bare `Z` default that a text field does not lose (step 4) | `[Coverage: UNIT]` (`test/core/shortcuts/netcrux_action_descriptors_test.dart`, "zoomToSelection" group; `test/core/shortcuts/shortcut_bindings_test.dart`) + `[Coverage: WIDGET]` (`test/core/shortcuts/shortcut_manager_widget_test.dart`) + `[Coverage: MANUAL]` (step 4 framing on a live canvas) |

---

## 4.7a Cone view: lay out the neighbourhood, not the scope (from 1.2)

- **What it does.** **View > Cone View** (also the command palette, and **Cone View** in the schematic context menu of a cell, pin, wire or port) lays out only the cone of the selection in place of the whole scope: its fan-in, or fan-in and fan-out, to a chosen depth. A bar above the canvas says what the cone is ("Cone view of `u_alu`: 14 of 1599 cells"), and holds the direction (**Fan-in** / **Fan-in and fan-out**), the depth (1, 2, 3, 4, 6 or 8 levels, or **All levels**) and **Show Whole Scope**. One level is the same set the fan-in or fan-out trace lights. The depth-limited cone is open core; **All levels** (also **View > Cone View, All Levels**) is Pro, beside Cone of Influence. Design note: `docs/ARCHITECTURE.md` §6.6.
- **Setup.** A loaded design. For the size steps, a large flat netlist: `test/fixtures/netlist/grid_100k/generated/grid_100k.netlist.json.gz` (100,000 flops in one scope; open it with **File > Open Netlist JSON…** after decompressing it) and the captured `picorv32` core.
- **Steps and expected behavior.**
  1. Select a cell in the middle of picorv32's top scope and choose **View > Cone View**. Expected: the canvas lays out a handful of cells (the cell and two levels of its drivers), framed; the bar reads "Cone view of <cell>: N of 1599 cells"; a screen reader announces the same sentence. The stats strip's layout time is the cone's.
  2. In the bar choose **Fan-in and fan-out**, then **8 levels**. Expected: each choice lays the cone out again, larger. Choose **1 level**. Expected: exactly the cells **Show Fan-in** lights on the whole scope for that cell.
  3. Click a cell inside the cone, press `[`, `Z`, open the Inspector (Alt+Enter). Expected: they work as on the whole scope, with the scope's own names.
  4. Right-click another cell in the cone and choose **Cone View**. Expected: the cone re-roots at that cell, keeping the direction and depth.
  5. Pan away from the cone. Expected: blank canvas past the cone's bounds, the bar still there. Choose **Show Whole Scope** (bar, or **View > Show Whole Scope**). Expected: the whole scope comes back at once from the cache, framed on the cone's root, with the selection kept.
  6. Enter a cone view, then push into a child instance, pop out or pick a scope in the Hierarchy. Expected: the cone view ends; returning to the scope shows it whole.
  7. **Size.** Open `grid_100k`, wait for the whole scope, select a flop, choose **Cone View**. Expected: the cone is on screen in well under a second. Choose **Show Whole Scope**: back at once (cached). Open it again in a new tab and, while the whole scope is still laying out, pick a flop in **Search** and choose **Cone View**. Expected: the whole-scope solve stops and the cone appears; **Show Whole Scope** starts the whole scope again.
  8. **Tier, Open Core build.** Choose **All levels** in the depth pop-up, and **View > Cone View, All Levels**. Expected: both carry the PRO mark and say "Cone View, All Levels requires NetCrux Pro."; the cone stays as it was. The depth-limited cone works with no licence, before and after the beta.
  9. **Keyboard.** Shift+F10 on a focused cell opens the context menu with **Cone View**; Tab reaches the bar's four controls in order (from 2.1, **Stay in this scope** before **Show Whole Scope**); the arrows move between the direction segments; Alt+Down opens the depth list.
  10. **Web.** In the web viewer, **View > Cone View** works; **Cone View, All Levels** is not offered.
  11. **Across module boundaries (from 2.1).** In a design with submodules, select a register in a submodule's scope whose D input is driven from the parent, and choose **View > Cone View** at 4 levels. Expected: the cone follows the signal out through the scope's port into the parent and into any other submodule on the way; each module it enters is drawn as a frame titled `<instance> (<module>)`, with the pins it uses on the frame's edge (inputs on the left, outputs on the right) and their names just inside; a module the signal only passes through is an empty frame its wire crosses. Crossing a port costs no level: depth 1 is the cell that drives the D pin, however many ports lie between. Click a cell inside a frame and choose **Copy Path** or cross-probe it: the path is its own (`top.u_mid.g_and`). Click a pin on a frame's edge: the submodule instance's pin is selected, not the wire that ends on it. Double-click a frame's title: the canvas moves into that instance. Turn on **Stay in this scope** in the bar. Expected: the cone stops at the scope's ports and submodule instances are single cells again, as in 2.0. Choose **Show Whole Scope**, then **View > Cone View** on another cell. Expected: **Stay in this scope** is still on: the tab keeps the last setting. With **All levels** (Pro) the switch works the same way: off, the whole cone is drawn across module boundaries; on, it stays in the scope.
- **Edge cases.** A cone view is not saved in a session or workspace; a restored tab shows the whole scope. **Cone View** on a cell inside a frame starts the new cone in that cell's own scope. A clock or reset net too wide to route in the scope draws the cone's sinks of it up to the high fan-out limit and boxes the rest; with the limit **Off** it stays unrouted in the cone. In a cone drawn across module boundaries the same holds in each module it enters: a submodule's clock with more sinks than the limit draws its first sinks and a box with the rest inside that submodule's frame, its wires dashed, and a click on a row of the box selects the sink with its real hierarchical path, as a click on that pin does. Overlay marks of a module the cone entered are drawn inside its frame. Wires that leave the cone are not drawn; their pins show unconnected. A search result outside the cone is framed once **Show Whole Scope** lays the scope out. A root that a reload removed shows the whole scope.
- **Measured** (Apple M4 Pro, native engine, cold solve each, `flutter test test/benchmarks/cone_layout_bench_test.dart --dart-define=RUN_BENCHMARKS=true`; graph build is shared by both paths):

  | Scope | Cells | Whole scope | Cone, fan-in 1 / 2 / 4 / 8 levels | Fan-in and fan-out, 2 / 8 levels | Cone walk | Graph build |
  |---|---|---|---|---|---|---|
  | `grid_100k` | 100,000 | 5,140 ms | 60 / 65 / 13 / 12 ms (2 to 9 cells) | 10 / 12 ms (5, 17 cells) | 53 to 114 ms | 306 ms |
  | `chain_10k` | 10,000 | 603 ms | 29 / 9 / 7 / 7 ms | 5 / 5 ms | 5 to 10 ms | 84 ms |
  | `picorv32` | 1,599 | 696 ms | 44 / 7 / 28 / 69 ms (5 to 386 cells) | 4 / 60 ms (15, 386 cells) | 3 to 10 ms | 45 ms |

  A cone's ELK input is built from the scope's net-edge enumeration, which the graph build has already made and the scope's module remembers, so the input build walks none of the scope's cells for it; the first cone of a run also pays the engine's and the compiler's warm-up (the 60 and 65 ms on `grid_100k`), before that a cone's time was the input build over the whole module (93 to 125 ms). The bench reads the cone's module from the same scope as its graph, as the app does.

  The repository has no 16,000-cell dense netlist; a generated chain grid lays out far faster per cell than a dense post-synthesis netlist, so the whole-scope figure is a floor, and the cone figure holds for any scope whose cone is small.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | The walk: depth semantics, fan-in, fan-out, wire, pin and boundary roots, the boundary stops the walk, one level equals the one-step trace on every root, the cone sub-graph keeps the scope's ids and every wire between members | `[Coverage: UNIT]` (`test/services/schematic/cone_membership_test.dart`) |
  | ELK input of part of a scope: naming everything is the whole scope byte for byte (whole-scope cache keys unchanged), kept elements built as in the scope, a too-wide net stays unrouted, cone layouts never touch the disk cache or evict the whole scope | `[Coverage: UNIT]` (`test/services/layout/elk_cone_layout_test.dart`) |
  | The layout pipeline lays out the cone (fan-in, both ways), ignores a cone of another scope, shows the whole scope for every level with no resolver, walks with a bound resolver, and lays the whole scope out again on exit | `[Coverage: UNIT]` (`test/features/project/providers/current_laid_out_graph_provider_test.dart`, "in a cone view" group) |
  | Per-tab state: show, adjust, exit; another scope ends it | `[Coverage: UNIT]` (`test/features/viewer/providers/cone_view_notifier_test.dart`, `test/services/workspace/netcrux_tab_overrides_test.dart`) |
  | One funnel: entering from the selection or a root, keeping direction and depth, every level with nothing selected, `cone_view.opened` with its closed vocabulary and no design names, exit framing the root | `[Coverage: UNIT]` (`test/features/viewer/services/cone_view_controller_test.dart`) |
  | View menu and palette: enabled by a selection without a layout, Show Whole Scope only in a cone, every level hidden on the web | `[Coverage: UNIT]` (`test/core/shortcuts/netcrux_action_descriptors_test.dart`, `test/core/shortcuts/netcrux_action_test.dart`) |
  | Tier, both ways: the cone view at Open Core after the beta with no overlay; every level denied at Open Core after the beta, admitted at Pro and Enterprise, "requires NetCrux Pro" with no overlay or no walk bound (step 8) | `[Coverage: WIDGET]` (`test/features/workspace/services/cone_view_dispatch_test.dart`) |
  | Context-menu entry (step 4) | `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_context_menu_controller_test.dart`) |
  | The bar: hidden for a whole scope, summary and announcement, direction and depth re-lay, All levels gated with its PRO suffix, Show Whole Scope, four Tab stops, locale sweep | `[Coverage: WIDGET]` (`test/features/viewer/widgets/cone_view_banner_test.dart`) |
  | Focus walk of the workspace in a cone view: every stop named | `[Coverage: WIDGET]` (`test/accessibility/screen_reader_test.dart`, golden `test/accessibility/goldens/cone_view.txt`) |
  | Across module boundaries (step 11): the walk on a two-level fixture with every cone derived by hand (into a child, out to the parent, a boundary costs no level, a module passed through, seeds on a boundary), the same cone as the one-scope walk wherever nothing is crossed | `[Coverage: UNIT]` (`test/services/schematic/cone_crossing_test.dart`) |
  | The drawing: drawn ids, frames and their pins, origins, the nested ELK input, a wire through a frame and its joined route, the fallback to one scope when a drawn id would collide (a cell, a port, or the wires of two scopes with one canonical path), the ports of the module above a cone that climbed | `[Coverage: UNIT]` (`test/services/schematic/cone_drawing_test.dart`) |
  | The native engine's layout of the two-level cone: cells inside their frames, frames nested, frame pins on the edge, wires ending at frame pins, and the layout golden; a submodule's clock above the high fan-out limit as its first sinks and a summary box inside the frame, driven from the frame's pin | `[Coverage: UNIT]` (`test/services/layout/elk_cone_layout_golden_test.dart`, goldens `test/fixtures/cone/cone_two_level.layout.golden` and `test/fixtures/cone/cone_fanout_clock.layout.golden`) + the browser engine's compound node (`native/elk_wasm` host test) |
  | Summary boxes in a crossing cone through the pipeline: the box's sinks, wires and net in drawn form, the box inside its frame, the first sinks routed, a row placed in its own scope; with the limit off no box; a row of the list selects the sink with its origin; the drawn net's wires dashed and marked by an overlay | `[Coverage: UNIT]` (`test/features/project/providers/cone_crossing_fanout_test.dart`, `test/features/viewer/rendering/schematic_overlay_marks_paint_test.dart`) + `[Coverage: WIDGET]` (`test/features/viewer/widgets/fanout_summary_menu_test.dart`) |
  | Overlay marks in a crossing cone: a cell of the module entered marked by its drawn id inside its frame, its net by the drawn net, the own scope's marks kept, Stay in this scope back to the scope's own marks | `[Coverage: UNIT]` (`test/features/overlay/net_overlay_providers_test.dart`, `test/services/overlay/net_overlay_cone_marks_test.dart`) |
  | The pipeline: a crossing cone laid out as frames, Stay in this scope and a cone that never leaves its scope laid out as before, a cone that cannot be drawn across modules recorded as such, All levels with no resolver bound shows the scope whole; with one bound it crosses through `resolveCrossing`, and Stay in this scope or a cone that never leaves the scope takes `resolve` | `[Coverage: UNIT]` (`test/features/project/providers/cone_crossing_laid_out_graph_test.dart`) |
  | The walk with no depth limit is the depth-limited walk once it stops growing; the pins a crossing cone passes between its scope and another module through; the per-pin wire index | `[Coverage: UNIT]` (`test/services/schematic/cone_crossing_test.dart`, `test/domain/models/trace/crossing_cone_test.dart`) |
  | A Cone of Influence trace on the whole scope carries the graphs to cross unless Stay in this scope is on in the tab, a cone view is on show, or the scope cannot be left (a top module with no submodule instance, which builds nothing to say so); the readout offers Cone View, All Levels only when the trace leaves the scope and a walk for every level is bound; the painter rings the instance pins and outlines the ports the trace leaves through | `[Coverage: UNIT]` (`test/features/viewer/services/cone_of_influence_controller_test.dart`, `test/features/viewer/rendering/trace_leaving_pins_paint_test.dart`, `test/domain/models/trace/crossing_cone_test.dart`) |
  | A click inside a frame carries the element's real scope; cross-probe and Copy Path name its own path; frame pins and titles select the instance | `[Coverage: UNIT]` (`test/features/viewer/selection/cone_frame_selection_test.dart`) |
  | A selection in a crossing cone on the canvas: a wire of another module lights its whole net there and no net of the same number elsewhere; with the cone above its own scope, the root port lights the pin on its frame, never a port of the same name above it | `[Coverage: UNIT]` (`test/features/viewer/rendering/cone_frame_selection_paint_test.dart`) |
  | The keyboard walk onto a cell of another module keeps its origin; Enter on a frame of another module pushes into it in its own scope; Cone View on such an element moves to its scope with the depth and Stay in this scope of the cone on show; an element of another module is not offered for an annotation | `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_gesture_handler_keyboard_reach_test.dart`, `test/features/viewer/services/cone_view_controller_test.dart`, `test/features/annotations/services/annotation_actions_test.dart`) |
  | The Stay in this scope switch: off by default, toggles at every depth including All levels, fixed on when the cone could not be drawn across modules, kept by the tab after the cone view, named in every locale | `[Coverage: WIDGET]` (`test/features/viewer/widgets/cone_view_stay_in_scope_test.dart`, `test/features/viewer/services/cone_view_controller_test.dart`) |
  | Frames on a live canvas and in the SVG export (step 11) | `[Coverage: MANUAL]` |
  | Size on a live canvas, interrupting a whole-scope solve, panning, scope changes (steps 5 to 7) | `[Coverage: MANUAL]` + the measured table above (`test/benchmarks/cone_layout_bench_test.dart`) |

---

## 4.8 Export — PNG / SVG / JSON

- **What it does.** The current scope exports three ways: PNG via `RenderRepaintBoundary.toImage` (`SchematicExportController.exportPng`, reading the per-tab `schematicCanvasKeyProvider`), SVG via programmatic generation (`SvgExporter`), and a JSON dump that re-emits the current scope's portion of the Yosys JSON.
- **Setup.** A loaded, laid-out design.
- **Steps and expected behavior.**
  1. Export PNG. Expected: a raster of the current schematic is written to the chosen path.
  2. Export SVG. Expected: a vector file whose text (labels) is escaped and whose geometry matches the on-screen layout.
  3. Export JSON. Expected: a Yosys-JSON dump of the current scope that re-opens as the same design (round-trips — §3.1).
- **Edge cases.** Export before a design is laid out is guarded (the PNG controller early-returns rather than capturing an empty boundary). SVG text with `<`, `>`, `&` is XML-escaped.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `SchematicExportController` all three flows end-to-end — real file written and its content asserted (PNG raster, JSON scope slice), the pre-picker guards (no canvas key / not a RepaintBoundary / no graph / no design), picker cancellation writing nothing, and an unwritable destination reporting failure. `SchematicExportController` takes an injectable `pickSavePath` so the platform save dialog is the only part left unautomated. | `[Coverage: WIDGET]` (`test/features/viewer/services/schematic_export_controller_test.dart`) |
  | `SvgExporter.toSvg` geometry + `svgEscape` XML-escaping | `[Coverage: UNIT]` (`test/services/export/svg_exporter_test.dart`) |
  | JSON-dump round-trip (parse → emit → re-parse structural equivalence) | `[Coverage: UNIT]` (`test/property/netlist_round_trip_test.dart`) |
  | The platform save dialog itself (default file name, extension filter, parent-window locking) and the visual fidelity of the rasterized PNG / rendered SVG | `[Coverage: MANUAL]` |

---

## 4.9 Session save / load — the `.netcrux` file

- **What it does.** A session captures the viewer state to a versioned `.netcrux` JSON with forward-compatible deserialization. `NetcruxSession` silently ignores unknown fields and rejects unknown *versions* with a snackbar; `SessionController` opens a `.netcrux` by path (adding it as a tab). `.netcrux` paths in the recent list re-open as sessions. (The session payload also carries optional `annotations`, §7.5.)
- **Setup.** A loaded design.
- **Steps and expected behavior.**
  1. In a design with at least two levels, push into a child scope, expand a row below it, select a cell, zoom and pan away from the fit. Save session. Expected: a `.netcrux` file is written.
  2. Close the tab (or quit), then open the session (`--session`, File → Open Project…, or File → Open Session… into another tab showing a different design). Expected: the design elaborates, and only then the saved scope opens, the expanded rows and selection return, and the canvas shows the saved zoom and pan — not fit-to-view, not the root.
  3. Edit the design so the saved scope's instance is renamed, re-open. Expected: the tab opens at the root, fitted to the view.
  4. Hand-edit the file's `version` to a future integer, re-open. Expected: a snackbar rejects it (forward-incompatible), rather than mis-parsing.
  5. **A wire saved by an earlier build.** Hand-edit a session's `selection` to `{"kind": "wire", "edgeId": "e_576_1883", "netId": 576}` (no `edgeIdScheme`) and open it on serv_ice40. Expected: the wire selection lands on net 576 and the inspector shows that net. A session saved now writes `"edgeIdScheme": "per-net"` beside the wire's `edgeId`, and reopening it restores the same wire.
- **Edge cases.** An unknown *field* (from a newer build) is silently ignored — forward compatibility. A malformed body is reported, not silently blank. A session whose sources fail to elaborate shows the tab's error; selection and camera are applied, scope and expansion are not. The saved camera is consumed by the first layout: if the user navigates away before the saved scope lays out, the camera is dropped rather than applied to a later visit.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `NetcruxSession` toJson/fromJson round-trip; unknown-field ignore; unknown-version reject; version-1 `bookmarks` read as annotations; empty annotations default | `[Coverage: UNIT]` (`test/domain/models/session/netcrux_session_test.dart`) |
  | A wire record round-trips with its per-net edge id; one without `edgeIdScheme` selects its net's first edge; one with no resolved net is kept as written (step 5) | `[Coverage: UNIT]` (`test/services/session/session_controller_test.dart`, "selection decoding tolerance" group) |
  | `SessionController.openByPath` (error paths); `apply` waits for elaboration before scope, expansion, selection and the pending camera; restoring into a tab showing a different design; an unresolvable scope leaves the fit | `[Coverage: UNIT]` (`test/services/session/session_controller_test.dart`) |
  | The canvas reinstates a pending camera for its scope instead of fitting, and drops one for another scope | `[Coverage: WIDGET]` (`test/features/viewer/widgets/schematic_fit_to_view_test.dart`) + `[Coverage: UNIT]` (`test/features/viewer/providers/viewport_transform_notifier_test.dart`) |
  | Full save → re-import via the File menu on a live app | `[Coverage: INTEGRATION_TEST]` — see §4.1.3 (`integration_test/session/session_export_round_trip_test.dart`). |

---

## 4.10 Settings screen — master-detail shell + persisted categories

- **What it does.** Settings adopts the suite-shared `crux_settings_ui` dual-pane master-detail shell (`CruxSettingsMasterDetail`: category rail + detail pane, responsive collapse to list→detail on narrow widths). Categories: **General** (`AutoReloadMode`, **Restore tabs on launch** — §4.1.17, automatic update check), **Appearance** (language + `crux_theme` presets/overrides/packs; brightness follows the active preset), **Engines** (Yosys path mode + custom-path `yosys -V` probe), **Editors** (the editor command for inbound open-source requests), **CXP Cross-Probe** (CXP enable / port / status). `AutoReloadMode` persists via `crux_settings`, and the active preset via `AppSettings.core.activeThemeName`, whose brightness drives `MaterialApp.themeMode` live.
- **Setup.** Any build; open Settings (Cmd/Ctrl+,).
- **Steps and expected behavior.**
  1. Open Settings on a wide window. Expected: the dual-pane rail + detail shell renders.
  2. Narrow the window. Expected: it collapses to a single column (list → detail), no divider.
  3. Pick a preset of the other brightness. Expected: chrome re-tints live and the choice persists across restart.
  4. Set a custom Yosys path in Engines. Expected: the debounced `yosys -V` field reports the detected version or an "invalid path" helper.
- **Edge cases.** A toggle that would empty a required set falls back to a safe default rather than an empty selection. Persisted settings round-trip through `NetcruxSettingsCodec` under `netcrux.*` keys — except the fields composed from `CoreSettings`, which keep the suite-shared `settings.*` namespace so one `defaults write` key means the same thing in every Crux product (`settings.restoreTabsOnLaunch` is the one a user is most likely to reach for).
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Settings screen uses the dual-pane shell wide / collapses narrow + locale sweep | `[Coverage: WIDGET]` (`test/features/settings/screens/settings_screen_test.dart`) |
  | `AppSettingsNotifier` persistence (theme mode, auto-reload, recent files, panel layout) | `[Coverage: UNIT]` (`test/features/settings/providers/app_settings_provider_test.dart`) |
  | `NetcruxSettingsCodec` round-trip under `netcrux.*` keys | `[Coverage: UNIT]` (`test/services/settings/netcrux_settings_codec_test.dart`) |
  | Settings → General “Restore tabs on launch” row — default, persisted value, write-through, 44 dp target, locale sweep | `[Coverage: WIDGET]` (`test/features/settings/screens/settings_restore_tabs_tile_test.dart`) |
  | Yosys custom-path resolution + `--yosys-path` CLI override | `[Coverage: UNIT]` (`test/services/yosys/yosys_executable_provider_test.dart`, `test/core/cli/cli_arg_parser_yosys_path_test.dart`) |
  | Live debounced `yosys -V` validation field | `[Coverage: MANUAL]` — needs a real Yosys binary and the debounce timer. |

---

## 4.11 Auto-reload — re-elaborate on source change

- **What it does.** `SourceFileWatcher` (over the cross-suite `crux_file_watcher`) watches a tab's source files; on change it honors `AutoReloadMode` (auto = re-elaborate silently; prompt = surface a Reload snackbar action; off = ignore). Under multi-tab, the watcher fires per-tab: only the tab(s) referencing the changed source(s) re-elaborate.
- **Setup.** Open a design in tab A and an unrelated design in tab B; set AutoReloadMode = auto in Settings → General.
- **Steps and expected behavior.**
  1. Edit and save tab A's source file. Expected: tab A re-elaborates; tab B is untouched (its diagnostics drawer does not change).
  2. Switch AutoReloadMode to prompt, edit the file again. Expected: a Reload snackbar action appears instead of an automatic re-elaboration.
  3. Switch to off. Expected: edits are ignored until a manual re-open.
  4. Set AutoReloadMode back to prompt. Open a design through the file dialog (**File > Open Source Files…** on macOS, which touches the file's attributes as it reads it). Expected: no Reload prompt appears. Then edit and save that file. Expected: the Reload prompt appears. Dismiss it and run `touch` on the file from a terminal. Expected: the Reload prompt appears again (a touch changes only the modification time, and still counts).
  5. Keep AutoReloadMode at prompt, with two designs open side by side (**View > Split Pane Right**, ⌘\ on macOS). Run `touch` on one design's source from a terminal. Expected: the Reload prompt appears. Click **Reload**, then `touch` the file again. Expected: the prompt appears again. Leave that prompt alone and `touch` the file a third time. Expected: a new prompt replaces it. Repeat a few times; every touch raises a prompt, within about two seconds (crux-shared#25: the platform watch can go deaf, and each source file is also polled every second).
- **Edge cases.** An attribute-only change (permissions, extended attributes, an access-time update such as the macOS open dialog makes) is not a modification and raises no prompt; only a change to the file's contents or modification time does. Editing only an `include`d header does not necessarily re-fire (the same accepted blind spot as the elaboration-cache fingerprint, §4.3). The watcher state is per-tab and does not bleed across tabs.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `sourceReloadEventsProvider` + `sourceFileWatcherProvider` are independent per-tab | `[Coverage: UNIT]` (`test/services/reload/source_file_watcher_per_tab_test.dart`) |
  | An attribute-only change is not reported as a modification | `[Coverage: UNIT]` (`crux-shared/packages/crux_file_watcher/test/file_watcher_service_test.dart`) |
  | Opening through the file dialog raises no prompt; a later edit or `touch` does | `[Coverage: UNIT]` in crux-shared (`crux-shared/packages/crux_file_watcher/test/file_watcher_service_test.dart`) + `[Coverage: MANUAL]` for the live macOS dialog. |
  | Every touch raises the prompt, with Reload tapped or the prompt left alone, in one tab, two tabs, a split, and a split restored at launch, while the platform watch goes deaf after its first burst | `[Coverage: WIDGET]` (`test/features/workspace/widgets/source_reload_prompt_test.dart`) + `[Coverage: UNIT]` for the poll itself (`crux-shared/packages/crux_file_watcher/test/file_watcher_service_test.dart`, *polling backstop*) |
  | Live file-watch → re-elaborate with AutoReloadMode auto / prompt / off | `[Coverage: MANUAL]` — the per-tab isolation is unit-covered; the OS file-watch → re-elaboration round-trip is a live check. |

---

## 4.12 Pin ties: constant and undriven stubs, declared ports, the inspector's Tied to

- **What it does.** Two things about a cell's pins. (1) **Declared ports:** `withDeclaredCellPorts` adds every port a cell's module (a user module, a `$paramod`, or a cell-library black box such as `SB_PLL40_CORE`) or a parameter-independent Yosys cell (`$mul`, `$add`, `$mux`, the `$_AND_` gates and so on) declares but the netlist omitted, as a port with no bits; the graph builder and the layout both use the patched module, so the pin is drawn, on its fixed face (§3.3). (2) **Pin ties:** `SchematicGraphBuilder` gives every pin a `PinTie`: on nets, a constant, undriven (an input with a bit on a net nothing in the scope drives: no cell output or inout, no module input or inout), or unconnected (no bits). The canvas draws a constant as a short stub labelled `0`, `1`, `x`, `z` (or the bits most significant first when they differ) and an undriven input as a stub in the theme's `colorScheme.error` ending in an open ring; an unconnected pin is a bare pin. The inspector names the tie of every pin: the Ports rows of a cell read `<direction>, <tie>`, and a selected pin has a **Tied to** row.
- **Setup.** Two designs. (a) The iCE40 SERV netlist, unpacked for **Open Netlist JSON…**:

  ```bash
  gunzip -c test/fixtures/netlist/serv_ice40/captured/serv_ice40.netlist.json.gz > /tmp/serv_ice40.netlist.json
  ```

  (b) A small Verilog file, `tied.v`, opened with **Open Source Files…** (top `tied`):

  ```verilog
  module sub(input a, input b, output y);
    assign y = a ^ b;
  endmodule

  module tied(input [3:0] a, input c, output [7:0] p, output [3:0] s, output y);
    wire [3:0] dangling;          // read, never driven
    assign p = a * dangling;      // $mul with an undriven B
    assign s = a + 4'd1;          // $add with B tied to 0001
    sub u_sub(.a(c), .y(y));      // b left unconnected
  endmodule
  ```
- **Steps and expected behavior.**
  1. Open (a). Find `servant.servile.cpu.alu.add_cy_r_SB_LUT4_I3_1` (**Search Design**). Expected: I0 and I1 each have a short stub labelled `0` at zoom 0.75 or more; I2 and I3 have wires. Click I3: the inspector's **Tied to** row reads `servant.servile.cpu.alu.add_cy_r`. Select the cell: its Ports rows read `input, Constant 0` for I0 and I1.
  2. Select a block RAM such as `servant.ram.mem.0.0` (`SB_RAM40_4K`). Expected: MASK has a stub labelled `x` and reads `input, x (unknown value)`; WDATA reads its two data nets and `x`. No pin anywhere in this design has a warning stub: `x` ties are not faults.
  3. Select the PLL (`SB_PLL40_CORE`). Expected: twelve pins, including PLLOUTGLOBAL, EXTFEEDBACK, DYNAMICDELAY, LATCHINPUTVALUE, SDO, SDI and SCLK, which the netlist leaves out of the cell's connections; each reads `Unconnected`.
  4. Open (b). Expected: the `$mul` cell's B pin has a stub in the error colour with an open ring, and **Tied to** reads `Undriven (no driver in this scope)`. The `$add` cell's B pin has a stub labelled `0001`. The `u_sub` cell shows three pins, with `b` bare and reading `Unconnected`.
  5. Zoom out through the bands. Expected: stubs stay visible down to zoom 0.25 and the constant labels disappear below 0.75, like the other labels; in the overview band no stubs are drawn.
  6. Switch through all six colour presets (Settings > Appearance), including High Contrast Dark, and the light / dark modes. Expected: the undriven stub stays clearly distinct from wires, pin dots and the selection accent in every one.
  7. Switch the language to each shipped locale and reselect the pins above. Expected: the **Tied to** row and the Ports rows are translated; no clipped or missing text.
- **Edge cases.** A pin with some bits on nets and some constant reads as its nets plus the constant values and draws no stub. An output is never undriven, and neither is an inout (its other driver may be outside the scope). A cell type nothing declares is drawn with the pins the netlist lists, unchanged. A design with no omitted ports lays out from the same ELK input as before, so its cached layouts stay valid.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | The parity references lay out the patched module, so serv_ice40's PLL pins are placed by both engines alike | `[Coverage: UNIT]` (`test/services/layout/native_elk_parity_test.dart`) |
  | Declared ports from netlist modules and Yosys cells, declaration order, identity when nothing is missing | `[Coverage: UNIT]` (`test/services/schematic/declared_cell_ports_test.dart`) |
  | Pin ties on a hand-built netlist with a dangling multiplier input and on serv_ice40 (the carry LUT, 17 RAMs with `x` masks and nothing undriven, the PLL's omitted ports) | `[Coverage: UNIT]` (`test/services/schematic/schematic_graph_builder_test.dart`, "pin ties" group) |
  | `PinTie` and `SchematicPort.tie` equality | `[Coverage: UNIT]` (`test/domain/models/schematic/pin_tie_test.dart`) |
  | Inspector tie wording and the five-locale port view | `[Coverage: UNIT]` (`test/features/inspector/services/pin_tie_text_test.dart`) + `[Coverage: WIDGET]` (`test/features/inspector/widgets/inspector_panel_test.dart`, "pin ties" group) |
  | Stub geometry: constant labels, undriven ring, bare unconnected pin | `[Coverage: UNIT]` golden (`test/features/viewer/rendering/schematic_painter_golden_test.dart`, `goldens/tied_pins_lut.png`) |
  | Readability across the six presets and real designs (steps 5, 6) | `[Coverage: MANUAL]` |

## 4.13 Standard cells drawn as gate symbols (from 1.2)

- **What it does.** A cell whose type comes from one of the project's Liberty libraries (and that no source module defines) is drawn as the gate its Liberty description says it is. `LibertyParser` keeps each pin's `function` and `clock`, each `pg_pin`'s `pg_type`, the `ff` or `latch` group and the `area`; `libertyCellSymbolFor` (`lib/services/liberty/liberty_cell_index.dart`) classifies the cell by its output function's truth table (`classifyLibertyFunction`, from the shared `crux_liberty` package): one output and all signal inputs read gives buffer, inverter, AND, NAND, OR, NOR, XOR, XNOR or a two-input mux; one `ff` or `latch` group with outputs reading only its state gives a flip-flop or latch. Anything else keeps the box. Power pins go on the top face and ground pins on the bottom (ELK `NORTH` / `SOUTH`, `buildElkInput(liberty:)`), and a flip-flop's clock pins (`clock : true`, or named by `clocked_on`) get a wedge at their laid-out place (`clockWedgeShapes`), on the canvas and in the SVG export. A Pro custom symbol still wins. Without libraries the graph and the ELK input are exactly as before. Supply pins are drawn per scope (`schematicScopeModule(liberty:)`, `withoutUnconnectedSupplyPins`): where no instance connects any power or ground pin (a netlist before place and route), the unconnected ones are left off every library cell; where any instance connects one, every power and ground pin is drawn, connected or not. Signal pins are always drawn, desktop and web get the same input, the SVG export follows the canvas, and the Inspector's Power and ground pins section lists every `pg_pin` either way.
- **Setup.** The sky130 HD library (`sky130_fd_sc_hd__tt_025C_1v80.lib` from a LibreLane PDK) and a structural netlist instantiating its cells with power pins, for example a `nand2_1` into an `inv_1`, an `xor2_1`, a `mux2_1`, a `dfxtp_1`, a `nor2_1` and an `a21oi_1`. Add the library with `File → Cell Libraries (Liberty)…`. `dart run tool/render_schematic.dart --liberty <lib> --out demo.png demo.v` renders the same picture headlessly.
- **Steps and expected behavior.**
  1. Open the netlist. Expected: the NAND, inverter, XOR, mux, flip-flop and NOR are drawn as their gates, NAND, inverter and NOR with an output bubble; the AOI is a box. The flip-flop's wedge sits beside CLK, not at a fixed height.
  2. Look at any cell's VPWR, VPB (top edge) and VGND, VNB (bottom edge). Expected: the left edge holds only inputs and the right only the output, the output meets the gate's tip or bubble, and the gate is no taller than its signal pins need.
  3. Export SVG. Expected: the same symbols and wedge as the canvas.
  4. In Pro, give the NAND type a custom symbol. Expected: the custom symbol, laid out in its shape, with no library wedge or face placement.
  5. Open the same netlist in the web viewer (its Yosys JSON, §5.1). Expected: the same faces; the browser runs the same engine as WebAssembly.
  6. Delete the `VNB` connection of the AOI and reopen. Expected: its `VNB` is still drawn on the bottom edge, unconnected, beside the other cells' connected supply pins.
  7. Open a netlist straight out of synthesis (no supply connections, such as `test/fixtures/gate_level/sky130_fd_sc_hd/adder4.v` with the same library). Expected: no cell shows `VPWR`, `VGND`, `VPB` or `VNB`, and selecting a cell still lists all four under **Power and ground pins** in the Inspector.
- **Edge cases.** A source module named like a library cell is drawn as that module. A `pg_pin` without `pg_type` is placed by name, compared without regard to case (`VDD`, `VCC` and names starting with them, `VPWR`, `VPB` top; `VSS`, `GND` and names starting with them, `VGND`, `VNB` bottom) or left where its direction puts it. A cell with a `three_state` output keeps the box, even when its function reads every input. A latch has no wedge, and a `clock : true` pin on a gate draws none. A tie cell, a cell with a bus or a bidirectional signal pin, and a cell with two storage groups keep the box. A library cache written by an older release is read again once (the cache format is 4). `test/fixtures/liberty/edge_cases.lib` holds one cell per case.
- **Fixture corpus.** `test/fixtures/liberty/pdk/` holds the typical corner of sky130_fd_sc_hd, gf180mcu_fd_sc_mcu7t5v0, IHP sg13g2_stdcell and ASAP7 (timing tables trimmed), each with `PROVENANCE.md`, its upstream licence and an `.expected_symbols.json` written by `liberty_oracle.py`, an independent Liberty reader and expression evaluator; `REVIEW.md` there records each cell whose name and function disagree. `test/fixtures/gate_level/sky130_fd_sc_hd/` holds `cdc_capture` and `adder4` synthesized to sky130 HD by Yosys, as Verilog and JSON; `test/fixtures/gate_level/sky130_fd_sc_hd_powered/powered.v` is a hand-written three-cell netlist with its supplies wired and one `VNB` left unconnected.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Expression grammar, precedence and the gate classifier, from hand-written truth tables | `[Coverage: UNIT]` (`crux-shared/packages/crux_liberty/test/liberty_function_test.dart`) |
  | Data-sheet parsing, the cache round trip, the symbol of each sky130-style cell, supply faces, clock pins, shadowing by a source module, tri-state outputs | `[Coverage: UNIT]` (`test/services/liberty/liberty_cell_index_test.dart`) |
  | Every cell of four PDK libraries against the independent oracle (sky130 HD: 184 of 428 cells drawn as gates), and every edge case against its hand-written expectation | `[Coverage: UNIT]` (`test/services/liberty/liberty_symbol_corpus_test.dart`) |
  | Two designs synthesized to sky130 HD, read natively and from Yosys's JSON: the oracle's symbol for every instance, the same signal-pin faces in the ELK input and in the layout, no supply pin drawn or laid out by either route; the powered netlist with every supply pin drawn on its face in the graph, the ELK input and the layout, the unconnected `VNB` included | `[Coverage: INTEGRATION_TEST]` (`test/integration/liberty_gate_level_corpus_test.dart`; the layout cases need `libelk_ffi`) + the same netlists against the Yosys route in `test/integration/native_vs_yosys_test.dart` |
  | Graph kinds and ports, ELK faces and node height, identity without libraries, the engine's placement, the SVG wedge at the clock pin | `[Coverage: UNIT]` (`test/services/liberty/liberty_drawing_test.dart`; the engine cases need `libelk_ffi`) |
  | Canvas wedge at the clock pin, the fixed wedge for Yosys flip-flops, none under a custom symbol | `[Coverage: WIDGET]` (`test/features/viewer/rendering/schematic_clock_wedge_test.dart`) |
  | New symbol shapes drawn from the shared pieces, canvas and SVG alike | `[Coverage: UNIT]` (`test/features/viewer/symbols/symbol_painters_test.dart`, `test/services/export/svg_exporter_test.dart`), with a PNG golden for every symbol, recorded on the Linux CI renderer by the Rebaseline goldens workflow |
  | `adder4` synthesized to sky130 HD (no supply pins) and the powered netlist (every supply pin), read natively, laid out by the native engine and painted, against goldens | `[Coverage: WIDGET]` (`test/features/viewer/rendering/liberty_gate_level_golden_test.dart`; needs `libelk_ffi`) |
  | The layout pass draws library cells once, with their drawing | `[Coverage: UNIT]` (`test/features/project/providers/liberty_cell_providers_test.dart`) |
  | A real library and real post-route netlist (steps 1 to 5) | `[Coverage: MANUAL]` |

## 4.14 A standard cell's data sheet, and area by module (from 1.2)

- **What it does.** Selecting a library cell adds **Cell library** (each output's function, storage with clear and preset, area, the library file in use, and every library that defines the cell, by its `library` name and file), **Library pins** (direction, `clock` marked) and **Power and ground pins** (`pg_type`) to the Inspector. `ModuleAreaRollup` (`lib/services/liberty/module_area_rollup.dart`) sums the Liberty `area` of leaf cells per module, on first request and memoised, multiplying a submodule's area by its instance count; `partial` when a leaf has no area (a Yosys primitive, a black box, a library cell without `area`, a self-instantiating module). The hierarchy rows show `area N` or `area N, partial`, and an instance of a design module shows **Area** in the Inspector. All three providers (`libertyCellIndexProvider`, `libertyCellSymbolsProvider`, `moduleAreaRollupProvider`) are per tab.
- **Setup.** As §4.13, with the library listed twice for two corners (`tt` and `ss`), and a design with at least one level of hierarchy.
- **Steps and expected behavior.**
  1. Select a NAND. Expected: `Y = !(A&B)`, its area, the library file, both corners under **Defined in**, the pins, and VPWR `primary_power`, VGND `primary_ground`, VPB `nwell`, VNB `pwell`.
  2. Select a `dfrtp`. Expected: `Flip-flop, next state D, clocked on CLK`, **Clear** `!RESET_B`, CLK reads `input, clock`.
  3. Look at the hierarchy tree. Expected: every scope row shows its area; a scope holding a Yosys primitive says `partial`. Select an instance of a module: its **Area** matches its row.
  4. Repeat steps 1 to 3 in each shipped locale. Expected: the labels are translated; the expressions, `pg_type` values and numbers are not, and numbers use the locale's grouping.
- **Edge cases.** A design without libraries shows no area anywhere. A library that cannot be read leaves the index empty and is reported by elaboration as before.
- **Cost.** On the 1 M-cell netlist `tool/gen_gate_netlist.py` writes with `--gates 1000000`, the roll-up of the top module (which sums every module) takes 13 ms in the AOT-compiled `tool/bench_netlist_parse.dart`, run as `bench --native --liberty cells.lib design.v`; indexing a library and working out how each of its cells is drawn takes about 10 ms for the 428 cells of sky130 HD. Both run once per design load.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Sums, instance multiplication, partial, bookkeeping cells, shadowing, self-instantiation, memoisation | `[Coverage: UNIT]` (`test/services/liberty/module_area_rollup_test.dart`) |
  | The data sheet of one cell of each kind and the module area of two designs synthesized to sky130 HD, against the oracle's areas | `[Coverage: INTEGRATION_TEST]` (`test/integration/liberty_gate_level_corpus_test.dart`) |
  | Inspector sections and module area in five locales | `[Coverage: WIDGET]` (`test/features/inspector/widgets/inspector_library_section_test.dart`) |
  | Hierarchy rows show and announce the area, none without libraries | `[Coverage: WIDGET]` (`test/features/hierarchy/widgets/hierarchy_area_test.dart`) |
  | The providers read the project's libraries after the design loads | `[Coverage: UNIT]` (`test/features/project/providers/liberty_cell_providers_test.dart`) |
  | Per-tab scoping | `[Coverage: STATIC]` (`test/static/per_tab_provider_scope_leak_test.dart`) + `[Coverage: UNIT]` (`test/services/workspace/netcrux_tab_overrides_test.dart`) |

---

## 4.15 Overlay files: another tool's findings on the schematic (from 2.1)

**What it does.** File > Load Overlay… reads an overlay file (JSON: `"version": 1`, items naming a cell, pin or net by hierarchical path and declared-index bit, with colour, width, fill, label, severity and message; or another viewer's style file with no version) into the active tab. Marks draw over the design; the Inspector lists an element's findings; each item that resolves nowhere is a Tab Diagnostics warning at the file and line; Export as SVG writes the marks; the tab and a saved session keep the files by path. Free in every edition, desktop only. Format: `docs-site/docs/reference/overlay-format.md` (held on `release-docs/2.1`).

**Setup.** `spec/fixtures/counter.json` open; an overlay file marking `top.q_reg` (colour, fill, label, `severity: error`, message), `top.n` (colour, width 3) and `top.nope`.

**Steps.**

1. File > Load Overlay…, pick the file. Expected: toast "Overlay loaded: 2 of 3 items placed. Diagnostics lists the rest."; `q_reg` outlined just outside its body, tinted, tagged and badged red; `n` drawn in its colour, thicker; the Diagnostics view lists item 3 with its file and line.
2. Select `q_reg`. Expected: the Inspector's Overlay section lists the severity and message, the label and the file's `source`.
3. Trace fan-in from `y`. Expected: marks on dimmed elements draw faint; a selected wire keeps its selection colour.
4. Load a file with `"width": -1` on line 4. Expected: an error toast naming line 4; the loaded overlays unchanged.
5. Export as SVG. Expected: one `<g class="overlay">` with the file's colours.
6. Quit and relaunch, and separately save and reopen a session. Expected: the overlay is back; a file deleted in between is a Diagnostics warning.
7. Edit the design's source (auto-reload). Expected: the overlay stays and is placed in the new netlist.
8. File > Clear Overlay Files. Expected: marks and the Diagnostics lines go.
9. `netcrux render counter.json --svg out.svg --overlay lint.json --json`. Expected: completed, one `overlay.unresolved` warning, the marks in `out.svg`; a malformed file is `input_error` `overlay.malformed` naming the line.
10. A CXP `request_open_artifact{kind: "overlay", path}` with an absolute file path. Expected: honoured and loaded into the active tab; a relative path is refused and nothing read.

**Automation status.** `[Coverage: UNIT_TEST]` for every step but the look of steps 1 to 3 (`[Coverage: MANUAL]`): `test/domain/models/overlay/net_overlay_parse_test.dart`, `test/services/overlay/net_overlay_resolver_test.dart` (targets by hand from `spec/fixtures/counter.json` and a `[5:2]`/`[0:3]` netlist), `test/features/overlay/net_overlay_providers_test.dart` (load, malformed, Diagnostics lines, reload, scope, restore), `test/features/overlay/net_overlay_persistence_test.dart`, `test/features/viewer/rendering/schematic_overlay_marks_paint_test.dart`, `test/services/export/svg_exporter_overlay_test.dart`, `test/headless/render_command_test.dart` (group "overlays"), `test/services/remote/cxp/cxp_overlay_artifact_test.dart`.

## 5. Project Files, VHDL, Web Read-Only

This section covers the project/session file formats, filelist import, VHDL (and mixed-language) elaboration through a standalone `ghdl --synth` lowering step, the bounded-memory streaming JSON parser, the web read-only viewer, and Yosys diagnostic surfacing. All items are populated below: the web read-only viewer in §5.1, then `.netcrux-project` (§5.2), `.f` filelist import (§5.3), VHDL via `ghdl --synth` (§5.4), mixed-language designs (§5.5), the JSON streaming parser (§5.6), and Yosys diagnostic surfacing (§5.7).

### 5.1 Web schematic viewer — loading a netlist, client-side layout (elkrs as WebAssembly)

**What it does (plain language).** NetCrux ships a read-only browser build (`app.netcrux.app`). It cannot run Yosys — browsers can't spawn subprocesses — so it does not elaborate HDL. Instead it takes a **Yosys netlist JSON** (the elaborated netlist someone already produced with `yosys -p 'read_verilog …; proc; write_json out.json'`) and renders it as a navigable schematic. A netlist arrives two ways: the start screen's **Open Netlist JSON…** button (also on the toolbar and in the palette), which picks a file the page reads through a `blob:` URL, and the `?json=<url>` deep link, which `WorkspaceScreen` opens in a tab before applying the `#scope=` / `#sig=` hints through `WebDeepLink`. Both go through `PrebuiltNetlistLoader`, which on web fetches the location and parses in place (no isolate). Actions that need a local file system, a subprocess or a socket — Open Project / Source Files / Session / Workspace, Save Session, Save Workspace As, Import Filelist, the three exports, the Cross-Probe panel, Check for Updates, Quit — and every Pro action are hidden from the toolbar, palette and keyboard (`NetcruxActionContext.isBrowser`). The layout is computed **client-side in the browser** by the engine the desktop build runs: the vendored elkrs port compiled to WebAssembly (`native/elk_wasm`, built by `dart run tool/build_web_wasm.dart` into `web/wasm/`), solving inside a dedicated module Web Worker (`web/wasm/elk_wasm_worker.js`) so the page stays responsive. `elk_web_solver_web.dart` posts the ELK input to the worker and awaits the laid-out JSON; cancelling a solve (selecting another scope while one is in flight, `ElkLayoutService.cancelInFlightLayout`) terminates the worker, and the next solve starts a fresh one. It is the only browser engine (from 2.0 there is no elkjs fallback, netcrux#86): if the worker script, its glue or the module cannot load, the solve fails with **Layout failed** and a body naming that file (`wasm/elk_wasm_bg.wasm`, say), the console logs `netcrux: layout engine: <file> did not load (…)`, and the next solve tries again.

**Setup.** Build: `dart run tool/build_web_wasm.dart` (needs `rustup target add wasm32-unknown-unknown` and wasm-pack 0.13.1), then `flutter build web` from `netcrux/` (open-core; the Pro overlay has no web build). Without the first step the bundle has no engine and every layout fails with an error naming the missing file. Serve `build/web/` from any static host, with a Yosys netlist JSON served from the same origin or a CORS-enabled one (e.g. `test/fixtures/netlist/design_seed/generated/design_seed.netlist.json`, and a denser one like a picorv32 netlist).

**Step-by-step expected behavior.**
1. Open the viewer with no query. Expected: the start screen shows one button, **Open Netlist JSON…**, and a line saying HDL needs the desktop app; the toolbar has no Open Project, Open Source Files, Save Session or Cross-Probe buttons.
2. Open `…/?json=<url-of-design_seed.netlist.json>`. Expected: a tab named `design_seed.netlist.json` opens, the hierarchy tree populates, the top module auto-selects, and the status bar shows the file name, top module and cell count with no "Yosys not found" segment.
3. The schematic canvas shows the "Laying out the schematic… (N cells)" progress indicator, then paints the laid-out schematic — boxes for cells/ports, routed datapath edges.
4. Open `…/?json=<url>#scope=top.u_cpu&sig=alu_y`. Expected: the `u_cpu` scope opens, `u_alu` (the cell driving `alu_y`) is selected, and the canvas centres on it.
5. Open `…/?json=<a URL on a server without CORS headers>`. Expected: the tab's error view, plus a snackbar saying the server must allow cross-origin requests.
6. Click **Open Netlist JSON…** and pick a netlist file. Expected: a tab named after the file renders it; the status bar shows the file's name, not a blob id.
7. Navigate into a child scope in the hierarchy tree. It lays out and paints too (each solve is one message to the warm worker; the in-memory cache makes A, B, A instant).
8. Load a dense scope (VexRiscv, ~1 460 cells, from `test/fixtures/netlist/vexriscv/captured/vexriscv.netlist.json.gz`, scope `VexRiscv`). Expected: the progress indicator animates and the page scrolls and responds while the solve runs (about 3 to 4 s on a current laptop), then a correct, readable schematic. The DevTools console shows no `did not load` line, the Network panel requests no `elk.bundled.js`, and it shows `wasm/elk_wasm_worker.js`, `wasm/elk_wasm.js` and `wasm/elk_wasm_bg.wasm` (`application/wasm`).
9. Start the VexRiscv solve again on a fresh load and, before it finishes, select a small scope in the hierarchy tree. Expected: the small scope paints at once; the abandoned solve stops (the worker is terminated; in DevTools, Sources > Threads, the worker disappears and a new one starts for the next solve).
10. Missing engine: serve the bundle with `wasm/elk_wasm_bg.wasm` deleted and open design_seed. Expected (from 2.0): the canvas reads **Layout failed** with "The layout engine did not load: wasm/elk_wasm_bg.wasm is missing or damaged…", the hierarchy stays populated, and the console shows `netcrux: layout engine: wasm/elk_wasm_bg.wasm did not load (…)`. Before 2.0 the viewer fell back to elkjs silently.

**Diagnostics-assisted verification.** With a malformed netlist, the tab's error view shows the parse error. With a malformed/empty layout input, the canvas surfaces a `LayoutException` (`the layout engine rejected the input: <reason>`; the web solver throws the same exception type as desktop). A module that traps mid-solve fails that solve with the same exception and the next solve gets a fresh worker. An engine file that does not load surfaces as `the layout engine file <file> did not load: <reason>` under **Details**.

**Edge cases.**
- **Module Web Worker / CSP.** The engine runs in a same-origin module worker and compiles WebAssembly. The static viewer ships no restrictive CSP. A self-hoster's strict CSP must allow `worker-src 'self'` and `script-src 'wasm-unsafe-eval'`; without them the worker or the module fails to load and every layout fails with an error naming the file.
- **Stack depth.** Wasm runs on the browser engine's own stack, far tighter than a desktop thread's. Every graph walk in the vendored elkrs that once recursed per node runs on an explicit stack (`native/vendor/elkrs/VENDORED.md`, changes 2 and 4); the whole corpus lays out on a 100 KB V8 stack, a tenth of the default.
- **Large netlist memory.** The netlist JSON is copied into the browser heap; very large designs (hundreds of MB) may exhaust the tab. Same soft ceiling posture as the desktop streaming parser.
- **No disk cache on web.** `LayoutDiskCache` is null on web (no cross-session persistence); the in-memory cache still elides re-solves within a session. The workspace is not persisted either, so an uploaded netlist does not come back after a reload.
- **Hints that name nothing** are ignored; the design stays at its root.

**Tier-gate scenarios.** The web viewer is Open-Core-only; Pro actions are hidden there rather than badged, since no licence can unlock them in a browser. This is unaffected by `kBetaPeriod` (beta vs post-beta).

**Automation Assessment.**

| Behavior | Automation |
|----------|------------|
| `?json=` opens a tab on the URL, `#scope=` / `#sig=` land, a failed fetch explains itself, the start screen offers only a netlist — booted through the real `NetcruxApp` with the browser seams set | `[Coverage: WIDGET]` (`test/features/workspace/screens/workspace_web_launch_test.dart`) |
| Scope-path parsing, cell and driven-net reveal, unresolvable hints | `[Coverage: UNIT]` (`test/features/workspace/services/web_deep_link_test.dart`) |
| Desktop-only and Pro actions hidden on every surface and inert on the keyboard in the browser context | `[Coverage: UNIT]` (`test/core/shortcuts/netcrux_action_descriptors_test.dart`, `test/core/shortcuts/shortcut_manager_widget_test.dart`) + `[Coverage: WIDGET]` (`test/core/shortcuts/action_surface_conformance_test.dart`) |
| Netlist read and parsed in place, without isolate or Yosys, for any location | `[Coverage: UNIT]` (`test/features/project/providers/loaded_netlist_provider_test.dart`, `test/services/yosys/prebuilt_netlist_loader_test.dart`) |
| In a real browser: no Yosys, no isolate, and no CXP server or discovery directory | `[Coverage: CI]` (`test/services/yosys/prebuilt_netlist_loader_web_test.dart`, `test/features/remote/providers/cxp_runtime_web_test.dart`, run by `tool/run_web_tests.sh` in CI's web job) |
| In a real browser: a tab's URL, `blob:` id or file name is its identity, verbatim and case-sensitive; a project opens under no organization policy with no override | `[Coverage: CI]` (`test/services/workspace/netcrux_workspace_codec_web_test.dart`, `test/core/policy/audit_emission_web_test.dart`, run by `tool/run_web_tests.sh`) |
| Off-web resolves the stub backend (`kElkWebSolverAvailable == false`), keeping the isolate path; cancel and in-flight are inert there | `[Coverage: UNIT]` (`test/services/layout/elk_web_solver_stub_test.dart`) |
| In a real browser, the wasm engine in its worker matches the stored ELK references exactly (design_seed, chain_1k, both VexRiscv caches, serv_ice40), and picorv32 and VexRiscv lay out with every pin on its fixed face | `[Coverage: CI]` (`test/services/layout/elk_wasm_web_test.dart`, run by `tool/run_web_tests.sh` after `tool/build_web_wasm.dart` in CI's web job) |
| In a real browser, the page keeps running during a VexRiscv solve; `ElkLayoutService.cancelInFlightLayout` fails it within 500 ms and a fresh worker serves the next solve; the worker posts progress, every phase in order with a growing share done, and the layout is the same as an unwatched solve's; a rejected input is a plain `LayoutException` (step 9) | `[Coverage: CI]` (`test/services/layout/elk_wasm_web_test.dart`) |
| A missing worker script, glue or module is a `LayoutFailureKind.engineUnavailable` failure naming that file, through the service too, logged on the console each time, and not latched: the next solve tries again (step 10) | `[Coverage: CI]` (`test/services/layout/elk_wasm_web_test.dart`, "an engine file that cannot load is named in the error") |
| The wasm build lays out the 201 goldens, the netlist corpus and the parity scopes byte-identical to the desktop `elk_ffi` build (212 inputs, measured 2026-10-21 with Node 22) | `[Coverage: MANUAL]` measurement; the per-engine gates above hold each to the same references |
| The web engine stays within its gzipped size budget (1.25 MiB) | `[Coverage: CI]` (`tool/build_web_wasm.dart` in CI's web job) |
| Web build compiles with the `dart:js_interop` solver (dart2js), carries `wasm/elk_wasm_worker.js`, `elk_wasm.js`, `elk_wasm_bg.wasm`, and carries no `elk.bundled.js` | `[Coverage: CI]` (`flutter build web` and the bundle assertions in `ci.yml`'s web job; `web-deploy.yml`) |
| Browser actually fetches, lays out and paints a netlist end-to-end | `[Coverage: MANUAL]` — steps 1–8; a headless-Chrome screenshot of the release bundle serving `?json=` is the quick check. |
| A strict CSP that blocks the module worker or wasm fails each layout with the error naming the file | `[Coverage: MANUAL]`: edge case above; the error itself is CI-covered. |

### 5.2 `.netcrux-project` file — the canonical project format

- **What it does.** The project file (`.netcrux-project`, distinct from a `.netcrux` session) captures a source list, top module, defines, include paths, and common Yosys options. `NetcruxProject` is the immutable domain model; `NetcruxProjectFileReader` does forward-compatible deserialization (unknown fields ignored, unknown versions rejected with a snackbar). **File → Save Project As…** (`NetcruxAction.saveProjectAs`: File menu and palette, desktop only, enabled while a tab is open, no default shortcut) writes the active tab's project through `ProjectSaveController` and `NetcruxProjectFileWriter` (pretty-printed two-space JSON, atomic temp-file-rename writes). Source and include paths are written relative to the file's directory where they share a root with it (`relativizeProjectPaths`, the inverse of the `resolveProjectPaths` anchoring Open performs), so a committed project opens from another checkout; a path on another root stays absolute. The extension is appended when the chosen name lacks it, since the open-by-path route recognises a project by it. The file then becomes the tab's project file (a restore re-reads it), joins Recent Projects, and `project.saved` is audited by file name. `currentProjectProvider` is the canonical elaboration input. "Open Project…" accepts both `.netcrux-project` and `.netcrux` (legacy session compat).
- **Setup.** The golden fixture `test/fixtures/project/golden_v1.netcrux-project`.
- **Steps and expected behavior.**
  1. Open `golden_v1.netcrux-project`. Expected: the project's sources / top / defines / include paths drive elaboration.
  2. Hand-edit the file's `version` to a future integer, re-open. Expected: rejected with a snackbar. Add an unknown field. Expected: silently ignored.
  3. **Save Project As….** Import a `.f` with `+define+` and `+incdir+` entries (§5.3 step 4), then **File → Save Project As…** into the filelist's directory, accepting the suggested name. Expected: a "Saved to …" snackbar; the file holds the sources and the include directory as paths relative to it and the define; the welcome screen's Recent Projects lists it. Quit with the tab open and relaunch with restore on. Expected: the tab re-reads the saved project. Save again under a name without the extension. Expected: `.netcrux-project` is appended and the file opens as a project, not as HDL.
  4. Save a project whose sources live on another drive (Windows). Expected: those paths are written absolute; the rest relative.
  5. **`lowerToStructural`.** Open a project over RTL with an `always` block and a small memory array, then set `"lowerToStructural": true` in the file and reopen. Expected: the schematic shows flip-flops, multiplexers and gates where the unlowered design showed process and memory cells, and Diagnostics names the `OPT` and `MEMORY` passes. Set it back to `false`. Expected: the unlowered design returns (a fresh elaboration, not the lowered cache entry).
- **Edge cases.** An unknown field from a newer build is dropped, not fatal. With both `lowerToStructural` and `extraYosysCommands`, the lowering runs first and the extra commands see the lowered design. A save into an unwritable directory shows the localized failure snackbar and records nothing: no tab project file, no recent, no audit line.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `NetcruxProject` model round-trip + equality | `[Coverage: UNIT]` (`test/domain/models/project/netcrux_project_test.dart`) |
  | Reader/Writer forward-compat (unknown field ignore, unknown version reject), pretty-print, atomic write | `[Coverage: UNIT]` (`test/services/project/netcrux_project_file_test.dart`) |
  | Save Project As…: relative paths where the root is shared, absolute otherwise, keys of per-file languages rewritten in step, a round trip through `resolveProjectPaths` | `[Coverage: UNIT]` (`test/services/project/netcrux_project_path_resolver_test.dart`) |
  | `ProjectSaveController.saveToPath` writes a file the reader opens with the same design; the extension is appended; a failed write reports and returns false | `[Coverage: UNIT]` (`test/features/project/services/project_save_controller_test.dart`) |
  | `lowerToStructural` puts `opt; memory; opt` after `proc` and ahead of the extra commands, and a change of it misses the elaboration cache | `[Coverage: UNIT]` (`test/features/project/providers/loaded_netlist_provider_test.dart`) |
  | Every project field changes the Yosys request or is read where it acts; a new field fails until accounted for | `[Coverage: UNIT]` (`test/static/project_field_reachability_test.dart`) |
  | The lowered schematic on a real host | `[Coverage: MANUAL]` (step 5), needs Yosys |
  | The OS save dialog, the tab's project file and the recent entry after a save | `[Coverage: MANUAL]` (step 3) |
  | Live Open Project → elaborate on a real host | `[Coverage: MANUAL]` — needs Yosys; the format is unit-covered. |

### 5.3 `.f` filelist import — Vivado-style filelists

- **What it does.** `FilelistReader` parses Vivado-style `.f` files: source paths, `+define+NAME[=VALUE]`, `+incdir+PATH`, recursive `-f <other>.f`, `//` + `#` comments, and `$VAR` / `${VAR}` env-var expansion. Cycles raise `FilelistCycleException`; missing nested filelists raise `FilelistNotFoundException`. `FilelistReader.readAsProject` materialises a `NetcruxProject`. `NetcruxAction.importFilelist` (Cmd/Ctrl+Shift+I) plus an "Import Vivado Filelist…" empty-canvas button invoke it.
- **Setup.** The six committed fixtures under `test/fixtures/filelist/`.
- **Steps and expected behavior.**
  1. Import a `.f` with sources + `+define+` + `+incdir+`. Expected: a `NetcruxProject` with those sources, defines, and include dirs.
  2. Import a `.f` that recursively `-f`s another. Expected: the nested list is expanded inline.
  3. Import a `.f` referencing `$VAR`. Expected: the env var is expanded.
  4. Elaborate end to end, with Yosys on PATH. In a folder whose name contains a space (for example `~/Desktop/fl test/`), put `inc/defs.vh` holding `` `define WIDTH_A 4 ``, a source `top.v` that does `` `include "defs.vh" `` and declares `` output [`WIDTH_A + `EXTRA - 1:0] y ``, and a `.f` with the lines `+incdir+inc`, `+define+EXTRA=2` and `top.v`. Import it. Expected: the design elaborates and `y` is 6 bits wide in the inspector. Before crux-shared#23 this failed with `Can't open include file`, and no define applied.
  5. Add `+define+MSG=two words` to the same `.f` and import it again. Expected: the elaboration fails with a diagnostic saying the define must not contain whitespace, rather than elaborating without it.
  6. **Reopen from recents, the command line and a restore.** Close the tab from step 4 and pick the `.f` under **Recent Projects** on the welcome screen. Expected: the design elaborates again with `y` 6 bits wide; the filelist is expanded, not read as a Verilog source (the failure mode was Yosys reporting `syntax error, unexpected TOK_ID` on the filelist's first path). `netcrux <path>.f` from a shell does the same. Quit with the tab open and relaunch with restore on. Expected: the restored tab re-reads the filelist, so the define and include directory still apply.
- **Edge cases.** A self-referential / mutually-recursive `-f` chain raises `FilelistCycleException` (no infinite loop). A missing nested `.f` raises `FilelistNotFoundException`. Comments (`//`, `#`) are stripped. An include directory whose path contains whitespace reaches Yosys through a per-run link that `crux_yosys` removes after the run. A filelist deleted between sessions restores from the tab's source list alone, without its defines and include paths, as a deleted `.netcrux-project` does.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `FilelistReader` parse (sources / defines / incdirs / recursive `-f` / comments / env-var expansion), cycle + not-found exceptions, `readAsProject` | `[Coverage: UNIT]` (`test/services/filelist/filelist_reader_test.dart`) |
  | Import action / empty-canvas button dispatch | `[Coverage: WIDGET]` (`test/features/viewer/widgets/netcrux_toolbar_test.dart` / palette dispatch, §4.1.9) |
  | A `.f` opened by path (recents, command line) is expanded with its defines and include paths and recorded as the tab's project file; a restored filelist tab re-reads it (step 6) | `[Coverage: WIDGET]` (`test/features/workspace/screens/workspace_open_design_test.dart`) |
  | Include paths and defines reach a real Yosys, under a path with spaces; a define with whitespace is refused (steps 4, 5) | `[Coverage: UNIT]` (`crux-shared/packages/crux_yosys/test/src/yosys_runner_real_yosys_test.dart`, skipped without Yosys, and `crux-shared/packages/crux_yosys/test/src/yosys_runner_test.dart`) + `[Coverage: MANUAL]` for the import path |

### 5.4 VHDL via standalone `ghdl --synth` — lowering to Verilog + bundled engines

- **What it does.** VHDL sources are lowered to Verilog before Yosys runs. `crux_yosys`'s `YosysSourceFile` / `YosysSourceLanguage` classifies each input as Verilog / SystemVerilog / VHDL; for VHDL inputs `YosysRunner` first runs `ghdl --synth --out=verilog <vhdl files> -e <top>` as a separate process, and the Yosys script reads the emitted Verilog with `read_verilog`. No GHDL Yosys plugin is involved: the script never contains `plugin -i ghdl`, so a plain GHDL build on `PATH` is enough. NetCrux ships no engine binary (the plugin is deliberately absent too); `BundledBinaryResolver` (consulting `NETCRUX_BUNDLED_BIN_DIR`) backs `effectiveYosysExecutableProvider`'s bundled mode.
- **Setup.** VHDL fixtures under `test/fixtures/vhdl/` (`and2`, `adder4`, `fsm`); a host with `ghdl` and `yosys` on PATH for the live path.
- **Steps and expected behavior.**
  1. Open `test/fixtures/vhdl/and2.vhd` (VHDL). Expected, with ghdl available: ghdl lowers the VHDL, Yosys reads the result, and the design renders.
  2. Inspect the generated commands (no subprocess needed). Expected: `YosysRunner.buildGhdlSynthArguments` yields `--synth --out=verilog <vhdl files> -e <top>`; the Yosys script reads Verilog and contains no `plugin -i ghdl`.
- **Edge cases.** A missing `ghdl`, or a GHDL analysis / synthesis error, fails the run; the stderr carrying the ghdl diagnostic surfaces through the non-zero-exit envelope (`elaborationErrorNonZeroExit`, §4.1.7) with the raw text under **Details**. The bundled-mode resolver falls through cleanly when `NETCRUX_BUNDLED_BIN_DIR` is unset.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | ghdl lowering arguments and a plugin-free Yosys script, without a subprocess | `[Coverage: UNIT]` (`test/services/project/mixed_language_script_test.dart`) |
  | `BundledBinaryResolver` path resolution via `NETCRUX_BUNDLED_BIN_DIR` | `[Coverage: UNIT]` (`test/services/engines/bundled_binary_resolver_test.dart`) |
  | Real VHDL → ghdl → yosys → parse end-to-end | `[Coverage: INTEGRATION_TEST]` (`test/integration/vhdl_pipeline_test.dart`; skipped with a reason when `ghdl` is absent) + `[Coverage: MANUAL]` (live host) |

### 5.5 Mixed-language designs — Verilog + VHDL in one project

- **What it does.** A single project can mix Verilog and VHDL. `NetcruxProject` carries `sourceFileLanguages: Map<String, NetcruxSourceLanguage>` (auto-detected from file extension by default). The VHDL files are lowered by the same standalone `ghdl --synth` step as §5.4, and Yosys reads the Verilog sources together with the lowered VHDL before `hierarchy -check`, so both languages end in one netlist.
- **Setup.** The mixed fixture under `test/fixtures/mixed/` (a Verilog top instantiating a VHDL submodule); ghdl and yosys on PATH for the live path.
- **Steps and expected behavior.**
  1. Open the mixed fixture. Expected, with ghdl available: both languages elaborate into one netlist; the Verilog top shows its VHDL submodule.
  2. Inspect the generated commands. Expected: the ghdl arguments name only the VHDL file; the Yosys script reads Verilog and loads no plugin.
- **Edge cases.** Extension auto-detect drives per-file language classification; an unrecognized extension is handled per `NetcruxProject.resolveLanguage`. A ghdl failure surfaces as in §5.4.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Mixed Verilog+VHDL lowering arguments and Yosys read shape | `[Coverage: UNIT]` (`test/services/project/mixed_language_script_test.dart`) |
  | Real mixed-language → ghdl + yosys end-to-end | `[Coverage: INTEGRATION_TEST]` (`test/integration/mixed_pipeline_test.dart`; skipped when `ghdl` is absent) + `[Coverage: MANUAL]` (live host) |

### 5.6 JSON streaming parser — bounded-memory netlist load

- **What it does.** A netlist file of any size is read from disk in fixed-size chunks by `ChunkedYosysJsonReader` on a worker isolate: it walks the `write_json` structure down to one cell, net or port, decodes each alone, and never holds the document, or a whole module, as one string or buffer, so peak memory is the model plus the largest single member and there is no 2 GiB limit. An elaboration leaves Yosys's document in its temp file and the pipeline reads and then deletes it. `StreamingYosysJsonReader.parse` keeps the whole-string route for the browser build and tests (module-at-a-time slicing, bounded by O(largest single module) + the accumulated `modules` map); a `CancellationToken` lets the UI drop an in-flight read. `loadedNetlistProvider` and File → Open Netlist JSON use the chunked reader; cross-reader equivalence is asserted against the string reader and the in-memory `YosysJsonParser`.
- **Setup.** The pipeline fixtures (and2 / adder4 / fsm) and a large fixture (e.g. `test/fixtures/netlist/chain_10k/`).
- **Steps and expected behavior.**
  1. Open a large design, or a netlist JSON of more than 2 GiB (`tool/gen_gate_netlist.py` and `tool/bench_netlist_parse.dart` make and time one). Expected: it opens; the JSON is never loaded as one string, and process memory is the model's, not the file's.
  2. Open design A then immediately open design B mid-parse. Expected: A's in-flight parse is cancelled via the `CancellationToken`; B loads.
- **Edge cases.** A nested type error surfaces as a typed `YosysJsonParseException` naming the module (never a raw error). Streaming output must match the in-memory parser byte-for-byte on the reference fixtures.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `StreamingYosysJsonReader` brace-depth walk, per-module decode, cancellation, cross-parser equivalence | `[Coverage: UNIT]` (`test/services/yosys/streaming_yosys_json_reader_test.dart`) |
  | `ChunkedYosysJsonReader` equals the string reader at chunk sizes that split every token, rejects what it rejects, and reads a valid netlist of more than 2 GiB (reader, worker isolate, Open Netlist JSON loader) | `[Coverage: UNIT]` (`test/services/yosys/chunked_yosys_json_reader_test.dart`) |
  | The elaboration pipeline parses Yosys's temp file and deletes it after a successful or a failed parse | `[Coverage: UNIT]` (`test/features/project/providers/loaded_netlist_provider_test.dart`) |
  | Malformed input → typed `YosysJsonParseException` with the module name | `[Coverage: FUZZ]` (`test/services/yosys/yosys_json_fuzz_test.dart` + `test/fixtures/netlist/malformed/`) |
  | Streaming reader is the default in the load pipeline | `[Coverage: UNIT]` (`test/features/project/providers/loaded_netlist_provider_test.dart`) |

### 5.7 Yosys diagnostic surfacing — the Tab Diagnostics drawer

- **What it does.** Yosys warnings / errors appear in the per-tab **Tab Diagnostics drawer** (Cmd+3), mirroring the WaveCrux diagnostics-drawer pattern. `elaborationStderrProvider` captures the run's stderr on success *and* failure (Yosys writes warnings even on healthy runs); `elaborationDiagnosticsProvider` parses it via the `crux_yosys` diagnostic parser; `elaborationDiagnosticFilterProvider` holds the severity chips (errors / warnings / info — a toggle that would empty the set resets to all-on). The drawer (`tab_diagnostics_drawer.dart`) renders severity icon + `file:line` + per-row copy + a "Copy Report" structured bundle. Rows with a location copy it; rows without extract a module name and select it in the hierarchy.
- **Setup.** A design that emits Yosys warnings, with Yosys on PATH.
- **Steps and expected behavior.**
  1. Open the design; press Cmd+3. Expected: the drawer lists the run's warnings with severity icon + `file:line`.
  2. Toggle the severity chips. Expected: the row set filters; toggling off the last remaining severity resets to all-on (never an empty list).
  3. Click a row with a location. Expected: the `file:line` is copied. Click a location-less row. Expected: its module is selected in the hierarchy.
  4. "Copy Report". Expected: a structured plain-text bundle lands on the clipboard.
  5. **Two-tab isolation.** With tab A's design elaborated, open a second tab on a different design (or an empty tab) and press Cmd+3. Expected: each tab's drawer shows only its own run's diagnostics; narrowing the severity chips in tab A leaves tab B's chips all-on and tab B's row set untouched.
- **Edge cases.** Warnings appear even when elaboration *succeeds* (stderr is captured on the success path). A fatal failure where Yosys never ran surfaces the fatal-error banner (§4.1.7) above any parsed diagnostics. All four providers — the stderr holder, the severity filter, and the two derived views (`elaborationDiagnosticsProvider`, `filteredElaborationDiagnosticsProvider`) — are re-bound per tab in `netcruxTabOverridesFactory`; the derived pair previously hoisted to the root container, where they watched an always-empty stderr, so the drawer showed no warnings at all after a successful elaboration.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `elaborationStderrProvider` / `elaborationDiagnosticsProvider` / `elaborationDiagnosticFilterProvider` (incl. empty-set reset) / filtered view | `[Coverage: UNIT]` (`test/features/project/providers/elaboration_diagnostics_provider_test.dart`) |
  | `TabDiagnosticsDrawer` renders rows, severity filter, copy actions | `[Coverage: WIDGET]` (`test/features/diagnostics/tab_diagnostics_drawer_test.dart`) |
  | Two-tab isolation of the parsed + filtered views (real `TabContainerManager` topology) | `[Coverage: UNIT]` (`test/services/workspace/per_tab_elaboration_diagnostics_scope_test.dart`) |
  | All four diagnostics providers listed in `netcruxTabOverridesFactory` | `[Coverage: STATIC]` (`test/static/per_tab_provider_scope_leak_test.dart`, transitive-closure scan) |
  | Live warnings from a real Yosys run into the drawer | `[Coverage: MANUAL]` — the providers seed synthetic stderr; end-to-end needs a real run. |

### 5.8 Opening a design as what it is — netlist JSON, `<design>.crux-project`, session

- **What it does.** Every open path hands NetCrux's pipeline the design a file describes, never the file itself as HDL. A single `.json` source is a **pre-built Yosys netlist**: `LoadedNetlist` reads and parses it through `PrebuiltNetlistLoader` (`lib/services/yosys/prebuilt_netlist_loader.dart`) and never probes for or runs Yosys. A **`<design>.crux-project`** manifest (File → Open Project…, whose filter includes the `crux-project` extension, or a positional CLI argument, matched by `CruxProjectParser.isManifestPath`) opens either its `artifacts.netlist` (preferred) or every `design.sources` entry with `design.top`; a manifest naming neither, or naming a missing netlist, or failing to parse shows a localized snackbar. A positional **design directory** opens the one manifest inside it; a directory with none, or with more than one, shows a localized error naming what it found. The legacy bare `.crux-project` still opens, followed by one localized notice naming the file to rename it to. A **`.netcrux` session** (`--session`, a positional argument, or File → Open Project…) is read first; the tab opens on the session's sources and top module and the session's view state is applied to it.
- **Setup.** `test/fixtures/netlist/design_seed/generated/design_seed.netlist.json`; a directory `uart/` with three HDL files and a `uart.crux-project` listing them with `design.top`; a saved `.netcrux` session.
- **Steps and expected behavior.**
  1. `netcrux path/to/design_seed.netlist.json` with Yosys **uninstalled** (or `--yosys-path /nonexistent`). Expected: the schematic renders with top `top`; the Diagnostics drawer is empty; no "Yosys not found" error view.
  2. `netcrux path/to/uart/uart.crux-project` naming the three sources and `top`. Expected: one tab named after the manifest's `name`; the status bar reports the declared top; all three files elaborate (a module defined only in the third file resolves). Close the tab and run `netcrux path/to/uart`. Expected: the same design opens. On macOS, File → Open Project… shows `uart.crux-project` as selectable.
  3. Edit the manifest to add `artifacts.netlist: build/top.json` pointing at a copy of the seed netlist. Reopen. Expected: the netlist renders without Yosys running. Delete the netlist file and reopen. Expected: a snackbar naming the missing netlist; no tab opens.
  4. `netcrux --session review.netcrux`, and separately File → Open Project… on the same file. Expected: a tab on the session's design — never a Yosys syntax error naming `review.netcrux`.
  5. Copy `uart.crux-project` to `.crux-project` in the same directory and run `netcrux path/to/uart`. Expected: an error naming both files; no tab opens. Delete `uart.crux-project` and run `netcrux path/to/uart/.crux-project`. Expected: the design opens, and one notice says to rename the file to `uart.crux-project`.
- **Edge cases.** Two or more `.json` files are not a netlist and go to Yosys as before. In a build that cannot elaborate (the web viewer) every single-location design is read as a netlist and a multi-file HDL project reports the engine as unavailable. Recents record the manifest, not what it resolved to, so reopening a manifest re-reads it.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | `.json` source parsed without Yosys; missing file; browser branch; HDL in a build that cannot elaborate | `[Coverage: UNIT]` (`test/features/project/providers/loaded_netlist_provider_test.dart`, `test/services/yosys/prebuilt_netlist_loader_test.dart`) |
  | Session, positional session, multi-source manifest with top, netlist manifest, unusable manifest, design directory, ambiguous and empty directory, legacy file-name notice shown once — booted through the real `NetcruxApp` launch path | `[Coverage: WIDGET]` (`test/features/workspace/screens/workspace_open_design_test.dart`) |
  | Positional `<design>.crux-project`, legacy `.crux-project`, directory and `.json` routing | `[Coverage: UNIT]` (`test/core/cli/cli_arg_parser_test.dart`) |
  | Manifest resolution precedence, typed refusals, named and legacy file names, directory lookup | `[Coverage: UNIT]` (`test/services/file_open/crux_project_resolution_test.dart`) |
  | Finder and the macOS Open dialog recognize `crux-project` | `[Coverage: MANUAL]` — step 2; the document type is declared in `macos/Runner/Info.plist`. |
  | Live elaboration of a multi-source manifest | `[Coverage: MANUAL]` — steps 2–3 need a real Yosys. |

### 5.9 Opening a design at a cell or net from a `netcrux://` link (from 2.0)

- **What it does.** A link of the form `netcrux://open?file=<path>&cell=<hierarchical name>` (or `&net=<name>`) opens the design, or brings its tab to the front when the file is already open in one, then selects the cell or net in the scope its name says, shows that scope and fits the selection in view. A scope over the layout limit (Settings, `layoutCellLimit`) is not laid out whole: the element opens in a Cone View, as any selection in such a scope does. The name is dot-separated and rooted at the top module (`top.u_cpu.pc_reg`), or written from just below it (`u_cpu.pc_reg`); a bit select on a net (`data[3]`) selects the whole net. A name that is not in the design still opens the design, and a message names it. The grammar, encoding, length bounds and refusal messages are WaveCrux's (`wavecrux://`), so one convention covers both. The parser is `lib/services/links/netcrux_link.dart`, the file check `lib/services/links/netcrux_link_target.dart`, and the flow `lib/features/links/services/netcrux_link_handler.dart`.
- **Untrusted input.** A link can come from anywhere, so: only this form is accepted (one action, the keys `file`, `cell`, `net`, each once, not both `cell` and `net`, percent-encoded, bounded); the file must be an absolute local path to an existing Verilog, SystemVerilog or VHDL source or a Yosys JSON netlist, both as named and after symbolic links resolve; a `.netcrux-project` (which carries extra Yosys commands), a session, a workspace, a `.crux-project` manifest or a `.f` filelist is refused, as is anything else; nothing is opened in place of a missing file; a link chooses no engine, argument or script, and never downloads anything. A file not open in a tab and not in a recent list is confirmed first in a dialog naming the file and its full path, with focus on **Cancel**; the answer is not remembered, because a design a link opened is not added to the recent lists. On Windows and Linux a launch carrying a link drops every other argument.
- **Registration.** macOS: `CFBundleURLTypes` in the bundle; links reach the running app through `IncomingLinkPlugin` (`macos/Runner/AppDelegate.swift`) on the `com.netcrux/incoming_link` channel. Windows: the installer and the MSI. Linux: the `.deb` and `.rpm` packages and the AppImage, whose desktop identity claims the scheme. On Windows and Linux a second launch carrying a link hands it to the running instance (`crux_single_instance`) and exits; the running window comes forward. The browser build handles no links.
- **Setup.** An installed NetCrux build (the scheme is registered by installing, not by `flutter run`). Copy `test/fixtures/netlist/design_seed/generated/design_seed.netlist.json` to `~/links/seed.json`. In the steps, `<seed>` is that file's absolute path, percent-encoded (`%2F` for `/`, `%3A` for `:`, `%5C` for `\`).
- **Steps and expected behavior.**
  1. With NetCrux not running, open `netcrux://open?file=<seed>&cell=top.u_cpu.pc_reg` (macOS: `open '<link>'` in Terminal; Windows: paste into the Run dialog, Win+R; Linux: `xdg-open '<link>'`). Expected: NetCrux starts; a dialog titled "Open a design from a link?" names `seed.json` and its full path, with focus on **Cancel**. Press Enter. Expected: nothing opens.
  2. Open the same link again and choose **Open**. Expected: one tab, `seed.json`; the Hierarchy panel shows `u_cpu` selected; `pc_reg` is selected on the canvas and framed.
  3. With NetCrux running, open `netcrux://open?file=<seed>&net=top.u_cpu.u_alu.y`. Expected: no dialog (the design is open in a tab); still one tab; the scope `u_cpu > u_alu` is shown with the net `y` selected; on Windows and Linux the NetCrux window comes to the front and no second NetCrux window appears.
  4. Open `netcrux://open?file=<seed>&cell=top.nope`. Expected: the tab is focused; a message says the design has no cell named `top.nope`.
  5. In Settings, set the layout limit to 1. Open `netcrux://open?file=<seed>&cell=top.dma_reg`. Expected: the top scope is held back and `dma_reg` is shown in a Cone View with the cone bar above the canvas.
  6. Open `netcrux://open?file=links/seed.json`. Expected: "NetCrux did not open the link because the file is not given as a full local path."; nothing opens.
  7. Open a link to a `.netcrux-project` file. Expected: a message that it is not a design file a link can open; nothing opens.
- **In an editor's schematic preview.** The web build hosted by an editor extension handles no links itself; the extension opens a link to a Yosys JSON netlist in its preview and, once the preview reports the netlist loaded, sends a `select` frame with the link's cell or net (`docs/ARCHITECTURE.md` §6.7). The viewer finds and frames it by the same rules (`placeNetCruxLinkElement`) and answers `selected`, `not_found` or `no_design`, which the extension turns into the desktop app's "has no cell named" or "has no net named" message.
- **Edge cases.** Two links on one Windows or Linux command line are refused as a whole. A link that arrives while another link's dialog is up or its design is elaborating waits; of several that arrive meanwhile only the newest is handled. A link to a design open in a tab under another spelling (a symbolic link, different case on a case-insensitive disk) focuses that tab. A file replaced while the dialog is up is not opened.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Parser: every accepted form, every refusal, length bounds, a relative path refused (with the mutation proof), every link `crux_mcp`'s builder writes parsed back, seeded fuzz | `[Coverage: UNIT]` (`test/services/links/netcrux_link_test.dart`) |
  | File check: design kinds, refused kinds, symbolic links, missing files, Windows devices and streams, opened-before by identity | `[Coverage: UNIT]` (`test/services/links/netcrux_link_target_test.dart`) |
  | The flow over the real workspace and netlist reader: confirm first, decline, consent not remembered, focus without asking, refusals, cell and net by rooted and top-relative names, unknown names, the Cone View over the limit, the inbox | `[Coverage: UNIT]` (`test/features/links/services/netcrux_link_handler_test.dart`) |
  | One `link.opened` per handled link with its form, outcome and `confirmed`, never the path or the name; nothing for a link the inbox held or dropped; nothing sent during the beta or without consent | `[Coverage: UNIT]` (`test/features/links/services/netcrux_link_handler_test.dart`) + `[Coverage: STATIC]` (`test/static/telemetry_catalog_conformance_test.dart`) |
  | The confirmation dialog: focus on Cancel, Enter, Space and Escape open nothing, every locale; the outcome messages | `[Coverage: WIDGET]` (`test/features/links/widgets/open_link_confirm_dialog_test.dart`) |
  | A launch link and a running-app link through the real `NetcruxApp`: dialog, selection, no second tab; two launch links refused | `[Coverage: WIDGET]` (`test/features/workspace/screens/workspace_link_test.dart`) |
  | The editor host's `select` frame through the real `NetcruxApp`: a cell and a net by rooted and top-relative names, unknown names, a cell asked for as a net, a leaf alone, no netlist open, a select queued behind its netlist (with a hand mutation proof) | `[Coverage: WIDGET]` (`test/features/workspace/screens/workspace_editor_host_test.dart`) |
  | Hand-off to the running instance, release on quit, the macOS channel | `[Coverage: UNIT]` (`test/services/links/single_instance_handoff_test.dart`) |
  | Registration in the bundle, the runner and the AppImage identity; every delivery route reaches the handler | `[Coverage: UNIT]` (`test/static/url_scheme_registration_test.dart`) |
  | The scheme registered by each installer on each operating system | `[Coverage: MANUAL]` — steps 1 to 7 on macOS, Windows and Linux. |

### 5.10 The headless `netcrux` command line and `netcrux mcp` (from 2.0)

- **What it does.** `netcrux info`, `search` and `connections` read a design (HDL sources and `.f` filelists elaborated by the Yosys on `PATH`, one Yosys JSON netlist, or one `.crux-project`) and write one JSON document each with `--json`; `netcrux mcp --root <dir>` serves the same three as MCP tools on stdio, every path held inside the root. `docs/ARCHITECTURE.md` §6.10 has the design; `docs/agent/NETCRUX.md` is what an agent reads.
- **Setup.** Build the binary: `tool/build_cli.sh <out>` (the executable is `<out>/bundle/bin/netcrux`). Yosys on `PATH` for the source cases.
- **Steps and expected behavior.**
  1. `netcrux info spec/fixtures/counter.json --json`. Expected: `outcome` `completed`, top `top`, two modules, the instances `top` and `top.u_inc`; exit code 0.
  2. `netcrux connections spec/fixtures/top.v spec/fixtures/inc.v top.n --json`. Expected: Yosys in `engines`; `top.u_inc` pin `y` drives the net and a flip-flop's `D` loads it; every location carries its `src` line and `link: null` (two sources do not elaborate alone, so no link can open them), and the answer carries one `link.unavailable` warning that says so and names the fix.
  3. `netcrux search spec/fixtures/inc.v spec/fixtures/top.v a --json`. Expected: `top.a` names `top.v` and `top.u_inc.a` names `inc.v` in `file`, the source declaring each, though `inc.v` is given first.
  4. `netcrux search spec/fixtures/counter.json a --json`, then the same on one Verilog file that elaborates alone, with no `--top`, and again with `--top` naming the module Yosys picks for it. Expected: each placed location carries a `netcrux://` link, the same in both runs; open one with NetCrux installed (§5.9): the design opens with the net or cell selected. With `--top` naming another module of that file, every location carries `link: null`.
  5. `netcrux search spec/fixtures/counter.json 'top.u_inc.?' --glob --json`, then `'u_inc.?'`. Expected: both give the nets and the ports `top.u_inc.a` and `top.u_inc.y`; a path printed in the hits, given back as the glob, finds its element.
  6. `netcrux search spec/fixtures/design.f q --json`. Expected: every location names `design.f` and carries `link: null`, and the answer carries one `link.unavailable` warning naming the filelist.
  7. `netcrux info spec/fixtures/missing.json --json`. Expected: `input_error`, exit code 65. With Yosys off `PATH`, step 2 gives `engine_error`, exit code 3.
- **Automation Assessment.**

  | Test | Coverage |
  |---|---|
  | Every tool's golden for each outcome, both doors byte for byte, the schemas, every link parsed and placed | `[Coverage: UNIT]` (`test/headless/spec_goldens_test.dart`) |
  | No Yosys or netlist failure becomes an answer, with the permanent mutation proof | `[Coverage: UNIT]` (`test/headless/design_failure_test.dart`) |
  | Definitions, budget, instructions, confinement of every path a design names | `[Coverage: UNIT]` (`test/headless/mcp_server_test.dart`) |
  | Design kinds, the Yosys request, the top module, the fingerprint, the two designs held, the declaring file a location names, a single source's links parsed and placed, a top given with one source file linked only when it is the one Yosys picks, with the permanent mutation proof | `[Coverage: UNIT]` (`test/headless/net_design_test.dart`) |
  | A glob matches a printed name, rooted at the top or from just below it | `[Coverage: UNIT]` (`test/headless/netcrux_cli_test.dart`, `test/services/search/design_search_service_test.dart`) |
  | No Flutter and no model client in the binary's imports | `[Coverage: UNIT]` (`test/static/headless_cli_closure_test.dart`) |
  | The built binary over stdio, and the suite's protocol transcripts | `[Coverage: CI]` on Linux: the job "Test / CLI binary (Linux)" builds the binary with `tool/build_cli.sh`, then runs `test/headless/cli_binary_live_test.dart` and `crux_mcp`'s five protocol transcripts against it with `CRUX_MCP_SERVER_BIN` set, failing when fewer tests run than expected or any skips. The macOS and Windows binaries are unverified. |
  | Steps 2 to 4 with a real Yosys and an installed app | `[Coverage: MANUAL]` |

## 6. Cross-Probing & CXP Protocol

NetCrux ships an open-core CXP peer cross-probe server: the shared lifecycle (`crux_cxp_ui`'s `CruxCxpRuntime`, wrapping `crux_cxp`'s `LocalCxpServer`) bound to NetCrux's own name resolver, accepted element kinds and containment (`kNetcruxCxpBinding`), with the manifest writer, the discovery watcher, the inbound `request_highlight` / `request_open_source` handlers (`NetcruxCxpRequestHandler`), the outbound `notify_selection` emitter, the cross-probe panel UI, the "Cross-probe to" menu entry, the Cross-probe Selection command and the Settings → CXP Cross-Probe section. Every cross-probe send is free in every edition. The Pro overlay's "Open in WaveCrux" buttons and audit line are verified in the overlay's own guide.

The shared `crux_cxp` package's conformance suite (in `crux-shared/packages/crux_cxp/test/conformance/`) and the shared lifecycle's own suite (`crux-shared/packages/crux_cxp_ui/test/cxp_lifecycle_test.dart`) cover the server and the runtime — every peer that ships the protocol passes the same matrix. NetCrux's own binding is exercised over a real socket by `test/services/remote/cxp/cxp_inbound_handler_test.dart`, `cxp_connector_link_test.dart` and `cxp_inbound_fuzz_test.dart`. NetCrux pins `crux_cxp` 0.2.0 (suite item X1: connector-link inbound routing, auto-subscribe, and a transport-robustness batch — decode-fault wrapping, handshake/version-negotiation hardening, broadcast concurrent-modification safety, bounded line framing). `crux_cxp`'s own README documents the wire-level policies; §6.1/§6.2/§6.3 below cover the NetCrux-specific consequences.

### 6.1 CXP server lifecycle

**What it does.** When NetCrux launches with the CXP server enabled in Settings → CXP Cross-Probe (the default), the CXP server binds to localhost on the configured port (default 54323), writes a discovery manifest `netcrux-<pid>-<startedAt>.json` into the **suite-shared** directory resolved by `sharedCxpManifestDirectory()` (`~/Library/Application Support/crux/cxp/peers/` on macOS, `%APPDATA%\crux\cxp\peers\` on Windows, `${XDG_DATA_HOME:-~/.local/share}/crux/cxp/peers/` on Linux — **not** the per-app container, so any two products on one machine resolve the same directory), starts watching the same directory for peer manifests, refreshes its own manifest every ~30 s (heartbeat, so peers do not stale-prune a long-running NetCrux at their 5-minute threshold), and **dials every discovered non-self peer** (`CxpPeerConnector`) so both sides' servers see a live connection.

The connector is constructed with `server:` pointing at the live `LocalCxpServer` (`crux_cxp` 0.2.0, suite item X1). This routes every frame the connector's own outbound link receives into `server.inbound` alongside server-accepted traffic, registers the link as a reply route (so `sendTo` can answer a peer we merely dialed, even if it never dials us back), and auto-subscribes the link to `notify_selection` gossip immediately after the handshake — with zero per-product wiring. Before X1, a connector that only dialed for presence left link traffic silently dropped: a peer we discovered but who never opened a socket back to us could see us as "connected" while every request it sent us, and every broadcast we sent it, vanished unheard. See §6.2/§6.3 for the tests that pin this specifically.

**Setup.** Launch a build with default Settings. No peer needs to be running.

**Steps.**

1. Check that Settings → CXP Cross-Probe shows the CXP server enabled.
2. Open the cross-probe panel (command palette → "Show Cross-Probe Panel").
3. Verify the status row reads "CXP server running" with a tertiary-coloured dot.
4. Verify `${appSupportDir}/crux/cxp/peers/netcrux-<pid>.json` exists on disk and matches the expected manifest shape (PeerIdentity + host + port + started_at).
5. Toggle CXP off in Settings → CXP Cross-Probe. Verify the panel status flips to "CXP server disabled" and the manifest file is removed.
6. Toggle CXP back on. Verify a fresh manifest is written (same peer-id prefix, new started_at).

**Tier-gate scenarios.** None — the CXP server is open-core and ships in every build regardless of license tier.

**Automation status.** The lifecycle itself (server start and stop, manifest write/remove, handshake, discovery add/remove, a new port applied at once, mutual connection between two connector-linked runtimes) is automated by the shared package's `cxp_lifecycle_test.dart`. `test/services/remote/cxp/cxp_connector_link_test.dart` pins the X1 connector-link seam end-to-end for NetCrux: a request arriving purely over the link NetCrux's own connector opened (not a socket a peer dialed into us) reaches NetCrux's request handler and the ack routes back over that same link, using only real `CxpPeerConnector` / `LocalCxpServer` wiring on both sides — no hand-rolled test client. `[Coverage: INTEGRATION_TEST]` — `integration_test/remote_control/cxp_server_lifecycle_test.dart` boots the real app, asserts the default-enabled runtime constructs and runs (or degrades with a recorded reason), then flips the setting off → on through `cruxCxpSettingsProvider` and asserts `cruxCxpRuntimeProvider` tears the server down and brings it back up.

### 6.2 notify_selection emission on tab selection

**What it does.** Whenever the user selects an element in a NetCrux schematic canvas (cell, port, boundary port, wire, or hierarchy node), the CXP server broadcasts a `NotifySelection` to every subscriber peer. Empty selection is suppressed.

**Setup.** Launch NetCrux with a small Verilog design open in the active tab. Pair with a peer that subscribes to `notify_selection` (the conformance test uses `LocalCxpClient`; a manual peer can be a WaveCrux build).

**Steps.**

1. Subscribe the peer to `notify_selection`.
2. Click a cell in the schematic. Verify the peer receives `NotifySelection(ElementKind.instance, path="<top>.<cell>:cell")` with the cell's name as `displayName`.
3. Click a port on the same cell. Verify the peer receives `NotifySelection(ElementKind.port, path="<top>.<cell>.<port>")`.
4. Click a wire. Verify `NotifySelection(ElementKind.net, path="<top>:net:<edgeId>")`.
5. Click the canvas background to clear the selection. Verify the peer receives **no** message.
6. Switch tabs to a different design. Verify the emitter now reflects the new tab's selection.

**Tier-gate scenarios.** None — receive side of cross-probe is open-core.

**Automation status.** Automated via `test/services/remote/cxp/cxp_outbound_emitter_controller_test.dart` (cell, port, wire, suppression of empty selection) against a hand-subscribed `LocalCxpClient`. `test/services/remote/cxp/cxp_connector_link_test.dart` covers the distinct X1 case those tests don't: a peer that never sends a manual `Subscribe` at all — connected only via its own `CxpPeerConnector`'s auto-subscribe — still receives the broadcast, proving the connector-link auto-subscribe path (not just the direct-subscribe path) delivers gossip. `[Coverage: INTEGRATION_TEST]` — `integration_test/remote_control/notify_selection_emission_test.dart` boots the real app, seeds a loaded design, connects a raw CXP peer to the live server's bound port, subscribes it to `notify_selection`, selects a cell through `selectedElementProvider` (the same provider the schematic canvas's tap-selection gesture handler writes to), and asserts the peer receives the correctly-shaped broadcast.

### 6.3 request_highlight receive — instance / port / scope / net

**What it does.** When a peer sends `RequestHighlight` to NetCrux, the inbound handler resolves the canonical `ElementId` through `NetcruxNameResolver` and updates the active tab's selection or hierarchy navigation accordingly. For instance / port / net kinds the handler now **pre-validates the element exists** in the active scope's graph (built from the tab's hierarchy state) before selecting — mirroring the existence check the scope kind already performs against the hierarchy. A syntactically-valid path naming an absent element (`top.nonexistent_cell`, or a real cell with an absent pin) acks `honored: false` with a "not found" reason and leaves the selection untouched, rather than acking `honored: true` while highlighting nothing.

**Setup.** Same design loaded as in 6.2.

**Steps.**

1. From the peer (e.g. WaveCrux), trigger a cross-probe to a NetCrux cell — issue `RequestHighlight(ElementId.instance, "<top>.<cell>:cell")`.
2. Verify NetCrux's inspector now shows the targeted cell as the active selection.
3. Repeat for port (`ElementKind.port`) and net (`ElementKind.net`) kinds.
4. Issue `RequestHighlight(ElementKind.scope, "<top>.<instance>")`. Verify NetCrux's hierarchy tree navigates into the named instance and the canvas re-lays out at the new scope.
5. Issue `RequestHighlight(ElementKind.scope, "<top>.no_such_instance")`. Verify NetCrux replies with `RequestHighlightAck(honored: false, reason: ...not found...)`.
6. Issue `RequestHighlight(ElementKind.instance, "<top>.no_such_cell:cell")` and (with a real cell) a port kind naming an absent pin. Verify each acks `honored: false` (`...not found...`) and the active selection is unchanged.

**Automation status.** Automated via `test/services/remote/cxp/cxp_inbound_handler_test.dart` (instance, port, scope happy + unknown-scope failure + **nonexistent-instance and absent-port existence-check failures** + no-active-tab failure) against a directly-connected `LocalCxpClient`. `test/services/remote/cxp/cxp_connector_link_test.dart` covers delivery over a `CxpPeerConnector` link instead — the case that was silently dropped pre-X1. `[Coverage: INTEGRATION_TEST]` — `integration_test/remote_control/request_highlight_navigation_test.dart` boots the real app (through the production `CxpInboundHandlerPublisher` wiring, not a bare `NetcruxCxpRequestHandler`), seeds a loaded design, connects a raw CXP peer to the live server's bound port, and asserts an `ElementKind.instance` request updates the active tab's selection and the real `InspectorPanel` renders it, and an `ElementKind.scope` request navigates the hierarchy and the schematic re-lays-out at the new scope.

### 6.4 request_open_source — editor shell-out

**What it does.** Peers send `RequestOpenSource(filePath, line, column?)` to ask NetCrux to open the configured editor at that location. NetCrux substitutes `<file>` / `<line>` / `<column>` (and `{file}` / `{line}` for backward-compat) in the configured command template and invokes the editor.

**Setup.** Configure Settings → Editors → Editor command to a known executable (e.g. `code -g {file}:{line}`).

**Steps.**

1. From the peer, send `RequestOpenSource(/path/to/cpu.v, 42)`.
2. Verify the editor opens `cpu.v` at line 42.
3. Set the editor command to an empty string. Re-send the request. Verify the peer receives `RequestOpenSourceAck(honored: false, reason: "No editor command configured.")`.
4. Set the command to a non-existent executable (e.g. `codex {file}`). Re-send. Verify the peer receives `RequestOpenSourceAck(honored: false)` with a "Failed to launch" reason.

**Automation status.** Automated via `test/services/remote/cxp/cxp_inbound_handler_test.dart` (happy path, empty command, exit-code failure, ProcessException failure).

### 6.5 Cross-probe panel — discovery + event log

**What it does.** The cross-probe panel renders the connected peer list (sourced from the discovery watcher) and a rolling event log capturing inbound messages and presence events.

**Setup.** Launch NetCrux and a peer that writes a manifest to the same `${appSupportDir}/crux/cxp/peers/` directory.

**Steps.**

1. Verify the panel's "Peers" section initially shows "No peers connected yet."
2. Start the peer. Within ~2 seconds (discovery scan interval), the panel lists the peer.
3. Send a `RequestHighlight` from the peer. Verify the panel's "Recent events" section gains a new inbound entry with the right peer label, kind, and detail line.
4. Stop the peer. Verify the panel's peer list removes the entry within ~2 seconds.

**Automation status.** Discovery add + remove and the rolling event log (capacity, ordering, inbound/presence capture, the per-kind detail line) are the shared lifecycle's, automated by `crux_cxp_ui`'s `cxp_lifecycle_test.dart`. Widget-level rendering of the panel is covered by `test/features/remote/widgets/cross_probe_panel_test.dart` (offline state + locale sweep + unreachable row). `[Coverage: INTEGRATION_TEST]` — `integration_test/remote_control/cross_probe_panel_discovery_test.dart` boots the real app, opens the real `CrossProbePanel` dialog, starts a second real `CruxCxpRuntime` ("peer B") sharing the manifest directory to drive a genuine two-peer manifest exchange (real files on disk, real `CxpDiscovery` scan, real symmetric `CxpPeerConnector` dial-in), and asserts the panel's Peers section renders the discovered peer and the event log records both the presence "connected" entry from peer B's handshake and an inbound message entry from a third raw peer dialing directly into the app's bound port.

### 6.5.1 Cross-probe panel — "Send selection" to a peer

**What it does.** Each peer row carries a **Send selection** button that transmits the *active tab's current schematic selection* to that one peer as a targeted `notify_selection`. The selection is translated to canonical CXP form by `resolveCxpSelection` (`lib/services/remote/cxp/cxp_selection_resolver.dart`) — the same helper the automatic broadcast emitter (`CxpOutboundEmitterController`) uses, so a targeted send and an automatic broadcast carry byte-identical element references, kinds, display names, and `netcrux.scope_path` metadata. The send itself is the shared one (`sendCrossProbe`), an acknowledged `request_highlight` that picks the element kind each target product shows best.

The panel is a dock tab inside the active tab's provider scope, so it reads that tab's selection directly (`netcruxCrossProbeSelection`). Every outcome is reported in a toast rather than failing silently.

Prior to this change the button sent a hardcoded placeholder element (`top:cell`, display name `top`) regardless of what was selected — peers received a reference to an element that generally did not exist. Re-verify this section explicitly on the next release.

**Setup.** Launch NetCrux with the CXP server enabled, open a design, and start a peer (e.g. WaveCrux) that subscribes to `notify_selection`.

**Steps.**

1. With a design open and **nothing** selected, open the cross-probe panel and press **Send selection** on the peer row. Expected: a snackbar reading "Select an element in the schematic first."; the peer receives nothing.
2. Select a cell in the schematic, then press **Send selection**. Expected: a snackbar reading "Selection sent to <peer>"; the peer receives one `notify_selection` whose element path is the canonical path of the selected cell (`top.u_cpu:cell` shape — the same string Copy Path puts on the clipboard), kind `instance`, display name equal to the cell id, and `netcrux.scope_path` metadata naming the active scope.
3. Select a wire and repeat. Expected: element kind `net`, display name `net_<netId>`.
4. Switch to a second tab with a different design and selection, then press **Send selection** again. Expected: the *second* tab's selection goes on the wire — the panel follows the active tab, not the tab that was active when the dialog opened.
5. Disable the CXP server in Settings → CXP Cross-Probe, reopen the panel, press **Send selection**. Expected: a snackbar reading "The cross-probe server is not running."; nothing is transmitted.
6. Quit the peer, then press **Send selection** before the peer list refreshes. Expected: a snackbar reading "<peer> is no longer connected."

**Edge cases.** No design loaded (no top module / no selected scope) reports the same "select an element first" message as an empty selection — both mean "nothing resolvable". Multi-select transmits only the primary (most recently clicked) element, matching the automatic emitter.

**Automation status.** `[Coverage: UNIT_TEST]` — `test/features/remote/widgets/cross_probe_panel_test.dart` mounts the panel in a tab's scope and asserts the real selection (not a placeholder), with its `crux.design_id`, reaches the shared send, plus the net kind for a wire and the refused-send toast; the outcome vocabulary is the shared package's (`cross_probe_surfaces_test.dart`). `test/services/remote/cxp/cxp_selection_resolver_test.dart` pins the canonical-path / kind / display-name mapping. Steps 4 and 6 (live tab switch, peer disappearing mid-flight against a real socket) stay `[Coverage: MANUAL]`.

### 6.5.2 Cross-probe panel — unreachable-peer indicator

**What it does.** The panel renders a persistent warning row per peer that was **discovered but could not be dialed** — one-way connectivity, where a peer's manifest is present in the shared directory yet its CXP server never accepts the connector's socket (its process is starting, crashed without removing its manifest, is firewalled, or bound a port the connector cannot reach). Each row shows a warning icon and "Couldn't reach <peer>" (the peer id). The rows are sourced from `cruxCxpUnreachablePeersProvider`, which snapshots `CxpPeerConnector.lastDialFailures` (exposed through `CruxCxpRuntime.unreachablePeers`) and re-emits on every dial failure, discovery add/remove, and inbound presence event. When every discovered peer is reachable the section renders nothing, so it stays unobtrusive in the common case.

Before this indicator, `CxpPeerConnector.dialFailures` was consumed nowhere: an unreachable peer was indistinguishable from an absent one, and a peer we could see but never reach left no on-screen trace.

**Setup.** Launch NetCrux with the CXP server enabled. Create a stale/unreachable peer manifest in the shared `crux/cxp/peers/` directory — e.g. copy a real peer's `<peer>.json` and point its `port` at a closed port, or start a peer, let NetCrux discover it, then hard-kill the peer so its manifest lingers past the connector's dial retries.

**Steps.**

1. With the unreachable manifest present, open the cross-probe panel. Expected: within one retry interval (~5 s) a warning row "Couldn't reach <peer>" appears below the Peers list; the icon is the error-colored warning triangle.
2. Make the peer reachable (start its server on the manifest's port, or with the hard-killed peer, relaunch it). Expected: on the next successful handshake the warning row disappears (the peer moves into the connected Peers list).
3. Remove the stale manifest from the directory. Expected: the warning row disappears within ~2 s (discovery removal clears the failure entry).
4. With every discovered peer reachable, confirm no warning row and no warning icon renders.

**Edge cases.** Multiple unreachable peers render one row each. A peer that is *both* unreachable now and was connected before shows only the warning row once the connector's link drops and re-dials fail. The indicator reflects the connector's per-peer failure map, so a peer that recovers on a background retry (no discovery/presence event) still clears on the next connector signal.

**Automation status.** `[Coverage: UNIT_TEST]` — the unreachable-peer provider (the empty-runtime path, a dial failure producing a snapshot, a fresh re-read after recovery, cleared by every stop and restart) is the shared lifecycle's (`crux_cxp_ui` `cxp_lifecycle_test.dart`). `test/features/remote/widgets/cross_probe_panel_test.dart` asserts the warning row renders on a dial failure. Steps 1–3 against a real lingering manifest and a live recovery stay `[Coverage: MANUAL]`.

### 6.5.3 Cross-probe panel: sending is free in every edition

**What it does.** Cross-probing is free in every edition, sending as well as receiving. Each peer row's **Send selection to this peer** button carries no tier chip and is not gated: at any tier, during the beta or after it, a press with an element selected reaches the peer and no upgrade dialog opens. `NetCruxCrossProbePanel` passes no `sendBadgeBuilder` to the shared `crux_cxp_ui` panel, and no `crossProbeGateProvider` is installed.

**Setup.** Launch NetCrux with the CXP server enabled, open a design, and start a peer (e.g. WaveCrux) so one peer row is listed.

**Steps.**

1. Open the Cross-Probe panel at Open Core post-beta (a release build with no licence, or `--dart-define=LICENSE_TIER=openCore`). Expected: the peer row shows no tier chip beside the send icon.
2. Select a cell and press the send button. Expected: the peer highlights the cell; no upgrade dialog opens.
3. Relaunch with `--dart-define=LICENSE_TIER=pro` and repeat. Expected: identical behaviour.

**Automation status.** `[Coverage: UNIT_TEST]`: the "sending is free in every edition" group in `test/features/remote/widgets/cross_probe_panel_test.dart` sends at post-beta Open Core, post-beta Pro and during the beta, asserting the shared send was handed the selection and no upgrade dialog appeared, and asserts the button wears no tier chip.

### 6.5.4 Schematic menu: "Cross-probe to"

**What it does.** Right-clicking (or Shift+F10 / the Menu key on) a schematic element lists "Cross-probe to" first among the entries below Copy Path, Trace, Find in Hierarchy and Properties' divider. Choosing it closes the schematic menu and opens a second menu where the first opened, with one item per running suite product in suite order (WaveCrux, NetCrux, LintCrux, SimCrux); a product running in several windows is a nested "WaveCrux 1", "WaveCrux 2" list, oldest first. Choosing a product sends the **right-clicked** element (not necessarily the selection) as an acknowledged `request_highlight`, and the outcome is a toast. With no suite product running the entry reads "Cross-probe to (no peers running)", is greyed, and its tooltip says what to start. An organization's cross-probe allowlist removes the products it does not allow; the entry is free in every edition and carries no tier chip.

**Setup.** NetCrux with a design open, plus a second suite product running with CXP on.

**Steps.**

1. Right-click a cell. Expected: "Cross-probe to" is the first entry after the divider; it is enabled.
2. Choose it. Expected: a menu with the other product opens at the pointer; choose it. Expected: the other product shows the cell and a toast reports it.
3. Quit the other product and open the menu again. Expected: "Cross-probe to (no peers running)", greyed, with the tooltip.
4. Right-click a net or a port. Expected: the same, with the element named as a net or a port.

**Automation status.** `[Coverage: WIDGET]` — `test/features/viewer/widgets/cross_probe_menu_entries_test.dart` builds the entry from the right-clicked element, lists the running products, sends the expected element kind through a fake dispatcher, and covers the no-peers state. Step 2 against a real second product stays `[Coverage: MANUAL]`.

### 6.5.5 Cross-probe Selection command

**What it does.** View > Cross-probe Selection…, the command palette entry and Cmd/Ctrl+Shift+Enter send the active tab's selection to another suite product. With one product running the send is immediate; with several, their list opens as a menu at the selected element. Nothing selected, the server off and no peer running are each reported (`Select something to cross-probe first.`, `The CXP server is off. Turn it on in Settings > CXP Cross-Probe.`, `No peers are running to cross-probe to.`). While a text field has focus the chord belongs to the field: the command does nothing and the field receives the key. On the canvas, Enter pushes into the selected cell only when no modifier is held, so the chord reaches the command.

**Steps.**

1. Select a cell with one other product running; press Cmd/Ctrl+Shift+Enter. Expected: a toast naming the product; the product shows the cell.
2. Start a second product. Press the chord again. Expected: a menu listing both opens at the cell.
3. Press the chord with nothing selected. Expected: "Select something to cross-probe first."
4. Focus a text field (an annotation's note) and press the chord. Expected: nothing is sent, and the field handles the key.
5. With a cell selected on the canvas, press a bare Enter. Expected: the schematic pushes into the cell. Press the chord. Expected: it does not.

**Automation status.** `[Coverage: WIDGET]` — `test/features/remote/cross_probe_selection_command_test.dart` (one peer sends, two peers open the menu, ignored in a text field, the canvas leaves a modified Enter alone), `test/core/shortcuts/shortcut_manager_widget_test.dart` (the text-field exception), and the reachability guard `test/static/cross_probe_reachability_test.dart`.

### 6.6 Locale sweep

The cross-probe panel and the Settings → CXP Cross-Probe section render in all five locales (en, zh_CN, zh, ja, ko). Automated via the locale-sweep tests in `test/features/remote/widgets/cross_probe_panel_test.dart` and `test/features/settings/screens/settings_cxp_section_test.dart`.

### 6.7 Settings → CXP Cross-Probe keeps its choices

**What it does.** The section is the suite-shared one: Enable CXP server, CXP port, Request attention on cross-probe, Broadcast selection automatically, and a status line (running on which port, how many peers are connected, and why the server is unavailable when it is). The four settings are saved by the shared lifecycle under `netcrux.cxpServerEnabled`, `netcrux.cxpServerPort`, `netcrux.requestAttentionOnCrossProbe` and `netcrux.broadcastSelectionOnCrossProbe`, so a choice saved by an earlier release is read as it was; NetCrux's own settings codec neither reads nor writes them, so an unrelated settings change never overwrites a CXP choice. A new port applies at once; the toolbar badge counts connected peers.

**Steps.**

1. Turn Broadcast selection off, then change an unrelated setting (Settings > General > Check for updates). Reopen Settings. Expected: Broadcast selection is still off.
2. Enter port 54999 and press Return. Expected: the status line reads "Running on port 54999" without a restart; an invalid port shows "Enter a port between 1 and 65535." and keeps the old one.
3. Walk the section with Tab. Expected: the focus order is the one every suite product has (see the focus-walk transcript).

**Automation status.** `[Coverage: WIDGET]` — `test/features/settings/screens/settings_cxp_section_test.dart` (rows in order, status line, toggles bound to the shared setting and saved under the `netcrux.` keys, an unrelated save leaves the choices alone, five-locale sweep) and `test/features/settings/screens/settings_cxp_focus_walk_test.dart` (Tab transcript). `[Coverage: UNIT]` — `test/services/settings/netcrux_settings_codec_test.dart` and `test/features/settings/providers/app_settings_provider_test.dart` (the codec never reads or writes the four keys). The port rule is the shared notifier's (`crux_cxp_ui` `cxp_lifecycle_test.dart`).

### 6.8 Formal and implementation-flow receive (from 1.2)

**What it does.** NetCrux accepts the CXP 1.3 rev. 9 element kinds `cell`, `property` and `timing_path` (advertised as `cxp.accepts:<kind>`) and acts on what SimCrux's formal and implementation-flow results send it. Every name a peer sends that is rooted at the design's top (`top.u_div.cnt_q`) is looked up in the scope it names, and that scope is shown; it is never matched by its last segment in another scope. Escaped identifiers (`top.\cnt.q `), Yosys `$`-names and generate-block indices (`gen_lane[1]`) are each one name. No acknowledgement repeats a path.

**Setup.** NetCrux with a two-level design open (a top with a submodule instance, a register in each). For steps 6 to 8, SimCrux 1.2 with a formal run and an implementation run of the same design; for the rest a scripted CXP peer is enough.

**Steps.**

1. **Rooted signal.** Send `request_highlight{signal, "<top>.<instance>.<register net>"}`. Expected: the hierarchy moves into the instance and the net is selected there; the ack is honoured. Send `<top>.<instance>.<a net only the top has>`. Expected: `honored: false`, a reason that names neither the instance nor the net, and the selection unchanged.
2. **Formal failing signal.** Send `request_highlight{signal, "<top>.<net>"}` with `formal.property_kind: assert`. Expected: the net is selected and its one-step fanin overlay is drawn. Without the `formal.` keys: selected, no overlay.
3. **Cell.** Send `request_highlight{cell, "<top>.<instance>.<cell>"}`. Expected: the cell is selected and centred in its scope. A cell the design does not have: `honored: false`.
4. **Property, open core.** In an open-core build, send `request_highlight{property, "<file>:<line>"}` naming a property in a source file of the open design. Expected: a toast "Property cone requires NetCrux Pro.", `honored: false`, nothing drawn. A property in a file that is not a source of the open design, an absolute path or a path with `..`: `honored: false`, no toast, and no file outside the design is read.
5. **Timing path, directed.** Send `request_highlight{timing_path, "<run>/<rank>"}`. Expected: `honored: false`; the reason does not repeat the id.
6. **Timing path from SimCrux.** In SimCrux's worst-paths table, cross-probe a path row to NetCrux. Expected: both registers are highlighted in the endpoint's scope; the Inspector opens (without taking focus) with "Timing path from SimCrux": the mapping chip exactly as SimCrux stated it (nearest register, statement, always block or unmapped; never stronger), Start and End rows, a register outside the shown scope marked "(in another scope)", one not in the design "(not in this design)", the statements as `file:line`, and Dismiss. A screen reader announces "Timing path from SimCrux, mapping: …". With **Broadcast selection automatically** on in SimCrux, the path arrives as a selection followed by a directed highlight of its end register. Expected: both registers stay highlighted, the end register is the primary and the view is framed on it, and the Inspector section still names both ends. Click an empty spot of the canvas, then send `request_highlight{signal, "<end register>"}` on its own. Expected: the end register alone is selected, as for any directed highlight. Switch tabs and send another: it lands in the tab that is active, not the first.
7. **Show timing paths through this register.** Right-click a register. Expected: "Show timing paths through this register" beside "Cross-probe to", with no tier badge; choosing it makes SimCrux filter its paths to that register. With no SimCrux running the entry is greyed and its tooltip says to start SimCrux. Not offered on a cell that is not a register.
8. **Implementation run or timing report.** Send `request_open_artifact{timing_report, <path>}` and `{flow_run, <dir>}`. Expected in open core: a toast naming NetCrux Pro, `honored: false`. A relative or padded path, a directory sent as a report or a missing file: `honored: false` without the path in the reason.
9. **Active design.** Open two NetCrux windows on different designs and, from another product, open "Cross-probe to". Expected: the two NetCrux entries are told apart by their design names, and switching a window's tab updates its name.
10. **Two instances, separately signed.** With a second NetCrux bundle re-signed under its own bundle id (two instances otherwise share one preferences domain), run steps 1 and 6 between the two copies and SimCrux. Expected: as above; each copy keeps its own CXP settings.

**Automation status.** `[Coverage: UNIT_TEST]` — `test/services/remote/cxp/cxp_formal_flow_receive_test.dart` (steps 1 to 5 and 8, the timing-path selection, the per-tab landing, the never-upgraded mapping, `flow.path.highlighted`), `test/services/remote/cxp/formal_flow_names_test.dart` (the name mapping on generate, escaped, `$`-name and VHDL-lowered names, the property location, its containment and its statement reading), `test/features/inspector/widgets/timing_path_inspector_section_test.dart` (the section, its announcement and Dismiss, five locales), `test/features/viewer/widgets/timing_paths_menu_entry_test.dart` (step 7) and `test/features/remote/providers/cxp_active_document_provider_test.dart` (step 9); reachability in `test/static/cross_probe_reachability_test.dart`. Steps 6, 9 and 10 against real SimCrux and two signed bundles stay `[Coverage: MANUAL]`.

### 6.9 Show in Schematic from a source line or range (from 2.1)

**What it does.** A `request_highlight` of kind `source` whose path is a line or a range, `<file>:<line>[-<line>]` (CXP §8.2 since 1.3 rev. 14), selects and frames the cells those lines became: every cell whose Yosys `src` attribute, or the native reader's line numbers, covers one of the lines. A multi-line statement is found from any of its lines; a cell Yosys merged from several statements from any of them. The cells of one module are shown in one scope. `<file>:<line>:<col>` is read as the line. A `file://` URI or a bare path still opens the editor. Free in every edition.

**Setup.** NetCrux with a Yosys-elaborated two-module design open, and a scripted CXP peer.

**Steps.**

1. Send `request_highlight{source, "<project-relative file>:<line>-<line>"}` over two statements. Expected: the cells of both are selected and framed; the ack is honoured.
2. Send the second line of a statement written over two lines. Expected: that statement's cell is selected.
3. Send a line of the submodule's file while the top is shown. Expected: the scope moves into the submodule instance and its cells are selected.
4. Send a comment line, then a file that is not in the design. Expected: `honored: false`, reason "no cell of the open design comes from those lines", the selection unchanged.
5. Send an absolute path outside every open directory, and a path with `..`. Expected: `honored: false`, the reason never repeats the path, nothing is opened.

**Automation status.** `[Coverage: UNIT_TEST]`: `test/services/source_pane/source_range_lookup_test.dart` (span parsing, the lookup on a hand-derived fixture, multi-line and `|`-joined spans, file matching and ambiguity, the native reader's line numbers, the path convention, and the mutation proof of the intersect test) and `test/services/remote/cxp/cxp_source_range_receive_test.dart` (steps 1 to 5, the one-scope rule, undrawn cells left out).

### 6.10 Values from WaveCrux at the waveform cursor (from 2.1)

**What it does.** View > Show Values from WaveCrux draws, on the active tab's schematic, what each wire carries at the time cursor of a WaveCrux window showing the same design's waveform (CXP rev. 13: `notify_cursor`, `request_signal_values`). It is off by default and each tab keeps its own choice. NetCrux follows the most recent cursor of a WaveCrux peer that advertises `request_signal_values` and names this tab's `crux.design_id`; a cursor naming another design, or none, is not followed. It asks for the named nets drawn in the scope on screen, the ones on screen first, at most 256 per request and one request at a time, after the cursor rests. Each value is drawn just above its wire on the label backing, bus values in the radix WaveCrux returned (`'h0f`, `'b0101`, `'o17`, decimal unmarked). The status bar reads "Values from WaveCrux at 41250 ps" with the time WaveCrux's answer names, or "Waiting for a WaveCrux cursor on this design". Free in every edition.

**Setup.** NetCrux and WaveCrux 2.1, CXP on in both. A design in a folder holding its simulation's VCD, open in NetCrux; the VCD open in WaveCrux.

**Steps.**

1. Before turning it on, move the WaveCrux cursor. Expected: no values, no status-bar segment.
2. View > Show Values from WaveCrux. Expected: a screen reader announces "Values from WaveCrux shown"; with a cursor placed, values appear beside the wires and the status bar names the cursor's time. Open a second tab: it shows no values until turned on there.
3. Drag the WaveCrux cursor. Expected: the values follow once it rests; the status-bar time always matches the values drawn.
4. Push into an instance. Expected: the old labels go at once and the new scope's values arrive.
5. A net WaveCrux does not have (a net the netlist renamed): no value is drawn for it. A net whose bits are `x` or `z` shows `x`, `z` or the hex digits with `x`.
6. Quit WaveCrux, or remove its cursor. Expected: every value disappears at once and the status bar reads "Waiting for a WaveCrux cursor on this design".
7. File > Export SVG with values shown. Expected: the SVG has each value beside its wire and the caption "Signal values from WaveCrux at 41250 ps" in its top-left corner. With the toggle off, neither. `netcrux render` never draws values.
8. Locale sweep: the menu item, the announcements and both status-bar texts in en, zh_CN, zh, ja and ko.

**Automation status.** `[Coverage: UNIT_TEST]` — `test/features/waveform_values/waveform_values_session_test.dart` (the hand-written answers drawn with the answer's time, the root sent back, an older answer and an older decline dropped by sequence, a batch for another instant dropped by time with the deliberately broken variants of the decision failing its oracle, the peer leaving clearing at once, `unknown_path`, `ambiguous_path`, `unavailable` and unknown states drawn as nothing, batches of 256 with the on-screen nets first, the value text), `test/features/waveform_values/waveform_values_cxp_test.dart` (over loopback sockets with a fake WaveCrux peer: a cursor on another design not followed, values drawn, the peer stopping clears them, a peer that does not answer the kind not followed), `test/features/waveform_values/waveform_value_targets_test.dart` (which nets, under which paths) and `test/features/waveform_values/waveform_values_toggle_test.dart` (off by default, per tab, the menu entry, the status-bar texts); the export in `test/services/export/svg_exporter_test.dart`. Steps 2, 3 and 6 against a real WaveCrux stay `[Coverage: MANUAL]`.

## 7. Pro extension-point seams (Open Core)

Pro features land in the Pro overlay against extension-point seams defined here in open-core. Each seam needs an entry covering: (a) the open-core default behaves correctly with no Pro overlay loaded; (b) the seam is overridable by a Pro implementation; (c) the dispatch path falls back cleanly when the Pro overlay is not present.

### 7.1 Cone-of-influence extension point — `ConeOfInfluenceService`

**What it does.** Defines the abstract `ConeOfInfluenceService` interface in `lib/domain/interfaces/cone_of_influence_service.dart`, the `coneOfInfluenceServiceProvider` Riverpod provider in `lib/services/schematic/cone_of_influence_service_provider.dart`, and the open-core `NoopConeOfInfluenceService` default. The Pro overlay's `proOverrides` list replaces the default with a concrete `ProConeOfInfluenceService` that performs depth-bounded BFS over the laid-out graph. The workspace screen's action dispatcher invokes the service for `NetcruxAction.showConeOfInfluenceFanin` / `showConeOfInfluenceFanout` and writes the resulting overlay into the active tab's `traceOverlayProvider`.

**Setup.** Open any project in the open-core build (no Pro overlay). Pick a cell in the schematic so a selection exists.

**Steps and expected behavior.**
1. Open the command palette (Ctrl/Cmd+Shift+P) and search for "Cone of Influence". Three actions appear: "Show Cone of Influence (Fan-in)", "Show Cone of Influence (Fan-out)", "Clear Cone of Influence" (labels per the active locale).
2. Activate "Show Cone of Influence (Fan-in)". The dispatch path runs but the open-core `NoopConeOfInfluenceService` returns an empty overlay → no visual change, no error, the canvas paints normally.
3. Activate "Clear Cone of Influence". The cones among the traces on show are removed and a fan-in, fan-out or X-Trace trace beside them stays (idempotent if no cone is on show).

**Tier-gate scenarios.**
- The workspace dispatcher gates these Pro actions through `allowProAction` (via the dispatcher's `_proActionAllowed`), which reads the overridable `betaPeriodProvider` + `licenseTierProvider` (not the compile-time `kBetaPeriod` constant), so both paths below are exercised at runtime by `test/features/workspace/screens/workspace_screen_gating_test.dart`.
- `betaPeriodProvider = true` (beta, current default): the gate short-circuits to admit regardless of tier — the dispatch reaches the no-op service and quietly produces no overlay (correct behavior for open-core).
- `betaPeriodProvider = false` (post-beta), current tier `openCore`: `allowProAction` returns false and the dispatch returns early before calling the service (license gate denies). Same observable result (empty overlay), but for a different reason. A tier whose `featureEquivalent` satisfies Pro (Pro / EDU / Enterprise) admits.

**Edge cases.**
- Empty selection: dispatch returns early before reading the laid-out graph.
- No active tab / empty graph: dispatch returns early.
- Override registration: a `ProviderContainer` with `coneOfInfluenceServiceProvider.overrideWith((_) => fakeService)` resolves to the fake — covered by `test/services/schematic/cone_of_influence_service_provider_test.dart`.

**Automation assessment.** Unit-testable: `NoopConeOfInfluenceService.compute` returns `TraceOverlay.empty` for any input (`test/domain/interfaces/cone_of_influence_service_test.dart`); provider override semantics covered in `test/services/schematic/cone_of_influence_service_provider_test.dart`. Action dispatch wiring is covered indirectly through the action-id / category / required-tier conformance tests (`test/core/shortcuts/netcrux_action_test.dart`). `[Coverage: INTEGRATION_TEST]` — `integration_test/schematic/cone_of_influence_seam_test.dart` boots the real app, seeds a design (Yosys-free), asserts `coneOfInfluenceServiceProvider` resolves to `NoopConeOfInfluenceService`, and dispatches both `compute` and `computeAsync` against a real laid-out graph + selection, asserting `TraceOverlay.empty`. Manual verification: confirm the three actions appear in the command palette in all five locales and the no-op path produces no visible change.

### 7.2 NetcruxAction `requiredTier` extension + action-surface tier badges

**What it does.** Adds `NetcruxActionRequiredTier.requiredTier` (open-core) returning `LicenseTier.openCore` / `LicenseTier.pro` / `LicenseTier.enterprise` per action, and renders that tier on the two action-discovery surfaces per the CLAUDE.md rule:

- **Command palette** — `CommandPaletteDialog` passes a `trailingBuilder` to the cross-suite `CommandPalette` (the `crux_command_palette` package already ships the slot — the earlier "needs a `trailingFor` follow-up" note was stale, corrected 2026-07-16) that renders a `NetCruxFeatureTierBadge(requiredTier: action.requiredTier)` to the right of each Pro/Enterprise row and `null` for open-core rows.
- **Native menu bar** — `DesktopMenuBar` can only emit string labels (no badge widget), so it appends a localized parenthetical suffix via `tierLabelSuffix(action.requiredTier, l10n)` — `" (PRO)"` / `" (ENT)"`, empty for open-core / edu. Suffix text uses the `menuItemTierSuffix` + `tierBadgePro` / `tierBadgeEnterprise` ARB keys (5 locales).

Both surfaces read the single `requiredTier` source of truth; adding a Pro action badges it on both automatically.

**Steps and expected behavior.**
1. Open the command palette and type "Show Cone of Influence (Fan-in)". The row renders a `PRO` chip to the right of its label; the shortcut hint (if bound) renders after it.
2. Type "Open Project". The row renders **no** chip (open-core action).
3. Open the native menu bar. The **View → Show Cone of Influence (Fan-in)** item reads `Show Cone of Influence (Fan-in) (PRO)`; **File → Open Project…** has no suffix. On macOS the suffix appears in the system menu bar; on Windows / Linux in the in-window menu bar.
4. Read `NetcruxAction.showConeOfInfluenceFanin.requiredTier`; expect `LicenseTier.pro`. Read `NetcruxAction.clearConeOfInfluence.requiredTier`; expect `LicenseTier.openCore` (clearing is always available). Show Annotations Panel is Open Core too (§7.5): it carries no badge.
5. In an open-core build (no Pro overlay) during the beta, choose any Pro action — from the palette, the menu, or the inspector's **Go to source** (which carries a `PRO` badge). Expected: a "<action> requires NetCrux Pro." snackbar and nothing else; never silence. Post-beta at the open-core tier the upgrade dialog shows instead. With the Pro overlay installed (`proOverlayInstalledProvider` overridden to true), the action runs.

**Automation assessment.** The gate's four outcomes (open-core action; Pro action without overlay; with overlay; post-beta insufficient tier) in `test/features/workspace/services/pro_action_gate_test.dart`; every opener-backed Pro action explaining itself without the overlay in `test/features/workspace/screens/workspace_screen_gating_test.dart`; the inspector button's badge and gate in `test/features/inspector/widgets/inspector_panel_test.dart`. `requiredTier` mapping fully unit-tested in `test/core/shortcuts/netcrux_action_test.dart` (`NetcruxActionRequiredTier` group). `tierLabelSuffix` unit-tested across all 5 locales in `test/core/shortcuts/action_tier_label_test.dart`. Palette badge (present for a Pro action, absent for a free action, 5-locale sweep) in `test/features/command_palette/widgets/command_palette_dialog_test.dart`. Menu-bar suffix (present for a Pro action, absent for a free action, macOS + Windows + Linux, 5-locale sweep) in `test/features/menu_bar/widgets/desktop_menu_bar_test.dart`.

### 7.4 X-trace extension point — `XTraceService`

**What it does.** Defines the abstract `XTraceService` interface in `lib/domain/interfaces/x_trace_service.dart`, the `xTraceServiceProvider` Riverpod provider in `lib/services/schematic/x_trace_service_provider.dart`, the open-core `NoopXTraceService` default, and the per-tab `xTraceResultProvider` notifier in `lib/features/viewer/providers/x_trace_result_notifier.dart` for surfacing results into the UI. The Pro overlay's `proOverrides` list replaces the default with a concrete `ProXTraceService` that walks backward through the driving cone of the selected net. The workspace screen's action dispatcher invokes the service for `NetcruxAction.showXTrace`, surfaces the result into the per-tab `xTraceResultProvider`, and the `NetcruxAction.clearXTrace` action wipes it.

**Origin reasons.** An `XTraceResult` that ends `foundOrigin` carries `originReason` (`XTraceOriginReason`: `undrivenInput`, `xTiedInput`, `registerWithoutReset`, `noDrivenInputs`) and, for the two pin-level reasons, `originPortId` (`<cell>:<port>`). Both default to `null`, so a service that does not classify its origins still compiles and renders the plain status. `XTraceResultPanel`'s status row shows the reason through `statusLabel`: "Origin reached on this path: undriven input B", "... input A tied to x", "... register with no reset", "... no driven inputs", in all five locales. The walk needs a register's initial value to decide whether it powers up unknown, so `SchematicGraphBuilder` sets `SchematicCell.initValue` from the `init` attribute of the net the cell's output drives.

**Discoverability.** `showXTrace` and `showXTracePanel` declare the `menu` + `palette` surfaces in the action descriptor table (`lib/core/shortcuts/netcrux_action_descriptors.dart`), and the result renders in `XTraceResultPanel`, which opens on its empty state under the no-op service. `clearXTrace` stays visible (clearing is never gated).

**Setup.** Open any project in the open-core build (no Pro overlay). Select a wire / net so a selection exists.

**Steps and expected behavior.**
1. Open the command palette (Ctrl/Cmd+Shift+P) and search for "X-Trace". "Show X-Trace", "Show X-Trace Panel" and "Clear X-Trace" appear (labels per the active locale), "Show X-Trace" with its Pro badge. The same holds for the menu bar.
2. Activate "Show X-Trace" (or a user-assigned keyboard binding — the action is bindable in Settings → Shortcuts). The dispatch path runs but the open-core `NoopXTraceService` returns `XTraceResult.empty` → `xTraceResultProvider` stays in its empty state, no error.
3. Activate "Clear X-Trace". The result is cleared (idempotent if already clear).

**Tier-gate scenarios.**
- The workspace dispatcher gates this Pro action through `allowProAction` (via the dispatcher's `_proActionAllowed`), which reads the overridable `betaPeriodProvider` + `licenseTierProvider` (not the compile-time `kBetaPeriod` constant); both paths below are exercised at runtime by `test/features/workspace/screens/workspace_screen_gating_test.dart`.
- `betaPeriodProvider = true` (beta, current default): the gate short-circuits to admit regardless of tier — the dispatch reaches the no-op service and quietly produces an empty result (correct behavior for open-core).
- `betaPeriodProvider = false` (post-beta), current tier `openCore`: `allowProAction` returns false and the dispatch returns early before calling the service (license gate denies). Same observable result. A tier whose `featureEquivalent` satisfies Pro (Pro / EDU / Enterprise) admits.

**Edge cases.**
- Empty selection: dispatch returns early before reading the laid-out graph.
- No active tab / empty graph: dispatch returns early.
- Override registration: a `ProviderContainer` with `xTraceServiceProvider.overrideWith((_) => fakeService)` resolves to the fake — covered by `test/services/schematic/x_trace_service_provider_test.dart`.

**Automation assessment.** Unit-testable: `NoopXTraceService.trace` returns `XTraceResult.empty` for any input, and result equality covers the origin reason and port (`test/domain/interfaces/x_trace_service_test.dart`); the reason labels for every reason in every locale are covered in `test/features/viewer/widgets/x_trace_result_panel_test.dart`, and `SchematicCell.initValue` in `test/services/schematic/schematic_graph_builder_test.dart`; provider override semantics covered in `test/services/schematic/x_trace_service_provider_test.dart`; `XTraceResultNotifier` state transitions covered in `test/features/viewer/providers/x_trace_result_notifier_test.dart`. Action conformance covered in `test/core/shortcuts/netcrux_action_test.dart`. `[Coverage: INTEGRATION_TEST]` — `integration_test/schematic/x_trace_seam_test.dart` boots the real app, seeds a design (Yosys-free), asserts `xTraceServiceProvider` resolves to `NoopXTraceService`, and dispatches both `trace` and `traceAsync` against a real laid-out graph + selection, asserting `XTraceResult.empty`. Manual verification: confirm the three actions appear in the command palette in all five locales and the no-op path produces no result.

### 7.6 Schematic context-menu extension seam

**What it does.** Adds `SchematicContextMenuExtensionEntry`, `SchematicContextMenuExtensionBuilder`, and the `schematicContextMenuExtensionsProvider` in `lib/features/viewer/widgets/schematic_context_menu_extension.dart`. Modifies the `SchematicContextMenuController.showAt` flow to read the builder list, run each builder against the right-clicked target, and render the returned entries below a divider after the built-in items. The Pro overlay registers a builder via `proOverrides` to inject the "Cross-probe to peer →" entries. Open-core resolves the provider to an empty list — the menu renders only the built-in entries.

**Setup.** Right-click any cell / port / wire / boundary port in the open-core build.

**Steps and expected behavior.**
1. The context menu shows the existing five built-in entries (Copy Path / Trace Fan-in / Trace Fan-out / Find in Hierarchy / Properties). Below a divider, open core adds **Add Annotation…** (and **Show Annotation** on an annotated element), with no tier chip (§7.5).
2. Selecting any built-in entry dispatches as before; no regressions in the existing flow.
3. Overriding `schematicContextMenuExtensionsProvider` with a builder that emits one entry → the menu renders the entry below a `PopupMenuDivider`. Selecting the entry calls its `onTap` closure with the build context + ref.
4. Entries with `enabled: false` render greyed; entries with a tooltip render their tooltip on hover (desktop) — useful for "Cross-probe to peer → (no peers connected)" disabled state.
5. An entry with a `requiredTier` above Open Core renders the tier chip (`NetCruxFeatureTierBadge`, the chip the menu bar and the palette draw) beside its label, at every licence tier. In the Pro build every Pro entry (Show Source for this Element, Show CDC Crossings for This Signal, Trace X Origin and the rest) shows **PRO** before it is clicked.

**Tier-gate scenarios.**

- Provider is open-core; no tier-gating at this layer, and the annotation entries open core registers are free. The Pro overlay's contributed entries themselves can be tier-gated by their `onTap` callback (e.g. consult `FeatureGate.isAvailable` before sending the CXP message).

**Edge cases.**

- Builder returns empty list for a given target → no entry is appended for that target (the divider only renders when at least one extension entry is present).
- Multiple builders registered → entries from each builder are concatenated in registration order. No de-duplication; contributors are responsible for unique ids.

**Automation assessment.** Provider default + override semantics covered by `test/features/viewer/widgets/schematic_context_menu_extension_test.dart`. The open menu (entries below the divider, dispatch, the disabled tooltip, and the tier chip on a Pro and an Enterprise entry but not on an untiered one) is covered by `test/features/viewer/widgets/schematic_context_menu_controller_test.dart`. `[Coverage: WIDGET]`

### 7.5 Annotations — `AnnotationStore`

**What it does.** Annotations are free in every build. An annotation is pinned to a schematic element and has an optional one-line **title** and an optional Markdown **body**; at least one of the two must be filled in. Defines the abstract `AnnotationStore` interface in `lib/domain/interfaces/annotation_store.dart`, the `annotationStoreProvider` / `annotationSnapshotProvider` in `lib/services/session/`, the default `InSessionAnnotationStore` over a per-tab `AnnotationState` notifier, and the `Annotation` domain model. `NetcruxSession` carries an optional `annotations` field so the store round-trips through the `.netcrux` session file; sessions are written at version 2, and version-1 files that carry a `bookmarks` array load each entry as an annotation (name to title, note to body). Two `NetcruxAction` values (`addAnnotation`, `showAnnotationsPanel`) are Open Core. Annotations are added and edited in the **Inspector** (§4.5a; `lib/features/inspector/widgets/annotation_inspector_section.dart`), with no dialog. The inline element picker, the **Annotations** dock tab (bodies rendered as Markdown, rows that reveal their element), the schematic context-menu entries and the annotated-cell badge live under `lib/features/annotations/`; the user-facing description is `docs-site/docs/annotations.md`.

**Setup.** Open the open-core build. Open `fsm_lock` in one tab and any second design (the SoC) in another.

**Steps and expected behavior.**

1. Open the command palette (Ctrl/Cmd+Shift+P) and search for "Annotation". **Add Annotation…** and **Show Annotations Panel** appear, neither with a tier badge, and `View > Show Annotations Panel` and `Tools > Add Annotation…` are in the menu bar. Nothing anywhere mentions bookmarks.
2. In the `fsm_lock` tab, right-click `$procdff$17` and choose **Add Annotation…**. Expected: no dialog; the Inspector comes to the front on `$procdff$17` with a **New annotation** form under **Annotations**, focus in its **Title** field (hint "One line, shown in the Annotations panel"), then **Body (markdown)** and **Author (optional)**, and no tier badge on the form. Press **Add Annotation** under the form with every field empty: the form stays, "Add a title or a body." shows under the body and is announced. Type a title only and press Enter: the annotation is saved and the form becomes its own section.
3. `View > Show Annotations Panel`. Expected: an **Annotations** tab opens in the right dock beside the Inspector; the schematic stays visible and takes clicks; no dialog. The row leads with the title, then `Cell · $procdff$17`. Tab to the row: VoiceOver / NVDA reads the title, the element and, when there is one, the author and the body.
4. Click the **Inspector** tab, then `View > Show Annotations Panel` again. Expected: the Annotations tab comes back to the front. Choose it once more while it is on screen: the tab closes. The tab's **×** closes it too.
5. Select another cell, then click the annotation row (or press Enter on it). Expected: `$procdff$17` is selected on the canvas and brought into view; an annotation made in a child scope opens that scope first. An annotation whose element the design no longer has shows and announces "*title* is not in this design."
6. Switch to the SoC tab. Expected: the Annotations tab lists none of `fsm_lock`'s annotations. Switch back: they are there.
7. In `fsm_lock`, right-click a cell and choose **Add Annotation…**, leave the title empty and write a Markdown body (a first line, then a heading, a list, a link). Expected: the row leads with the body's first line and renders the rest as formatted text below the element line; at detail and mid zoom a round note badge sits on the cell's top-right corner; zoomed out to the overview band it is gone. An annotated pin is badged beside the pin, an annotated boundary port on the port's corner. No other cell changes.
8. Click the badge. Expected: the cell is selected and the **Annotations** tab opens (or comes to the front) scrolled to that note, which flashes briefly. Right-click the annotated cell: the menu has **Show Annotation**, which does the same; an unannotated cell has no such entry. Shift+F10 on the selected cell reaches the same entry from the keyboard.
9. Edit Annotation from a row's `…` menu: the element is selected and the Inspector comes to the front with focus in that annotation's **Title**; the form shows the title and body. **Save** keeps the id, `createdAtMillis` and module name, and clearing the title leaves an untitled annotation; **Revert** restores the stored text. A note on a scope offers no Edit (the Inspector shows elements). Delete removes the row immediately.
10. Save each tab's session (`Save Session As…`), close both tabs, and open each session. Expected: each tab gets back its own annotations, titles included, and the badges reappear; neither tab gains the other's. The file carries `"version": 2` and no `bookmarks` key; a session with no annotations has no `annotations` key.
11. Open `test/fixtures/session/legacy_bookmarks_v1.netcrux` (a version-1 session with two bookmarks and one annotation; its source path does not resolve, so the tab reports the elaboration error). Expected: the annotations load regardless, three of them in the Annotations tab: **State register** (body "Check the reset value"), **Unlock input** (no body) and the untitled note. Saving again writes version 2, three `annotations` and no `bookmarks`. A version-1 bookmark carrying `colorHex` loads the same way, the colour dropped.
12. With nothing selected, choose **Add Annotation…** from the command palette: the inline element picker opens (a searchable list of the cells, boundary ports and wires in the scope); picking an element selects it and opens the Inspector's New annotation form; Cancel adds nothing.
13. With an annotation draft half typed, click another cell. Expected: the Inspector keeps showing the first cell, says "Apply or revert the changes to Cell *name* to follow the selection." and announces it; **Add Annotation**, **Save**, **Discard** or **Revert** lets it follow the selection again. Switch to the Annotations tab and back: the typed text is still there. In a collaborative session the room shows "is writing a note" from the first keystroke until the draft is saved, discarded or the tab is closed; another participant's note shows as read-only rows in the Inspector.

**Tier-gate scenarios.**
- None. `addAnnotation` and `showAnnotationsPanel` return `LicenseTier.openCore` from `requiredTier` and have no `gatedFeature`, so `tier.gate_hit` can never carry an annotation, post-beta at the open-core tier included: no upgrade dialog, no "requires NetCrux Pro" snackbar. Covered at runtime by `test/features/workspace/screens/workspace_screen_gating_test.dart`.
- The web viewer is Open Core, so the actions are offered there too; entries live for the page's lifetime and there is no session file to save them to.

**Edge cases.**
- Sessions with no `annotations` key load cleanly; the list defaults to empty.
- Malformed entries in a session file, in `annotations` or a version-1 `bookmarks` array, are silently dropped (`Annotation.fromJson` / `Annotation.fromLegacyBookmarkJson` return `null`); the rest of the session loads correctly. A version other than 1 or 2 is rejected with a snackbar.
- Unknown `targetKind` strings are treated the same way — forward-compatible with future kind additions.
- A title is folded onto one line and trimmed on save and load; a blank title is no title. A title-only annotation is written with an empty `body`.
- Override registration: a `ProviderContainer` with `annotationStoreProvider.overrideWith((_) => fakeStore)` resolves to the fake — covered by `test/services/session/annotation_store_provider_test.dart`.
- Unapplied edits are never discarded silently: Escape returns focus to the canvas and keeps the draft held in the Inspector. Closing and re-opening the dock tab keeps the entries.
- Cleared title / author fields on edit persist as `null`. The form constructs the new entry explicitly rather than using `copyWith`.
- Element ids are module-local, so new entries record the module of the scope they were made in (`moduleName`). A badge paints, and *Show Annotation* appears, only in scopes of that module; an entry without a module (written before it was recorded) matches by id in any scope, and its row reveal tries the scope on screen first, then every module by exact name.
- Net and scope annotations get no badge; they are listed in the Annotations tab only, and a row click still reveals them.
- A *Show Annotation* request for an annotation deleted before the tab opened is dropped, not left pending.
- Same-id add overwrites the existing entry (last-write-wins). Update / remove on an unknown id is a silent no-op.
- Command-palette Add Annotation with no context-menu target resolves the ACTIVE TAB's state: the opener reads `selectedElementProvider` from the active tab's container (not the root ref), then falls back to the inline element picker mounted inside that tab. Manual check: open a design in tab A, select a cell, open a second tab B, switch back to A, invoke Add Annotation from the command palette; the Inspector opens a New annotation form on A's selected cell. Covered by `test/features/annotations/services/annotation_actions_test.dart`.
- `annotation.added` is recorded, with no properties, when a new annotation is added from the Inspector, and not when it is discarded; nothing about the annotation itself is reported.

**Automation assessment.** Domain-model round-trip, title rules, the legacy reader and equality covered by `test/domain/models/annotation_test.dart`. Session round-trip, version handling, the real version-1 fixture and mixed valid + malformed entries covered by `test/domain/models/session/netcrux_session_test.dart`. Store semantics by `test/services/session/in_session_annotation_store_test.dart`; the interface's inert implementation by `test/domain/interfaces/annotation_store_test.dart`. Provider default, override and watcher notification by `test/services/session/annotation_store_provider_test.dart`. Per-tab scoping, and the fixture opened and resaved through `SessionController`, by `test/features/annotations/annotation_per_tab_scope_test.dart`. Picker and panel (every locale) by `test/features/annotations/widgets/`; the Inspector's annotation forms (every locale, add, empty error, save, revert, read-only notes, the held draft across a selection move and a dock tab switch, Escape, the writing presence) by `test/features/inspector/widgets/annotation_inspector_section_test.dart`; the openers, target resolution and telemetry by `test/features/annotations/services/`; the context-menu entries by `test/features/viewer/widgets/annotation_menu_entries_test.dart`; the dock tab and row reveal end to end by `test/features/annotations/annotation_dock_test.dart`. Action conformance covered in `test/core/shortcuts/netcrux_action_test.dart`. `[Coverage: INTEGRATION_TEST]` — `integration_test/session/annotation_session_round_trip_test.dart` boots the real app, seeds a design (Yosys-free), adds a titled and an untitled annotation through the store, saves a session, clears the store and reopens through `SessionController.openByPath`, asserting both survive. Manual verification: steps 2, 3, 5, 7 and 8 on screen in all five locales and on all six colour presets, and a screen-reader pass over the Annotations tab.

### 7.3 NetcruxLicenseBadgeStrings adapter + NetCruxFeatureTierBadge / NetcruxEducationalBadge wrappers

**What it does.** Bridges the cross-suite `package:crux_license` `FeatureTierBadge` and `EditionBadge` widgets to the open-core ARB-backed `L10N` class. `NetcruxLicenseBadgeStrings(l10n)` implements `LicenseBadgeStrings`; the `NetCruxFeatureTierBadge` / `NetcruxEducationalBadge` wrappers in `lib/shared/widgets/` construct the adapter from `BuildContext` so callers don't have to.

**Steps and expected behavior.**
1. Render `NetCruxFeatureTierBadge(requiredTier: LicenseTier.pro)` inside a `MaterialApp` with locale `en`. Expect the chip text `PRO`. Repeat for zh_CN, zh, ja, ko — chip text is `PRO` everywhere (label is intentionally untranslated) but the screen-reader semantic phrase is localized (Pro 等级功能 / Pro ティア機能 / Pro 등급 기능).
2. `NetCruxFeatureTierBadge(requiredTier: LicenseTier.openCore)` / `LicenseTier.edu` collapses to `SizedBox.shrink` (no chip).
3. `NetcruxEducationalBadge(tier: LicenseTier.edu)` renders the localized EDU chip. All other tiers collapse to `SizedBox.shrink`.

**Automation assessment.** Locale sweep tests in `test/shared/widgets/netcrux_{tier,educational}_badge_test.dart` and `test/core/license/netcrux_license_badge_strings_test.dart`.

### 7.7 Custom cell symbols seam — `CustomCellSymbolRegistry` + `CellBodyPainterFactory`

**What it does.** Defines the abstract `CustomCellSymbolRegistry` interface in `lib/domain/interfaces/custom_cell_symbol_registry.dart`, the `customCellSymbolRegistryProvider` / `customCellSymbolSnapshotProvider` in `lib/services/custom_cell_symbols/`, the open-core `NoopCustomCellSymbolRegistry` default, and the renderer-side `CellBodyPainterFactory` typedef + `cellBodyPainterFactoryProvider` in `lib/features/viewer/symbols/`. Adds the `CustomCellSymbol` / `PortAnchor` / `CustomCellSymbolMatch` value types plus four `NetcruxAction` values (`openSymbolManager`, `importSymbolFromSvg`, `editSymbolForCurrentInstance`, `removeSymbolForCurrentInstance`) with the matching opener seams in `lib/services/custom_cell_symbols/custom_cell_symbol_openers.dart`. The Pro overlay's `proOverrides` replaces the registry default with a `ProCustomCellSymbolRegistry` (per-project + per-user disk storage) and the factory default with one that consults the registry snapshot to return SVG-rendering painters.

**Setup.** Open the open-core build (no Pro overlay). Open any project so a schematic is rendered.

**Steps and expected behavior.**
1. Open the command palette and search for "Symbol". Four actions appear under the Tools category: "Open Custom Cell Symbol Manager…", "Import Symbol from SVG…", "Edit Symbol for This Module…", "Remove Custom Symbol for This Module" (labels per the active locale). Each is dispatched through the no-op opener provider and produces no UI change in open-core.
2. The schematic continues to render every cell with its built-in `painterFor(cell.kind)`. The `customCellSymbolSnapshotProvider` resolves to the empty map; `cellBodyPainterFactoryProvider` resolves to `defaultCellBodyPainterFactory`, which returns `painterFor(cell.kind)` for every cell.
3. Save a session — no `customCellSymbols` key appears in the JSON (the no-op registry has no on-disk state to round-trip).

**Tier-gate scenarios.**
- The workspace dispatcher gates these Pro actions through `allowProAction` (via the dispatcher's `_proActionAllowed`), which reads the overridable `betaPeriodProvider` + `licenseTierProvider` (not the compile-time `kBetaPeriod` constant); both paths below are exercised at runtime by `test/features/workspace/screens/workspace_screen_gating_test.dart`.
- `betaPeriodProvider = true` (beta, current default): the gate short-circuits to admit regardless of tier — the dispatch reaches the no-op openers and quietly does nothing.
- `betaPeriodProvider = false` (post-beta), current tier `openCore`: `allowProAction` returns false and the dispatch returns early before calling the opener (license gate denies). Same observable result. A tier whose `featureEquivalent` satisfies Pro (Pro / EDU / Enterprise) admits.

**Edge cases.**
- Overriding `customCellSymbolRegistryProvider` with a fake that emits via `changed` → `customCellSymbolSnapshotProvider` re-emits a fresh map; the schematic canvas repaints. Covered by `test/services/custom_cell_symbols/custom_cell_symbol_registry_provider_test.dart`.
- Overriding `cellBodyPainterFactoryProvider` with a fake factory that returns a custom painter for `cell.type == 'my_alu'` → the schematic uses the custom painter for matching cells and falls back to the default for others. Covered by `test/features/viewer/symbols/cell_body_painter_factory_test.dart`.
- `CustomCellSymbol.fromJson` tolerates missing optional fields, unknown enum values, and malformed port-anchor entries — covered in `test/domain/models/custom_cell_symbol/`.
- **Symbol-shaped layout.** `cellSymbolGeometriesProvider` (`lib/services/custom_cell_symbols/cell_symbol_geometry_provider.dart`) turns the snapshot into value-equal `CellSymbolGeometries`: each symbol's aspect from its SVG `viewBox` (or `width`/`height`, else the declared size), clamped to 1:5..5:1, plus its anchors. `currentLaidOutGraphProvider` passes them to `ElkLayoutService.layout`, and `buildElkInput` gives a matching cell a `FIXED_POS` node of that aspect, `32 + 10 × pins` tall on the busier vertical face, with each anchored pin on its anchor's face at the anchor's position (pins that crowd are spread to a 10-unit pitch, clear of the corners) and unanchored pins on their direction's face. Cells and designs without a symbol produce the same ELK input, byte for byte, so the parity references and their fingerprints do not move. Covered by `test/services/layout/symbol_cell_layout_test.dart` (native engine) and `test/services/custom_cell_symbols/cell_symbol_geometry_provider_test.dart`.
- **Label and pin names.** `LaidOutGraph.symbolCells` lists the symbol-laid-out cells with the pins an anchor names exactly (`symbolCellAnchoredPorts`, by name only). At the detail band the painter draws those cells' instance name outside the node (below, or above when a cell or module port sits below) after the wires, on a backing, and names each listed pin just inside the drawing on the pin's face. Ordinary cells keep the centred label. Covered by `test/features/viewer/rendering/schematic_symbol_cell_test.dart` and `test/features/project/providers/current_laid_out_graph_provider_test.dart`. In open core the geometry is always empty, so nothing changes on screen.

**Automation assessment.** Domain-model round-trip + equality covered by `test/domain/models/custom_cell_symbol/{port_anchor,custom_cell_symbol,custom_cell_symbol_match}_test.dart`. NoopRegistry no-op semantics covered by `test/domain/interfaces/custom_cell_symbol_registry_test.dart`. Provider default + override semantics covered by `test/services/custom_cell_symbols/custom_cell_symbol_registry_provider_test.dart` and `test/services/custom_cell_symbols/custom_cell_symbol_openers_test.dart`. Renderer factory default + override covered by `test/features/viewer/symbols/cell_body_painter_factory_test.dart`. Action conformance covered in `test/core/shortcuts/netcrux_action_test.dart`. `[Coverage: INTEGRATION_TEST]` — `integration_test/custom_cell_symbols/custom_cell_symbol_seam_test.dart` boots the real app, seeds a design (Yosys-free), asserts `customCellSymbolRegistryProvider` resolves to `NoopCustomCellSymbolRegistry`, and dispatches `lookup` / `listAll` / `addOrUpdate` / `remove` against a real seeded module type (`cpu`), asserting empty results and a `changed` stream that never emits. Manual verification: confirm the four actions appear in the command palette in all five locales and the no-op path produces no visible change in the schematic.

### 7.8 Crossing overlay seam: `schematicCrossingOverlayProvider` paints wires and cells

**What it does.** `SchematicCrossingOverlay` in `lib/services/schematic/schematic_crossing_overlay_provider.dart` is the record the Pro CDC and reset-domain panels publish when a crossing is selected. Besides the source, destination and intermediate cell ids, it carries `netIds`: the Yosys net ids of the crossing net, one per bit of a bus. The painter (`_paintCrossingOverlay` in `lib/features/viewer/rendering/schematic_painter.dart`) strokes every laid-out wire whose `EdgeRoute.netId` is in that set in the overlay's severity colour, the same net-id match a wire selection uses, then outlines the named cells. `netIds` defaults to empty, so an overlay built without it paints exactly what it did before. Open Core resolves the provider to `null` and paints nothing extra.

**Setup.** Open Core build: nothing to set up, the seam is inert. The visible behaviour needs the Pro overlay, whose own verification guide carries the CDC and reset-domain steps.

**Steps and expected behavior.**
1. Open Core: open `examples/cdc-capture/cdc-capture.netcrux-project` and select the `sample_a` wire. Expected: the normal selection glow on its 8 strands and no red overlay (no Pro overlay publishes one).
2. Pro: run CDC on the same project and select `sample_a` in the CDC panel. Expected: its source and capture registers and the 8 bus wires paint red.

**Edge cases.**
- A net-only overlay (no cell ids, some `netIds`) is not empty and paints its wires.
- Net ids with no laid-out edge in the current scope paint nothing.
- A wire that is both selected and in the overlay shows the severity colour, because the overlay pass runs after the edge pass.

**Automation assessment.** `[Coverage: UNIT]`. Record equality, hash and emptiness with `netIds`: `test/services/schematic/schematic_crossing_overlay_provider_test.dart`. Painter: `test/features/viewer/rendering/schematic_painter_test.dart` group "crossing overlay wires" (every strand of the named net takes the severity colour, an unrelated net does not, an overlay with no `netIds` draws no extra paths), plus the existing "crossing overlay paint cost" group. Step 2 is covered on the real `cdc_capture` elaboration by the Pro overlay's own tests.

### 7.9 Diff pane seam: row labels, exact-name selection, row click reveals, the compact button

**What it does.** The `DiffPane` is the change list the Pro Netlist Diff View mounts; the pane, its row label and the address parser are Pro overlay code. Its pieces:

- `DiffElementAddress` splits a row path (`<module>.<cell>:cell`, `<module>:net:<net>`, `<module>.<port>`, `<module>:module`) into module and element name at the module boundary, so a Yosys-generated name such as `$add$/src/counter.v:14$3` stays whole. Splitting on the last dot is what made Show in Schematic look for a cell named `v:14$3`.
- `DiffRowLabel` shows a generated cell as its type and `file:line` (from the row's `sourceLocation`, else from the name), and a generated net the same way plus the pin it was named after: `$add$/src/counter.v:15$5_Y` reads `$add  counter.v:15  (Y)`. Yosys escapes a space or other unprintable character in a source path as `$` and two hex digits (`Getting$20Started`); the label decodes those escapes inside the path and never reads their `$` as a separator. The full path, the comparison-side name and the `src` are in the row tooltip. A user-named element shows its name over its path, as before.
- Clicking a row is the primary reveal: it selects the row and hands the host that row's own `ElementChange` (never one looked up again by index). The row's Show in Schematic button does exactly the same. Clicking the active row again shows it again.
- The button is a compact icon button (`Icons.center_focus_strong`) at the row's end with the tooltip "Show in Schematic"; the label joins the icon only when the row content is at least `DiffPane.showInSchematicLabelMinWidth` (400 px) wide. The name column is the one that gives way: it truncates with an ellipsis and the button keeps its place.
- The schematic shows the baseline, so an **Added** row's button is disabled, wrapped in a tooltip from `diffPaneShowInSchematicComparisonOnly`, at every width.
- `AnalysisSelectionProbe` gains exact-name methods: `revealCellIn` (navigate, select, reveal), `revealNetIn` (select every drawn strand, reveal the driver), `selectPortIn` and `enterModule`. They take the module and the name separately and never split the name.

`DiffPaneState.filteredChanges` lists the groups in display order (added, removed, modified, unchanged), so the footer arrows and `Navigate → Next Diff` walk the list as shown. `ElementChange` carries two display-only fields, `sourceLocation` and `comparisonName`, round-tripped through JSON.

**Setup.** Open Core build: the diff actions show the "requires NetCrux Pro" notice and no pane mounts. The visible behaviour needs the Pro overlay, whose verification guide carries the end-to-end steps on the gray_counter pair.

**Steps and expected behavior.**
1. Open Core: `File → Load Comparison Netlist…`. Expected: the Pro notice, no pane.
2. Pro: follow the Netlist Diff View steps in the Pro verification guide. Expected: generated cell rows read `$add  gray_counter.v:15` and net rows `$add  gray_counter.v:15  (Y)`, also from a folder whose name has spaces; an Added row's button is disabled with the tooltip "This element exists only in the comparison netlist."; clicking a Removed row, or its button, makes it the active row and selects and centers exactly its cell.
3. Pro: drag the right pane narrow (about 300 px). Expected: every row still ends in the target icon button, inside the pane; long names end in an ellipsis; hovering the icon shows "Show in Schematic".
4. Pro: select a Removed net row so a wire is selected, then click the Modified module row (`gray_counter`). Expected: the wire's selection clears, and the view fits the whole module.

**Edge cases.**
- A path of another shape parses to null and Show in Schematic does nothing.
- A location inside Yosys's own sources (`proc_dff.cc:220`) is not shown as a design location.
- A source path containing spaces still shortens to its file name, whether it comes from `src` (raw spaces) or from a generated name (`$20`); an escape in the file name itself is decoded too.
- A generated name of another shape (`$auto$proc_dff.cc:220:proc_dff$13`, `$procdff$12`, `$0\gray[7:0]`) keeps the earlier display.

**Automation assessment.** `[Coverage: UNIT]` and `[Coverage: WIDGET]`. `test/domain/models/diff/element_change_test.dart` (the two new fields), `test/features/diff/providers/diff_pane_state_provider_test.dart` (display order), `test/features/viewer/services/analysis_selection_probe_test.dart` group "exact-name probes". The address, row label and pane tests are in the Pro overlay. Step 2 is covered on real Yosys elaborations by the Pro overlay's tests.

### 7.10 Source pane seam: the Source dock tab, sideways scroll, the highlight kept in view

**What it does.** The RTL source pane is a tab in the right dock, not a modal window. Three pieces of that are open core:

- `AnalysisPanelKind.source` (`lib/domain/models/analysis/analysis_panel_kind.dart`) is the dock kind the Pro overlay opens for the source pane. `NetcruxRightDock` (`lib/features/workspace/widgets/netcrux_docks.dart`) labels its tab **Source** (`dockTabSource`, all five locales) with the `Icons.code` icon, and gives it a × like every other analysis tab. As with the other kinds, an Open Core build never lists it: there is no Pro panel builder.
- `SourcePane` lays the code out at its longest line's width and scrolls it sideways inside the view when the pane is narrower, so a dock at its default width shows a long line in full instead of clipping it. The vertical scrollbar stays on the pane's edge. A new navigation resets the sideways scroll to the line numbers.
- `CruxDock` rebuilds a tab's body each time the tab comes to the front, after the original jump to the line was acknowledged. With no pending scroll, `SourcePane` centres the first highlighted line again, so switching to the Inspector tab and back does not drop the reader at line 1.

**Setup.** Open Core build: the source-pane actions show the "requires NetCrux Pro" notice and no tab opens. The visible behaviour needs the Pro overlay, whose verification guide carries the end-to-end steps.

**Steps and expected behavior.**
1. Open Core: `View → Show RTL Source Pane`. Expected: the Pro notice, no Source tab.
2. Pro: right-click a cell and choose **Show Source for this Element**. Expected: a **Source** tab opens in the right dock beside the Inspector, the line is highlighted and centred, and the schematic stays visible and clickable.
3. Pro: drag the right dock narrow (about 300 px) with a file whose lines are longer than the pane. Expected: the code scrolls sideways inside the pane; the breadcrumb, header and status bar stay at the pane's width.
4. Pro: click the **Inspector** tab, then the **Source** tab. Expected: the highlighted line is in view again.

**Edge cases.**
- Lines shorter than the pane leave nothing to scroll sideways.
- A tab character is counted as four characters when sizing the code, so a tab-indented line is not clipped at its end.

**Automation assessment.** `[Coverage: WIDGET]`. `test/features/workspace/widgets/netcrux_right_dock_test.dart` (the Source kind docks as its own closable tab; every analysis tab is labelled in all five locales). The pane's own tests and steps 2 to 4 are covered by the Pro overlay's tests.

### 7.11 Switching-activity colors seam: clocks apart, rank normalization, a ramp per canvas brightness, the legend

**What it does.** The open-core activity models decide what the Pro switching-activity heatmap paints, so the schematic and the heatmap list color every net alike:

- `NetActivity.isClock` (`lib/domain/models/activity/net_activity.dart`) marks a net the analyzer identified as a clock. A clock is left out of the range the other nets are normalized against and scores 1.0. JSON writes the flag only when it is set.
- `ActivityNormalization.rank` is the default of `ActivityAnalysisOptions`: the distinct transition counts of the data nets are spaced evenly over `[0.0, 1.0]`, so equal counts score alike and every level of activity gets its own color. Unknown JSON tags now parse to `rank`.
- `ActivityColorScheme` (`lib/domain/models/activity/activity_color_scheme.dart`) has one ramp per canvas `Brightness` (`stops`, `colorForScore(score, brightness)`). Every color on a ramp is at least 3:1 against the canvas of every built-in theme of that brightness, and the coldest is at least 2:1 and a clear hue step from the theme's uncolored wire. `clockColor` is one magenta for every clock in every scheme; `colorForNet` returns it for a clock and the ramp color otherwise.
- `activityCanvasBrightnessProvider` (`lib/services/schematic/net_activity_color_override_provider.dart`) is the active preset's brightness, the one input both the Pro override map and the pane pick their ramp by.
- The schematic painter (`_paintEdges` in `lib/features/viewer/rendering/schematic_painter.dart`) draws colored wires at 2 px against 1.2 px for an uncolored one, and while an override map is present a wire missing from it paints at `ActivityColorScheme.uncoloredWireOpacity` (25 %), so no colored wire, a Grayscale gray included, reads as an uncolored one.
- `ActivityHeatmapPane` draws a legend under its header (**Least active**, the ramp, **Most active**, and **Clock** with an explaining tooltip when the result holds a clock), paints each row's bar in `colorForNet`, and tags clock rows **Clock**. The four legend strings are in all five locales.

**Setup.** Open Core build: the activity actions show the "requires NetCrux Pro" notice and no pane mounts. The visible behaviour needs the Pro overlay, whose verification guide carries the end-to-end steps on `fsm_lock` with `fsm_pass.vcd`.

**Steps and expected behavior.**
1. Open Core: `Tools → Run Switching Activity Analysis`. Expected: the Pro notice, no pane.
2. Pro: follow the switching-activity steps in the Pro verification guide. Expected: `clk` paints magenta and is tagged **Clock** in the list; `mode`, `rst_n` and `done`, `start` and `state` (three activity levels) paint three clearly different colors, none of them close to an uncolored wire; the legend strip shows the scheme's ramp.
3. Pro: switch to Crux Light. Expected: the warm colors darken (teal, amber, brick red in Red-Blue) and stay readable on the white canvas; the legend and the rows switch with the wires.

**Edge cases.**
- A result without a clock shows no **Clock** legend entry.
- With the coloring cleared (`View → Clear Activity Coloring`), every wire returns to full opacity.
- A JSON result written before the flag existed loads with every net a data net.

**Automation assessment.** `[Coverage: UNIT]` and `[Coverage: WIDGET]`. `test/domain/models/activity/activity_color_scheme_test.dart` (control points per brightness, clamping, `colorForNet`, and group "legibility on every built-in theme": every sampled ramp color at least 3:1 on the canvas of all six presets, the coldest at least 2:1 and delta-E 20 from the uncolored wire, every sampled color at least 1.5:1 and delta-E 20 from the faded uncolored wire, cold, middle and hot at least delta-E 20 apart, the clock color at least 3:1 on every canvas and delta-E 30 from every ramp color and the uncolored wire), `test/domain/models/activity/net_activity_test.dart` (clock flag round trip), `test/features/viewer/rendering/schematic_painter_test.dart` group "activity coloring wires" (a colored wire is wider than an uncolored one; an uncolored wire fades only while a map is present). The rank default, the pane's bars and legend, and step 2 on the real `fsm_lock` elaboration are covered by the Pro overlay's tests.

### 7.12 Annotations: the dock tab, module names, the annotation badge

**What it does.** Docking the Annotations panel and badging annotated elements on the schematic:

- `AnalysisPanelKind.annotations` (`lib/domain/models/analysis/analysis_panel_kind.dart`) is the dock kind for the panel, which `NetcruxRightDock` builds itself (`lib/features/workspace/widgets/open_core_analysis_panels.dart`). It labels it **Annotations** (`dockTabAnnotations`, `Icons.sticky_note_2_outlined`), all five locales, with a ×.
- `Annotation` carries an optional `moduleName`, the module of the scope the element was annotated in, written as `moduleName` and absent when unknown.
- `schematicAnnotationMarkersProvider` (`lib/services/schematic/schematic_annotation_markers_provider.dart`) publishes the annotated cells, pins and boundary ports of the scope on the canvas. Its root-scope instance is `null`; each tab's override list re-binds it from that tab's annotations. The painter draws a note badge (a disc in the theme's secondary colour with three short lines, ringed in the canvas background) centred on the top-right corner of each marked cell, beside a marked pin and on a marked boundary port's corner, in the mid and detail bands only. `AnnotationBadgeLayout` (`lib/features/viewer/rendering/annotation_badge_layout.dart`) places the badges for both the painter and the click test.
- A left click on a badge selects the element and calls `showAnnotationForTargetOpenerProvider`, which opens the Annotations tab at the element's note, instead of the ordinary click.

**Setup.** Open Core build with a design open. With no annotations nothing publishes markers, so the canvas is unchanged.

**Steps and expected behavior.**
1. Open a design with no annotations and compare the schematic with the previous release at overview, mid and detail zoom. Expected: no difference; no badge anywhere.
2. Annotate a cell. Expected: a round note badge on the cell's top-right corner at detail and mid zoom, none at overview zoom. Click it: the Annotations tab opens at that note.

**Edge cases.**
- A marker naming an element that is not on the current layout places no badge.
- Net and scope annotations put no badge on the canvas; they have no corner to sit on.
- With no markers the canvas issues exactly the same draw calls as without the seam, so the painter goldens do not move.

**Automation assessment.** `[Coverage: UNIT]` `[Coverage: WIDGET]`. `test/domain/models/annotation_test.dart` (`moduleName` round trip), `test/domain/models/session/netcrux_session_test.dart`, `test/services/schematic/schematic_annotation_markers_provider_test.dart`, `test/features/viewer/rendering/annotation_badge_layout_test.dart` (corner rule for cells, pins and boundary ports, bands, hit test, 3:1 contrast of disc and glyph on all six presets), `test/features/viewer/rendering/schematic_annotation_badge_paint_test.dart` (an annotated cell only, mid and detail but not overview, an unchanged pass with no markers), `test/features/viewer/widgets/schematic_gesture_handler_test.dart` (a badge click opens the note and selects; the body away from the badge only selects) and `test/features/workspace/widgets/netcrux_right_dock_test.dart` (the kind docks as a closable tab, labelled in all five locales).

### 7.13 Analysis selection probe: an instance path names one scope

**What it does.** `AnalysisSelectionProbe.selectCell` and `selectNet` (`lib/features/viewer/services/analysis_selection_probe.dart`) are the row-click bridge every analysis panel uses. A module instantiated twice has two scopes with the same cell and net names, so a module-qualified path cannot say which one a row means. A path whose qualifiers are instance names from the top now resolves to exactly that scope: `u_sync.meta` for a net, `top.u_sync.ff1` for a cell (the top module's name in front is optional). That match outranks the current scope. Bare names and module-qualified names (`sync.meta`) resolve as before: the current scope first, then the first scope of the named module, then any scope.

**Setup.** Open Core build: the probe is reached from the Pro analysis panels, so the visible behaviour needs the Pro overlay, whose verification guide carries the hierarchical CDC steps.

**Steps and expected behavior.**
1. Pro: open a design that instantiates one module twice in different clock domains (the Pro overlay's hierarchical CDC fixture, `hier_reused_bits.v`) and run CDC. Click the `flag_a` crossing. Expected: the view stays in the top scope with `flag_a` selected. Push into `u_raw_dst`, then click the crossing row again. Expected: the view returns to the top scope and selects `flag_a` there.

**Edge cases.**
- A path whose qualifiers are not instance names (`sync.meta`) falls through to the module-qualified walk.
- A top-qualified path with no instance segments (`top.u_src`) names the top scope.
- An instance path whose leaf is absent from that scope falls through to the earlier order.

**Automation assessment.** `[Coverage: UNIT]`. `test/features/viewer/services/analysis_selection_probe_test.dart` group "instance paths" (a net path and a top-qualified cell path pick the second of two instances of one module, and an instance path outranks the current scope), plus the existing "selectCell" and "selectNet" groups for the module-qualified and bare forms.

### 7.14 CDC pulse risk: the crossing model field and the row's explanation

**What it does.** `CdcCrossing.pulseRisk` (`lib/domain/models/cdc/cdc_pulse_risk.dart`) marks a crossing whose source is a one-cycle pulse the destination clock can miss: `destinationSlower` when the netlist shows the destination clock is divided down from the source clock, `clockRatesUnknown` when the netlist does not relate the two clocks. It is null for every other crossing and is left out of the JSON when null, so older results and fixtures read unchanged; an unknown tag reads as `clockRatesUnknown`. `CdcCrossing.severityWithPulseRisk` applies the rule the Pro analyzer uses: a pulse risk raises an **Info** crossing to **Warning** and never lowers a severity. `CdcAnalysisPane` shows the explanation under the row's subtitle in plain words, naming the signal and both clocks, with the fix (stretch the pulse to at least two destination cycles, a toggle synchronizer, or a request and acknowledge handshake). The analysis that sets the field is the Pro overlay's.

**Setup.** Open Core build for the model and the pane; the visible behaviour needs the Pro overlay, whose verification guide carries the `cdc_capture` steps.

**Steps and expected behavior.**
1. Pro: open `examples/cdc-capture/cdc-capture.netcrux-project` and run CDC. Expected: the `req_a` row (clk_a to clk_b) carries the amber warning icon and, under its `Single-bit · 2-flop sync · High confidence` subtitle, the sentence that begins "req_a is a one-cycle pulse in clk_a. The netlist does not say how fast clk_b runs compared with clk_a" and ends with the fix. Switch the language to each of the other four locales: the explanation is translated, and `req_a`, `clk_a` and `clk_b` appear in it unchanged.

**Edge cases.**
- A crossing with no pulse risk shows no explanation line.
- A long explanation wraps; the signal name and the subtitle still end in an ellipsis when the pane is narrow.

**Automation assessment.** `[Coverage: UNIT]` `test/domain/models/cdc/cdc_crossing_test.dart` (round-trip with and without the field, the unknown-tag reading, `severityWithPulseRisk` over every kind, status and risk). `[Coverage: WIDGET]` the Pro overlay's pane tests, group "pulse risk" (the exact English text of both risks, no line on the other rows, all five locales with the names intact and no em dash). The look in a narrow pane is `[Coverage: MANUAL]`.

### 7.15 Slack overlay seams: the per-cell color map, the toggle, the dock tab

**What it does.** Three open-core pieces carry the Pro slack overlay, which colors the registers of an implementation run by the worst slack the run states:

- `cellColorOverrideProvider` (`lib/services/schematic/cell_color_override_provider.dart`) is a seam of its own beside the net map the activity heatmap owns, so coloring cells never fades or recolors a wire. A `Map<String, Color>?` keyed by `SchematicCell.id`. The painter draws each named cell with a translucent fill and a stroked outline in its color (two marks, so color alone does not set the cell apart), after the cells, wires and boundary ports and before the crossing overlay, in every LOD band. Open core resolves it to `null` and the pass is skipped, so ordinary rendering issues exactly the same draw calls as before.
- `NetcruxAction.toggleSlackOverlay` (View, **Show Slack Overlay**, `NetcruxGatedFeature.slackOverlay`, token `slack_overlay`) is Pro. It stays enabled and badged wherever it is listed; a denied tier opens the upgrade dialog and records `tier.gate_hit`, and a build without the overlay says it requires NetCrux Pro. `toggleSlackOverlayOpenerProvider` (`lib/services/flow/slack_overlay_opener.dart`) is null in open core.
- `AnalysisPanelKind.slack` is the dock kind, labelled **Slack** (`dockTabSlack`) in all five locales, a Pro panel like the other analyses.
- `FileOpenService.pickTimingReport` and `pickFlowRunFolder` are the pickers the overlay opens a run with.
- `flow.overlay.opened` is in the telemetry catalog with no properties; the overlay records it when a run is opened.

**Setup.** Open Core build with a design open. The visible behaviour needs the Pro overlay, whose verification guide carries the end-to-end steps.

**Steps and expected behavior.**
1. Open Core, any design: `View → Show Slack Overlay`. Expected: the badge beside the item, and the notice that it requires NetCrux Pro. No panel, no dialog during the beta; after the beta, with a licence that does not admit it, the upgrade dialog.
2. Open Core: send `request_open_artifact{timing_report, <absolute path to a report.json>}` from a peer. Expected: the same Pro notice naming the implementation run, `honored: false`.

**Edge cases.**
- A cell the map names that is not in the scope on screen is skipped.
- With no map, an empty map, or a map naming only cells that are not on the layout, the canvas issues the same draw calls in the same order as without the seam.

**Automation assessment.** `[Coverage: UNIT]` `[Coverage: WIDGET]`. `test/services/schematic/cell_color_override_provider_test.dart` (null default, the supplied map, and that the net map stays null), `test/features/viewer/rendering/schematic_cell_color_paint_test.dart` (fill and outline, translucent fill, every band, two cells, an unchanged pass with no map, the pass on top of the ordinary one), `test/services/flow/slack_overlay_opener_test.dart` (null seam, an overlay's opener is called), `test/features/workspace/screens/workspace_screen_gating_test.dart` (the toggle reaches its opener at Pro, is denied at Open Core after the beta with the upgrade dialog, is admitted during the beta, and says it requires NetCrux Pro with no overlay), `test/core/shortcuts/netcrux_action_test.dart` (tier, feature and category), `test/domain/models/analysis/analysis_panel_kind_test.dart`, `test/static/telemetry_catalog_conformance_test.dart` (`slack_overlay` is reachable from a denial site; `flow.overlay.opened` is a Pro-recorded event).

### 7.16 Annotations, from 1.2: drift, scope grouping, and the callout claim

**What it does.** Annotations stay free in every edition. From 1.2 open core adds what every edition needs to know whether a note still holds, and the claim the callout layer (§7.16.1) takes a pointer with:

- **Structural witness.** A new note records what its element is (`lib/services/annotations/annotation_drift.dart`): a cell's type and parameters, a pin's cell type and parameters with its direction and width, a boundary port's direction and width, a net's driver (a cell output with the cell's type, an input port, or none). A scope records nothing. Editing a note's words keeps its witness; a note written before 1.2 gains one on its next saved edit. Stored under `witness` in the session file.
- **Status.** `annotationStatusesProvider` (per tab) applies the suite's shared decision table (`crux_annotations`) to each note against the design and the scope on screen: resolved, drifted (the element changed), outside the current scope (its module is not the one open), missing (the design has no such element), or on a whole scope.
- **Panel.** The Annotations tab lists the notes the open scope can show first (session layers grouped as before), then **Outside the current scope (N)**, then **Missing from this design (N)**. A drifted note's row carries a **Drifted** marker, in the drift amber with the word in the text colour, and a screen reader hears it.
- **Callout placement.** Each note carries `labelDx`, `labelDy` and `collapsed` in the suite's shared record shape, kept across edits; open core writes nothing for the defaults.
- **Claim.** `canvasOverlayGestureClaimProvider` (`lib/services/schematic/annotation_callout_seams.dart`) lets a callout own a pointer, so the canvas gesture handler neither selects, pans, pops out of the scope nor opens the element menu for a press that began on one. `NetcruxAction.toggleAnnotationCallouts` (View, **Show Annotation Callouts**) is open core at every tier: no badge, no gate and no `tier.gate_hit` token.

**Setup.** Open Core build. Open `examples/cdc-capture/cdc-capture.netcrux-project` (or any design with a submodule and a register), and keep its source open in an editor.

**Steps and expected behavior.**
1. Add a note on a register cell, one on a pin of it, one on an input port, and one on a wire. Save the session and open the `.netcrux` file. Expected: each entry has a `witness` with the facts listed above; none has `labelDx`, `labelDy` or `collapsed`.
2. Open a child scope and add a note on a cell there. Return to the top scope. Expected: that note is listed under **Outside the current scope (1)** at the end of the Annotations tab; clicking it opens the child scope and selects the cell.
3. Change the register's width in the source and let the design elaborate again. Expected: the register's note and its pin's note show **Drifted**; the input port's and the wire's notes do not, unless the edit changed them.
4. Edit the drifted note's words and save. Expected: it still shows **Drifted**.
5. Rename the child cell in the source and let the design elaborate again. Expected: its note moves to **Missing from this design (1)**; clicking it says the element is not in this design.
6. With VoiceOver or NVDA, move onto the drifted row. Expected: it reads the title, then "Drifted: the element changed since this note was written", then the element and author.
7. `View → Show Annotation Callouts` and the palette entry. Expected: no Pro badge, at the open-core tier after the beta too; the callouts leave the canvas and return (§7.16.1).
8. Open a 1.1 session file with annotations. Expected: every note loads, none is marked drifted, and saving writes no new fields for them until one is edited.

**Edge cases.**
- With no design loaded, no note is classified and every note is listed as before.
- A note saved before the module was recorded is matched in the scope on screen first, then in any module of the design.
- A malformed `witness` or a non-numeric `labelDx` loads the note without them.

**Automation assessment.** `[Coverage: UNIT]` `[Coverage: WIDGET]`. `test/features/annotations/services/annotation_drift_test.dart` (each kind's witness read against a hand-written two-version design, the status of every case before and after re-elaboration, legacy notes, no design, the per-tab provider following the design), `test/domain/models/annotation_callout_fields_test.dart` (the record shape, 1.1 records, malformed fields, the anchor), `test/features/annotations/widgets/annotations_panel_status_groups_test.dart` (row order, the group headers, the drift marker and its spoken text, and every row, group and marker in open core with no overlay), `test/services/schematic/annotation_callout_seams_test.dart` (the claim), `test/features/viewer/widgets/schematic_gesture_handler_overlay_claim_test.dart` (a click, a drag and a double click on a callout leave the selection, the camera and the scope alone; a click beside it selects), `test/features/workspace/services/workspace_action_dispatch_table_test.dart` and `test/core/shortcuts/netcrux_action_test.dart` (the toggle works at every tier; open-core tier, no gated feature, View category). `[Coverage: MANUAL]` steps 3 to 6 (a real re-elaboration and a real screen reader).

### 7.16.1 Annotation callouts (from 1.2, free at every tier)

**What it does.** Each annotation on an element of the scope on screen is drawn beside its element, the way WaveCrux draws notes on a waveform, with the suite's shared callout layer (`crux_annotations`): a balloon with the note's number, heading and the start of its body, a leader to an anchor dot on the element, a dashed amber leader and italic text when the note has drifted. `lib/features/annotation_callouts/schematic_callout_layer.dart` is mounted over the canvas by `project_tab_content.dart`; `toggleAnnotationCallouts` (`lib/features/annotation_callouts/annotation_callouts_toggle.dart`) answers View > Show Annotation Callouts. Callouts are free in every edition and on by default. The anchor is data (a cell's or boundary port's top edge, a pin's box, a net's route middle), projected through the viewport every frame (`callout_projection.dart`). The label is dragged without moving the anchor and written once, when the drag ends; it folds to a numbered dot. Detail zoom draws balloons, mid zoom dots (a click opens the note in the Annotations panel), the overview nothing. Only notes the status table calls drawable are drawn, so a note inside a child module is drawn when that module is open. At most six balloons; the rest are dots. Each callout is one Tab stop named "Annotation N: heading, on kind element" (and "Drifted"); Enter opens the note in the panel, Space folds it. A note somebody else wrote in a session is neither dragged nor folded. The layer is outside the PNG export boundary and never reads the licence.

**Setup.** Any build, any licence tier. Open `examples/cdc-capture/cdc-capture.netcrux-project`, which has submodules and registers.

**Steps and expected behavior.**

1. Add a titled note with a two-paragraph body on a register cell, one on one of its pins, one on an input port and one on a wire. Expected: four balloons, each above its element with a leader to a small dot on it, numbered 1 to 4 in the order written; each shows the title and the start of the body; hovering shows the whole note.
2. Drag a balloon away. Expected: the leader stretches and stays on the element; pan and zoom: the balloon keeps its offset from the element. Save and reopen the session: the balloon is where you left it.
3. Use the fold control on a balloon. Expected: it becomes its numbered dot; clicking the dot opens it again. Double-click a balloon's text: the Inspector opens on that note.
4. Zoom out until cells lose their labels. Expected: every callout is a numbered dot; clicking one opens the Annotations tab at that note. Zoom out to the overview: no callouts.
5. Add a note on a cell inside a child module, then return to the top scope. Expected: no callout for it there, and the Annotations tab lists it under **Outside the current scope**; open the child scope and its callout appears.
6. Change the register's width in the source and let the design elaborate again. Expected: its callout's leader is dashed and amber, its text italic, and its row in the panel says **Drifted**.
7. Add eight notes on one cell. Expected: six balloons and two dots.
8. Tab from the hierarchy to the canvas and on. Expected: each callout is one stop, read as "Annotation N: heading, on Cell name" (with "Drifted" for a drifted one); Enter opens the note in the panel; Space folds and unfolds it; Enter never pushes into the cell under it.
9. Press on a balloon over a cell, drag it, release; double-click it; right-click it. Expected: the selection, the camera and the scope do not change, and no element menu opens.
10. `View → Show Annotation Callouts`. Expected: no Pro badge; the callouts disappear and a screen reader hears "Annotation callouts hidden"; again, they return.
11. Export PNG and SVG. Expected: no callouts in either.
12. In a collaborative session, the other participant's notes appear as callouts in the same places; their fold control is absent and dragging them does nothing.

**Tier scenarios.**

- Open Core licence, after the beta: the menu entry carries no badge, never opens the upgrade dialog, records no `tier.gate_hit`, and the callouts are drawn.
- Pro, EDU and Enterprise licences, and the beta: drawn exactly the same.

**Edge cases.**

- A note whose element is not on the layout of the scope on screen (a net with no routed wire here) draws nothing and is still listed.
- An anchor far outside the viewport draws nothing; one just outside it still draws its balloon if the balloon is on screen.
- A hidden session layer's notes draw nothing.

**Automation assessment.** `test/features/annotation_callouts/schematic_callout_layer_test.dart` (every tier, in and out of the beta, draws them; the View toggle, what is drawn per status, drift styling, the label above the element, the three levels of detail with the 24 × 24 dot target, drag written once and never moving the element, fold and unfold with the 24 × 24 control, somebody else's note, six balloons, Tab, Enter and Space, the spoken drift, and the pinned focus-walk transcript `test/features/annotation_callouts/goldens/annotation_callouts_focus_walk.txt`), `test/features/annotation_callouts/callout_projection_test.dart` (each kind's anchor against a hand-written layout, the level of detail, the excerpt), `test/static/annotation_callouts_reachability_test.dart` (the dispatcher, the canvas mount, the claim, no licence read in the layer, the per-tab statuses and the witness capture). `[Coverage: UNIT]` `[Coverage: WIDGET]` `[Coverage: STATIC]`. `[Coverage: MANUAL]` steps 2, 6, 8 to 12 on the real canvas (the real gesture handler and a real screen reader).

### 7.16.2 Review notes kept with the design, and threads (from 2.1, free at every tier)

**Steps.**

1. Open a design from a `.f` filelist in a Git working copy and add two annotations. In the Annotations tab, **…** at the top, **Keep Notes in a Folder**: `<file>.f.netcrux-notes/` appears with one `<id>.json` per note (sorted keys, two-space indent, LF, trailing newline), and the tab says **Kept in** and the folder's name.
2. Edit a note in the Inspector, then delete the other: one file changes, the other is removed; save the session: it has no `annotations`.
3. On a note's **…** menu, **Reply**; type and press Enter. Set `Settings → General → Your name on notes` first and the reply is signed with it; with none, "Unsigned", and the field says how to sign. **Resolve**: the row says **Resolved**, the badge fades (when it is the element's only note), the Hierarchy count of its module drops by one. **Hide Resolved** hides it.
4. In a terminal, `netcrux add-note <file>.f --target top.<cell> --text "From the CLI" --author ci`: the note appears in the tab within a few seconds. `netcrux notes <file>.f` lists it with `anchored`.
5. Make a git conflict in one note file: the tab names the file and the line, the note keeps its last version and offers no Reply or Resolve, and the file is untouched. Resolve the conflict: the note reads again.
6. Remove the cell from the RTL and reload: the note is under **Missing from this design**, and `netcrux notes` says `missing`.
7. **Keep Notes in the Session**: the folder is gone and the notes stay.

**Automation assessment.** `test/services/notes/review_notes_folder_test.dart` (the bytes against hand-written goldens, every refusal with its line, the conflict-check mutant), `test/headless/note_commands_test.dart` (both doors byte for byte, the one file written, confinement of the folder, the status-word mutants, the measured definitions), `test/features/annotations/providers/review_notes_sync_test.dart` (both moves, a session opened on a folder, threads written, the watch reload, a conflict never written over, the folder deleted, a reply written behind the tab kept when the tab then changes the note, a file spelled another way left alone and its unknown members kept, Save Project As carrying the notes, another design's notes kept out, a failed write named and kept), `test/features/annotations/providers/review_note_fingerprint_test.dart` (the tab's fingerprint equals `netcrux notes --json`'s, changes with a source edit, not with a session reopen), `test/features/annotations/widgets/annotations_panel_threads_test.dart` (Reply, Resolve, Hide Resolved, the unreadable note, the callout's request, the author setting, the Hierarchy count, faded badges, the CJK locales). `[Coverage: UNIT]` `[Coverage: WIDGET]`. `[Coverage: MANUAL]` steps 1 to 7 with a real Git checkout and the real folder watch (Windows and Linux unverified until run there).

## 8. Color Theming & Customization (suite-wide)

NetCrux adopts `crux_theme`'s preset-driven theming the same way WaveCrux does: `cruxColorThemeProvider` holds the active `CruxColorTheme`, a `NetcruxCruxColorThemeNotifier` override bridges between `AppSettings.core.activeThemeName` / `themeOverrides` and that provider, and the root `MaterialApp` runs every base theme through `applyChromeTokens(...)` while driving `themeMode` via `themeModeFromBrightness(...)`. End-users see the same Settings → Appearance section across the four-app suite.

### What it does

- **Preset picker** — four built-in presets rendered as `PresetCard`s (`wavecrux-dark`, `wavecrux-light`, `solarized-dark`, `high-contrast-dark`, `oscilloscope`). Tapping a preset writes through to `AppSettings.core.activeThemeName` and triggers a Material rebuild.
- **Brightness toggle** — `MaterialApp.themeMode` follows the active preset's `brightness`. Picking a light preset flips the whole chrome to light immediately; picking dark/Solarized/Oscilloscope flips it back.
- **Chrome tokens** — presets that ship `chrome.*` tokens (Solarized Dark, Oscilloscope) re-tint the scaffold, AppBar, panel surfaces, and card surfaces via `applyChromeTokens`. Presets without chrome tokens (WaveCrux Dark/Light, High Contrast Dark) keep the tuned `NetcruxTheme` defaults.
- **Per-token editor** — `TokenCategorySection` exposes every registered chrome token for direct color editing through `ColorPickerDialog`.
- **Theme packs** — install / activate / uninstall flow for `.crux-theme.json` files (same format as the other suite apps; chrome-only packs are valid).
- **Locale** — every preset card, token row, color picker, and pack-browser string flows through `crux_theme`'s `ThemeAppearanceStrings`.

### Setup

- Open a schematic so the workspace chrome is fully populated.
- Open Settings → Appearance.

### Step-by-step verification

#### 8.1 Preset switching repaints every surface

1. Tap `WaveCrux Light`. **Expected:**
   - Settings dialog background flips to light immediately.
   - Behind the dialog, the workspace AppBar, hierarchy panel, status bar, schematic background all flip to light.
2. Tap `Solarized Dark`. **Expected:**
   - Chrome surfaces re-tint with Solarized hues (teal-blue), NOT default Material-3 dark.
   - Schematic canvas background follows.
3. Tap `Oscilloscope`. **Expected:**
   - Chrome flips to phosphor-green-on-black.
4. Quit the app and relaunch. **Expected:** whichever preset you left active is restored — chrome included.

#### 8.2 Per-token chrome override

1. Expand the **Chrome** category in the Color overrides section.
2. Tap `toolbar.background`'s swatch. Pick a contrasting color. **Expected:** the toolbar background changes immediately; the reset button next to the swatch becomes enabled.
3. Tap reset. **Expected:** the toolbar reverts to the active preset's chrome (or the `NetcruxTheme` default if the preset doesn't ship that token).
4. Activate a different preset. **Expected:** the override is removed from `AppSettings.core.themeOverrides` only for tokens the new preset overrides; tokens the new preset doesn't touch keep their custom value.

#### 8.3 Theme pack import / export

Follows the same flow as WaveCrux's `22.7.3` / `22.7.4` — only difference is the default export filename: `netcrux-theme.crux-theme.json`.

#### 8.4 Locale sweep

Switch the active locale via Settings → Application → Language to each of `en`, `zh_CN`, `ja`, `ko` and reopen Settings → Appearance. **Expected:** preset names, "Presets" heading, "Color overrides" heading, "Theme packs" heading, and the color picker dialog all render in the active locale. No raw `key.name` strings, no overflow.

### Edge cases

| Scenario | Expected behavior |
|---|---|
| `AppSettings.core.activeThemeName` is unknown at boot | Falls back to `wavecrux-dark`; UI does not crash |
| Imported pack has an unknown chrome token id | Pack installs; unknown token is silently ignored |
| Imported pack omits the `chrome` key entirely | Pack installs; chrome surfaces use `NetcruxTheme` defaults |
| File picker cancelled | No change |

### Automation assessment

| Test | Coverage | Assessment |
|---|---|---|
| `CruxColorTheme` model / `ThemePackCodec` / `ThemePackService` (package) | `crux_theme` package suite | **AUTOMATED** (upstream) |
| `applyChromeTokens` / `themeModeFromBrightness` (package) | `crux_theme/test/chrome_theme_data_test.dart` | **AUTOMATED** |
| `NetcruxCruxColorThemeNotifier.activate` persists to settings | Pending — add to `test/core/theme/` | **HYBRID** |
| Brightness toggle from preset selection | **INTEGRATION_TEST** (`integration_test/theme/theme_switch_test.dart` — switching the active preset flips the live `MaterialApp.themeMode` dark↔light end-to-end through the `appSettingsProvider` → `cruxColorThemeProvider` bridge) + **MANUAL** for the actual on-screen repaint of every chrome surface |
| Chrome token override visible in toolbar / status bar | **MANUAL** — visual verification |
| Locale sweep on Settings → Appearance | Pending — `test/features/settings/widgets/color_theme_section_test.dart` | **AUTOMATED** when added |

---

## 9. Robustness & Performance — Yosys subprocess + malformed-input hardening

The open-core half of the robustness and performance work: bounded elaboration, malformed-input hardening, the fixture ladder, the perf harness, and CXP degradation. The Pro overlay's own guide covers its half.

### 9.1 Bounded, killable Yosys elaboration (the seam)

**What it does.** A hung Yosys can no longer block the elaboration future forever. The subprocess seam lives in `crux_yosys` (`crux-shared`): `ProcessRunner.run` / `YosysRunner.run` spawn via `Process.start` and accept `timeout` / `cancelSignal`; on overrun the process is `SIGKILL`'d (`ProcessTermination.timedOut` → `YosysRunTimeout`) and on a fired cancel terminated (`cancelled` → `YosysRunCancelled`), both still cleaning up the `write_json` temp file. In `netcrux`, `ElaborationTimeoutPolicy` (`lib/domain/interfaces/`) + `DefaultElaborationTimeoutPolicy` (30 s floor, then 256 KB/s of source, 12 h ceiling; from 1.2 times the factor of `Settings > Engines > Yosys time limit`: Automatic 1, Extended 4, No limit sets `killOnTimeout` false so the runner gets no timer) feed `loaded_netlist_provider`, which maps a timeout to `YosysTimeoutException` and drops a superseded/tab-closed/cancelled run to the empty state. `LoadedNetlist.cancelElaboration` fires the same cancel signal as a dispose, at any step (probe, cell-library stubs, Yosys, the worker parsing its document, a netlist file read); the canvas shows the elaboration with its Yosys pass, the time so far and **Cancel**, then **Elaboration stopped.** with **Elaborate again**. The Pro overlay may override `elaborationTimeoutPolicyProvider`, but is not required — the default closes the gap. Measured: Yosys elaborated the 660 MB structural source of five million gates in 403 s on a 64 GB desktop (1.6 MB/s); the 256 KB/s budget gives it 44 minutes, 6.5 times that. The ten-minute cap it replaces left a slower machine less than twice that for the same design.

**Manual steps (from 1.2).** (1) Open a design whose Yosys run takes more than a few seconds (a generated netlist of a million gates, `tool/gen_gate_netlist.py` with `--gates 1000000`). Expected: the canvas shows **Elaborating the design…**, the current pass and the seconds; **Cancel** stops it within a moment, shows **Elaboration stopped.**, leaves no `yosys` process (`ps`) and no `write_json` temp file, and **Elaborate again** starts it over. (2) `Settings > Engines > Yosys time limit` shows Automatic, Extended and No limit, and a choice survives a restart. (3) With a pre-built netlist JSON of several gigabytes, the canvas says **Reading the netlist…** and Cancel stops the read.

**Diagnostics-assisted verification.** Run `dart test` in `crux-shared/packages/crux_yosys/` — `process_runner_timeout_test.dart` proves a real 30 s sleeper is killed under a 300 ms budget; `yosys_runner_test.dart` asserts the result-type mapping + temp cleanup on kill. Run `flutter test test/services/yosys/` in `netcrux` — `elaboration_timeout_provider_test.dart` (budget math, the three limits, the provider following the setting) + `yosys_runner_timeout_test.dart` (pipeline surfaces the typed timeout; `none` reaches the runner as no timer; `cancelElaboration` stops a running elaboration and settles on no model; cancel → empty), and `test/features/workspace/widgets/schematic_elaboration_views_test.dart` (progress with the Yosys pass, Cancel, stopped and retry, five locales).

### 9.2 Open-core malformed-input hardening

- **Yosys-JSON.** `StreamingYosysJsonReader` (the production path) now funnels a nested type error (a cell's `connections` is a string) or a bad module-name escape into a typed `YosysJsonParseException` carrying the module name as the JSON path — previously a raw `TypeError`/`FormatException` leaked. `yosys_json_fuzz_test.dart` sweeps the hand-authored `test/fixtures/netlist/malformed/` corpus (one file per invariant, listed in the corpus README) + seeded truncation / type-mutation / a 100 k-deep array, against both the in-memory and streaming parsers.
- **Workspace codec.** `workspace_codec_fuzz_test.dart` asserts `NetcruxWorkspaceCodec.payloadFromJson` surfaces a typed `FormatException` for every malformed field and never a raw error — the property the corrupt-workspace recovery path (§9.4) relies on.

### 9.3 Large-netlist stress ladder + Yosys-free golden sweep

**What it does.** A committed ladder of deterministic `$_DFF_P_` chain/grid designs (`chain_1k` / `chain_10k` / `grid_100k`; `mesh_1m` built on demand) lets the parser be regression-tested at scale **without spawning Yosys**. `tool/generate_netlist_fixtures.dart` synthesizes the Yosys-shaped JSON (gzip for the large tiers) + a `NetlistGolden` companion (counts + cell-type histogram + FNV-1a fingerprint). `netlist_golden_test.dart` parses each committed design, recomputes the golden, and diffs it against the committed snapshot — a parser regression shows as `cellCount 10000 → 9999`, not an opaque hash.

**Diagnostics-assisted verification.** `flutter test test/services/yosys/netlist_golden_test.dart` (Yosys-free; `chain_10k` asserts exactly 10000 cells). Refresh after a deliberate change: `REGENERATE=1 flutter test …`. Bench: `flutter test --dart-define=RUN_BENCHMARKS=true test/perf/ingest_bench_test.dart` → `build/perf/ingest.jsonl`.

**Captured tier.** `test/fixtures/netlist/picorv32/captured/` holds a real ISC-licensed RV32IMC core elaborated with Yosys 0.66 (1 599 cells, real `$mux`/`$eq`/`$dff` types) + golden + `PROVENANCE.md`; the golden sweep + the `captured_fixture_licenses` / `netlist_fixture_companion` guards now discover the `captured/` tier. The same directory also carries **`picorv32.v` — the genuine RTL source** at the same pinned upstream commit (`87c89acc`), so the design can be **opened and rendered live** in NetCrux (not just parsed as a netlist): elaborating it reproduces the committed 1 599-cell netlist exactly. See §9.9. **Measured baseline:** 1M-cell parse 4.8 s (goal < 30 s ✓); peak RSS ~4.3 GB (goal < 4 GB ⚠ — the eager parse; a streaming SAX reader would close it). Single-machine numbers; software-raster + JIT caveats apply.

### 9.4 Corrupt-workspace quarantine + recovery

**What it does.** A corrupt / truncated / non-object-root / bad-schema `workspace.json` on launch is moved aside to `workspace.json.corrupt-<timestamp>` (preserving the bytes), the app launches into a clean default workspace, and a localized notice is surfaced. Atomic temp+rename write + recover-to-empty live in `crux_workspace`; the quarantine + the `WorkspaceRecovery` signal (`takeRecovery()`) sit on top of them. A transient (non-decode) read error recovers WITHOUT quarantining.

**Manual verification.** Corrupt `{appSupportDir}/workspace.json` (truncate it / write garbage), relaunch: the app comes up empty (not bricked), a `workspace.json.corrupt-*` sibling appears, and the "could not restore your workspace" snackbar shows. `flutter test test/services/workspace/workspace_corruption_recovery_test.dart` + `test/integration/workspace_restore_from_corruption_pipeline_test.dart` cover it automatically (incl. the 5-locale notice).

### 9.5 Corpus + subprocess static guardrails

Four `test/static/` guards make the corpus + bounded-subprocess discipline self-enforcing: `netlist_fixture_layout` (no loose fixtures at a design root), `netlist_fixture_companion` (golden / expected-error companions + non-empty corpus), `captured_fixture_licenses` (PROVENANCE SPDX allow-list for the captured tier), and `no_unbounded_subprocess` (fails if a raw `Process` spawn reappears under `lib/services/yosys/`).

### 9.6 Schematic perf harness + whole-scope render golden

**What it does.** A committed perf-regression harness measures the paint hot path and the layout pipeline, and a whole-scope render golden pins the painter's geometry. `flutter test --dart-define=RUN_BENCHMARKS=true test/benchmarks/schematic_paint_bench_test.dart` records paint frame time (avg/p99) for 500/1000/5000 visible cells; `…/elk_layout_bench_test.dart` records the layout pipeline wall-time over the committed chain scopes. `schematic_painter_golden_test.dart` renders a fixed three-cell design at the LOD detail/mid boundary and diffs it against `goldens/whole_scope_chain3.png` (regenerate with `--update-goldens`).

### 9.7 COI/X-trace isolate-offload seam (open-core half)

**What it does.** `ConeOfInfluenceService` / `XTraceService` gained an async `computeAsync` / `traceAsync` — the isolate-offload seam. Open-core resolves them inline (the Noop default); the Pro overlay offloads large traces off the UI isolate (verified in the Pro overlay's own guide). `coi_scale_test.dart` drives a 100K-cell synthetic graph through the open-core seam + the one-hop `TraceService`, asserting correctness + termination within a generous `Timeout`. The Pro side avoids marshalling-copying the graph to the worker (a zero-copy connectivity projection); the open-core seam needs no change for it.

### 9.8 CXP bind-failure degradation + robustness

**What it does.** `CruxCxpRuntime.start()` (the shared runtime NetCrux starts at launch) degrades a bind failure (taken port / firewall / sandbox) to `isAvailable=false` + an `unavailableReason` instead of throwing on launch; a manifest-dir failure degrades discovery with a warning. Malformed-inbound rejection + stale-manifest pruning live in `crux_cxp`; this section verifies them, including the malformed-known-kind case: `test/services/remote/cxp/cxp_inbound_fuzz_test.dart` sends a syntactically valid envelope of a *recognised* kind (`hello`) whose payload fails to decode (`identity` is a number, not an object) and asserts `ErrorResponse(code: malformed_payload)` comes back rather than the connection dying — `decodeCxpMessage` now runs inside a `try`/`catch` at the server's dispatch point instead of letting a `FormatException` escape the read loop. **Manual:** confirm a NetCrux launched while another process holds the CXP port comes up fully functional with a "cross-probe unavailable" status (no crash). The macOS `network.server` entitlement / non-sandboxed bind smoke stays manual.

### 9.9 Large real-design live open + render (picorv32 + VexRiscv source)

**What it does.** Verifies NetCrux opens, elaborates, and *renders* genuinely large real-world designs — not degenerate generated arrays. Two captured cores:
- **`test/fixtures/netlist/picorv32/captured/picorv32.v`** — the real ISC RV32IMC core (the `picorv32` core is 1 599 cells of real `$mux`/`$eq`/`$dff`/`$pmux`/`$add` logic), effectively **flat**.
- **`test/fixtures/netlist/vexriscv/captured/vexriscv.v`** — the MIT VexRiscv (`Full` config), a genuinely **hierarchical** design: the `VexRiscv` pipeline (~1 463 cells) instantiating `DataCache` (~404) and `InstructionCache` (~115), ~1 980 cells total. It exercises the **hierarchy browser + per-scope layout + multi-scope layout cache** in a way the flat picorv32 doesn't, and is the larger of the two. Its top auto-selects cleanly (the only un-instantiated module), unlike picorv32.

These are distinct from the generated `chain_*`/`grid_*` ladder, which collapses to one wide register at RTL — those stress the **parser/ingestion**; picorv32 + VexRiscv stress the **hierarchy browser + ELK layout + canvas paint** at real scale.

**Setup.** Yosys on PATH (no ghdl plugin needed — Verilog only).

**Steps and expected behavior.**
1. `netcrux test/fixtures/netlist/picorv32/captured/picorv32.v` (or File → Open Source Files…). Expected: elaboration succeeds; the left pane roots the hierarchy (NOT "no top module"). NetCrux's loose-source `hierarchy -check -auto-top` auto-selects **`picorv32_wb`** (the Wishbone SoC wrapper) as top.
2. Expand the hierarchy: `picorv32_wb → picorv32_axi → picorv32 (+ picorv32_axi_adapter)`. Click the **`picorv32`** scope. Expected: the canvas renders the dense ~1 599-cell core schematic; pan/zoom/fit stay responsive.
3. For a single-click dense view, open instead via a `.netcrux-project` pinning `"topModule": "picorv32"` (see the fixture's `PROVENANCE.md`). Expected: opens straight to the 1 599-cell `picorv32` module.

**Large-scope render correctness (the fix).** Opening the dense `picorv32` core stresses two things that were previously broken for any large scope:
1. **Auto fit-to-view.** When a scope's layout loads, the camera fits the whole layout (`ViewportTransformNotifier.fitToBounds`), and the zoom floor was lowered (`minZoom` 0.1 → 0.01) so a ~15 000 × 43 000 px core actually fits. Before, the viewport stayed at the identity transform (zoom 1.0, top-left), so a large scope showed only an un-navigable corner of overlapping labels. The fit is wired by **watching** the laid-out-graph provider in the gesture handler (not `listen` — the handler only mounts once the layout has loaded, so a `listen` would never fire for the already-present value; that was a real regression where the core opened to the corner). Expected: the **whole** core schematic appears fit-to-screen on navigation; `0` (Fit-All) re-fits; pan/zoom explores. Verify by clicking into `picorv32` — the dense block of cells fills the canvas, centered, rather than a sliver in the corner.
2. **Edge explosion guard.** `buildElkInput` skips routing high-fanout global nets (driver×sink > 32 — clock/reset fan out to ~1 600 flops). Routing them point-to-point produced ~21 000 edges and forced ELK to a 13 000 × 63 000 px, ~7 s layout; the cap brings it to ~18 000 edges. Datapath connectivity is preserved; clock/reset are implied (as in any schematic tool). From 2.1, with the high fan-out limit on (default 32), such a net routes its first 32 sinks and its other sinks go to summary boxes behind one more wire (§3.3 step 6): picorv32 has 18,197 ELK edges and solves in about 1.2 s against 0.5 s with the limit **Off**.
3. **Large-scope layered knobs.** For scopes over 500 cells, `buildElkInput` adds `elk.layered.thoroughness: 1` (single crossing-min pass) and `elk.layered.cycleBreaking.strategy: DEPTH_FIRST` (cheaper than the default greedy minimal-reversal search, which is costly on a register-heavy netlist's many Q→D feedback loops). Measured on picorv32 on elkjs, the engine before elkrs: the solve dropped ~54 % (4.5 s → ~2 s) with comparable bounds (20 766 × 43 017). Small scopes keep the higher-quality defaults.

**Performance observation.** Watch elaboration→first-paint latency and pan/zoom frame rate on the dense scope. Yosys elaboration is ~0.1 s; the native elkrs solve of picorv32 is about 0.4 s (§3.3a, measured 2026-10-22), where elkjs on QuickJS took ~2 s. The solve runs on a **dedicated background isolate** (`ElkLayoutService` spawns a long-lived worker that owns the native engine; the UI isolate only builds the ELK input + parses the result), so the UI stays responsive: the canvas shows the cell count, a progress bar with the engine's phase, and an elapsed-seconds readout instead of freezing (§3.3a). The result is cached two ways: an **in-memory** cache (re-navigating A→B→A is instant in-session) and a **disk-backed** cache (`<appSupport>/layout-cache/<key>.json.gz`, FIFO-pruned to 64 entries) keyed by a stable FNV-1a hash of the ELK input + engine version — so **re-opening a design across app restarts skips the solve entirely** (the first scope paints near-instantly). To verify the disk cache: open picorv32, navigate into `picorv32` (≈2 s solve), quit, relaunch, reopen the same `.v` and navigate in — the core should paint with no multi-second wait (a `layout-cache/*.json.gz` file exists under app-support). Compare paint frame time via the perf harness (`schematic_paint_bench_test.dart`, §9.6) if a regression is suspected.

**Isolate-offload notes.** The worker is spawned with `errorsAreFatal: false` and its error port drained, so an asynchronous error on the worker that does not touch the solve cannot tear it down mid-flight and hang the layout. A worker whose engine does not load is disposed and the failure (kind `engineUnavailable`, naming the library file) reaches the canvas; the next layout starts a fresh one. From 1.2 there is no timeout: the layout view's Cancel, a scope change or a cone view switch ends a solve (§3.3a). Tests inject a solver (`solverFactory:`) to keep the solve in-process and deterministic; production (no solver) takes the isolate path, covered end to end by `elk_layout_service_test.dart`'s "isolate offload" group (the real native engine, warm reuse asserted).

**Edge cases.** Opening the bare `.v` with no top pin lands on `picorv32_wb` (correct — it's the only un-instantiated module); the `picorv32` core view is one scope down. Re-elaboration with a Yosys newer than 0.66 may shift internal cell selection slightly but must still root + render.

**Automation Assessment.** `[Coverage: UNIT]` for the netlist parse (`netlist_golden_test.dart` — `picorv32`), `[Coverage: STATIC]` for the captured-fixture license/companion/layout guards. The live elaborate→layout→paint render at this scale is `[Coverage: MANUAL]` (needs Yosys + a real window); the §9.6 paint/layout benchmarks cover the painter/layout hot paths at synthetic 500/1000/5000-cell scales.

### Automation Assessment

| Capability | Assessment |
|------------|------------|
| Bounded elaboration — kill a hung subprocess; clean temp on kill | **Strong** — `crux_yosys` `process_runner_timeout_test.dart` + `yosys_runner_test.dart`. `[Coverage: UNIT_TEST]` |
| Bounded elaboration — size-aware budget + pipeline timeout/cancel wiring | **Strong** — netcrux `elaboration_timeout_provider_test.dart` + `yosys_runner_timeout_test.dart`. `[Coverage: UNIT_TEST]` |
| Malformed input — streaming Yosys-JSON reader never leaks a raw error | **Strong** — `yosys_json_fuzz_test.dart`; mutation anchor: removing the `Module.fromJson` funnel reds `nested_type_error`. `[Coverage: FUZZ]` |
| Malformed input — workspace codec only ever throws `FormatException` | **Strong** — `workspace_codec_fuzz_test.dart` (per-field + seeded truncation/mutation). `[Coverage: FUZZ]` |
| Stress ladder — golden sweep catches a parser regression, Yosys-free | **Strong** — `netlist_golden_test.dart`; mutation anchor: dropping a cell reds the golden + the explicit `chain_10k == 10000` assertion. `[Coverage: UNIT]` |
| Stress ladder — ingest parse-time / peak-RSS per tier | **Recorded** — `ingest_bench_test.dart` (RUN_BENCHMARKS-gated; numbers recorded, no hard assertion). `[Coverage: BENCH]` |
| Workspace recovery — corrupt workspace → empty + quarantine + notice | **Strong** — `workspace_corruption_recovery_test.dart` + `workspace_restore_from_corruption_pipeline_test.dart` (4 corruption shapes + 5-locale notice); crux_workspace `workspace_service_test.dart` (quarantine + atomic-orphan). `[Coverage: UNIT_TEST + INTEGRATION]` |
| Static guards — corpus + subprocess discipline self-enforcing | **Strong** — `test/static/` ×4, all five guard mutations verified red. `[Coverage: STATIC]` |
| Perf harness — whole-scope render golden pins paint geometry | **Strong** — `schematic_painter_golden_test.dart`; mutation anchor: nudging `LodBandRouter.midUpper` reds the golden (verified). `[Coverage: UNIT]` |
| Perf harness — paint frame time / ELK layout wall-time | **Recorded** — `schematic_paint_bench_test` + `elk_layout_bench_test` (RUN_BENCHMARKS-gated; numbers recorded; both run from the nightly `perf.yml` workflow, invoked by exact path since a `*_test.dart` directory scan alone would still catch them). `[Coverage: BENCH]` |
| Isolate offload — open-core async seam holds a 100K scope | **Strong** — `coi_scale_test.dart` (Noop seam + one-hop `TraceService` terminate + correct). `[Coverage: UNIT_TEST]` |
| Isolate offload — Pro isolate offload parity + off-thread (Pro overlay guide) | **Strong** — `isolate_coi_service_test.dart` (inline/async parity + over-threshold isolate route). `[Coverage: UNIT_TEST]` |
| CXP robustness — bind failure degrades, never crashes launch | **Strong** — `cxp_bind_failure_test.dart` (port collision → graceful). `[Coverage: UNIT_TEST]` |
| CXP robustness — malformed inbound → error reply, server alive | **Strong** — `cxp_inbound_fuzz_test.dart`; mutation anchor: dropping the crux_cxp unknown-kind check reds the unknown-verb case (verified). `[Coverage: FUZZ]` |
| CXP robustness — stale manifest pruned | **Strong** — `cxp_stale_manifest_test.dart`. `[Coverage: UNIT_TEST]` |
| Isolate offload — Pro zero-copy projection (no graph copy to worker) | **Strong** — `connectivity_projection_test.dart` (topology is a typed-array struct / no geometry; int BFS reproduces `compute` from the topology alone; over-threshold cone identical regardless of layout). `[Coverage: UNIT_TEST]` |
| Elaboration, ladder, paint and workspace-restore perf budgets; 100K in-app trace with no jank; CXP entitlement smoke | **Manual** — wall-clock budgets are recorded, not asserted; the in-app 100K trace is a manual confirmation. `[Coverage: MANUAL]` |

---

## 10. About Box (shared `crux_about_dialog` surface)

### What it does

The About box is the cross-suite [`CruxAboutDialog`](../crux-shared/packages/crux_about_dialog) surface, adopted by NetCrux in place of the old Material `showAboutDialog` stub. NetCrux supplies its branding, build metadata, edition label, localized chrome strings, an app icon, and the action buttons; the shared widget renders the header (icon, title, tagline, chips), the Version / Platform sections, the action-button row, and the Ferrite Engineering branding banner. It presents as a modal dialog on desktop and a pushed full-screen route on mobile.

Tier and beta-period chips are driven by `crux_license` providers **inside** the shared widget (`licenseTierProvider`, `betaPeriodProvider`), so the EDU badge and the "Public Beta" chip stay consistent without per-app wiring. The dialog is **not** feature-gated — it is available to every tier; only the chips change.

NetCrux ships **no attribution sections** (unlike WaveCrux, it uses no third-party engine such as wellen) and exactly **two** action buttons: **Visit Website** and **Copy Version Info**.

### Setup

- Any NetCrux build (no design needs to be open).
- For the EDU-badge check, run a build whose `licenseTierProvider` resolves to `LicenseTier.edu` (or override it).

### Steps and expected behavior

1. Open the About box: **Help → About NetCrux**, or the command palette → "About NetCrux", or the `openAbout` action. Expected: the dialog (desktop) / route (mobile) opens.
2. **Header.** The schematic app icon (`Icons.account_tree_outlined`, primary-tinted, ~72 dp) renders above the title **"About NetCrux"** and the tagline **"Modern netlist and schematic viewer for hardware engineers"**.
3. **Version section.** Shows Version, Build, and Commit rows from `aboutBuildInfoProvider` (version/build from `package_info_plus`; commit is `dev` until CI injects a SHA).
4. **Platform section.** Shows OS, Architecture, Flutter, and Dart rows. OS resolves to the host (`macOS …` / `Linux …` / `Windows …`); the others are best-effort (`unknown`) until CI injects them, except Dart which reads `Platform.version`.
5. **Branding banner.** The bottom banner shows the square Ferrite Engineering logo, the company tagline ("Ferrite Engineering"), and "© 2025 Ferrite Engineering". Check it in a release build of the app as shipped: the logo is the copy `crux_about_dialog` ships, loaded by its package-qualified key.
6. **Public Beta chip.** While `kBetaPeriod` is `true` (the `betaPeriodProvider` default), a red "Public Beta" chip appears in the header. With a build where `betaPeriodProvider` resolves to `false`, the chip is absent.
7. **Edition chip / EDU badge.** Open-core build: no edition chip ("Pro" / "Enterprise" absent). EDU build: the `EditionBadge` ("EDU") renders in the header.
8. **Visit Website.** Tapping **Visit Website** opens `https://ferriteengineering.com` in the system browser.
9. **Copy Version Info.** Tapping **Copy Version Info** copies the structured paragraph (`NetCrux <version> (build <n>)`, optional `Edition:` line, `Git SHA:`, `OS:`, `Architecture:`, `Flutter:`, `Dart:`) to the clipboard and shows a "Version info copied" snackbar. The button is disabled only while build info is still loading / failed.
10. **Locale sweep.** Re-open in en / zh_CN / ja / ko — all chrome strings localize, no RenderFlex overflow.

### Tier-gate scenarios

The About box is **not** tier-gated; it opens for every tier. Only the header chips differ:

- **`kBetaPeriod = true` (beta, current default).** "Public Beta" chip shown for every tier. Open-core: no edition chip. EDU: "EDU" badge. Pro/Enterprise: the corresponding edition chip.
- **`kBetaPeriod = false` (post-beta).** No "Public Beta" chip. Edition chip / EDU badge behavior is unchanged (driven by `licenseTierProvider`, independent of the beta flag).

### Edge cases

- **Build info fails to resolve.** The Version/Platform section hides (the shared widget's `error` branch) and **Copy Version Info** stays disabled — no crash, the rest of the dialog renders.
- **Missing branding asset.** The banner logo falls back to an empty box (the shared banner's `errorBuilder`); text still renders. An empty box in a real build is a defect, not this fallback: `test/core/app_info/about_logo_asset_test.dart` loads the logo key from the bundle so a bad path fails a test.
- **Mobile route form.** On a phone/tablet the dialog is a full-screen route with an app-bar back button rather than a modal.

### Automation Assessment

| Capability | Assessment |
|------------|------------|
| Dialog opens; shows title / version / SHA / company from stubbed providers | **Strong** — `test/features/about/netcrux_about_dialog_test.dart` content group. `[Coverage: WIDGET]` |
| Locale sweep en/zh_CN/ja/ko renders without exception | **Strong** — same test, locale-sweep group. `[Coverage: WIDGET]` |
| Edition chip hidden for open-core; EDU badge for `LicenseTier.edu` | **Strong** — same test, edition-chip group. `[Coverage: WIDGET]` |
| "Public Beta" chip toggles with `betaPeriodProvider` | **Strong** — same test, beta-indicator group (override true/false). `[Coverage: WIDGET]` |
| Both action buttons present; Copy Version Info enabled once build info loads | **Strong** — same test, action-button group. `[Coverage: WIDGET]` |
| Visit Website launches the system browser; clipboard receives the structured paragraph | **Manual** — needs a real `url_launcher` / clipboard host. `[Coverage: MANUAL]` |
| Shared-widget rendering (banner, scroll body, chips) | **Inherited** — covered by the `crux_about_dialog` package suite. `[Coverage: PACKAGE]` |

---

## 11. Beta Release Infrastructure

Three features land together because they share one loop: the update check observes the authoritative server time, the persisted watermark hardens the beta-expiry clock, and the issue reporter is how a user tells us the whole thing misbehaved. All three are Open Core, available to every tier, and carry **no tier badge and no feature gate** — a user who cannot report a bug is a user whose bug never gets fixed, and a user stuck on a stale build is a user filing bugs we already fixed.

Implementation note for the verifier: the moving parts live in the cross-suite packages `crux_updates`, `crux_issue_reporter` and `crux_license` (under `crux-shared/packages/`). NetCrux supplies the configuration, the ARB-backed string adapters, the persisted settings, and the privacy-scrubbed session snapshot. When something reads "the package does X", the behaviour is covered by that package's own suite; the checks below cover NetCrux's binding of it.

### 11.1 Update mechanism — launch / periodic / manual checks and the update banner

#### What it does

NetCrux fetches a small public JSON manifest from `https://updates.netcrux.app/manifest.json` and compares its `latest.version` against the running build. When something newer exists, a dismissible strip appears above the workspace: *"NetCrux 1.2.0 is available."* with **View Changes** (opens the release's changelog URL) and **Update Now** (opens `https://netcrux.app/download`). There is no in-place download or relaunch — "Update Now" is a deep link.

Three things trigger a check: app launch, a 24-hour periodic timer, and app resume. All three are **gated** on Settings → General → "Automatically check for updates" (default on). The **manual** check — Help menu, command palette, or the About box's **Check for Updates** button — ignores that setting and always runs.

The request is one `GET` for a public JSON file with a single `User-Agent` of the form `NetCrux/1.2.0 (macOS 15.0)`. No design, netlist, file or identity data is transmitted, ever.

#### Setup

- Any desktop NetCrux build. No design needs to be open.
- To exercise the "update available" path without a real release, stand up a local manifest and point the build at it, or override `updateStatusProvider` in a debug build. The manifest shape is documented in `crux-shared/packages/crux_updates/README.md` → "Manifest format".
- To exercise the failure path, disconnect the network (or block `updates.netcrux.app` in `/etc/hosts`).

#### Steps and expected behavior

1. **Launch with auto-check on (the default).** Expected: no visible change when the build is current. Nothing flashes, no spinner, no toast — a check that finds nothing must be silent.
2. **Launch against a manifest advertising a newer version.** Expected: the banner appears above the workspace content, below the window chrome, reading `NetCrux <version> is available.` The workspace is fully usable behind it.
3. **View Changes.** Expected: the system browser opens the manifest's `changelog_url`. When the manifest carries no `changelog_url`, the **View Changes** button is absent entirely (not disabled).
4. **Update Now.** Expected: the system browser opens `https://netcrux.app/download`.
5. **Dismiss.** Expected: the strip disappears and stays gone for the rest of the session. Re-launching (still on the same offered version) brings it back; a *newer* version offered later also brings it back.
6. **Mandatory update.** With a manifest carrying `"mandatory": true` (or a running build below `min_supported_version`), expected: the banner renders with **no close button at all**. There is no way to hide it short of updating.
7. **Manual check, up to date.** Help → Check for Updates (or the command palette, or the About box button). Expected: a transient *"Checking for updates…"* snackbar, replaced on completion by *"You're on the latest version (1.2.3)."*
8. **Manual check, update available.** Expected: the in-flight snackbar is replaced by nothing — the banner is what reports it.
9. **Manual check, offline.** Expected: *"Could not check for updates."* The app is otherwise unaffected; no dialog, no retry loop, no error in any feature flow.
10. **Auto-check off.** Settings → General → toggle "Automatically check for updates" off. Quit and relaunch against a manifest advertising a newer version. Expected: **no banner**. Then run Help → Check for Updates. Expected: the banner appears — a manual check always runs.
11. **Settings persistence.** Toggle off, quit, relaunch, open Settings → General. Expected: the toggle is still off.
12. **Web viewer.** Open the read-only web viewer against a manifest advertising a newer version. Expected: **no banner ever** — a web app self-updates on reload. The check itself still runs (it is what supplies the `server_time` watermark; see §11.3).

#### Diagnostics-assisted verification

The banner is driven entirely by `updateStatusProvider`'s four-state value. A build stuck showing (or not showing) the banner is either a wrong `UpdateStatus` or a stale dismissal — check which by running a manual check and watching which snackbar appears: a *"Could not check for updates"* toast with no banner means the fetch failed; no toast and no banner means the check reported "current".

#### Edge cases / break-it tests

- **Malformed manifest.** Serve `{` or `{"latest":{}}`. Expected: the check resolves as a failure (typed, non-fatal) — no crash, no banner, no exception dialog. `UpdateManifest.tryParse` fails soft by contract.
- **Manifest with an unparseable `version`.** Expected: same as malformed — treated as no update.
- **Type-mismatched optional field** (e.g. `"mandatory": "yes"`). Expected: the field is dropped, the rest of the manifest is honoured.
- **Check racing startup.** Launch and immediately open the About box. Expected: no comparison against an unknown version — until build info resolves the no-op service is in place, so the worst case is "reports current".
- **Container teardown mid-fetch.** Close the last tab / quit while a check is in flight. Expected: no post-dispose provider exception in the console.

#### Tier-gate scenarios

The update mechanism is **not tier-gated in either phase**. It is release infrastructure, not a feature.

- **`kBetaPeriod = true` (beta, current default).** Available at every tier including Open Core. No `PRO`/`ENT` badge on the Help-menu item or the command-palette row — `NetcruxAction.checkForUpdates` declares `LicenseTier.openCore`, so no badge is rendered and no `" (PRO)"` suffix is appended to the native menu-bar label.
- **`kBetaPeriod = false` (post-beta).** Identical. Verify explicitly that Check for Updates does **not** raise `NetcruxUpgradeDialog` at any tier, and that the command-palette row still carries no badge.

#### Automation Assessment

| Capability | Assessment |
|------------|------------|
| Config values: product name, manifest URI, download page, no store URIs, `checkOnMobile` false | **Strong** — `test/features/update/netcrux_update_overrides_test.dart`. `[Coverage: UNIT]` |
| Every desktop platform (and web) resolves "Update Now" to the download page | **Strong** — same file. `[Coverage: UNIT]` |
| Root overrides bind config / build info / auto-check setting / URL launcher | **Strong** — same file. `[Coverage: UNIT]` |
| State machine: launch check runs, reports available / current | **Strong** — `test/features/update/update_status_state_machine_test.dart`. `[Coverage: UNIT]` |
| Auto-check off suppresses launch **and** every scheduled path | **Strong** — same file. `[Coverage: UNIT]` |
| Manual `checkNow` runs regardless of the setting | **Strong** — same file. `[Coverage: UNIT]` |
| Periodic timer keeps checking | **Strong** — same file (short `checkInterval`). `[Coverage: UNIT]` |
| A failed check resolves to a typed error, never a throw | **Strong** — same file. `[Coverage: UNIT]` |
| Banner: hidden when current / errored, shown when available | **Strong** — `test/features/update/widgets/update_banner_mount_test.dart`. `[Coverage: WIDGET]` |
| Banner: **mandatory update has no dismiss affordance** | **Strong** — same file. `[Coverage: WIDGET]` |
| Banner: dismissal hides the strip for the session | **Strong** — same file. `[Coverage: WIDGET]` |
| Banner: Update Now / View Changes open the right URLs; View Changes absent without a changelog | **Strong** — same file. `[Coverage: WIDGET]` |
| Banner: never renders on the web build | **Strong** — same file (`isWeb` seam). `[Coverage: WIDGET]` |
| Banner: four-locale sweep, 44 dp touch targets | **Strong** — same file. `[Coverage: WIDGET]` |
| Settings toggle: default on, reflects persisted off, writes through, 44 dp, four-locale | **Strong** — `test/features/settings/screens/settings_auto_update_tile_test.dart`. `[Coverage: WIDGET]` |
| Settings codec round-trip + missing-key-loads-as-enabled | **Strong** — `test/services/settings/netcrux_settings_codec_test.dart`. `[Coverage: UNIT]` |
| ARB adapter: five-locale parity, version interpolation, product name in the banner copy | **Strong** — `test/core/updates/netcrux_update_strings_test.dart`. `[Coverage: WIDGET]` |
| About-box **Check for Updates** button runs a manual check | **Strong** — `test/features/about/netcrux_about_dialog_beta_actions_test.dart`. `[Coverage: WIDGET]` |
| Action reaches menu bar + command palette from the descriptor table | **Strong** — `test/core/shortcuts/action_surface_conformance_test.dart` + `workspace_action_dispatch_table_test.dart`. `[Coverage: UNIT]` |
| Live fetch against the real manifest endpoint; real browser launch | **Manual** — needs the network and a host browser. `[Coverage: MANUAL]` |
| On-resume re-check | **Manual** — needs a real app-lifecycle suspend/resume. `[Coverage: MANUAL]` |
| Web build never shows the banner, in a real browser | **Manual** — `[Coverage: MANUAL]` |

---

### 11.2 Beta issue reporter — in-app GitHub bug reports

#### What it does

**Help → Submit Issue** (also in the command palette and the About box) opens a dialog that collects diagnostic context, lets the user review and switch off any part of it, previews the exact markdown that will be filed, and then opens a pre-filled GitHub new-issue page at `Ferrite-Engineering/netcrux` with the report on the clipboard.

Four categories, each a toggle:

| Category | Default | Content |
|---|---|---|
| **App & Environment** | always on, locked | Product, app version, build SHA, platform, OS, architecture, screen DPI, locale, Flutter/Dart SDK versions |
| **Session State** | on | NetCrux's own snapshot — tab and pane counts, source-file count, source *languages*, elaboration state, module / cell / net counts, whether a schematic is laid out, whether there is a selection or trace overlay, which analysis panes hold a result |
| **Diagnostics** | on | The last 100 WARNING+ ring-buffer entries plus the last 20 at any level |
| **Screenshot** | on, desktop only | A Flutter-layer capture of the app window, written to the OS temp directory and revealed in the file manager on submit |

**The privacy contract is the point.** The report carries **no file contents, no file paths, and no identifiers taken from the user's RTL** — only counts, format/language names and environment metadata. That is why the Session State section reports "3 source files, languages verilog + systemVerilog + vhdl, 2 modules, 4 cells" rather than naming anything. Two deliberate consequences worth knowing as a verifier:

- The Yosys **executable path** is never reported — only `available` / `unavailable` / `not probed`.
- Yosys **stderr** is deliberately *not* folded into the Diagnostics category, even though NetCrux has it and the tab diagnostics drawer shows it: Yosys quotes source-file paths verbatim in its errors.

#### Setup

- A desktop NetCrux build (the Screenshot category is desktop-only).
- Ideally a loaded design so the Session State section has something to report.
- A GitHub account, or at least a browser, to confirm the new-issue page opens pre-filled.

#### Steps and expected behavior

1. **Open.** Help → Submit Issue, or the command palette, or the About box's **Submit Issue** button. Expected: a modal dialog on desktop, titled "Submit Issue".
2. **Summary field.** Type a one-line description. Expected: it becomes the GitHub issue title. Leaving it blank falls back to the dialog title.
3. **Privacy callout.** Expected: the notice above the tiles states that file contents and file paths are never included.
4. **Category tiles.** Expected: four tiles. **App & Environment** carries a lock glyph and cannot be switched off (screen-reader label: "Always included"). The other three toggle.
5. **Preview.** Expand "Preview issue body". Expected: the exact markdown, updating live as tiles are toggled. Switch off Session State — the `## Session State` heading disappears from the preview.
6. **Read the Session State section carefully.** Expected: counts, `available`/`unavailable`, language names, `yes`/`no`. **Expected absent:** any `/` or `\`, any source filename, any module / instance / net name from your design, the Yosys binary path.
7. **Submit.** Expected: the body lands on the clipboard, the GitHub new-issue page opens in the browser pre-filled (title, labels `bug` + `user-report`, and the `bug_report.yml` issue form), and — when the Screenshot tile is on — a toast naming where the PNG was written, with the file revealed in Finder / Explorer / the file manager.
8. **Over-long report.** With a long session log, submit again. Expected: the URL no longer carries the body (it would exceed the ~6000-character cap GitHub tolerates), the toast changes to the "paste from your clipboard" wording, and pasting reproduces the full report.
9. **Cancel.** Expected: nothing is copied, nothing opens.
10. **Locale sweep.** Re-open in zh_CN / ja / ko. Expected: the dialog chrome, tile titles, descriptions, buttons and toasts are all localized. The **issue body itself stays English** — it is authored for the maintainers reading it in the repository, and a mixed-language body makes triage harder.

#### Diagnostics-assisted verification

The Diagnostics category is fed by a 500-entry ring buffer attached to `package:logging` in `bootstrap()` *before the first provider is constructed*, plus `FlutterError` / `PlatformDispatcher` error capture. To confirm the ring is live: trigger a recoverable failure (open a design with Yosys unavailable, or corrupt `workspace.json` and relaunch — see §9.4), then open the reporter. Expected: the failure appears in the Diagnostics preview.

Note for this release: NetCrux's own `lib/` does not yet emit through `package:logging`, so the ring's content in a healthy session comes from captured Flutter errors rather than from app logging. An empty ring renders the `(no log entries captured)` placeholder rather than an empty section.

#### Edge cases / break-it tests

- **No design open, no tabs.** Expected: the reporter still opens; Session State reports `Open tabs: 0`, `Elaboration: no design`, zero counts. It is never omitted or empty.
- **Elaboration in flight.** Open a design and open the reporter immediately. Expected: `Elaboration: in progress` rather than a stale "succeeded".
- **Elaboration failed.** Point at a broken source. Expected: `Elaboration: failed` — and still no path in the body.
- **Split panes / two tabs.** Expected: `Panes: 2`, `Open tabs: 2`, and the design counts describe the **active** tab, not the first one. Switch tabs, re-open the reporter, confirm the counts follow.
- **Every optional tile off.** Expected: the report still contains the App & Environment section and submits successfully.
- **Screenshot tile on mobile/web.** Expected: the tile is not rendered at all.

#### Tier-gate scenarios

The reporter is **open to every tier in both phases** — no badge, no `FeatureGate`, no upgrade dialog. This is deliberate: gating the bug-report path would silence exactly the users most likely to hit a bug.

- **Target repository.** Reports are filed against **`Ferrite-Engineering/netcrux`**, the open-core source repo. Confirm the opened URL's path begins `/Ferrite-Engineering/netcrux/issues/new`. `NetcruxAction.submitIssue` declares `LicenseTier.openCore`, so the Help-menu item carries no `" (PRO)"` suffix and the command-palette row carries no badge.
- **Independent of `kBetaPeriod`.** The slug is a fixed constant — the tracker moved to the open-core repo at the 1.0 launch, while the gating flag flips on its own schedule. Build with `--dart-define=BETA_PERIOD=false` and verify the target is unchanged and the action still activates at Open Core tier without raising `NetcruxUpgradeDialog`.

#### Automation Assessment

| Capability | Assessment |
|------------|------------|
| **PRIVACY: a Session State body from the real contributor carries no file paths** | **Strong** — `test/features/issue_reporter/providers/netcrux_issue_session_context_test.dart`, driven from a populated session (three real-looking source paths, a Yosys path, a design with named modules/cells/nets, a selection). Asserts no `/`, no `\`, and each specific string explicitly. `[Coverage: UNIT]` |
| PRIVACY: the structured attribute map carries no paths either | **Strong** — same file. `[Coverage: UNIT]` |
| Session State reports **non-zero** counts from a populated session | **Strong** — same file. This is the companion to the privacy assertion: an all-zero body would satisfy "no paths" just as happily, so the counts are pinned separately. `[Coverage: UNIT]` |
| The contributor resolves with real counts through the chrome `ProviderScope` the dialog uses | **Strong** — same file. Guards the failure mode where the contributor materializes in a scope that cannot reach the tab manager and silently reports zeros. `[Coverage: UNIT]` |
| Counts follow the **active tab** (per-tab container, not the root scope) | **Strong** — same file (the harness drives a real `TabContainerManager`). `[Coverage: UNIT]` |
| Empty workspace / in-flight elaboration produce a usable snapshot | **Strong** — same file. `[Coverage: UNIT]` |
| Degrades without a tab manager (bare container) instead of throwing | **Strong** — same file. `[Coverage: UNIT]` |
| Config: product name, beta repository slug, `bug_report.yml` template, labels, new-issue URL, screenshot prefix | **Strong** — `test/features/issue_reporter/netcrux_issue_reporter_overrides_test.dart`. `[Coverage: UNIT]` |
| Unwired config throws (the package's loud default) and NetCrux's override replaces it | **Strong** — same file. `[Coverage: UNIT]` |
| Overlay category seam stays no-op on an Open Core build | **Strong** — same file. `[Coverage: UNIT]` |
| Yosys stderr is **not** wired into the diagnostics category | **Strong** — same file. `[Coverage: UNIT]` |
| ARB adapter: five-locale parity across all 21 strings, path interpolation | **Strong** — `test/core/issue_reporter/netcrux_issue_reporter_strings_test.dart`. `[Coverage: WIDGET]` |
| About-box **Submit Issue** button opens the reporter | **Strong** — `test/features/about/netcrux_about_dialog_beta_actions_test.dart`. `[Coverage: WIDGET]` |
| Action reaches menu bar + command palette from the descriptor table | **Strong** — `action_surface_conformance_test.dart` + `workspace_action_dispatch_table_test.dart`. `[Coverage: UNIT]` |
| Dialog layout, tile toggling, preview, 48 dp touch targets, string-length sweep | **Inherited** — covered by the `crux_issue_reporter` package suite. `[Coverage: PACKAGE]` |
| Clipboard write, browser launch, screenshot capture + temp-dir reveal | **Manual** — needs real platform channels and a host browser/file manager. `[Coverage: MANUAL]` |
| The GitHub form actually opens pre-filled at the right repository | **Manual** — `[Coverage: MANUAL]` |
| Over-long-body fallback in a real browser | **Manual** — `[Coverage: MANUAL]` |

---

### 11.3 Beta expiry — per-release build shelf life

#### What it does

Each public-beta drop carries its own hard expiry date, injected at build time with `--dart-define=BETA_EXPIRY=<yyyymmdd>` (e.g. `BETA_EXPIRY=20260901`). Inside a warning window (7 days by default, overridable with `--dart-define=BETA_EXPIRY_WARNING_DAYS=<n>`) the app shows a **dismissible** strip: *"NetCrux Beta expires in 3 days. Download the latest build."* On and after the expiry date it shows a **blocking, non-dismissable** modal with two ways out: **Download latest build** and **Quit NetCrux**.

Two properties are load-bearing:

- **Absent or `0` means the build never expires.** Every developer build and every post-beta production build is unaffected — expiry only applies while `kBetaPeriod` is `true`.
- **The device clock alone is not trusted.** Expiry is reckoned against the *later* of the device clock and the most recent authoritative `server_time` the update check has observed and persisted. Winding the clock back cannot defer expiry below that watermark. A user who has never been online, or who moves the clock *forward*, is reckoned by the device clock — accepted, because the mechanism retires stale builds rather than resisting a determined attacker.

The status is evaluated at startup and on app resume, never mid-session, so an in-progress elaboration or layout is never interrupted.

#### Setup

Build with an injected expiry:

```bash
# Inside the warning window (pick a date 3 days out).
flutter run -d macos --dart-define=BETA_EXPIRY=<yyyymmdd>
# Already expired.
flutter run -d macos --dart-define=BETA_EXPIRY=20200101
# Never expires (the default developer build).
flutter run -d macos
```

To exercise the clock-tampering path you also need a build that has completed at least one successful update check (which persists the watermark under the `netcrux.update.observedServerTime` preference key).

#### Steps and expected behavior

1. **No `BETA_EXPIRY`.** Expected: nothing. No banner, no modal, at any date.
2. **Expiry more than the warning window away.** Expected: nothing.
3. **Inside the warning window.** Expected: a tertiary-toned strip above the workspace reading *"NetCrux Beta expires in N days. Download the latest build."* with an inline **Download** action and a close button. N matches the whole calendar days remaining.
4. **Download from the banner.** Expected: the system browser opens `https://netcrux.app/download` — the same target the update banner uses.
5. **Dismiss the banner.** Expected: it disappears. It stays gone for the session, and **returns on the next app resume** — a returning user is reminded again.
6. **Expired.** Expected: a dimmed, input-blocked workspace behind a centered card: *"Beta build expired"*, the explanatory body, **Download latest build**, and **Quit NetCrux**. There is no close affordance and the system back gesture does not dismiss it.
7. **Quit from the modal.** Expected: the app terminates. This action is load-bearing on Windows and Linux, where the in-app close caption button sits *behind* the modal barrier (macOS's native traffic lights are unaffected).
8. **Layering against the update banner.** With both an available update and an expired build, expected: the blocking modal covers the update banner. An expired build must not present a second, competing call to action.
9. **Clock rollback.** On a build that has observed a server time past the expiry, set the system clock back a year and relaunch. Expected: still expired. Repeat with the clock set back on a build inside the warning window whose watermark is inside the window — expected: still warning.
10. **Fresh offline install.** No update check has ever succeeded, so no watermark exists. Expected: expiry is reckoned by the device clock, exactly as before the hardening — not "fail closed".

#### Diagnostics-assisted verification

The status is a pure function of three inputs: the injected date, the warning window, and the trusted "now". If the observed behaviour disagrees with the calendar, check the persisted watermark (`netcrux.update.observedServerTime` in `SharedPreferences`) — it is monotonic and may be *ahead* of the device clock by design.

#### Edge cases / break-it tests

- **Invalid `BETA_EXPIRY`.** `20261301` (month 13), `20260230` (Feb 30), a negative number. Expected: treated as "never expires" — a malformed build-time constant must not brick the app.
- **Expiry date exactly today.** Expected: **expired** at the start of that calendar day, not at the end of it.
- **One day remaining.** Expected: the singular form of the banner message (`=1` ICU plural case), in every locale.
- **Crossing the boundary while suspended.** Suspend inside the warning window, change the system date past expiry, resume. Expected: the blocking modal appears on resume, without a relaunch.
- **A dismissed banner and a resume.** Dismiss, suspend, resume. Expected: the banner is back.

#### Tier-gate scenarios

Beta expiry is **not tier-gated** — it is a property of the *build*, not of the licence.

- **`kBetaPeriod = true` (beta, current default).** The mechanism is armed. A build with an injected `BETA_EXPIRY` warns and then blocks, identically at Open Core, EDU, Pro and Enterprise tiers. A Pro licence does not extend a beta build's shelf life.
- **`kBetaPeriod = false` (post-beta).** `kBetaExpiry` resolves to `null` regardless of what `--dart-define=BETA_EXPIRY` was set to, so a production build **never expires**. Verify by building with `BETA_EXPIRY` set to a past date and `kBetaPeriod` flipped: expected no banner and no modal.

#### Automation Assessment

| Capability | Assessment |
|------------|------------|
| Status → UI mapping (notApplicable / active pass through; expiringSoon banner; expired modal) | **Strong** — `test/features/beta_expiry/widgets/beta_expiry_gate_test.dart`. `[Coverage: WIDGET]` |
| Banner dismissal hides the strip for the session | **Strong** — same file. `[Coverage: WIDGET]` |
| Banner Download opens the NetCrux download page | **Strong** — same file (launcher seam). `[Coverage: WIDGET]` |
| Expired modal offers **no** dismiss affordance and blocks the back gesture | **Strong** — same file (`PopScope.canPop == false`). `[Coverage: WIDGET]` |
| Expired modal Download + Quit are both wired | **Strong** — same file (exit seam). `[Coverage: WIDGET]` |
| 44 dp touch targets on every banner and modal control | **Strong** — same file. `[Coverage: WIDGET]` |
| Four-locale sweep of the banner (incl. the `=1` plural) and the modal | **Strong** — same file. `[Coverage: WIDGET]` |
| **Clock rollback cannot revive an expired build** | **Strong** — same file, clock-tampering group: device clock alone says "active", the trusted clock says "expired". `[Coverage: UNIT]` |
| Clock rollback cannot escape the warning window | **Strong** — same file. `[Coverage: UNIT]` |
| A device clock *ahead* of the watermark still wins | **Strong** — same file. `[Coverage: UNIT]` |
| No observed server time falls back to the device clock (offline install) | **Strong** — same file. `[Coverage: UNIT]` |
| A build with no injected expiry never expires | **Strong** — same file. `[Coverage: UNIT]` |
| Server-time watermark: monotonic, persisted, reloaded on launch, corrupt value ignored | **Strong** — `test/features/update/providers/observed_server_time_provider_test.dart`. `[Coverage: UNIT]` |
| The loop: manifest `server_time` → persisted store → `crux_license`'s `observedServerTimeProvider` | **Strong** — `test/features/update/netcrux_update_overrides_test.dart`. `[Coverage: UNIT]` |
| Date parsing / status boundaries / warning-window arithmetic | **Inherited** — covered by the `crux_license` package suite (`beta_expiry_test.dart`). `[Coverage: PACKAGE]` |
| Real `--dart-define=BETA_EXPIRY` build actually warns / blocks | **Manual** — needs a real build per date. `[Coverage: MANUAL]` |
| On-resume re-evaluation across a real suspend | **Manual** — `[Coverage: MANUAL]` |
| Quit from the modal on Windows / Linux custom chrome | **Manual** — the failure mode is platform-specific. `[Coverage: MANUAL]` |
| Real system-clock rollback end-to-end | **Manual** — `[Coverage: MANUAL]` |

---

### 11.4 Tier badging during the beta

#### What it does

The suite-wide beta policy is **badge but do not block**: every Pro/Enterprise action stays visible and activatable during the beta, while carrying a chip that communicates the tier it will require afterwards. NetCrux declares the tier once, on `NetcruxActionRequiredTier.requiredTier`, and each discovery surface renders it from there — a `NetCruxFeatureTierBadge` in the command palette, and a localized `" (PRO)"` / `" (ENT)"` suffix on the native menu bar (which can only render a `String`, never a widget).

#### Setup

Any NetCrux build. To exercise the post-beta path, override `betaPeriodProvider` to `false` (or flip `kBetaPeriod`) and set `licenseTierProvider` to `LicenseTier.openCore`.

#### Steps and expected behavior

1. **Command palette.** Open it and scroll to a Pro action (e.g. "Show CDC Analysis Pane", "Show FSM Bubble Diagram", "Load Comparison Netlist"). Expected: a `PRO` chip to the right of the label.
2. **Native menu bar.** Open the same action's menu. Expected: the label ends in `" (PRO)"`.
3. **Open Core actions carry nothing.** Check "Check for Updates", "Submit Issue", "About NetCrux", and every clear/dismiss action. Expected: no chip, no suffix.
4. **Activation during beta.** With `kBetaPeriod = true` and an Open Core tier, activate a badged Pro action. Expected: it **runs** — the badge is communication, not enforcement. On an Open Core build the Pro seam resolves to its no-op, so the pane opens showing its empty-state explainer.
5. **Activation post-beta at an insufficient tier.** With `kBetaPeriod = false` and Open Core tier, activate the same action. Expected: `NetcruxUpgradeDialog`, naming the feature and the tier that unlocks it. Nothing is silently no-oped.
6. **Beta indicator chip.** Open the About box. Expected: a red **Public Beta** chip in the header while `kBetaPeriod` is `true`, absent when it is `false`.
7. **Locale sweep.** Repeat 1–2 and 6 in zh_CN / ja / ko. Expected: the chips and the menu suffix are localized; no overflow.

#### Edge cases / break-it tests

- **A new Pro action that forgets its tier.** Add one and leave `requiredTier` at `openCore`. Expected: it ships without a badge — this is the defect the convention exists to prevent, and it is why tier is declared once on the descriptor rather than per surface.
- **Toolbar.** Toolbar placement is opt-in and no Pro action is on the toolbar today; if one is added, the conformance test cross-checks the descriptor against the keyed button.

#### Tier-gate scenarios

This section *is* the tier-gate scenario. Both phases are covered by steps 4 and 5 above.

#### Automation Assessment

| Capability | Assessment |
|------------|------------|
| Every Pro/Enterprise action declares a non-`openCore` `requiredTier`; everything else stays Open Core | **Strong** — `test/core/shortcuts/netcrux_action_test.dart` (`NetcruxActionRequiredTier` group, exhaustive). `[Coverage: UNIT]` |
| Command palette renders `NetCruxFeatureTierBadge` from `requiredTier` | **Strong** — `test/features/command_palette/widgets/command_palette_dialog_test.dart`. `[Coverage: WIDGET]` |
| Native menu bar appends the localized tier suffix | **Strong** — `test/core/shortcuts/action_tier_label_test.dart` + `test/features/menu_bar/widgets/desktop_menu_bar_test.dart`. `[Coverage: UNIT/WIDGET]` |
| Every surface agrees with the descriptor table (no per-surface drift) | **Strong** — `test/core/shortcuts/action_surface_conformance_test.dart`. `[Coverage: UNIT]` |
| **Beta short-circuit admits every Pro action at Open Core tier** | **Strong** — `test/features/workspace/screens/workspace_screen_gating_test.dart`. `[Coverage: WIDGET]` |
| **Post-beta, no Pro action reaches its opener at an insufficient tier** | **Strong** — same file. `[Coverage: WIDGET]` |
| Post-beta at a satisfied tier, every Pro action reaches its opener | **Strong** — same file. `[Coverage: WIDGET]` |
| About-box **Public Beta** chip toggles with `betaPeriodProvider` | **Strong** — `test/features/about/netcrux_about_dialog_test.dart` beta-indicator group + `netcrux_about_dialog_beta_actions_test.dart`. `[Coverage: WIDGET]` |
| Visual polish of the chip / suffix at each locale | **Manual** — `[Coverage: MANUAL]` |
---

## 18. macOS release-build file access (sandbox entitlement)

- **What it does.** NetCrux's macOS **release** build must be able to present
  `NSOpenPanel`. The `file_selector` plugin refuses to open the panel unless the
  app declares `com.apple.security.files.user-selected.read-write`, even when
  `com.apple.security.app-sandbox` is `false`. Debug builds mask the problem,
  because `DebugProfile.entitlements` carries broader permissions.
- **Why this section exists.** The 2026-07-16 marketing-screenshot session found
  the release build dead on this path: every picker invocation surfaced
  `PlatformException(ENTITLEMENT_NOT_FOUND, ...)`. Opening a file by CLI argument
  still worked, which is exactly why it survived earlier testing — **the failure
  is invisible to anyone who launches with a path.** Fixed 2026-07-21 by
  mirroring WaveCrux's `Release.entitlements` in both this repo and the Pro
  overlay.
- **Setup.** `flutter build macos --release`, then launch the produced `.app`
  from Finder (not `flutter run`, and not with a positional path argument).
- **Steps and expected behavior.**
  1. With no file loaded, invoke **Cmd+Shift+O (Open Source Files)**. Expected: the macOS open panel
     appears. Failure mode to watch for: a snackbar reading
     `ENTITLEMENT_NOT_FOUND`.
  2. Choose a file. Expected: it loads normally.
  3. Confirm the key is present in the shipped binary:
     `codesign -d --entitlements - <path>.app` must list
     `com.apple.security.files.user-selected.read-write`.
- **Edge cases.** Drag-and-drop and CLI-argument opening bypass the panel
  entirely and will keep working even when the entitlement is missing — so
  neither is a substitute for step 1.
- **Tier-gate scenarios.** None. File opening is open-core and ungated; the
  behavior is identical under `kBetaPeriod = true` and `false`.

### Automation Assessment

| Check | Automatable? | How |
|---|---|---|
| Entitlement key present in both repos' `Release.entitlements` | **Yes** | Static test parsing the plist; guards against a Flutter-tooling regeneration silently dropping it |
| Release `.app` ships the entitlement | Partly | `codesign -d --entitlements -` in release CI, post-build |
| Open panel actually appears | **No** | Requires a signed release build and a real window server — manual, per release |

## 19. Collaborative sessions — the open-core seam

- **What it does.** Collaborative schematic sessions run in the NetCrux Pro
  overlay; the open core owns the seam and the entry points. **File > Share
  Session…**, **File > Join Session…** and **File > Leave Session** are
  `NetcruxAction`s with descriptors, so they are also in the command palette.
  Hosting (Share Session…) is the Enterprise step and carries the ENT badge
  before the click; joining and leaving are free in every edition and carry no
  badge. The open-source build binds `NoopSchematicCollaborationService`, so
  `collaborationAvailableProvider` is false there and Join / Leave are not
  offered at all. Share stays discoverable, badged, and says it requires
  NetCrux Pro when chosen.
- **Setup.** An open-source desktop build, and for the second half the NetCrux
  Pro build (see that overlay's verification guide for the session itself).
- **Steps and expected behavior.**
  1. Open-source build, open the **File** menu. Expected: **Share Session…**
     with an `(ENT)` suffix in the last group; no Join Session… and no Leave
     Session.
  2. Choose **Share Session…** during the beta. Expected: a "requires NetCrux
     Pro" notice; nothing opens.
  3. Command palette, type "session". Expected: Share Session… with the ENT
     badge; no Join or Leave.
  4. Browser build. Expected: none of the three is offered anywhere.
  5. Pro build, no session. Expected: File shows Share Session… `(ENT)`, Join
     Session… (no suffix) and a greyed Leave Session. With a session live,
     Share and Join grey out and Leave Session is enabled; choosing it ends the
     session.
- **Tier-gate scenarios.**
  - `kBetaPeriod = true`: Share opens its dialog for every tier in the Pro
    build; no `tier.gate_hit` is recorded.
  - `kBetaPeriod = false`: Share with a Pro or open-core licence shows the
    upgrade dialog naming Enterprise and records `tier.gate_hit` with
    `feature: collaboration`, `required: enterprise`. Join and Leave never show
    the upgrade dialog and never record a gate hit.
- **Edge cases.** A session waiting for the host's decision counts as live:
  Leave Session is enabled so the wait can be abandoned.

### Automation Assessment

| Capability | Assessment |
|------------|------------|
| Tier, gated feature, surfaces, visibility and enablement of the three actions | **Strong** — `test/core/shortcuts/netcrux_action_descriptors_test.dart` "collaborative sessions" group. `[Coverage: UNIT_TEST]` |
| File-menu placement | **Strong** — `test/core/shortcuts/menu_layout_test.dart`. `[Coverage: UNIT_TEST]` |
| Share routes through the Pro-action gate and its opener; Join through its opener; Leave calls the service | **Strong** — `test/features/workspace/services/workspace_action_dispatch_table_test.dart`. `[Coverage: WIDGET]` |
| Share denial records `collaboration` / `enterprise`; Join and Leave record nothing | **Strong** — `test/services/telemetry/tier_gate_events_test.dart`. `[Coverage: WIDGET]` |
| Join hidden without a real service; live-session flag follows the service | **Strong** — `test/services/collaboration/collaboration_available_provider_test.dart`. `[Coverage: UNIT_TEST]` |
| Native menu rendering of the `(ENT)` suffix | **Manual** — `[Coverage: MANUAL]` |

### 19.1 Presenter mode — the follow seam

- **What it does.** One participant presents and the others follow what they
  show. The open core owns the follower and presenter halves of it, per tab:
  `CollabPresenterBridge` publishes the presenter's scope, camera (a
  design-space centre and a zoom, so it frames the same place in any window)
  and trace overlay, and has a follower's active tab navigate to the
  presenter's scope and camera. The presenter's selection and trace are drawn
  over the follower's own schematic (a dashed outline and a translucent glow
  in the presenter's colour) and are never written into the follower's
  selection or trace. A pan, a zoom or a change of scope by a follower
  **detaches** them (`collabFollowDetachedProvider`); the presenter's view is
  then not applied until they resume, or until 12 s pass without them
  touching the view. The presenter's pointer is ringed.
- **Setup.** The NetCrux Pro build, two machines, the same design open on
  both. The open-source build never starts a session, so the bridge is inert.
- **Steps and expected behavior.**
  1. Host presents (default). Guest's tab moves to the host's scope and
     framing; moving the host's camera moves the guest's within a fraction of
     a second.
  2. Host runs Show Fan-out. Guest sees the lit elements glow in the host's
     colour; the guest's own trace overlay is unchanged and Clear Overlay on
     the guest does not remove the glow.
  3. Guest pans. Guest is detached: host navigation no longer moves the
     guest. After 12 s idle, or Resume following, the guest snaps back.
  4. Guest double-clicks into another instance. Also detaches.
  5. Window sizes differ between the two machines: the same design point is
     at the centre of both canvases.
- **Edge cases.** A follower with a different elaboration: a scope path that
  does not resolve is ignored; ids that do not resolve are not drawn. A tab
  that is not active does not follow until it becomes active.

### 19.1 Automation Assessment

| Capability | Assessment |
|------------|------------|
| Presenter publishes scope, trace at once and camera after a 100 ms settle; a follower publishes nothing | **Strong** — `test/features/collaboration/collab_presenter_bridge_test.dart`. `[Coverage: WIDGET]` |
| Follower taken to scope and camera; same-scope framing; pan and scope change detach; resume re-applies; becoming presenter or session end resumes | **Strong** — same file. `[Coverage: WIDGET]` |
| Camera as design centre + zoom frames the same place in any window size; gesture vs programmatic camera changes | **Strong** — `test/features/viewer/providers/viewport_transform_notifier_test.dart`. `[Coverage: UNIT_TEST]` |
| Presenter trace glow, ringed presenter pointer, nothing drawn for another scope or for oneself | **Strong** — `test/services/collaboration/collab_presence_overlay_provider_test.dart`. `[Coverage: UNIT_TEST]` |
| Idle auto-resume | **Strong** — `test/features/collaboration/collab_follow_detached_provider_test.dart`. `[Coverage: WIDGET]` |
| Two machines, real canvases | **Manual** — `[Coverage: MANUAL]` |

### 19.2 View sync — the presenter's analysis panel

- **What it does.** The panel at the front of the presenter's right dock is
  part of what the presenter shows (`SchematicCollabPresenterView.analysisPanel`,
  by kind name). A follower's dock opens the same panel over the follower's
  own analysis state — nothing the presenter computed crosses — and closes it
  again when the presenter moves on or the session ends, if the session
  opened it. A Pro panel opens only where `collabProPanelsAvailableProvider`
  holds (Pro overlay installed, and Pro, EDU, Enterprise or the beta);
  otherwise `collabDegradedPanelProvider` names it so the overlay can say it
  requires NetCrux Pro. Never unlocked by following.
- **Steps and expected behavior.**
  1. Presenter opens Annotations: every follower's dock shows Annotations.
  2. Presenter runs CDC and brings its tab to the front. A follower with Pro
     sees an empty CDC panel to run their own analysis in; a follower on an
     Open Core licence (post-beta) gets no panel and the overlay's notice.
  3. Presenter closes the panel: the follower's session-opened tab closes; a
     tab the follower opened before stays.
- **Tier-gate scenarios.** `kBetaPeriod = true`: every follower gets every
  panel. `kBetaPeriod = false`: Pro panels need Pro (or EDU / Enterprise) on
  the follower's side.

### 19.2 Automation Assessment

| Capability | Assessment |
|------------|------------|
| Presenter publishes the front panel; follower opens and later closes session-opened panels; Pro panel withheld without Pro; follower's own tabs kept | **Strong** — `test/features/collaboration/collab_presenter_bridge_test.dart` "the analysis panel" group. `[Coverage: WIDGET]` |
| Which panels degrade, for which tiers and builds | **Strong** — `test/features/collaboration/collab_view_degradation_provider_test.dart`. `[Coverage: UNIT_TEST]` |
| Panel tier agrees with the action that shows it | **Strong** — `test/domain/models/analysis/analysis_panel_kind_test.dart`. `[Coverage: UNIT_TEST]` |

### 19.3 Shared annotations — the open-core half

- **What it does.** During a collaborative session, `CollabAnnotationSync`
  (per tab, active tab only) takes a baseline of the tab's notes — those never
  publish — then stamps every note written during the session with the
  session's layer (`session:<code>`), the author's participant id and the
  author's colour as an ARGB value, and publishes it; edits republish and
  deletes withdraw. Others' notes arrive in the tab's own annotation store.
  Somebody else's note is put back if edited here, and deleting it removes it
  here only unless we host. A tab whose Inspector holds an unapplied
  annotation draft raises `annotationWritingProvider`, from the first edit
  until the draft is saved, discarded or the tab closes, which the session
  turns into
  "…is writing a note…". At session end `collabAdoptionOfferProvider` offers
  keep all / keep only mine / discard (`adoptSessionLayer`); kept notes of
  your own lose their author id and become editable. The Annotations panel
  groups a session's notes under the layer's label, with Hide layer / Show
  layer (hidden notes leave the canvas) and Delete layer, and shows each
  session note in its author's frozen colour; others' notes have no Edit.
- **Steps and expected behavior.** The two-machine walk is in the
  collaboration overlay's own verification guide; on one machine, verify the
  layer UI by loading a `.netcrux` session containing annotations with
  `sessionLayerId`: one heading per layer, Hide layer takes its notes off the
  canvas, Delete layer asks and removes them all, and a note with another
  participant's `authorId` has no Edit.
- **Edge cases.** A note from before the session edited during it does not
  publish. A state that predates our own just-published note does not remove
  it. A note deleted here by a guest comes back only if its author changes it.

### 19.3 Automation Assessment

| Capability | Assessment |
|------------|------------|
| Baseline never published; stamping, publish, republish, withdraw; incoming add/edit/remove; read-only revert; guest vs host delete; stale-state guard; writing signal; adoption offer | **Strong** — `test/features/collaboration/collab_annotation_sync_test.dart`. `[Coverage: WIDGET]` |
| Keep all / keep only mine / discard; offer answered once; unanswered offer keeps all | **Strong** — `test/features/collaboration/collab_annotation_adoption_test.dart`. `[Coverage: UNIT_TEST]` |
| Layer grouping, hide/show (canvas markers), delete as a unit, read-only Edit | **Strong** — `test/features/annotations/widgets/annotations_panel_layers_test.dart`. `[Coverage: WIDGET]` |
| Session fields round-trip `.netcrux`; edit keeps them; a dirty Inspector draft raises the writing signal until it is saved, discarded or its tab closes; another participant's note is read-only rows | **Strong** — `test/domain/models/annotation_test.dart`, `test/features/inspector/widgets/annotation_inspector_section_test.dart`. `[Coverage: UNIT_TEST + WIDGET]` |

### 19.4 Export Review Minutes — the open-core seam (from 1.2)

- **What it does.** **File > Export Review Minutes…** (and the command palette)
  is a `NetcruxAction`, the same action WaveCrux has under the same name. It is
  a host's tool, so it is Enterprise and carries the ENT badge before the
  click; taking part in a session is free and a guest may not export. The open
  core owns the entry point, the tier gate (`allowProAction`, feature
  `collaboration`) and `reviewMinutesOpenerProvider`, which is `null` here; the
  overlay builds the minutes and their preview. It is enabled while a session
  is live, or when the active tab holds notes a session wrote
  (`ActiveTabActionFlags.hasSessionNotes`), and is not offered in the browser.
- **Steps and expected behavior.**
  1. Open-source desktop build, open the **File** menu. Expected: **Export
     Review Minutes… (ENT)** is the last item of the last group, below Leave
     Session; it has no keyboard shortcut. It is greyed with no session notes
     in the active tab.
  2. Load a `.netcrux` session whose annotations carry a `sessionLayerId`.
     Expected: the item enables.
  3. Choose it during the beta. Expected: a "requires NetCrux Pro" notice;
     nothing opens.
  4. Command palette, type "minutes". Expected: Export Review Minutes… with the
     ENT badge.
  5. Browser build. Expected: not offered anywhere.
- **Tier-gate scenarios.**
  - `kBetaPeriod = true`: the gate admits every tier; with no overlay the
    "requires NetCrux Pro" notice, never a silent no-op.
  - `kBetaPeriod = false`, Open Core / EDU / Pro licence: the upgrade dialog
    naming Enterprise, and one `tier.gate_hit` with `feature: collaboration`,
    `required: enterprise`.
  - `kBetaPeriod = false`, Enterprise, no overlay: the "requires NetCrux Pro"
    notice.

### 19.4 Automation Assessment

| Capability | Assessment |
|------------|------------|
| Enterprise tier and `collaboration` feature; File category; menu and palette surfaces; visible on desktop, hidden in the browser; enabled by a live session or session notes only | **Strong** — `test/core/shortcuts/netcrux_action_descriptors_test.dart` "collaborative sessions" group. `[Coverage: UNIT_TEST]` |
| File-menu placement, last in the session group | **Strong** — `test/core/shortcuts/menu_layout_test.dart`. `[Coverage: UNIT_TEST]` |
| Routes through the Pro-action gate and `reviewMinutesOpenerProvider`; with no opener, the notice | **Strong** — `test/features/workspace/services/workspace_action_dispatch_table_test.dart`, `test/services/collaboration/collaboration_session_openers_test.dart`. `[Coverage: WIDGET]` |
| Denial at Open Core with the beta off records `collaboration` / `enterprise`; Enterprise and the beta never do | **Strong** — `test/services/telemetry/tier_gate_events_test.dart`. `[Coverage: WIDGET]` |
| The active-tab flag follows session notes; session id from a layer id | **Strong** — `test/features/workspace/providers/active_tab_action_flags_provider_test.dart`, `test/features/collaboration/collab_annotation_sync_test.dart`. `[Coverage: UNIT_TEST]` |

## Adding a section

Add a new top-level section the same day the corresponding feature ships. Do not pre-write speculative content — the section is created when an item is ready to be verified.

---

## 99. Sign-off

- [ ] All shipped-feature sections above signed off
- [ ] Open Core SHA: ____________________
- [ ] Verifier: ____________________
- [ ] Date: ____________________
- [ ] Platforms: ____________________
