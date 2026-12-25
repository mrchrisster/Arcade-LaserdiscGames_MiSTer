// The player's sound outputs: all four switch positions, with the two channels told apart.
module player_audio_tb;
    logic on1, on2; logic signed [15:0] in1, in2, l, r, el, er; int bad = 0;
    ldp_22vp931_audio dut (.on1, .on2, .in1, .in2, .out_l(l), .out_r(r));
    initial begin
        for (int i = 0; i < 4000; i++) begin
            {on2, on1} = 2'(i); in1 = 16'($random); in2 = 16'($random); #1;
            case ({on2, on1}) 2'b00: {el, er} = '0; 2'b01: {el, er} = {in1, in1}; 2'b10: {el, er} = {in2, in2}; 2'b11: {el, er} = {in1, in2}; endcase
            if (l !== el || r !== er) bad++;
        end
        $display("%s player_audio: %0d wrong of 4000", bad ? "FAIL" : "PASS", bad); $finish;
    end
endmodule
