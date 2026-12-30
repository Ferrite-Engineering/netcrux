// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// One clock reaching flip-flops in nested submodules. Elaborated with
// `flatten`, Yosys names each flip-flop by the instance path it sat in
// (`$flatten\u_a.\u_s.$procdff$N`), which is what grouping a high fan-out
// net's hidden sinks by module reads.

module leaf (
    input  wire clk,
    input  wire d,
    output reg  q0,
    output reg  q1
);
  always @(posedge clk) q0 <= d;
  always @(posedge clk) q1 <= q0;
endmodule

module pair (
    input  wire       clk,
    input  wire [1:0] d,
    output wire [3:0] q
);
  leaf u_s (.clk(clk), .d(d[0]), .q0(q[0]), .q1(q[1]));
  leaf u_t (.clk(clk), .d(d[1]), .q0(q[2]), .q1(q[3]));
endmodule

module flatten_fanout (
    input  wire       clk,
    input  wire [5:0] d,
    output wire [10:0] q
);
  reg r;
  always @(posedge clk) r <= d[5];
  assign q[10] = r;
  pair u_a (.clk(clk), .d(d[1:0]), .q(q[3:0]));
  pair u_b (.clk(clk), .d(d[3:2]), .q(q[7:4]));
  leaf u_c (.clk(clk), .d(d[4]), .q0(q[8]), .q1(q[9]));
endmodule
