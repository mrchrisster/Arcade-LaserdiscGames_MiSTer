//============================================================================
//  Dragon's Lair / Space Ace: start-up waits (OSD option "Quick Start").
//
//  The program waits twice while it starts: LD A,F0 / CALL wait, 7.9 s each
//  (F0 = 240 ticks of 30.5 Hz).  Quick Start reads 00 and 04 instead.
//
//      program                                     first   second
//      Dragon's Lair Rev F, F2, Enhanced 1.1, 2.1  121B    1235
//      Space Ace Rev A, A2, A3                     121B    123A
//
//  Before that its self test takes 3.5 s, the same bytes in all of these programs:
//      11AF  LD DE,FFFF   step of an empty loop, 1.9 s     Quick Start reads FF00
//      11C7  LD A,30      48 timer ticks before the timer  01
//      11D1  LD A,32      is measured over two ticks       03
//  The first tick comes at any moment (the loop before is short now), so the count has to start at the
//  second one: 01 and 03 measure two whole ticks, as the original does (always 15xx hex).  With 00 and 02
//  (cores 20270101c to e) it came out as 0A to 15, and at 0A the program runs its timers 8 times slower:
//  Enhanced 2.1 then stood still in its first scene.
//
//  Older setup scripts wrote the short values into the packed programs.  With
//  the option off these read as F0 again, so a packed game starts like the
//  original too.  A place only counts when the bytes around it are right
//  (3E xx CD), checked while the program loads; other revisions are untouched.
//
//  Enhanced 2.1 adds up its own program at start ("ROM CHECKSUM FAILED"), so only
//  the LD A,xx itself sees the short value: the byte read right after the opcode
//  one address before it.  Every other read gets F0, what the original holds.
//============================================================================

module dl_quick_start
(
    input             clk,
    input             dl_wr,      // program ROM download
    input      [24:0] dl_addr,
    input       [7:0] dl_data,
    input             option,     // OSD, quasi static
    input             enable,     // Dragon's Lair or Space Ace
    input      [15:0] addr,       // Z80 address
    input             m1_fetch,   // Z80 is fetching an opcode at addr
    input       [7:0] rom_q,      // program ROM, one clock after addr
    output      [7:0] q
);

localparam [15:0] W1 = 16'h121B, W2_DL = 16'h1235, W2_SA = 16'h123A;
localparam [15:0] T_STEP = 16'h11B0, T_FROM = 16'h11C8, T_TO = 16'h11D2;

reg [2:0] ok1 = 3'd0, okd = 3'd0, oks = 3'd0;
reg [8:0] okt = 9'd0;                     // self test
always_ff @(posedge clk) begin
    if (dl_wr) begin
        if (dl_addr == 25'd0) begin
            ok1 <= 3'd0; okd <= 3'd0; oks <= 3'd0; okt <= 9'd0;
        end
        case (dl_addr)
            {9'd0, W1}    - 25'd1: ok1[0] <= (dl_data == 8'h3E);
            {9'd0, W1}           : ok1[1] <= (dl_data == 8'hF0 || dl_data == 8'h00);
            {9'd0, W1}    + 25'd1: ok1[2] <= (dl_data == 8'hCD);
            {9'd0, W2_DL} - 25'd1: okd[0] <= (dl_data == 8'h3E);
            {9'd0, W2_DL}        : okd[1] <= (dl_data == 8'hF0 || dl_data == 8'h30);
            {9'd0, W2_DL} + 25'd1: okd[2] <= (dl_data == 8'hCD);
            {9'd0, W2_SA} - 25'd1: oks[0] <= (dl_data == 8'h3E);
            {9'd0, W2_SA}        : oks[1] <= (dl_data == 8'hF0 || dl_data == 8'h30);
            {9'd0, W2_SA} + 25'd1: oks[2] <= (dl_data == 8'hCD);
            {9'd0, T_STEP} - 25'd1: okt[0] <= (dl_data == 8'h11);
            {9'd0, T_STEP}        : okt[1] <= (dl_data == 8'hFF);
            {9'd0, T_STEP} + 25'd1: okt[2] <= (dl_data == 8'hFF);
            {9'd0, T_FROM} - 25'd1: okt[3] <= (dl_data == 8'h3E);
            {9'd0, T_FROM}        : okt[4] <= (dl_data == 8'h30);
            {9'd0, T_FROM} + 25'd1: okt[5] <= (dl_data == 8'hBA);
            {9'd0, T_TO}   - 25'd1: okt[6] <= (dl_data == 8'h3E);
            {9'd0, T_TO}          : okt[7] <= (dl_data == 8'h32);
            {9'd0, T_TO}   + 25'd1: okt[8] <= (dl_data == 8'hBA);
            default: ;
        endcase
    end
end

reg       hit   = 1'b0;                    // same latency as the ROM
reg [7:0] patch = 8'hF0;
reg [15:0] last_op = 16'd0;               // address of the instruction being executed
wire dl = (&ok1) & (&okd), sa = (&ok1) & (&oks);
wire t_at = (addr == T_STEP) | (addr == T_FROM) | (addr == T_TO);
wire w_at = ((addr == W1) & (dl | sa)) | ((addr == W2_DL) & dl) | ((addr == W2_SA) & sa);
wire short_now = option & ~m1_fetch & (last_op == addr - 16'd1);
always_ff @(posedge clk) begin
    hit <= enable & (w_at | (t_at & short_now & (dl | sa) & (&okt)));   // the self test holds its own bytes, only the short value is put in
    if (m1_fetch) last_op <= addr;
    patch <= t_at ? ((addr == T_TO) ? 8'h03 : (addr == T_FROM) ? 8'h01 : 8'h00) : !short_now ? 8'hF0 : (addr == W1) ? 8'h00 : 8'h04;
end

assign q = hit ? patch : rom_q;

endmodule
