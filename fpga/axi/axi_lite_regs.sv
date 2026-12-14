// One AXI4-Lite write and one read can be in flight. Buffer address
// and data independently. Each pair generates exactly one write strobe.
// Reads wait for a simultaneous complete write, never for half a write.
// The register port accepts a request every cycle and replies to reads
// on the following cycle. All offsets are local to a 1 KiB window.
module axi_lite_regs (
    input  logic clk, reset_n,
    input  logic [9:0] s_axi_awaddr,
    input  logic s_axi_awvalid,
    output logic s_axi_awready,
    input  logic [31:0] s_axi_wdata,
    input  logic [3:0] s_axi_wstrb,
    input  logic s_axi_wvalid,
    output logic s_axi_wready,
    output logic [1:0] s_axi_bresp,
    output logic s_axi_bvalid,
    input  logic s_axi_bready,
    input  logic [9:0] s_axi_araddr,
    input  logic s_axi_arvalid,
    output logic s_axi_arready,
    output logic [31:0] s_axi_rdata,
    output logic [1:0] s_axi_rresp,
    output logic s_axi_rvalid,
    input  logic s_axi_rready,

    output logic [9:0] address,
    output logic read, write,
    output logic [3:0] byteenable,
    output logic [31:0] writedata,
    input  logic [31:0] readdata,
    input  logic readdatavalid
);
    logic [9:0] awaddr, araddr;
    logic have_aw, have_w, have_ar, reading;
    assign s_axi_awready = reset_n && !have_aw && !s_axi_bvalid;
    assign s_axi_wready  = reset_n && !have_w  && !s_axi_bvalid;
    assign s_axi_arready = reset_n && !have_ar && !reading && !s_axi_rvalid;
    assign s_axi_bresp = 0;
    assign s_axi_rresp = 0;
    assign write = have_aw && have_w;
    assign read = have_ar && !write;
    assign address = write ? awaddr : araddr;

    always_ff @(posedge clk) begin
        if (!reset_n) begin
            have_aw <= 0;
            have_w <= 0;
            have_ar <= 0;
            reading <= 0;
            s_axi_bvalid <= 0;
            s_axi_rvalid <= 0;
        end else begin
            if (s_axi_awvalid && s_axi_awready) begin
                awaddr <= s_axi_awaddr;
                have_aw <= 1;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                writedata <= s_axi_wdata;
                byteenable <= s_axi_wstrb;
                have_w <= 1;
            end
            if (write) begin
                have_aw <= 0;
                have_w <= 0;
                s_axi_bvalid <= 1;
            end else if (s_axi_bready) s_axi_bvalid <= 0;

            if (s_axi_arvalid && s_axi_arready) begin
                araddr <= s_axi_araddr;
                have_ar <= 1;
            end
            if (read) begin
                have_ar <= 0;
                reading <= 1;
            end
            if (readdatavalid) begin
                reading <= 0;
                s_axi_rdata <= readdata;
                s_axi_rvalid <= 1;
            end else if (s_axi_rready) s_axi_rvalid <= 0;
        end
    end
endmodule
