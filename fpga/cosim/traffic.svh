// Issue traffic on the HPS bridge before EMIF calibration finishes.
// Vary CPU IDs across all eight bits, stall all five memory channels,
// and overlap short CPU reads with 1 to 16 beat display bursts.
always #5 clk = !clk;
initial begin
    repeat (12) @(negedge clk);
    reset_n = 1;
    repeat (100) @(negedge clk);
    calibrated = 1;
    repeat (100000) @(negedge clk);
    $fatal(1, "timeout AW %d W %d B %d CPU writes %d AR %d R %d CPU reads %d video %d beats %d", aws,complete,bs,cpu_writes,ars,rs,cpu_reads,video_requests,video_beats);
end

localparam int N = 256;
function automatic [127:0] pattern(input int i);
    return {4{32'h15263748 + i}};
endfunction

int cpu_writes, cpu_reads, video_beats, video_requests, overlap;
initial begin
    cpu_awburst = 1;
    cpu_awsize = 4;
    cpu_awlen = 3;
    wait(reset_n);
    repeat (12) @(negedge clk);
    for (int i = 0; i < N; i++) begin
        cpu_awid = i ^ 'hce;
        cpu_awaddr = 64*i;
        cpu_awvalid = 1;
        do @(posedge clk); while (!cpu_awready);
        @(negedge clk);
    end
    cpu_awvalid = 0;
end
initial begin
    wait(reset_n);
    repeat (14) @(negedge clk);
    for (int i = 0; i < 4*N; i++) begin
        cpu_wvalid = 1;
        cpu_wdata = pattern(i);
        cpu_wlast = (i%4 == 3);
        cpu_wstrb = '1;
        do @(posedge clk); while (!cpu_wready);
        @(negedge clk);
    end
    cpu_wvalid = 0;
end
initial begin
    wait(calibrated);
    for (int i = 0; i < N; i++) begin
        repeat ($urandom_range(9)) @(negedge clk);
        cpu_bready = 1;
        do @(posedge clk); while (!cpu_bvalid);
        if (cpu_bresp || cpu_bid != (i ^ 'hce)) $fatal(1,"B %d ID %x",i,cpu_bid);
        @(negedge clk);
        cpu_writes++;
        cpu_bready = 0;
    end
end
initial begin
    cpu_arburst = 1;
    cpu_arsize = 4;
    cpu_arlen = 3;
    while (cpu_writes != N) @(posedge clk);
    @(negedge clk);
    for (int i = 0; i < N; i++) begin
        cpu_arid = i ^ 'h95;
        cpu_araddr = 64*i;
        cpu_arvalid = 1;
        do @(posedge clk); while (!cpu_arready);
        @(negedge clk);
    end
    cpu_arvalid = 0;
end
initial begin
    wait(calibrated);
    for (int i = 0; i < 4*N; i++) begin
        repeat ($urandom_range(5)) @(negedge clk);
        cpu_rready = 1;
        do @(posedge clk); while (!cpu_rvalid);
        if (cpu_rresp || cpu_rid != ((i/4) ^ 'h95) || cpu_rlast != (i%4 == 3) ||
            cpu_rdata != pattern(i)) $fatal(1,"R %d ID %x data %x",i,cpu_rid,cpu_rdata);
        @(negedge clk);
        cpu_rready = 0;
        cpu_reads++;
    end
end

// Read from the high end of the chip. Leave room for every burst to
// finish on a 512-byte boundary, including the last one at the chip end.
localparam int V = 512;
localparam int VIDEO = (1 << 30) - V*512;
initial begin
    wait(video_reset_n);
    repeat (12) @(negedge clk);
    hdmi_mem_arburst = 1;
    hdmi_mem_arcache = 2;
    hdmi_mem_arsize = 5;
    hdmi_mem_rready = 1;
    for (int i = 0; i < V; i++) begin
        hdmi_mem_araddr = VIDEO + i*512 + (15-i%16)*32;
        hdmi_mem_arlen = i%16;
        hdmi_mem_arvalid = 1;
        do @(posedge clk); while (!hdmi_mem_arready);
        @(negedge clk);
        video_requests++;
    end
    hdmi_mem_arvalid = 0;
end
initial begin
    for (int i = 0; i < V; i++) begin
        for (int k = 15-i%16; k <= 15; k++) begin
            int index;
            index = VIDEO/16 + i*32 + k*2;
            do @(posedge clk); while (!hdmi_mem_rvalid);
            if (hdmi_mem_rid || hdmi_mem_rresp || hdmi_mem_rlast != (k == 15) ||
                hdmi_mem_rdata != {pattern(index+1), pattern(index)})
                $fatal(1,"video burst %d beat %d got %x",i,k,hdmi_mem_rdata);
            video_beats++;
        end
    end
end

// Queue memory requests in handshake order. Delay responses to fill
// the ID queues and exercise wraparound and backpressure.
typedef struct packed {logic [29:0] addr; logic [7:0] len; logic [2:0] size;} cmd;
cmd aw[4*N], ar[4*N+V];
int aws, ars, bs, rs, cpu_lanes, peak_reads, peak_writes;
always @(posedge clk) begin
    if (!calibrated && (ram_awvalid || ram_wvalid || ram_arvalid))
        $fatal(1,"request before calibration");
    if (ram_awvalid && ram_awready) begin
        if (ram_awid || ram_awburst != 1 || ram_awsize > 5) $fatal(1,"AW");
        aw[aws] <= {ram_awaddr,ram_awlen,ram_awsize};
        aws <= aws + 1;
    end
    if (ram_arvalid && ram_arready) begin
        if (ram_arid || ram_arburst != 1 || ram_arsize > 5) $fatal(1,"AR");
        ar[ars] <= {ram_araddr,ram_arlen,ram_arsize};
        ars <= ars + 1;
    end
    if (ars-rs > peak_reads) peak_reads <= ars-rs;
    if (aws-bs > peak_writes) peak_writes <= aws-bs;
    if (cpu_rvalid && cpu_rready && video_beats > 0 && video_requests < V)
        overlap <= overlap+1;
end
always @(negedge clk) begin
    ram_arready = calibrated && $urandom_range(3) != 0;
    ram_awready = calibrated && $urandom_range(3) != 0;
end
int complete;
initial begin
    for (int i = 0; i < 4*N; i++) begin
        while (aws <= i) @(posedge clk);
        for (int j = 0; j <= aw[i].len; j++) begin
            int addr;
            addr = aw[i].addr + (j << aw[i].size);
            repeat (1+$urandom_range(3)) @(negedge clk);
            ram_wready = 1;
            do @(posedge clk); while (!ram_wvalid);
            if (ram_wlast != (j == aw[i].len) || !ram_wstrb) $fatal(1,"WLAST/strobes");
            for (int lane = 0; lane < 2; lane++) begin
                if (|ram_wstrb[lane*16+:16]) begin
                    if (ram_wstrb[lane*16+:16] != '1 || cpu_lanes != (addr/32)*2+lane ||
                        ram_wdata[lane*128+:128] != pattern(cpu_lanes))
                        $fatal(1,"bad lane %d at %x",cpu_lanes,addr);
                    cpu_lanes++;
                end
            end
            @(negedge clk);
            ram_wready = 0;
        end
        complete++;
    end
end
initial begin
    wait(calibrated);
    repeat (130) @(negedge clk);
    forever begin
        while (complete <= bs) @(posedge clk);
        repeat (1+$urandom_range(4)) @(negedge clk);
        ram_bvalid = 1;
        do @(posedge clk); while (!ram_bready);
        @(negedge clk);
        ram_bvalid = 0;
        bs++;
    end
end
initial begin
    wait(calibrated);
    repeat (110) @(negedge clk);
    forever begin
        while (ars <= rs) @(posedge clk);
        for (int j = 0; j <= ar[rs].len; j++) begin
            int index;
            index = (ar[rs].addr + (j << ar[rs].size)) / 32 * 2;
            repeat (1+$urandom_range(2)) @(negedge clk);
            ram_rdata = {pattern(index+1),pattern(index)};
            ram_rlast = (j == ar[rs].len);
            ram_rvalid = 1;
            do @(posedge clk); while (!ram_rready);
            @(negedge clk);
            ram_rvalid = 0;
        end
        rs++;
    end
end
initial begin
    while (cpu_reads != 4*N || video_beats != V/16*136) @(posedge clk);
    repeat (20) @(negedge clk);
    if (cpu_lanes != 4*N || !overlap || ars != rs || aws != bs ||
        peak_reads < 2 || peak_writes < 2) $fatal(1,"incomplete traffic");
    $display("PASS %d CPU bursts each way, %d video bursts, %d overlapping CPU beats, peak reads/writes %d/%d",
             N,V,overlap,peak_reads,peak_writes);
    $finish;
end
