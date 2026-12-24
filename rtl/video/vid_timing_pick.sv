// Which picture timing runs. The menu entry is "CRT 480i,HDMI 480p,CRT 240p,Film 24Hz" (status[55:54]), so an untouched
// setting is CRT 480i.
//
// Cores up to 20261224b kept the choice in status[22:21] as "HDMI 480p,CRT 480i,CRT 240p,Film 24Hz":
//   0  never changed, or HDMI 480p: cannot be told apart, becomes the new default
//   1  CRT 480i: the new default anyway
//   2, 3  CRT 240p, Film 24Hz: used as they are, and MiSTer is asked to move them to the new place (migrate), so that the menu
//         shows them and can change them. Asked again about once a second until it has happened.
// status[0] is MiSTer's reset: a copy of the settings taken while it is set would keep the core in reset.
//
// CRT 480i is of no use on a VGA monitor. With forced_scandoubler or vga_scaler in MiSTer.ini it becomes 480p.
module vid_timing_pick #(parameter integer ASK_BITS = 26)   // 2^26 at 80 MHz = 0.8 s
(
	input  wire        clk,
	input  wire [63:0] status,
	input  wire        forced_scandoubler, vga_scaler, direct_video,
	output reg   [1:0] timing = 2'd1,        // 0 HDMI 480p, 1 CRT 480i, 2 CRT 240p, 3 Film 24Hz
	output reg  [63:0] status_new = 0,
	output reg         migrate = 1'b0
);
	wire       old = status[22];
	wire [1:0] sel = old ? status[22:21] : status[55:54];
	wire       vga = forced_scandoubler | (vga_scaler & ~direct_video);

	reg [ASK_BITS-1:0] cnt = 0;
	always @(posedge clk) begin
		timing  <= sel[1] ? sel : {1'b0, ~sel[0] & ~vga};
		migrate <= 1'b0;
		if (!old || status[0]) cnt <= 0;
		else begin
			cnt <= cnt + 1'd1;
			if (&cnt) begin
				migrate    <= 1'b1;
				status_new <= {status[63:56], status[22:21], status[53:23], 2'b00, status[20:0]};
			end
		end
	end
endmodule
