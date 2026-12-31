// MADAM issues the same DRAM address on both 16-bit buses. The two
// halfword strobes and byte enables are independent, including CEL writes.
// PSRAM1 holds bits 31:16, PSRAM2 bits 15:0. Each chip uses at most 4 MiB.
module ch96_dram (
    input clk, reset, ce_r, pause,
    input [1:0] mode,
    input [21:2] addr,
    input ras2_n, ras3_n,
    input [3:0] lcode, rcode, be,
    input [31:0] din,
    output reg [31:0] dout,
    output busy, online,

    input clk_ram, calibrated,
    output [22:0] ps_addr,
    output [3:0] ps_mask,
    output reg [31:0] ps_data,
    output [1:0] rd, we,
    input [1:0] ready,
    input [31:0] q
);
    // Match the MiSTer SDRAM bank/mirror decode, including mode 3.
    wire selected = !ras2_n || (!ras3_n && mode != 2'b01);
    wire [20:0] index = mode == 2'b10 ? {!ras3_n,addr} :
                        mode == 2'b01 ? {1'b0,addr} : {2'b0,!ras3_n,addr[19:2]};
    wire [1:0] reads = {lcode == 4'h1, rcode == 4'h1};
    wire [3:0] writes = be & {{2{lcode == 4'h2}}, {2{rcode == 4'h2}}};

    // 4 KiB direct-mapped, shared by ARM and all DMA clients. A full
    // write replaces the line. A partial write evicts it. The entire cache
    // is invalidated on cold start or loss of the calibrated clock.
    reg [43:0] cache [0:1023];
    reg [43:0] line;
    reg [10:0] sweep = 0;
    reg [1:0] cal_sync = 0;
    always @(posedge clk) begin
        cal_sync <= {cal_sync[0],calibrated};
        if (!cal_sync[1]) sweep <= 0;
        else if (!sweep[10]) sweep <= sweep + 1'd1;
    end
    assign online = cal_sync[1] && sweep[10];

    reg lookup = 0, pending = 0;
    reg [20:0] word_addr;
    reg [3:0] lanes;
    reg [1:0] load;
    reg req = 0, ack = 0;
    reg [1:0] ack_sync = 0, req_sync = 0;
    reg [31:0] reply;
    wire hit = (load == 2'b11) && line[43:32] == {1'b1,word_addr[20:10]};
    wire done = pending && (ack_sync[1] == req);
    assign busy = (lookup && !hit) || (pending && !done);
    assign ps_addr = {1'b0,word_addr,1'b0};
    assign ps_mask = lanes | {{2{load[1]}},{2{load[0]}}};

    always @(posedge clk) begin
        line <= cache[index[9:0]];
        if (!sweep[10]) cache[sweep[9:0]] <= 44'd0;
        else if (done)
            cache[word_addr[9:0]] <= {(&load || &lanes),word_addr[20:10],
                                      &load ? reply : ps_data};
    end

    // CE_R latches one command. On CE_F the top-level pause register
    // samples busy. Hits therefore cost no additional MADAM cycles.
    // Soft resets leave an outstanding write and its handshake intact.
    always @(posedge clk) begin
        ack_sync <= {ack_sync[0],ack};
        if (!online) begin
            req <= 0;
            pending <= 0;
            lookup <= 0;
            dout <= 0;
        end else if (lookup) begin
            lookup <= 0;
            if (hit) dout <= line[31:0];
            else begin
                req <= !req;
                pending <= 1;
            end
        end else if (pending) begin
            if (done) begin
                pending <= 0;
                if (load[1]) dout[31:16] <= reply[31:16];
                if (load[0]) dout[15:0] <= reply[15:0];
            end
        end else if (ce_r && !pause && !reset && selected && (|reads || |writes)) begin
            lookup <= 1;
            word_addr <= index;
            lanes <= writes;
            load <= reads;
            ps_data <= din;
        end
    end

    // Bundled data is held across both synchronizers until acknowledged.
    // Issue a single pulse only when both controllers can accept it.
    reg active = 0;
    wire start = calibrated && !active && (req_sync[1] != ack) && &ready;
    assign rd = start ? load : 2'b00;
    assign we = start ? {|lanes[3:2],|lanes[1:0]} : 2'b00;
    always @(posedge clk_ram) begin
        if (!calibrated) begin
            req_sync <= 0;
            ack <= 0;
            active <= 0;
        end else begin
            req_sync <= {req_sync[0],req};
            if (start) active <= 1;
            else if (active && &ready) begin
                reply <= q;
                ack <= req_sync[1];
                active <= 0;
            end
        end
    end
endmodule
