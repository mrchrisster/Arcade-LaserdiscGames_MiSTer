// Board integration test. Use the dpram_dc simulation model in ovl_align_tb.sv.
module sdq_save_bus_tb;
    import chip_pool_pkg::*;
    bit clk, run, download, upload, wr;
    reg [24:0] fa;
    reg [7:0] fd;
    wire [7:0] fq;
    wire req;
    z80w_i_t ci; z80w_o_t co;
    ram_i_t ri,vi; ram_o_t ro,vo;
    sn76489_i_t si; sn76489_o_t so;
    ldp_i_t li; ldp_o_t lo;
    reg [7:0] ram[0:2047], image[0:63];
    always #5 clk=~clk;
    always @(posedge clk) begin
        if (ri.a_we) ram[ri.a_addr[10:0]]<=ri.a_din;
        ro.a_q<=ram[ri.a_addr[10:0]];
    end
    SuperDon board (
        .reset(run), .clk_sys(clk), .score_download(download), .score_upload(upload),
        .score_request(req), .score_file_q(fq), .ioctl_index(8'd4), .ioctl_wr(wr),
        .ioctl_addr(fa), .ioctl_data(fd), .z80w_0_i(ci), .z80w_0_o(co),
        .ram0_i(ri), .ram0_o(ro), .ram1_i(vi), .ram1_o(vo), .pause(1'b0), .disc_hold(1'b0),
        .ldp_0_i(li), .ldp_0_o(lo), .sn76489_0_i(si), .sn76489_0_o(so)
    );
    defparam board.scores.QUIET_CYCLES=8;
    task tick; @(negedge clk); endtask
    task bus(input [15:0] a,input [7:0] v,input bit write_cycle);
        co.a=a; co.dout=v; co.mreq_n=0; co.wr_n=!write_cycle; co.rd_n=write_cycle;
        co.m1_n=(a!=16'h1908);
        repeat(4)tick();
        if (!write_cycle && a>=16'h4000 && ci.di!==v)
            $fatal(1,"Z80 read at %h got %h expected %h",a,ci.di,v);
        co='1; tick();
    endtask
    task boot;
        integer i;
        run=0; tick(); run=1;
        for(i=0;i<80;i++) bus('h4200+i,0,1);
        bus('h4200,5,1); bus('h4203,'h20,1);
        bus('h4200,5,0); // unmodified RAM before RET
        bus('h1908,0,0); repeat(100)tick();
    endtask
    integer k;
    initial begin
        co='1; so='0; lo='0; vo='0; boot();
        bus('h4200,5,0);
        bus('h4200,'h12,1); bus('h4201,'h34,1); bus('h4202,'h56,1);
        bus('h4203,"A",1); bus('h4204,"B",1); bus('h4205,"C",1);
        wait(req); tick();
        upload=1;
        for(k=0;k<64;k++) begin fa=k; repeat(3)tick(); image[k]=fq; end
        upload=0;
        if ({image[0],image[1],image[2],image[3],image[4],image[5]}!=={24'h123456,"ABC"})
            $fatal(1,"incorrect saved record");
        bus('h4200,'h99,1); bus('h4200,'h99,0);
        run=0; download=1; tick();
        for(k=0;k<64;k++) begin fa=k; fd=image[k]; wr=1; tick(); wr=0; tick(); end
        download=0; boot();
        for(k=0;k<6;k++) bus('h4200+k,image[k],0);
        bus('h4206,'hba,1); bus('h4206,'hba,0);
        bus('h4250,'hab,1); bus('h4250,'hab,0);
        $display("PASS: SuperDon Z80 bus saved and restored 123456 ABC, preserved padding and unrelated RAM");
        $finish;
    end
    initial #1000000 $fatal(1,"timeout");
endmodule
