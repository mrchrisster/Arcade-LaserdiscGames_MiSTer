// Behavioural 22VP931 for simulation. The rules come from the player's own firmware (tools/ff/dis8049.py,
// addresses in brackets) and are listed in ARCHITECTURE.md 7.
//
// Order in every field, as in the firmware's main loop [0DE]: the frame code of the field is read, 6 bytes go out
// (3 code, 3 status), up to 3 command bytes come in, then a jump runs so that it is over when the next field starts.
`timescale 1ns/1ps
module ld_mock_player
#(
    parameter int US = 6,                    // clocks per microsecond
    parameter int SEEK_FIELDS = 12
)
(
    input  logic        clk, reset, field_start, field_odd,   // field_odd: first field of a track, code F8; the other field has A8
    input  logic  [7:0] wdata, input logic wr, rd,
    output logic  [7:0] rdata, output logic dav, dak,
    output logic [16:0] frame, output logic playing, output logic [2:0] unmute,   // {audio 2, audio 1, video}
    output logic        cmd_stb, output logic [23:0] cmd
);
    function [23:0] bcd(input integer f); bcd = {5'h1F, 3'((f / 10000) % 10), 4'((f / 1000) % 10), 4'((f / 100) % 10), 4'((f / 10) % 10), 4'(f % 10)}; endfunction
    integer t, n_out, n_in, wait_in, seek, delta; logic [47:0] out; logic [7:0] pend; logic full; logic [23:0] c;
    logic [16:0] target;
    assign dak = ~full; assign rdata = out[47:40];
    always @(posedge clk) begin
        cmd_stb <= 0;
        if (reset) begin
            t <= 0; n_out <= 0; n_in <= 0; full <= 0; dav <= 0; frame <= 1000; playing <= 1; unmute <= 7; seek <= 0; delta <= 0; wait_in <= 0; c <= 0; cmd <= 0; out <= 0;
        end else begin
            if (wr) begin pend <= wdata; full <= 1; wait_in <= 15 * US; end
            if (rd && dav) begin dav <= 0; out <= out << 8; n_out <= n_out - 1; wait_in <= 15 * US; end
            if (wait_in != 0) wait_in <= wait_in - 1;
            t <= t + 1;
            if (field_start) begin
                t <= 0; n_in <= 0;
                if (seek > 0) begin seek <= seek - 1; frame <= seek == 1 ? target : 17'(int'(frame) + (int'(target) - int'(frame)) / seek); end   // the real player scans and keeps sending codes
                else begin
                    frame <= frame + 17'(delta) + ((playing && field_odd) ? 17'd1 : 17'd0); delta <= 0;
                end
            end
            if (t == 350 * US) begin                                    // after line 18
                out <= {bcd(int'(frame)) & (field_odd ? 24'hFFFFFF : 24'hAFFFFF), 8'h04, 8'h00, 8'h00}; n_out <= 6; dav <= 0;
            end else if (t > 350 * US && n_out > 0 && !dav && wait_in == 0) dav <= 1;
            if (n_out > 0 && t == 1300 * US) begin n_out <= 0; dav <= 0; end        // nobody read it [51A times out]
            if (full && wait_in == 0 && !(rd || wr)) begin
                full <= 0; c <= {c[15:0], pend}; n_in <= n_in + 1;
                if (n_in == 2) begin
                    n_in <= 0; cmd <= {c[15:0], pend}; cmd_stb <= 1;
                    casez ({c[15:0], pend})
                        24'hF?????: begin target <= 17'(c[11:8] * 10000 + c[7:4] * 1000 + c[3:0] * 100 + pend[7:4] * 10 + pend[3:0]); seek <= SEEK_FIELDS; playing <= 1; end
                        24'h00E???: delta <=   c[3:0] * 100 + pend[7:4] * 10 + pend[3:0];
                        24'h00F???: delta <= -(c[3:0] * 100 + pend[7:4] * 10 + pend[3:0]);
                        24'h0020??: playing <= 0;                                                      // still [1D8]
                        24'h0000??: playing <= 1;                                                      // play [12D]
                        24'h02????: unmute <= (unmute & ~c[2:0]) | (c[2:0] & pend[2:0]);              // mask, value [170]
                        24'h0100FF: begin playing <= 1; delta <= 0; seek <= 0; end                    // restart [161]
                        default: ;                                                                    // rejected [11E]
                    endcase
                end
            end
        end
    end
endmodule
