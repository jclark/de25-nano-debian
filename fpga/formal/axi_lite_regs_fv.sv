// Arbitrary AXI-Lite inputs, even during stalls. Only a handshake may
// affect the result. Model a register file with one-cycle read latency.
module axi_lite_regs_fv (
    input logic clk, reset_n,
    input logic s_axi_awvalid, s_axi_wvalid, s_axi_arvalid, s_axi_bready, s_axi_rready,
    input logic [9:0] s_axi_awaddr, s_axi_araddr,
    input logic [31:0] s_axi_wdata, data,
    input logic [3:0] s_axi_wstrb
);
    wire s_axi_awready, s_axi_wready, s_axi_arready, s_axi_bvalid, s_axi_rvalid;
    wire [1:0] s_axi_bresp, s_axi_rresp;
    wire [31:0] s_axi_rdata, writedata;
    wire [3:0] byteenable;
    wire [9:0] address;
    wire read, write;
    logic readdatavalid;
    logic [31:0] readdata;
    always_ff @(posedge clk) begin
        readdatavalid <= reset_n && read;
        readdata <= data;
    end
    axi_lite_regs dut (.*);

    // One token for each accepted channel until consumed. Keep an
    // independent copy of each payload until it reaches its destination.
    wire aw = s_axi_awvalid && s_axi_awready;
    wire w = s_axi_wvalid && s_axi_wready;
    wire ar = s_axi_arvalid && s_axi_arready;
    logic past = 0, addr_due, data_due, read_due, b_due, r_due;
    logic [9:0] wa, ra;
    logic [31:0] wd, rd;
    logic [3:0] lanes;
    always_ff @(posedge clk) begin
        past <= 1;
        if (!past) assume (!reset_n);
        if (!reset_n) begin
            addr_due <= 0;
            data_due <= 0;
            read_due <= 0;
            b_due <= 0;
            r_due <= 0;
        end else begin
            addr_due <= (addr_due || aw) && !write;
            data_due <= (data_due || w) && !write;
            read_due <= (read_due || ar) && !read;
            b_due <= write || (b_due && !s_axi_bready);
            r_due <= readdatavalid || (r_due && !s_axi_rready);
            if (aw) wa <= s_axi_awaddr;
            if (w) begin wd <= s_axi_wdata; lanes <= s_axi_wstrb; end
            if (ar) ra <= s_axi_araddr;
            if (read) rd <= data;
        end
        if (past) begin
            A_aw: assert (addr_due == dut.have_aw);
            A_w: assert (data_due == dut.have_w);
            A_ar: assert (read_due == dut.have_ar);
            A_wait: assert (readdatavalid == dut.reading);
            if (addr_due) A_address: assert (dut.awaddr == wa);
            if (data_due) A_data: assert (writedata == wd && byteenable == lanes);
            if (read_due) A_target: assert (dut.araddr == ra);
            if (readdatavalid) A_reply: assert (readdata == rd);
            A_slots: assert (!(b_due && (addr_due || data_due)) &&
                             !(r_due && (read_due || readdatavalid)) &&
                             !(read_due && readdatavalid));

            P_aw: assert (s_axi_awready == (reset_n && !addr_due && !b_due));
            P_w: assert (s_axi_wready == (reset_n && !data_due && !b_due));
            P_ar: assert (s_axi_arready == (reset_n && !read_due && !readdatavalid && !r_due));
            P_write: assert (write == (addr_due && data_due));
            P_read: assert (read == (read_due && !write));
            if (write) P_payload: assert (address == wa && byteenable == lanes && writedata == wd);
            if (read) P_target: assert (address == ra);
            P_b: assert (s_axi_bvalid == b_due && s_axi_bresp == 0);
            P_r: assert (s_axi_rvalid == r_due && s_axi_rresp == 0);
            if (r_due) P_data: assert (s_axi_rdata == rd);

            C_addr_first: cover (addr_due && w);
            C_data_first: cover (data_due && aw);
            C_conflict: cover (write && read_due);
            C_stalls: cover (b_due && r_due && !s_axi_rready && !s_axi_bready);
            C_recover: cover ($past(past && b_due && r_due && !reset_n) && aw && w && ar);
        end
    end
endmodule
