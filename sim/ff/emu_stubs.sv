// Stand-ins for the MiSTer framework around FreedomFighter.sv; emu_tb drives the outputs of hps_io directly.
`timescale 1ns/1ps
module pll (input refclk, rst, output logic outclk_0, output outclk_1, outclk_2, output logic locked, input [63:0] reconfig_to_pll, output [63:0] reconfig_from_pll);
    initial begin outclk_0 = 0; locked = 0; #500 locked = 1; end
    always #6.25 outclk_0 = ~outclk_0;
endmodule
module hps_io #(parameter CONF_STR = "", WIDE = 0, VDNUM = 1)
(
    input clk_sys, inout [45:0] HPS_BUS, inout [35:0] EXT_BUS, inout [21:0] gamma_bus, output direct_video, forced_scandoubler,
    output logic [1:0] buttons = 0, output logic [127:0] status = 0, input [15:0] status_menumask,
    output logic [31:0] joystick_0 = 0, joystick_1 = 0, output logic [15:0] joystick_l_analog_0 = 0, output logic [24:0] ps2_mouse = 0, output logic [10:0] ps2_key = 0,
    output logic ioctl_download = 0, output logic [15:0] ioctl_index = 0, output logic ioctl_wr = 0, output logic [26:0] ioctl_addr = 0, output logic [15:0] ioctl_dout = 0,
    output logic ioctl_upload = 0, input ioctl_upload_req, input [7:0] ioctl_upload_index, input [15:0] ioctl_din, output logic ioctl_rd = 0, input ioctl_wait,
    output logic img_mounted = 0, output img_readonly, output logic [63:0] img_size = 0,
    input [31:0] sd_lba [1], input [5:0] sd_blk_cnt [1], input sd_rd, sd_wr, output logic sd_ack = 0,
    output logic [12:0] sd_buff_addr = 0, output logic [15:0] sd_buff_dout = 0, input [15:0] sd_buff_din [1], output logic sd_buff_wr = 0
);
    assign direct_video = 0; assign forced_scandoubler = 0; assign img_readonly = 1;
endmodule
module video_mixer #(parameter LINE_LENGTH = 0, HALF_DEPTH = 0, GAMMA = 0)
(
    input CLK_VIDEO, ce_pix, output CE_PIXEL, input scandoubler, hq2x, inout [21:0] gamma_bus, input [7:0] R, G, B, input HSync, VSync, HBlank, VBlank,
    input HDMI_FREEZE, output freeze_sync, output [7:0] VGA_R, VGA_G, VGA_B, output VGA_VS, VGA_HS, VGA_DE
);
    assign CE_PIXEL = ce_pix; assign {VGA_R, VGA_G, VGA_B} = {R, G, B};
    assign VGA_HS = HSync; assign VGA_VS = VSync; assign VGA_DE = ~(HBlank | VBlank);
endmodule
