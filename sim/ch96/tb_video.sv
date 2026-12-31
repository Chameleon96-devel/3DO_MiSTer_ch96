`timescale 1ns/1ps
// Monitor the native output of the real video encoder. Pixel values are
// outside this test, so the Quartus dual-port line RAM is omitted.
module tb_video;
    reg clk=0, reset_n=0, pal=0;
    wire vs_n, hactive, vactive, ce;
    always #10 clk=!clk;
    VE encoder(.MCLK(clk), .VCLK(clk), .RST_N(reset_n), .PAL(pal),
               .EN(1'b1), .VCE(1'b1), .AD(24'd0), .DE(1'b0),
               .VS_N(vs_n), .HBLK_N(hactive), .VBLK_N(vactive), .DCLK(ce));
    task automatic field(input standard,input integer dots,lines);
        integer total,active,width,rows;
        reg seen_high;
        begin
            reset_n=0; pal=standard; repeat(8) @(negedge clk); reset_n=1;
            @(posedge vs_n); @(negedge vs_n);
            seen_high=0; total=0; active=0; width=0; rows=0;
            do begin
                @(negedge clk);
                if (vs_n) seen_high=1;
                if (ce) begin
                    total=total+1;
                    if(hactive && vactive) begin
                        active=active+1; width=width+1;
                    end else if(width) begin
                        if(width!=640) $fatal(1,"line has %0d pixels",width);
                        rows=rows+1; width=0;
                    end
                end
            end while(vs_n || !seen_high);
            if (total!=dots*lines || active!=640*240 || rows!=240)
                $fatal(1,"standard=%d ticks=%d pixels=%d rows=%d",standard,total,active,rows);
            $display("PASS PAL=%b %0dx%0d timing, 640x240 active",standard,dots,lines);
        end
    endtask
    initial begin field(0,780,263); field(1,784,313); $finish; end
    initial #150000000 $fatal(1,"timeout");
endmodule
