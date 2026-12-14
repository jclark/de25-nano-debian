// Run without any board sources. Exercise the top 8 KiB of the 32-bit
// address space, including a frame ending exactly at its exclusive limit.
`timescale 1ns/1ps
module tb_hdlcd_axi;
    logic clk = 0, pix_clk = 0, reset_n = 0;
    always #5 clk = !clk;
    always #3.367 pix_clk = !pix_clk;
    logic [9:0] s_axi_awaddr, s_axi_araddr;
    logic [31:0] s_axi_wdata;
    logic [3:0] s_axi_wstrb;
    logic s_axi_awvalid = 0, s_axi_wvalid = 0, s_axi_arvalid = 0;
    logic s_axi_rready = 0, s_axi_bready = 0;
    wire s_axi_awready, s_axi_wready, s_axi_arready, s_axi_rvalid, s_axi_bvalid;
    wire [1:0] s_axi_bresp, s_axi_rresp;
    wire [31:0] s_axi_rdata;
    wire [31:0] m_axi_araddr;
    wire [7:0] m_axi_arlen;
    wire [2:0] m_axi_arsize;
    wire [1:0] m_axi_arburst;
    wire m_axi_arvalid, m_axi_rready;
    logic m_axi_arready = 0, m_axi_rvalid = 0;
    logic [255:0] m_axi_rdata;
    logic [1:0] m_axi_rresp;
    wire [23:0] vid_d;
    wire vid_hs, vid_vs, vid_de, dbg_bad, irq;

    localparam int W = 257, H = 5, PITCH = W*4+3;
    localparam logic [31:0] BASE = 32'd0 - (H-1)*PITCH - 4*W;
    hdlcd_axi #(.DMA_BASE(32'hffff_e000), .DMA_BYTES(33'd8192), .AW(8)) dut (
        .pix_ready(reset_n), .*
    );

    // Send the two halves in either order, then stall the response.
    task automatic store(input logic [9:0] addr, input int data,
                         input logic [3:0] lanes = 15);
        int a, d;
        a = $urandom_range(4);
        d = $urandom_range(4);
        s_axi_awaddr = addr;
        s_axi_wdata = data;
        s_axi_wstrb = lanes;
        while (a >= 0 || d >= 0) begin
            s_axi_awvalid = a == 0;
            s_axi_wvalid = d == 0;
            @(posedge clk);
            if (a > 0 || (s_axi_awvalid && s_axi_awready)) a--;
            if (d > 0 || (s_axi_wvalid && s_axi_wready)) d--;
            @(negedge clk);
        end
        s_axi_awvalid = 0;
        s_axi_wvalid = 0;
        s_axi_awaddr = 'x;
        s_axi_wdata = 'x;
        s_axi_wstrb = 'x;
        while (!s_axi_bvalid) @(negedge clk);
        repeat (1+$urandom_range(4)) begin
            if (!s_axi_bvalid || s_axi_bresp != 0) $fatal(1,"write response");
            @(negedge clk);
        end
        s_axi_bready = 1;
        @(negedge clk);
        s_axi_bready = 0;
    endtask

    task automatic load(input logic [9:0] addr, input int expected);
        s_axi_araddr = addr;
        s_axi_arvalid = 1;
        do @(posedge clk); while (!s_axi_arready);
        @(negedge clk);
        s_axi_arvalid = 0;
        s_axi_araddr = 'x;
        while (!s_axi_rvalid) @(negedge clk);
        repeat (2+$urandom_range(4)) begin
            if (!s_axi_rvalid || s_axi_rresp != 0 || s_axi_rdata !== expected)
                $fatal(1,"read %h got %h want %h",addr,s_axi_rdata,expected);
            @(negedge clk);
        end
        s_axi_rready = 1;
        @(negedge clk);
        s_axi_rready = 0;
    endtask

    function automatic logic [7:0] sample(input logic [31:0] addr);
        return 8'(addr ^ (addr >> 6) ^ (addr >> 10));
    endfunction
    logic [31:0] queue[256];
    int head, tail, row, stalls;
    logic [31:0] next_addr = BASE & ~31;
    bit held, inject, reject, sent_error;
    logic [39:0] previous;
    always @(posedge clk) if (reset_n) begin
        if (!m_axi_rready) $fatal(1,"read response blocked");
        if (held && (!m_axi_arvalid || previous != {m_axi_araddr,m_axi_arlen}))
            $fatal(1,"changed stalled read");
        if (reject && m_axi_arvalid) $fatal(1,"invalid DMA");
        held = m_axi_arvalid && !m_axi_arready;
        if (held) stalls++;
        previous = {m_axi_araddr,m_axi_arlen};
        m_axi_arready <= $urandom_range(2) != 0;
        m_axi_rvalid <= 0;
        if (tail != head && $urandom_range(3) != 0) begin
            for (int i = 0; i < 32; i++)
                m_axi_rdata[i*8+:8] <= sample(queue[head%256]+i);
            m_axi_rvalid <= 1;
            m_axi_rresp <= inject && !sent_error ? 2'b10 : 0;
            if (inject) sent_error = 1;
            head++;
        end
        if (m_axi_arvalid && m_axi_arready) begin
            int n;
            logic [31:0] limit;
            n = int'(m_axi_arlen)+1;
            limit = (BASE + row*PITCH + W*4 + 31) & ~31;
            if (m_axi_araddr != next_addr || m_axi_arburst != 1 || m_axi_arsize != 5 ||
                n > 16 || int'(m_axi_araddr[11:0])+32*n > 4096)
                $fatal(1,"bad AXI burst at %h, expected %h",m_axi_araddr,next_addr);
            repeat (n) begin
                if (next_addr == limit || tail-head >= 256) $fatal(1,"extra read");
                queue[tail%256] = next_addr;
                next_addr += 32;
                tail++;
            end
            if (next_addr == limit) begin
                row = (row+1)%H;
                next_addr = (BASE+row*PITCH) & ~31;
            end
        end
    end

    initial begin
        int seed;
        if ($value$plusargs("seed=%d",seed)) void'($urandom(seed));
        repeat (6) @(negedge clk);
        reset_n = 1;
        load(0,'h1cdc0100);
        store('h104, 'h12345678);
        store('h104, 'h87654321, 5);
        load('h104, 'h12655621);
        store('h018,2);
        store('h104,PITCH); store('h108,H-1); store('h10c,PITCH);
        store('h200,1); store('h204,1); store('h208,H-1); store('h20c,1);
        store('h210,7); store('h214,7); store('h218,W-1); store('h21c,7);
        store('h220,3);
        reject = 1;
        store('h100,BASE+1);
        store('h230,1);
        wait (irq);
        load('h01c,2);
        store('h230,0); store('h014,15);
        reject = 0;
        store('h100,BASE);
        store('h230,1);
        repeat (3) begin
            for (int y=0; y<H; y++) begin
                do @(negedge pix_clk); while (!vid_de);
                for (int x=0; x<W; x++) begin
                    logic [31:0] a;
                    a = BASE+y*PITCH+x*4;
                    if (!vid_de || dbg_bad || vid_d !== {sample(a+2),sample(a+1),sample(a)})
                        $fatal(1,"pixel %d,%d",x,y);
                    @(negedge pix_clk);
                end
                if (vid_de) $fatal(1,"line too long");
            end
        end
        if (irq || stalls == 0) $fatal(1,"unexpected interrupt or no stalls");
        inject = 1;
        wait (irq);
        @(negedge clk);
        load('h01c,2);
        if (!sent_error) $fatal(1,"expected read error");
        store('h014,2);
        if (irq) $fatal(1,"failed to clear error");
        do @(negedge pix_clk); while (!vid_de);
        if (vid_d != 0) $fatal(1,"failed read data leaked");
        @(negedge clk);
        store('h230,0);
        wait (head == tail && !m_axi_arvalid && !m_axi_rvalid);
        $display("PASS AXI register and DMA tests, %0d beats, %0d stalls",head,stalls);
        $finish;
    end
    initial #500000 $fatal(1,"timeout");
endmodule
