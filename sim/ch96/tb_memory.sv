`timescale 1ns/1ps
module tb_memory #(parameter RETRY=0, FULL=0);
    reg clk_ram=0, scanclk=0, clk_cap=0, pll_locked=0;
    always #4 clk_ram = !clk_ram;
    always #10 scanclk = !scanclk;
    wire phase_en, updn, calibrated;
    wire [4:0] cntsel;
    wire phase_done = !phase_en;
    real phase=1.25;
    always @(posedge phase_en) begin
        if (cntsel !== 1) $fatal(1,"wrong DPS counter");
        phase=phase+(updn ? 0.125 : -0.125);
    end
    always @(clk_ram) clk_cap <= #(phase) clk_ram;
    wire PSRAM_CE_N, PSRAM2_CE_N;
    tri0 [3:0] PSRAM_SIO_IN, PSRAM2_SIO_IN;
    wire [3:0] PSRAM_SIO_OUT, PSRAM2_SIO_OUT;
    wire [3:0] PSRAM_SIO_OE, PSRAM2_SIO_OE;
    for (genvar i=0; i<4; i=i+1) begin
        assign PSRAM_SIO_IN[i] = PSRAM_SIO_OE[i] ? PSRAM_SIO_OUT[i] : 1'bz;
        assign PSRAM2_SIO_IN[i] = PSRAM2_SIO_OE[i] ? PSRAM2_SIO_OUT[i] : 1'bz;
    end
    // Use the model's high impedance idle level with the board pull-downs
    // modelled by tri0, so a command can override them as soon as CE falls.
    aps6404l_model #(.IDLE_NS(4'bzzzz),.TACLK_NS(2.0),.MISS_35(RETRY)) chip1 (
        .sclk(clk_ram), .ce_n(PSRAM_CE_N), .sio(PSRAM_SIO_IN));
    aps6404l_model #(.IDLE_NS(4'bzzzz),.TACLK_NS(5.5),.START_QPI(1)) chip2 (
        .sclk(clk_ram), .ce_n(PSRAM2_CE_N), .sio(PSRAM2_SIO_IN));

    reg clk=0, reset=1, ce_r=0, pause=0, other_busy=0;
    reg [1:0] mode=0;
    reg [21:2] addr=0;
    reg ras2_n=1, ras3_n=1;
    reg [3:0] lcode=0, rcode=0, be=0;
    reg [31:0] din=0;
    wire busy, online;
    wire [31:0] dout, q, ps_data;
    wire [22:0] ps_addr;
    wire [3:0] ps_mask;
    wire [1:0] rd, we, ready;
    ch96_dram dut(.*);
    ch96_psram phy(.clk(clk_ram), .addr1(ps_addr), .addr2(ps_addr),
        .din1(ps_data[31:16]), .din2(ps_data[15:0]), .q1(q[31:16]), .q2(q[15:0]),
        .ds1(ps_mask[3:2]), .ds2(ps_mask[1:0]), .*);
    defparam phy.cal.PASSES = FULL ? 4 : 1;
    defparam phy.cal.N_WORDS = FULL ? 16 : 4;
    always #10 clk = !clk;
    always @(posedge clk) begin
        ce_r <= !ce_r;
        if (reset) pause <= 0;
        else if (!ce_r) pause <= busy || other_busy;
    end
    integer launches=0;
    always @(posedge clk_ram) if (|rd || |we) begin
        if (!calibrated || ready!==3 || (|(rd & we)) || ps_addr[22] || ps_addr[0])
            $fatal(1,"invalid QPI command");
        launches <= launches+1;
    end

    // Hold strobes through a stall, just like MADAM. Each call ends on
    // the next enabled CE_R, allowing back-to-back commands.
    task automatic access(input [20:0] a,input [3:0] mask,input [31:0] d,
                          input integer frames);
        integer start;
        begin
            start=launches;
            {ras2_n,ras3_n}=a[20] ? 2'b10 : 2'b01;
            addr=a[19:0]; be=mask; din=d;
            lcode=mask ? 2 : 1; rcode=lcode;
            @(negedge clk); @(negedge clk);
            while (!ce_r || pause) @(negedge clk);
            if (!mask && frames>=0 && dout!==d)
                $fatal(1,"mode=%d addr=%h read=%h expected=%h",mode,a,dout,d);
            if (launches!=start+(frames<0 ? 0 : frames))
                $fatal(1,"mode=%d addr=%h mask=%h expected=%0d frames got=%d total=%d",mode,a,mask,frames,launches-start,launches);
            lcode=0; rcode=0;
        end
    endtask
    integer i,j,n;
    reg [31:0] val,pattern;
    initial begin
        #100; pll_locked=1;
        wait(online); @(negedge clk); reset=0;
        while(!ce_r) @(negedge clk);
        if(chip1.miss35!=RETRY || !chip1.n_qpien || !chip2.n_qpien)
            $fatal(1,"initialization");
        // 2 MiB mode mirrors A21:A20. The second bank stays separate.
        access(0,15,32'h00112233,1);
        access('hc0000,0,32'h00112233,0);
        access('h100000,15,32'h44556677,1);
        access(0,0,32'h00112233,1);
        access('h1c0000,0,32'h44556677,1);
        mode=1;
        access('hfffff,15,32'habcdef01,1);
        access('h1fffff,15,32'hdeadbeef,-1);
        access('h1fffff,0,0,-1);
        access('hfffff,0,32'habcdef01,0);
        mode=2;
        access('h1fffff,15,32'h98765432,1);
        access('hfffff,0,32'habcdef01,1);
        access('h1fffff,0,32'h98765432,1);

        // A conflict forces each byte combination back out of real QPI.
        val=32'hdeadbeef;
        access(0,15,val,1);
        for(i=1;i<=15;i=i+1) begin
            pattern=$urandom;
            for(j=0;j<4;j=j+1)
                if(i[j]) val[8*j+:8]=pattern[8*j+:8];
            access(0,i,pattern,1);
            access(0,0,val,(i==15) ? 0 : 1);
            access(1024,15,~val,1);
            access(0,0,val,1);
            access(0,0,val,0);
        end
        // Refresh, row-open and VRAM cycles must never issue PSRAM requests.
        n=launches;
        repeat(3) begin
            lcode=(lcode==0) ? 4 : lcode+4; rcode=lcode;
            repeat(2) @(negedge clk);
        end
        ras2_n=1; ras3_n=1; lcode=1; rcode=1;
        repeat(30) @(negedge clk);
        if(launches!=n || pause) $fatal(1,"non-DRAM cycle");
        // A second source can hold pause after the PSRAM reply.
        fork
            begin other_busy=1; repeat(54) @(negedge clk); other_busy=0; end
            access('h1fffff,15,32'h12345678,1);
        join
        // Keep the idle halfword intact on a left-only read.
        access(0,0,val,0);
        ras2_n=1; ras3_n=0; addr='hfffff; lcode=1; rcode=0;
        repeat(2) @(negedge clk);
        while (!ce_r || pause) @(negedge clk);
        if(dout!=={16'h1234,val[15:0]}) $fatal(1,"halfword read");
        lcode=0;
        // Reset during a write. Let the physical transaction drain.
        ras2_n=0; ras3_n=1; addr=0; lcode=2; rcode=2; be=15; din=32'hf00d0102;
        wait(|we); @(negedge clk); reset=1; lcode=0; rcode=0;
        repeat(40) @(negedge clk);
        reset=0; while(!ce_r) @(negedge clk);
        access(1024,15,0,1);
        access(0,0,32'hf00d0102,1);
        for(i=0;i<256;i=i+1) access(i*'h1400,15,i^32'hbbd2c0de,1);
        for(i=0;i<256;i=i+1) access(i*'h1400,0,i^32'hbbd2c0de,1);
        if(chip1.tsp_fails || chip2.tsp_fails || chip1.thd_fails || chip2.thd_fails)
            $fatal(1,"PSRAM timing");
        $display("PASS dual QPI, banks, masks, cache, reset, pause, %0d transfers",launches);
        $finish;
    end
    initial #50000000 $fatal(1,"timeout");
endmodule
