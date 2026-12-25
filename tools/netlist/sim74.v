// Behavioural 74-series models for simulating netlists read from the schematics. Not for synthesis.
// Port order: outputs, then inputs, in the pin order given in netlist.py.
`timescale 1ns/1ps
module m_74 #(parameter D=1) (output q, qn, input cl_n, d, ck, s_n);
  reg r = 0;
  always @(posedge ck or negedge cl_n or negedge s_n) if (!cl_n) r <= 0; else if (!s_n) r <= 1; else r <= d;
  assign #D q = !s_n | r & cl_n; assign #D qn = !cl_n | !(r | !s_n);
endmodule
module m_161 #(parameter D=1) (output qa, qb, qc, qd, rco, input cl_n, ck, a, b, c, d, ep, ld_n, et);
  reg [3:0] r = 0;
  always @(posedge ck or negedge cl_n) if (!cl_n) r <= 0; else if (!ld_n) r <= {d,c,b,a}; else if (ep & et) r <= r + 1'd1;
  assign #D {qd,qc,qb,qa} = r; assign #D rco = &r & et;
endmodule
module m_85 #(parameter D=1) (output lt, eq, gt, input a0,a1,a2,a3,b0,b1,b2,b3, ilt, ieq, igt);
  wire [3:0] a = {a3,a2,a1,a0}, b = {b3,b2,b1,b0};
  assign #D lt = a < b | a == b & ilt & !ieq; assign #D eq = a == b & ieq; assign #D gt = a > b | a == b & igt & !ieq;
endmodule
// slower than the other gates, so the 1 ns between a counter output and its inverse does not decode as a wrong count
module m_154 #(parameter D=1) (output y0,y1,y2,y3,y4,y5,y6,y7,y8,y9,ya,yb,yc,yd,ye,yf, input a,b,c,d, g1, g2);
  assign #(D+2) {yf,ye,yd,yc,yb,ya,y9,y8,y7,y6,y5,y4,y3,y2,y1,y0} = (g1 | g2) ? 16'hffff : ~(16'd1 << {d,c,b,a});
endmodule
module m_279_3 #(parameter D=1) (output q, input s1_n, s2_n, r_n);
  reg r = 0; always @* if (!(s1_n & s2_n)) r = 1; else if (!r_n) r = 0;
  assign #D q = r;
endmodule
module m_279_2 #(parameter D=1) (output q, input s_n, r_n);
  reg r = 0; always @* if (!s_n) r = 1; else if (!r_n) r = 0;
  assign #D q = r;
endmodule
module m_374 #(parameter D=1) (output q0,q1,q2,q3,q4,q5,q6,q7, input oe_n, ck, d0,d1,d2,d3,d4,d5,d6,d7);
  reg [7:0] r = 0; always @(posedge ck) r <= {d7,d6,d5,d4,d3,d2,d1,d0};
  assign #D {q7,q6,q5,q4,q3,q2,q1,q0} = oe_n ? 8'hzz : r;
endmodule
module m_82s123 #(parameter D=1) (output o0,o1,o2,o3,o4,o5,o6,o7, input a0,a1,a2,a3,a4, cs_n);
  reg [7:0] m[0:31]; initial $readmemh("u114.hex", m);
  assign #D {o7,o6,o5,o4,o3,o2,o1,o0} = cs_n ? 8'hff : m[{a4,a3,a2,a1,a0}];
endmodule
