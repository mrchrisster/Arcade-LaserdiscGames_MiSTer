//============================================================================
//  Dragon's Lair / Space Ace: score digits for an external scoreboard.
//
//  Sends what Hypseus Singe sends with -usbscoreboard: 19200 baud, 8N1, three
//  bytes for each digit that changes.
//
//      unit   0 = scoreboard, 1 = Space Ace skill lamps
//      digit  0-5 player 1 (0 = leftmost), 6-11 player 2, 12/13 lives,
//             14/15 credits
//      value  ASCII: 0-9 - e h l p or space; for the lamps
//             0 = none, 1 = ace, 2 = cadet, 4 = captain (sketches/aceanun.ino)
//
//  The line goes to SNAC (a board with its own microcontroller, such as
//  github.com/DirtBagXon/hypseus_scoreboard) and to the MiSTer's own serial
//  port, where Scripts/laserdisc_scoreboard.sh hands it on to a USB adapter.
//  A board plugged in later must fill up as well, so everything is sent again
//  every two seconds.
//============================================================================

module scoreboard_tx
#(
    parameter CLK_HZ = 80_000_000,
    parameter BAUD   = 19200
)
(
    input             clk,
    input             enable,
    input             ace,        // Space Ace: its program writes C to digits only to set the skill lamps
    input      [63:0] digits,     // [3:0] = E038 ... [31:28] = E03F, [35:32] = E030 ... [63:60] = E037
    input       [1:0] skill,      // 0 none, 1 cadet, 2 captain, 3 ace
    output reg        tx          // idle high
);

localparam [15:0] BIT_CLKS = (CLK_HZ + BAUD/2) / BAUD;
localparam [27:0] REFRESH  = CLK_HZ * 2;

initial tx = 1'b1;

reg  [4:0] sent [0:15];           // {known, value}
reg  [2:0] sent_skill = 3'd0;
integer i;
initial for (i = 0; i < 16; i = i + 1) sent[i] = 5'd0;

reg  [4:0] scan = 5'd0;           // 0-15 digits, 16 lamps
reg [27:0] timer = 28'd0;
reg [29:0] shift = '1;            // three frames, sent from bit 0
reg  [4:0] bits  = 5'd0;
reg [15:0] div   = 16'd0;
reg  [3:0] resend = 4'd0;
reg        resending = 1'b0;
reg        due = 1'b0;            // the two seconds are over

wire [3:0] val   = digits[{scan[3:0], 2'b00} +: 4];
wire       lamp  = scan[4];
wire       skip  = ace & ~scan[3] & (val == 4'hC);

// The core's order is the address order; Hypseus puts player 2 and the credits elsewhere.
wire [3:0] pos   = (scan[3:0] <  4'd6) ? scan[3:0] :
                   (scan[3:0] <  4'd8) ? scan[3:0] + 4'd6 :    // 6,7  -> 12,13 lives
                   (scan[3:0] < 4'd14) ? scan[3:0] - 4'd2 :    // 8-13 -> 6-11  player 2
                                         scan[3:0];            // credits

function [7:0] ascii(input [3:0] v);
    case (v)
        4'hA:    ascii = "-";
        4'hB:    ascii = "e";
        4'hC:    ascii = "h";
        4'hD:    ascii = "l";
        4'hE:    ascii = "p";
        4'hF:    ascii = " ";
        default: ascii = {4'h3, v};
    endcase
endfunction

function [29:0] frames(input [7:0] a, input [7:0] b, input [7:0] c);
    frames = {1'b1, c, 1'b0, 1'b1, b, 1'b0, 1'b1, a, 1'b0};
endfunction

wire [7:0] lamp_val = (skill == 2'd1) ? 8'd2 : (skill == 2'd2) ? 8'd4 : (skill == 2'd3) ? 8'd1 : 8'd0;

always @(posedge clk) begin
    if (!enable) begin
        tx         <= 1'b1;
        bits       <= 5'd0;
        scan       <= 5'd0;
        timer      <= 28'd0;
        resend     <= 4'd0;
        resending  <= 1'b1;
        due        <= 1'b0;
        sent_skill <= 3'd0;
    end else begin
        timer <= (timer == REFRESH - 1'd1) ? 28'd0 : timer + 1'd1;
        if (timer == REFRESH - 1'd1) due <= 1'b1;

        if (bits != 5'd0) begin
            if (div == 16'd0) begin
                div   <= BIT_CLKS - 1'd1;
                tx    <= shift[0];
                shift <= {1'b1, shift[29:1]};
                bits  <= bits - 1'd1;
            end else div <= div - 1'd1;
        end else if (div != 16'd0) begin
            div <= div - 1'd1;                                  // the last stop bit in full
        end else if (resending) begin                           // forget what was sent, one digit per clock
            sent[resend] <= 5'd0;
            resend       <= resend + 1'd1;
            if (resend == 4'd15) resending <= 1'b0;
            sent_skill   <= 3'd0;
            scan         <= 5'd0;
        end else if (due) begin
            due       <= 1'b0;
            resending <= 1'b1;
        end else begin
            scan <= (scan == 5'd16) ? 5'd0 : scan + 1'd1;
            if (lamp) begin
                if (ace && sent_skill != {1'b1, skill}) begin
                    sent_skill <= {1'b1, skill};
                    shift      <= frames(8'd1, 8'd0, lamp_val);
                    bits       <= 5'd30;
                end
            end else if (!skip && sent[scan[3:0]] != {1'b1, val}) begin
                sent[scan[3:0]] <= {1'b1, val};
                shift           <= frames(8'd0, {4'd0, pos}, ascii(val));
                bits            <= 5'd30;
            end
        end
    end
end

endmodule
