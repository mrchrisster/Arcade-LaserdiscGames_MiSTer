// Picture timing choice with the real hps_io in between: MiSTer's side sends the saved settings over HPS_BUS, fetches the
// settings the core asks to have changed, and sends those back.   sim/run_vid_timing_pick_sim.sh
`timescale 1ns/1ps
module vid_timing_pick_tb;
	reg clk = 0; always #6.25 clk = ~clk;
	reg [15:0] din = 0; reg strobe = 0, en = 0;
	wire [45:0] bus;
	assign bus[45:42] = 0; assign bus[41:38] = 0;
	assign bus[35] = 0; assign bus[34] = en; assign bus[33] = strobe; assign bus[31:16] = din;
	wire [15:0] dout = bus[15:0];
	wire [35:0] ext; assign ext[32] = 0;   // not connected in the core, reads as 0
	wire [127:0] status; wire fsd, vgs, dv, mig, iok, ics, iyp, isg; wire [63:0] snew; wire [1:0] timing;
	hps_io #(.CONF_STR("T;;"), .VDNUM(1)) io (.clk_sys(clk), .HPS_BUS(bus), .EXT_BUS(ext), .status(status), .status_in({64'd0, snew}), .status_set(mig),
		.forced_scandoubler(fsd), .vga_scaler(vgs), .direct_video(dv), .ini_ok(iok), .ini_csync(ics), .ini_ypbpr(iyp), .ini_sog(isg), .status_menumask(16'd0), .ioctl_wait(1'b0), .ioctl_upload_req(1'b0),
		.info_req(1'b0), .new_vmode(1'b0), .video_rotated(1'b0));
	vid_timing_pick #(.ASK_BITS(8)) dut (.clk(clk), .status(status[63:0]), .forced_scandoubler(fsd), .vga_scaler(vgs), .direct_video(dv),
		.ini_ok(iok), .composite_sync(ics), .ypbpr(iyp), .vga_sog(isg),
		.timing(timing), .status_new(snew), .migrate(mig));
	integer errors = 0, checks = 0, asks = 0;
	always @(posedge clk) if (mig) asks = asks + 1;

	reg [15:0] rd;
	task word(input [15:0] w); begin
		@(posedge clk); #1 din = w; strobe = 1; @(posedge clk); #1 strobe = 0; repeat (3) @(posedge clk); rd = dout; end endtask
	task start; begin @(posedge clk); #1 en = 1; repeat (2) @(posedge clk); end endtask
	task stop; begin @(posedge clk); #1 en = 0; repeat (3) @(posedge clk); end endtask
	task send(input [127:0] s); integer i; begin start; word(16'h1E); for (i = 0; i < 8; i = i + 1) word(s[i*16 +: 16]); stop; end endtask
	task ini(input [15:0] c); begin start; word(16'h01); word(c); stop; end endtask
	// what MiSTer does all the time: look for a new request number, then fetch and send back
	reg [3:0] last = 0; reg [127:0] got;
	task poll; integer i; reg nu; begin
		start; word(16'h29); nu = rd[7:4] == 4'hA && rd[3:0] != last; last = rd[3:0];
		if (nu) for (i = 0; i < 8; i = i + 1) begin word(0); got[i*16 +: 16] = rd; end
		stop; if (nu) send(got); end endtask
	task want(input [1:0] t, input [127:0] s, input [8*40-1:0] what); begin
		repeat (4) @(posedge clk); checks = checks + 1;
		if (timing !== t || status !== s) begin errors = errors + 1; $display("ERROR %0s: timing %0d want %0d, status %h want %h", what, timing, t, status, s); end end endtask

	localparam [63:0] PLACES = 64'h06C0_0000_0060_0000;   // oldest [22:21], older [55:54], new [58:57]
	function [127:0] val(input [1:0] a, input [1:0] b, input [1:0] c, input [63:0] o);
		val = {64'd0, o & ~PLACES} | ({126'd0, a} << 21) | ({126'd0, b} << 54) | ({126'd0, c} << 57); endfunction
	function [1:0] tim(input [1:0] v, input crt); tim = v == 0 ? {1'b0, crt} : v - 2'd1; endfunction
	// what an older choice is in the new menu (0 Auto, 1 480p, 2 480i, 3 240p); b, the later place, counts if it says something
	function [1:0] place(input [1:0] a, input [1:0] b);
		case ({b, a}) 4'b00_01: place = 2; 4'b00_10: place = 3; 4'b01_00, 4'b01_01, 4'b01_10, 4'b01_11: place = 1;
			4'b10_00, 4'b10_01, 4'b10_10, 4'b10_11: place = 3; default: place = 0; endcase endfunction
	integer v, k, c, a, b; reg [63:0] o; reg crt; reg [1:0] p;
	initial begin
		// before MiSTer.ini has arrived: never 31 kHz by itself
		repeat (5) @(posedge clk); send(0); want(1, 0, "before the ini, settings there");
		ini(0); want(0, 0, "nothing saved, HDMI"); ini(1 << 3); want(1, 0, "nothing saved, CRT");
		for (k = 0; k < 40; k = k + 1) begin
			o = k == 0 ? 64'd0 : {$random, $random}; o[0] = 0; crt = k[0]; ini(crt ? 1 << 5 : 0);
			for (v = 0; v < 4; v = v + 1) begin      // saved by this core
				asks = 0; send(val(0, 0, v, o)); want(tim(v, crt), val(0, 0, v, o), "new setting");
				repeat (600) @(posedge clk); poll; want(tim(v, crt), val(0, 0, v, o), "new setting later");
				if (asks) begin errors = errors + 1; $display("ERROR asked without need"); end end
			for (a = 0; a < 4; a = a + 1) for (b = 0; b < 4; b = b + 1) if (a + b > 0) begin   // older cores, reset first held as MiSTer does
				p = place(a, b); asks = 0; send(val(a, b, 0, o) | 1); repeat (600) @(posedge clk);
				if (asks) begin errors = errors + 1; $display("ERROR asked during reset"); end
				want(tim(p, crt), val(a, b, 0, o) | 1, "old setting in reset");
				send(val(a, b, 0, o)); want(tim(p, crt), val(a, b, 0, o), "old setting");
				repeat (600) @(posedge clk); poll; want(tim(p, crt), val(0, 0, p, o), "old setting moved");
				if (!asks) begin errors = errors + 1; $display("ERROR never asked"); end
				asks = 0; for (c = 0; c < 4; c = c + 1) begin send(val(0, 0, c, o)); want(tim(c, crt), val(0, 0, c, o), "then the menu"); end end
		end
		// MiSTer.ini: bit 2 vga_scaler, 3 composite_sync, 4 forced_scandoubler, 5 ypbpr, 9 vga_sog, 10 direct_video
		for (k = 0; k < 64; k = k + 1) begin
			ini((k[0] << 2) | (k[1] << 3) | (k[2] << 4) | (k[3] << 5) | (k[4] << 9) | (k[5] << 10));
			crt = k[5] || ((k[1] || k[3] || k[4]) && !k[0] && !k[2]);
			for (v = 0; v < 4; v = v + 1) begin send(val(0, 0, v, 0)); want(tim(v, crt), val(0, 0, v, 0), "ini"); end end
		$display("%0d checks, %0d errors: %0s", checks, errors, errors ? "FAIL" : "PASS"); $finish;
	end
endmodule
