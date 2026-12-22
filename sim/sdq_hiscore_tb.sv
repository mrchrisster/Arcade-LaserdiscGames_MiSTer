// iverilog -g2012 -o scores.vvp rtl/superdon/sdq_hiscore.sv sim/sdq_hiscore_tb.sv
// vvp scores.vvp
module sdq_hiscore_tb;
    bit clk,run,mem_write,fetch,download,upload,file_wr;
    reg [15:0] addr;
    reg [7:0] data,file_data;
    reg [24:0] file_addr;
    wire [7:0] file_q,score_q;
    wire score_read,request;
    reg [7:0] image [0:63];
    integer requests=0;
    always #5 clk=~clk;
    always @(posedge clk) if(request) requests++;
    sdq_hiscore #(.QUIET_CYCLES(8)) dut (.*);
    task tick;
        @(negedge clk);
    endtask
    task write_mem(input [15:0] a,input [7:0] v);
        addr=a; data=v; mem_write=1; tick(); tick(); mem_write=0;
    endtask
    task check_mem(input [15:0] a,input [7:0] v);
        addr=a; tick();
        if (score_read !== 1 || score_q !== v) $fatal(1,"read %h got %h expected %h",a,score_q,v);
    endtask
    task boot;
        integer r,j;
        run=0; tick(); run=1;
        for(j=0;j<2048;j++) write_mem('h4000+j,0);
        for(r=0;r<10;r++) begin
            write_mem('h4200+8*r,r==0 ? 5:4);
            if (r) write_mem('h4201+8*r,(10-r)*16);
            for(j=3;j<6;j++) write_mem('h4200+8*r+j,'h20);
        end
        if (score_read !== 0) $fatal(1,"early restore");
        addr='h1908; fetch=1; tick(); fetch=0; tick(); repeat(80) tick();
    endtask
    task load_file(input integer n);
        integer i;
        run=0; download=1; tick();
        for(i=0;i<n;i++) begin
            file_addr=i; file_data=image[i]; file_wr=1; tick(); file_wr=0; tick();
        end
        download=0; tick();
    endtask
    integer i,j;
    reg [7:0] checksum;
    initial begin
        tick(); boot();
        check_mem('h4200,5); check_mem('h4249,'h10);
        for(i='h4000;i<'h4800;i++) if(i<'h4200 || i>'h424f || (i%8)>=6) begin
            write_mem(i,'hff);
            if(score_read!==0) $fatal(1,"unrelated address %h",i);
        end
        repeat(80)tick();
        if(requests) $fatal(1,"startup or unrelated RAM requested save");
        for(i=0;i<10;i++) for(j=0;j<6;j++)
            write_mem('h4200+8*i+j,j<3 ? (9-i)*16+j : 'h41+j-3);
        repeat(80)tick();
        if(requests!=1) $fatal(1,"snapshot requests %d",requests);
        upload=1; checksum=0;
        for(i=0;i<64;i++) begin
            file_addr=i; tick(); image[i]=file_q;
            if(i<60) checksum=checksum+file_q;
            if(i==5) write_mem('h424d,'h5a);
        end
        if({image[60],image[61],image[62],image[63]}!=={"SD1",checksum} || image[59]!==8'h43)
            $fatal(1,"inconsistent snapshot");
        upload=0; repeat(80)tick();
        if(requests!=2) $fatal(1,"missed change during upload");
        boot(); check_mem('h424d,'h5a);
        load_file(64); boot();
        for(i=0;i<10;i++) for(j=0;j<6;j++)
            check_mem('h4200+8*i+j,j<3 ? (9-i)*16+j : 'h41+j-3);
        load_file(62); boot(); check_mem('h4200,5);
        image[4]=image[4]^1; load_file(64); boot(); check_mem('h4204,'h20);
        image[4]=image[4]^1; image[60]=0; load_file(64); boot(); check_mem('h4200,5);
        if(requests!=2) $fatal(1,"restore triggered save");
        $display("PASS: default scores, address isolation, ten scores/initials, atomic upload, soft reset, restore, invalid saves");
        $finish;
    end
endmodule
