`timescale 1ns/1ps
// Execute a short ARM program from main memory with the real CPU interface
// and address generator. The CPU has sole grant. No DMA stack is used.
module MADAM_DMA_STACK(input CLK,CE,EN,WE, input [6:0] WADDR,RADDR,
                       input [23:2] DIN, output [23:2] DOUT);
    assign DOUT=0;
endmodule

module tb_arm;
    import P3DO_PKG::*;
    reg clk=0, clk_ram=0, calibrated=0;
    always #10 clk=!clk;
    always #4 clk_ram=!clk_ram;
    wire online, busy;
    reg ce=0, phase1=0, phase2=0, pause=0;
    wire rise=ce && !pause, fall=!ce && !pause;
    always @(posedge clk) begin
        ce<=!ce;
        if(!online) begin phase1<=0; phase2<=0; pause<=0; end
        else begin
            if (rise) begin phase1<=!phase1; phase2<=phase1; end
            if (!ce) pause<=busy;
        end
    end

    wire [31:0] a, di, data_out;
    wire rw,wb,mreq,seq,opc,trans,lock,dbe,nres,ph1,ph2,access,start,pbi;
    wire [3:0] bwe;
    AddrGenCtl_t ctl;
    ARM6_CORE cpu(.CLK(clk),.RST_N(online),.EN(1'b1),.BIGEND(1'b1),
        .CE_R(ph1),.CE_F(ph2),.nRESET(nres),.nFIQ(1'b1),.nIRQ(1'b1),.EDI(0),
        .A(a),.DI(di),.DO(data_out),.nRW(rw),.nWB(wb),.nMREQ(mreq),.SEQ(seq),
        .nOPC(opc),.nTRANS(trans),.LOCK(lock),.DBE(dbe));
    MADAM_CPUIF cpui(.CLK(clk),.RST_N(online),.EN(1'b1),.CE_R(rise),.CE_F(fall),
        .PHASE1(phase1),.PHASE2(phase2),.A(a),.nRW(rw),.nWB(wb),.nMREQ(mreq),
        .SEQ(seq),.nOPC(opc),.nTRANS(trans),.LOCK(lock),.DBE(dbe),.nRES(nres),
        .MCLK_PH1(ph1),.MCLK_PH2(ph2),.GRANT(1'b1),.ACCESS(access),.START(start),
        .WE(bwe),.AG_PBI(pbi),.AG_CTL(ctl),.SLOW_SEL(0),.CLIO_SEL(0),.CLIO_RDY(1),.WAIT(0));
    always @(posedge clk) if (online && phase2 && cpui.ICYCLE && cpui.SEQ_AG!==seq)
        $fatal(1,"SEQ changed during PHASE2");
    reg [31:0] a_ff,do_ff;
    reg latch_a;
    always @(posedge clk) begin
        latch_a<=ph2 || !online;
        if (latch_a) a_ff<=a;
        if (ph1) do_ff<=data_out;
    end
    wire [23:2] la,ra;
    wire [3:0] lc,rc;
    wire [1:0] lwe_n,rwe_n;
    wire l2,l3,r2,r3;
    MADAM_AG ag(.CLK(clk),.RST_N(online),.EN(1'b1),.CE_R(rise),.CE_F(fall),
        .PHASE1(phase1),.PHASE2(phase2),.CPU_ADDR(a_ff[23:2]),
        .CPU_ACCESS(access),.CPU_START(start),.CPU_DRAM0_SEL(a<32'h100000),
        .CPU_DRAM1_SEL(a>=32'h100000 && a<32'h200000),.CPU_VRAM_SEL(0),
        .CPU_SPORT_SEL(0),.CPU_WE(bwe),.CPU_GRANT(1),.MEM_SIZE(7'h29),.DRAM_EN(1),
        .EXTP_GRANT(0),.SE_GRANT(0),.PLAYER_GRANT(0),.BUS_STATE(BUS_IDLE),
        .DMA_CTL(ctl),.PBI(pbi),.LA(la),.RA(ra),.LCODE(lc),.RCODE(rc),
        .LRAS2_N(l2),.LRAS3_N(l3),.RRAS2_N(r2),.RRAS3_N(r3),.LWE_N(lwe_n),.RWE_N(rwe_n));

    wire [22:0] ps_addr;
    wire [31:0] ps_data;
    wire [3:0] ps_mask;
    wire [1:0] rd,we;
    reg [1:0] ready=3;
    reg [31:0] q;
    ch96_dram dut(.clk(clk),.reset(!online),.ce_r(ce),.pause(pause),.mode(0),
        .addr(la[21:2]),.ras2_n(l2),.ras3_n(l3),.lcode(lc),.rcode(rc),
        .be(~{lwe_n,rwe_n}),.din(do_ff),.dout(di),.busy(busy),.online(online),
        .clk_ram(clk_ram),.calibrated(calibrated),.ps_addr(ps_addr),.ps_mask(ps_mask),
        .ps_data(ps_data),.rd(rd),.we(we),.ready(ready),.q(q));
    // Compare the staged operand with the combinational ARM6 inputs
    // whenever the ALU actually uses the barrel shifter.
    always @(posedge clk) if (online && ph1 && cpu.DECI.DPCTL.ALULTCH &&
                             cpu.DECI.DPCTL.MCTL != ARM6_PKG::MUL_EXE)
        if ({cpu.shift_data_q,cpu.shift_amount_q,cpu.shift_type_q} !==
            {cpu.SHIFT_A,cpu.SHIFT_SA,cpu.SHIFT_TYPE}) $fatal(1,"stale shift operands");

    reg [31:0] memory[0:4095];
    integer delay_count=0, writes=0, reads=0;
    always @(posedge clk_ram) begin
        if(|rd || |we) begin
            if (ready!=3 || |ps_addr[22:13]) $fatal(1,"bad command or address %h",ps_addr);
            delay_count<=12+$urandom_range(0,20);
            ready<=0;
            if(|we) begin
                writes<=writes+1;
                for(integer i=0;i<4;i=i+1)
                    if(ps_mask[i]) memory[ps_addr[12:1]][8*i+:8]<=ps_data[8*i+:8];
            end else begin
                q<=memory[ps_addr[12:1]];
                reads<=reads+1;
            end
        end else if(delay_count>0) delay_count<=delay_count-1;
        else ready<=3;
    end
    always @(posedge clk) if (rise && online && {l2,l3,la}!={r2,r3,ra})
        $fatal(1,"unequal DRAM addresses");
    initial begin
        memory[0]=32'he3a00c01; // MOV  r0,#0x100
        memory[1]=32'he3a01042; // MOV  r1,#0x42
        memory[2]=32'he5801000; // STR  r1,[r0]
        memory[3]=32'he3a010a5; // MOV  r1,#0xa5
        memory[4]=32'he5c01001; // STRB r1,[r0,#1]
        memory[5]=32'he5902000; // LDR  r2,[r0]
        memory[6]=32'he2822001; // ADD  r2,r2,#1
        memory[7]=32'he5802004; // STR  r2,[r0,#4]
        memory[8]=32'he8900018; // LDMIA r0,{r3,r4}
        memory[9]=32'he2800008; // ADD  r0,r0,#8
        memory[10]=32'he8800018; // STMIA r0,{r3,r4}
        memory[11]=32'heafffffe; // B    .
        #100; calibrated=1;
        wait(writes==5); repeat(500) @(negedge clk);
        if(memory[64]!==32'h00a50042 || memory[65]!==32'h00a50043 ||
           memory[66]!==32'h00a50042 || memory[67]!==32'h00a50043 || writes!=5)
            $fatal(1,"bad stores %h %h %h %h, writes=%0d",memory[64],memory[65],memory[66],memory[67],writes);
        $display("PASS ARM6 fetch, word and byte stores, load, LDM/STM and branch (%0d reads)",reads);
        $finish;
    end
    initial #200000 $fatal(1,"timeout pc=%h reads=%d writes=%d",a,reads,writes);
endmodule
