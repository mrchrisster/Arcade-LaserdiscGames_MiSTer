//============================================================================
//  Thayer's Quest: skip the name entry (OSD option "Skip Name Entry").
//
//  The program ROM is not changed.  When the option is on, 24 bytes read
//  differently (tq_u33.bin; docs/thayers_quest_name_skip.md):
//
//    178B  the name entry stores TRAYDOR and takes its normal way out
//          LD HL,1799 / LD DE,A64A / LD BC,0008 / LDIR / JP 17F4 / 7,"TRAYDOR"
//    08EA  a saved game continues without the question "do you want to continue"
//          JR 091D, the program's own path for the answer Yes
//
//  The option is taken over when the program fetches 176C, the first
//  instruction of the name entry, so it never changes under running code.
//============================================================================

module tq_name_skip
(
    input             clk,
    input             reset_n,
    input             option,     // OSD, quasi static
    input             is_thayers,
    input      [15:0] addr,       // Z80 address
    input             m1_fetch,   // opcode read in progress
    input       [7:0] rom_q,      // program ROM, one clock after addr
    output      [7:0] q
);

reg       on    = 1'b0;
reg       hit   = 1'b0;
reg [7:0] patch = 8'd0;

always_ff @(posedge clk) begin
    if (!reset_n)                          on <= 1'b0;
    else if (m1_fetch && addr == 16'h176C) on <= option & is_thayers;

    hit <= on;                             // same latency as the ROM
    case (addr)
        16'h08EA: patch <= 8'h18;          // JR 091D
        16'h08EB: patch <= 8'h31;
        16'h178B: patch <= 8'h21;          // LD HL,1799
        16'h178C: patch <= 8'h99;
        16'h178D: patch <= 8'h17;
        16'h178E: patch <= 8'h11;          // LD DE,A64A
        16'h178F: patch <= 8'h4A;
        16'h1790: patch <= 8'hA6;
        16'h1791: patch <= 8'h01;          // LD BC,0008
        16'h1792: patch <= 8'h08;
        16'h1793: patch <= 8'h00;
        16'h1794: patch <= 8'hED;          // LDIR
        16'h1795: patch <= 8'hB0;
        16'h1796: patch <= 8'hC3;          // JP 17F4
        16'h1797: patch <= 8'hF4;
        16'h1798: patch <= 8'h17;
        16'h1799: patch <= 8'd7;           // length, then the name
        16'h179A: patch <= "T";
        16'h179B: patch <= "R";
        16'h179C: patch <= "A";
        16'h179D: patch <= "Y";
        16'h179E: patch <= "D";
        16'h179F: patch <= "O";
        16'h17A0: patch <= "R";
        default:  begin patch <= 8'd0; hit <= 1'b0; end
    endcase
end

assign q = hit ? patch : rom_q;

endmodule
