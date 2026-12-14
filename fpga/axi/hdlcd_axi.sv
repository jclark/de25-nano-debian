// HDLCD with AXI4-Lite control and a read-only AXI4 framebuffer port.
// Use one ID for all bursts. Responses must arrive in request order.
// All beats have space reserved, so RREADY can stay high. RLAST is
// redundant here: the reader already counted the beats at AR handshake.
module hdlcd_axi #(
    parameter logic [31:0] DMA_BASE = 0,
    parameter logic [32:0] DMA_BYTES = 33'h1_0000_0000,
    parameter int AW = 12,
    parameter int BURST = 16
) (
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
    output logic irq,

    output logic [31:0] m_axi_araddr,
    output logic [7:0] m_axi_arlen,
    output logic [2:0] m_axi_arsize,
    output logic [1:0] m_axi_arburst,
    output logic m_axi_arvalid,
    input  logic m_axi_arready,
    input  logic [255:0] m_axi_rdata,
    input  logic [1:0] m_axi_rresp,
    input  logic m_axi_rvalid,
    output logic m_axi_rready,

    input  logic pix_clk, pix_ready,
    output logic [23:0] vid_d,
    output logic vid_de, vid_hs, vid_vs, dbg_bad
);
    wire [9:0] address;
    wire read, write, readdatavalid, enable;
    wire [31:0] writedata, readdata, fb_base, line_length, line_count, line_pitch;
    wire [3:0] byteenable, events;
    wire [63:0] horizontal, vertical;
    wire [1:0] polarity;
    wire [26:0] req_word;
    wire [4:0] req_beats;

    axi_lite_regs control (.*);
    hdlcd_regs regs (.*);

    assign m_axi_araddr = {req_word, 5'b0};
    assign m_axi_arlen = 8'(req_beats) - 1'b1;
    assign m_axi_arsize = 3'd5;
    assign m_axi_arburst = 2'b01;
    assign m_axi_rready = 1'b1;

    video_scanout #(
        .DMA_BASE(DMA_BASE), .DMA_BYTES(DMA_BYTES), .AW(AW), .BURST(BURST)
    ) u_video_scanout (
        .mem_clk(clk), .mem_reset_n(reset_n),
        .enable, .fb_base, .line_length, .line_count, .line_pitch,
        .horizontal, .vertical, .polarity, .events,
        .req_word, .req_beats, .req_valid(m_axi_arvalid), .req_ready(m_axi_arready),
        .rsp_data(m_axi_rdata), .rsp_valid(m_axi_rvalid), .rsp_error(m_axi_rresp != 0),
        .pix_clk, .pix_ready, .vid_d, .vid_de, .vid_hs, .vid_vs, .dbg_bad
    );
endmodule
