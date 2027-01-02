// Which picture timing runs. The menu entry is "Auto,HDMI 480p,CRT 480i,CRT 240p" (status[58:57]; the CHD core has it at
// status[59:58], both places are public), so an untouched setting is Auto.
//
// Auto goes by MiSTer.ini, as in the MiSTer DVD core: a CRT set up there (composite_sync, ypbpr or vga_sog, without vga_scaler
// and forced_scandoubler; or direct_video) gets CRT 480i, everything else HDMI 480p. Until MiSTer has sent these settings
// (ini_ok) it is CRT 480i, so that a 15 kHz CRT never sees 31 kHz. An entry other than Auto is used as chosen.
//
// Settings saved by older cores are used, and MiSTer is asked to move them to the new place (migrate), so that the menu shows
// them and can change them. Asked again about once a second until it has happened.
//   20261224c to 20261227b  status[55:54] = CRT 480i,HDMI 480p,CRT 240p,Film 24Hz. 480i was the default: Auto
//   up to 20261224b         status[22:21] = HDMI 480p,CRT 480i,CRT 240p,Film 24Hz. 480p was the default: Auto
// The later place counts if it says something. Film 24Hz no longer exists: Auto.
// status[0] is MiSTer's reset: a copy of the settings taken while it is set would keep the core in reset.
module vid_timing_pick #(parameter integer ASK_BITS = 26)   // 2^26 at 80 MHz = 0.8 s
(
	input  wire        clk,
	input  wire [63:0] status,
	input  wire        ini_ok,               // the settings below have arrived
	input  wire        composite_sync, ypbpr, vga_sog,
	input  wire        forced_scandoubler, vga_scaler, direct_video,
	output reg   [1:0] timing = 2'd1,        // 0 HDMI 480p, 1 CRT 480i, 2 CRT 240p
	output reg  [63:0] status_new = 0,
	output reg         migrate = 1'b0
);
	localparam [1:0] AUTO = 2'd0, P480 = 2'd1, I480 = 2'd2, P240 = 2'd3;
	wire       old = |status[55:54] | (|status[22:21]);
	wire [1:0] moved = |status[55:54]         ? (status[55:54] == 2'd1 ? P480 : status[55:54] == 2'd2 ? P240 : AUTO)
	                 : status[22:21] == 2'd1  ? I480
	                 : status[22:21] == 2'd2  ? P240 : AUTO;
`ifdef CHD_VIDEO
	wire [1:0] sel = old ? moved : status[59:58];
`else
	wire [1:0] sel = old ? moved : status[58:57];
`endif
	wire       crt = ~ini_ok | direct_video | ((composite_sync | ypbpr | vga_sog) & ~vga_scaler & ~forced_scandoubler);

	reg [ASK_BITS-1:0] cnt = 0;
	always @(posedge clk) begin
		case (sel)
			AUTO: timing <= {1'b0, crt};
			P480: timing <= 2'd0;
			I480: timing <= 2'd1;
			P240: timing <= 2'd2;
		endcase
		migrate <= 1'b0;
		if (!old || status[0]) cnt <= 0;
		else begin
			cnt <= cnt + 1'd1;
			if (&cnt) begin
				migrate    <= 1'b1;
`ifdef CHD_VIDEO
				status_new <= {status[63:60], moved, status[57:56], 2'b00, status[53:23], 2'b00, status[20:0]};
`else
				status_new <= {status[63:59], moved, status[56], 2'b00, status[53:23], 2'b00, status[20:0]};
`endif
			end
		end
	end
endmodule
