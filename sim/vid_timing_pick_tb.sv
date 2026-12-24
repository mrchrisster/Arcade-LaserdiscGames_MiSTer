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
	wire [127:0] status; wire fsd, vgs, dv, mig; wire [63:0] snew; wire [1:0] timing;
	hps_io #(.CONF_STR("T;;"), .VDNUM(1)) io (.clk_sys(clk), .HPS_BUS(bus), .EXT_BUS(ext), .status(status), .status_in({64'd0, snew}), .status_set(mig),
		.forced_scandoubler(fsd), .vga_scaler(vgs), .direct_video(dv), .status_menumask(16'd0), .ioctl_wait(1'b0), .ioctl_upload_req(1'b0),
		.info_req(1'b0), .new_vmode(1'b0), .video_rotated(1'b0));
	vid_timing_pick #(.ASK_BITS(8)) dut (.clk(clk), .status(status[63:0]), .forced_scandoubler(fsd), .vga_scaler(vgs), .direct_video(dv),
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

	function [127:0] oldv(input [1:0] v, input [63:0] o); oldv = {64'd0, o & ~64'h00C0_0000_0060_0000} | ({126'd0, v} << 21); endfunction
	function [127:0] newv(input [1:0] v, input [63:0] o); newv = {64'd0, o & ~64'h00C0_0000_0060_0000} | ({126'd0, v} << 54); endfunction
	integer v, k; reg [63:0] o;
	initial begin
		repeat (5) @(posedge clk); ini(0); send(0); want(1, 0, "nothing saved");
		for (k = 0; k < 40; k = k + 1) begin
			o = k == 0 ? 64'd0 : {$random, $random}; o[0] = 0;
			for (v = 0; v < 4; v = v + 1) begin
				// saved by this core
				asks = 0; send(newv(v, o)); want(v == 0 ? 1 : v == 1 ? 0 : v, newv(v, o), "new setting");
				repeat (600) @(posedge clk); poll; want(v == 0 ? 1 : v == 1 ? 0 : v, newv(v, o), "new setting later");
				if (asks) begin errors = errors + 1; $display("ERROR asked without need"); end
				// saved by an older core, reset first held as MiSTer does
				send(oldv(v, o) | 1); repeat (600) @(posedge clk);
				if (asks) begin errors = errors + 1; $display("ERROR asked during reset"); end
				want(v < 2 ? 1 : v, oldv(v, o) | 1, "old setting in reset");
				send(oldv(v, o)); want(v < 2 ? 1 : v, oldv(v, o), "old setting");
				repeat (600) @(posedge clk); poll;
				want(v < 2 ? 1 : v, v < 2 ? oldv(v, o) : newv(v, o), "old setting moved");
				if (v >= 2 && !asks) begin errors = errors + 1; $display("ERROR never asked"); end
				// afterwards the menu can choose 480i and 480p again
				if (v >= 2) begin asks = 0; send(newv(0, o)); want(1, newv(0, o), "then 480i"); send(newv(1, o)); want(0, newv(1, o), "then 480p"); end
			end
		end
		// MiSTer.ini: bit 2 vga_scaler, 4 forced_scandoubler, 10 direct_video
		for (k = 0; k < 8; k = k + 1) begin
			ini((k[0] << 2) | (k[1] << 4) | (k[2] << 10));
			for (v = 0; v < 4; v = v + 1) begin
				send(newv(v, 0)); want(v > 1 ? v : (v == 1 || k[1] || (k[0] && !k[2])) ? 0 : 1, newv(v, 0), "ini"); end
		end
		$display("%0d checks, %0d errors: %0s", checks, errors, errors ? "FAIL" : "PASS"); $finish;
	end
endmodule
