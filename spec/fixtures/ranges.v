module ranges(input [31:2] a, input [0:7] b, output [3:0] y, output [0:3] z);
  assign y = ~a[5:2];
  assign z = ~b[2:5];
endmodule
