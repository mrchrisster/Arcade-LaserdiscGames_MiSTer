// A complete 8088: MicroCore Labs' execution unit (mcl86_eu_core) and maximum-mode bus unit (biu_max).
// fast = 1: Dragon's Lair II's 10 MHz timing, 0: the M.A.C.H. 3 family (see biu_max.v). Change it only during reset.
module mcl88 (
    input  core_clk,
    input  fast,
    input  chip_pool_pkg::mcl88_i_t i,
    output chip_pool_pkg::mcl88_o_t o
);
    wire [15:0] cmd, dout, r3, pfq_addr, es, ss, cs, ds, rm, rg, ret;
    wire  [7:0] pfq_top;
    wire        plock, done, czero, nmi_c, nmi_d, intr_q, pfq_empty;
    wire        lock_n, ad_oe, s6_3_mux;
    wire [19:0] ad_out;
    wire  [2:0] s2_s0;
    assign o.lock_n = lock_n;  assign o.ad_oe = ad_oe;  assign o.ad_out = ad_out;  assign o.s6_3_mux = s6_3_mux;  assign o.s2_s0 = s2_s0;

    biu_max BIU (
        .FAST(fast), .CORE_CLK_INT(core_clk), .CLK(i.clk), .RESET_INT(~i.reset_n), .READY_IN(i.ready), .NMI(i.nmi), .INTR(i.intr),
        .LOCK_n(lock_n), .AD_OE(ad_oe), .AD_OUT(ad_out), .AD_IN(i.ad_in), .S6_3_MUX(s6_3_mux), .S2_S0_OUT(s2_s0),
        .EU_BIU_COMMAND(cmd), .EU_BIU_DATAOUT(dout), .EU_REGISTER_R3(r3), .EU_PREFIX_LOCK(plock),
        .BIU_DONE(done), .BIU_CLK_COUNTER_ZERO(czero), .BIU_SEGMENT(), .BIU_NMI_CAUGHT(nmi_c), .BIU_NMI_DEBOUNCE(nmi_d),
        .BIU_INTR(intr_q), .PFQ_TOP_BYTE(pfq_top), .PFQ_EMPTY(pfq_empty), .PFQ_ADDR_OUT(pfq_addr),
        .BIU_REGISTER_ES(es), .BIU_REGISTER_SS(ss), .BIU_REGISTER_CS(cs), .BIU_REGISTER_DS(ds), .BIU_REGISTER_RM(rm),
        .BIU_REGISTER_REG(rg), .BIU_RETURN_DATA(ret)
    );
    mcl86_eu_core EU (
        .CORE_CLK_INT(core_clk), .RESET_INT(~i.reset_n), .TEST_N_INT(1'b1),
        .EU_BIU_COMMAND(cmd), .EU_BIU_DATAOUT(dout), .EU_REGISTER_R3(r3), .EU_PREFIX_LOCK(plock), .EU_FLAG_I(),
        .BIU_DONE(done), .BIU_CLK_COUNTER_ZERO(czero), .BIU_NMI_CAUGHT(nmi_c), .BIU_NMI_DEBOUNCE(nmi_d), .BIU_INTR(intr_q),
        .PFQ_TOP_BYTE(pfq_top), .PFQ_EMPTY(pfq_empty), .PFQ_ADDR_OUT(pfq_addr),
        .BIU_REGISTER_ES(es), .BIU_REGISTER_SS(ss), .BIU_REGISTER_CS(cs), .BIU_REGISTER_DS(ds), .BIU_REGISTER_RM(rm),
        .BIU_REGISTER_REG(rg), .BIU_RETURN_DATA(ret)
    );
endmodule
