# flatten_fanout: captured fixture provenance

One clock reaching flip-flops in nested submodules, written for NetCrux and
elaborated by Yosys with `flatten`. Committed for the names `flatten` gives
the flip-flops: a cell with a generated name is written `$flatten`, then each
instance it sat in as `\name.`, then its local name
(`$flatten\u_a.\u_s.$procdff$5`, `$flatten\u_c.$procdff$6`), while the top
module's own flip-flop keeps `$procdff$4`. Grouping a high fan-out net's
hidden sinks by module reads the instance path from those names
(`hierarchicalPrefixOf` in `lib/services/layout/fanout_summary_plan.dart`);
`test/services/layout/fanout_summary_plan_test.dart` holds it to that.

## `flatten_fanout.v` (source)

- **Written for:** NetCrux, for this fixture.
- **License:** Apache-2.0, like the rest of this repository (SPDX:
  `Apache-2.0`).
- **sha256:** `ab01e315d5f4caf3029d7a997d217138810159ddcd4d3eb785954244f3b82fe1`
- **Modules:** `leaf` (two flip-flops), `pair` (two `leaf` instances,
  `u_s` and `u_t`), top `flatten_fanout` (one flip-flop `r`, `pair`
  instances `u_a` and `u_b`, `leaf` instance `u_c`).

## `flatten_fanout.netlist.json` (elaborated netlist)

- **Produced by:** Yosys 0.70+post (git sha1 `0c11ea098be`), run beside the
  source:

  ```sh
  yosys -q -p "read_verilog flatten_fanout.v; \
    hierarchy -check -top flatten_fanout; proc; flatten; \
    write_json flatten_fanout.netlist.json"
  ```

  The `creator` field in the document records the Yosys build. The run read
  the source by its absolute path; the directory was then removed from every
  `src` attribute, so each reads `flatten_fanout.v:<line>`, and nothing else
  in the document was changed.
- **sha256:** `08a117ca02164d8762ae6195fe0727f21df8eaf44bbc9657a2eb9337617c51f3`
- **Shape:** 1 module, 11 `$dff` cells on `clk` (two in each of `u_a.u_s`,
  `u_a.u_t`, `u_b.u_s`, `u_b.u_t` and `u_c`, one in the top module) and the
  `$scopeinfo` cells `flatten` leaves for each instance.
- **Opening it in NetCrux:** File → Open Netlist JSON…
