# Vendored: elkrs

Upstream: https://github.com/depetrol/elkrs · commit `2651159` (crates.io 0.1.1,
2026-06-17), copied verbatim except for the upstream `.git` directory and the
downloaded `elk/` source tree its README describes.

Why vendored rather than a registry dependency: the port has one author and a
handful of commits, and NetCrux's schematic quality rides on it. Carrying the
source, its 201-case golden corpus, the Java oracle and the differential
fuzzer means every ELK upgrade or local patch can be proved byte-exact here,
without waiting on upstream.

Licence: the crate is labelled Apache-2.0; it is a translation of Eclipse
Layout Kernel source, which is EPL-2.0. NetCrux treats the vendored tree as
EPL-2.0, the licence it already accepts for the vendored elkjs, and records
both in `NOTICES`. Any change to files under `src/` must stay in this tree,
which is public with the open core.

## Local changes

Carried here since 2026-10-21 and offered upstream as stacked branches on
https://github.com/Ferrite-Engineering/elkrs: `netlist-corpus` (`ac1351b`),
`explicit-stacks` (`27df83f`) on it, and on that `wasm-seed-ci`
(`1c0f2c1`) and `more-explicit-stacks` (`abceba3`); `u2-progress-cancel`
(`d8c9761`) is on `wasm-seed-ci`. This tree is upstream `2651159` plus those
five commits, file for file, except that the fork's
`.github/workflows/wasm.yml` is not copied here (NetCrux's own CI runs the
same steps). To see them, check out the fork and run
`git diff 2651159 u2-progress-cancel` and
`git diff explicit-stacks more-explicit-stacks`. When upstream merges them,
re-vendor from upstream and delete this section.

1. **Real-netlist corpus and benches.** `goldens/netlists/` holds four
   schematic scopes NetCrux lays out (PicoRV32, ISC; VexRiscv and its two
   caches, MIT) as ELK JSON, with the geometry elkjs 0.9.3 produces for each
   as the expectation; `goldens/netlists/PROVENANCE.md` records sources,
   licences and commands. `tests/netlist_corpus.rs` checks every coordinate
   exactly, `benches/netlist_layout.rs` times them (criterion), and
   `tools/elkjs_layout.js` and `tools/netlist_geometry.py` regenerate the
   expectations. Adds dev-dependencies `flate2` and `criterion` only.
2. **Explicit stacks instead of per-node recursion** in
   `src/alg_layered/components.rs`, `src/alg_layered/p1cycles/depth_first.rs`,
   `src/alg_layered/p1cycles/dfs_node_order.rs`,
   `src/alg_layered/p2layers/network_simplex.rs`,
   `src/alg_layered/p2layers/coffman_graham.rs` and
   `src/alg_common/networksimplex.rs` (`dfs`, `tight_tree_dfs`,
   `postorder_traversal`). Visit order is unchanged: the 201 goldens and the
   netlist corpus pass, the corpus output is byte-identical to `2651159`, and
   so is the output for 5,000 random graphs across the cycle-breaking,
   layering and node-placement strategies. `tests/deep_graphs.rs` lays out
   10,000-node chains on a 1 MiB thread, which overflowed before. This is
   what let `native/elk_ffi` drop its 256 MiB layout thread.
3. **wasm32-unknown-unknown.** `src/alg_force/provider.rs` uses the fixed
   seed 1 for `randomSeed=0` on that target, where `SystemTime::now` panics.
   `tests/wasm.rs` runs goldens, a corpus case, that seed and a 10,000-node
   chain under Node (`wasm-pack test --node --release native/vendor/elkrs
   --test wasm`), and the NetCrux CI `rust` job runs it. Adds the wasm32-only
   dev-dependency `wasm-bindgen-test`.
4. **Two more walks on explicit stacks**, found when the crate ran as
   WebAssembly in a browser Web Worker (NetCrux's `native/elk_wasm`), where
   the engine's stack is far tighter than a native thread's:
   `HyperedgeDummyMerger`'s port walk (`dfs` in
   `src/alg_layered/processors/hyperedge_dummy_merger.rs`) and
   Brandes-Koepf's `place_block` (`src/alg_layered/p4nodes/bk_compactor.rs`,
   now a stack of suspended block walks that resume in the recursive
   order). The 201 goldens and the netlist corpus pass, and the output for
   the corpus and NetCrux's own parity scopes is byte-identical to the tree
   before this change. `tests/deep_graphs.rs` gains
   `netlist_corpus_on_a_tight_stack`, the corpus on a 128 KiB thread, which
   overflowed before. Fork branch `more-explicit-stacks`.
5. **Progress reports and cooperative cancel.** `src/core/progress.rs`
   (new) holds a `LayoutMonitor`: an optional progress callback and an
   optional `CancelToken` another thread can set, installed for one run on
   the calling thread. `Elk::layout_json_with_monitor` and
   `RecursiveGraphLayoutEngine::layout_with_monitor` take one and return
   `LayoutError::Cancelled` (and no graph) for a cancelled run. ELK Layered
   (`src/alg_layered/elk_layered.rs`) reports each pipeline step as one of
   its five phases with the fraction of steps done, and checks the token at
   every step; `p3order/layer_sweep.rs` checks it at each layer of a sweep
   and `alg_common/networksimplex.rs` in its pivot loop, and the engine
   before each graph it lays out. With no monitor every check is a no-op,
   and a monitor only observes: the 201 goldens and the netlist corpus
   pass, a monitored run of every golden and two corpus cases gives the
   same bytes as `layout_json` (`tests/progress_cancel.rs`), and so do the
   whole corpus and 5,000 random graphs against `2651159`. `native/elk_ffi`
   runs each solve as a job on top of it, which is how NetCrux shows layout
   progress and stops a solve on request. Fork branch
   `u2-progress-cancel`.
6. **Cancel checks outside the pipeline steps** (2.1, not yet on the fork).
   A cancel that arrived while a large graph was being read, handed back or
   written out was not seen until that work ended, which on a
   100,000-cell scope kept a core busy for a second or more after the user
   pressed Cancel, and a cancel after the last pipeline step did not stop
   the run at all. `Elk::layout_json_with_monitor` (`src/core/mod.rs`) now
   installs the monitor around the whole run, checking after the JSON parse,
   the import and the layout; `src/core/json.rs` checks per node and per
   edge while importing and stops writing children and edges once
   cancelled; `src/alg_layered/importer.rs` checks per node and edge,
   `provider.rs` before the transfer and `transferrer.rs` per node and edge
   in it; `p4nodes/bk.rs` between its phases and layouts; and
   `alg_common/networksimplex.rs` while removing leaf subtrees and while
   tightening the feasible tree (both leave a feasible layering, and the cut
   values and pivoting are skipped). With no monitor, or one that is never
   cancelled, every check is a no-op: the 201 goldens, the netlist corpus
   and `tests/progress_cancel.rs` pass unchanged. `native/elk_ffi` also stops
   serializing a cancelled job's document, and its test
   `a_cancel_stops_a_large_chain_promptly_wherever_it_lands` cancels a
   60,000-node chain at eight points of its solve and bounds each cancel at
   an eighth of the solve time (200 ms at least).
