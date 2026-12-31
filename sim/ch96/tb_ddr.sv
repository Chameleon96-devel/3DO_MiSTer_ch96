`timescale 1ns/1ps
// Avalon command and reply test. No Altera cache contents are read here.
module tb_ddr;
    reg clk=0, rst=1, stall=0, valid=0;
    always #5 clk=!clk;
    reg [21:2] io_addr;
    reg [3:0] io_we=0;
    reg io_rd=0, nvwr=0, nvrd=0;
    reg [14:1] nvaddr=0;
    reg [19:2] va=0;
    reg [3:0] vwe=0;
    reg vl=0, vr=0, blrd=0;
    wire [31:0] io_q;
    wire [15:0] nvq;
    wire io_busy,nvbusy,busy,bbusy,rd,wr;
    wire [28:0] word_addr;
    wire [7:0] be,count;
    wire [63:0] wd;
    ddram #(.BASE(32'h1F00_0000), .EARLY_BUSY(1'b1)) dut (
        .clk(clk), .rst(rst), .DDRAM_BUSY(stall), .DDRAM_DOUT_READY(valid),
        .DDRAM_DOUT(64'h0123456789abcdef), .DDRAM_RD(rd), .DDRAM_WE(wr),
        .DDRAM_ADDR(word_addr), .DDRAM_BE(be), .DDRAM_BURSTCNT(count), .DDRAM_DIN(wd),
        .io_addr(io_addr), .io_we(io_we), .io_rd(io_rd), .io_din(32'h12345678),
        .io_dout(io_q), .io_busy(io_busy), .nvram_addr(nvaddr), .nvram_wr(nvwr),
        .nvram_rd(nvrd), .nvram_din(16'hcafe), .nvram_busy(nvbusy), .nvram_dout(nvq),
        .sclk(1'b1), .laddr(va), .raddr(va), .lras(1'b1), .rras(1'b1),
        .lrd(vl), .rrd(vr), .lwe(vwe[3:2]), .rwe(vwe[1:0]), .busy(busy),
        .ldin(16'hcafe), .rdin(16'h0123),
        .bladdr(va), .braddr(va), .blrd(blrd), .brrd(1'b0),
        .bfw(1'b0), .blwr(1'b0), .brwr(1'b0), .bbusy(bbusy)
    );
    integer commands=0;
    always @(posedge clk) if (!stall && (rd || wr)) commands<=commands+1;
    task tick; @(negedge clk); endtask
    task automatic command(input [31:0] a,input [7:0] mask,input is_read,input integer n);
        integer i;
        begin
            while (!(rd || wr)) tick;
            stall=1;
            repeat(4) begin
                if ({word_addr,3'b000}!==a || be!==mask || count!==n ||
                    rd!==is_read || wr===is_read)
                    $fatal(1,"bad command at %h be=%h n=%d rd=%b expected %h %h %d",
                           {word_addr,3'b000},be,count,rd,a,mask,n);
                tick;
            end
            stall=0; tick;
            if (is_read) begin
                repeat(2) tick;
                for(i=0;i<n;i=i+1) begin
                    valid=1; stall=(i%3==0); tick;
                    valid=0; stall=0; tick;
                end
            end
            repeat(8) tick;
            if (io_busy || nvbusy || busy || bbusy) $fatal(1,"lost response at %h",a);
        end
    endtask
    task automatic rom(input [21:0] offset,input [3:0] mask);
        integer initial_count;
        begin
            initial_count=commands;
            io_addr=offset[21:2]; io_we=mask;
            repeat(4) tick;
            io_we=0;
            command(32'h1f400000+{offset[21:3],3'b0},offset[2]?{4'h0,mask}:{mask,4'h0},0,1);
            if(commands!=initial_count+1 || wd!==64'h1234567812345678)
                $fatal(1,"duplicate or corrupt ROM write, count=%0d",commands-initial_count);
            io_rd=1; tick; io_rd=0;
            command(32'h1f400000+{offset[21:3],3'b0},8'hff,1,1);
            if(io_q!==(offset[2]?32'h89abcdef:32'h01234567)) $fatal(1,"ROM data");
        end
    endtask
    integer k;
    initial begin
        // No flash-write overlays in this test.
        force dut.vram_fw_q1 = 1'b0;
        repeat(5) tick; rst=0; repeat(2) tick;
        rom(0,12); rom('hffffe,3); rom('h100000,12); rom('h1ffffe,3);
        rom('h200000,8); rom('h207ffc,1);
        for(k=0;k<4;k=k+1) begin
            nvaddr='h3ffc+k; nvwr=1; tick; nvwr=0;
            command('h1f607ff8,8'hc0>>(2*k),0,1);
            nvrd=1; tick; nvrd=0; command('h1f607ff8,8'hff,1,1);
            if(nvq!==(16'h0123+k*16'h4444)) $fatal(1,"NVRAM data");
        end
        va=0; vl=1; vr=1; #1;
        if (busy!==1) $fatal(1,"cache miss not visible at admission");
        tick; vl=0; vr=0;
        if (busy!==1) $fatal(1,"lost busy on cache miss");
        command('h1f000000,8'hff,1,16);
        va=3; vl=1; vr=1; #1;
        if (busy!==0) $fatal(1,"cache hit should not pause MADAM");
        tick; vl=0; vr=0; repeat(3) tick;
        if (busy || rd || wr || commands!=21) $fatal(1,"unexpected cache hit command");

        // Hold both strobes across a stalled write, as when MADAM pauses.
        stall=1; vwe=4'hf; #1;
        if (busy!==1) $fatal(1,"stalled write not visible at admission");
        repeat(4) tick;
        if (busy!==1) $fatal(1,"lost write while stalled");
        stall=0;
        command('h1f000008,8'h0f,0,1);
        if (wd[31:0]!==32'hcafe0123 || commands!=22) $fatal(1,"bad VRAM write");
        vwe=0; repeat(2) tick;
        va='h3ffff; vl=1; tick; vl=0;
        command('h1f0fff80,8'hff,1,16);
        va='h3ff00; blrd=1; tick; blrd=0;
        command('h1f0ffc00,8'hff,1,128);
        if (commands!=24) $fatal(1,"unexpected DDR command count");
        $display("PASS DDR3L ROM, NVRAM and VRAM with command and response stalls (%0d commands)",commands);
        $finish;
    end
    initial #100000 $fatal(1,"timeout");
endmodule
