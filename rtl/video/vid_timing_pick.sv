// Which picture timing runs. The menu entry is "Auto,HDMI 480p,CRT 480i,CRT 240p" (status[59:58]), so an untouched setting is Auto.
// (Uses status[59:58] on the CHD branch so status[57:56] remains free for Training (Arrows).)
//
// Auto goes by MiSTer.ini, as in the MiSTer DVD & MPEG-2 cores: a CRT set up there (composite_sync, ypbpr or vga_sog,
// without vga_scaler and forced_scandoubler; or direct_video) gets CRT 480i/576i, everything else HDMI 480p/576p.
// Until MiSTer has sent these settings (ini_ok) it stays on CRT 480i, so a 15 kHz CRT never sees 31 kHz.
//
// Settings saved by older cores (status[55:54] or status[22:21]) are migrated to status[59:58].
module vid_timing_pick #(parameter integer ASK_BITS = 26)   // 2^26 at 80 MHz = 0.8 s
(
	input  wire        clk,
	input  wire [63:0] status,
	input  wire        ini_ok,               // MiSTer.ini cfg bits have arrived
	input  wire        composite_sync, ypbpr, vga_sog,
	input  wire        forced_scandoubler, vga_scaler, direct_video,
	output reg   [1:0] timing = 2'd1,        // 0 HDMI 480p/576p, 1 CRT 480i/576i, 2 CRT 240p/288p
	output reg  [63:0] status_new = 0,
	output reg         migrate = 1'b0
);
	localparam [1:0] AUTO = 2'd0, P480 = 2'd1, I480 = 2'd2, P240 = 2'd3;
	wire       old = |status[55:54] | (|status[22:21]);
	wire [1:0] moved = |status[55:54]         ? (status[55:54] == 2'd1 ? P480 : status[55:54] == 2'd2 ? P240 : AUTO)
	                 : status[22:21] == 2'd1  ? I480
	                 : status[22:21] == 2'd2  ? P240 : AUTO;
	wire [1:0] sel = old ? moved : status[59:58];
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
				status_new <= {status[63:60], moved, status[57:56], 2'b00, status[53:23], 2'b00, status[20:0]};
			end
		end
	end
endmodule
