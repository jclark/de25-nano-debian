// DE25-Nano display adapter. Linux addresses LPDDR4B through the first
// 1 GiB window of the HPS-to-FPGA bridge. The Avalon port takes word
// offsets within the chip. The overlay reads both pool parameters here.
module hdmi_scanout #(
    parameter logic [31:0] FB_BASE = 32'h4000_0000,
    parameter int          FB_SIZE = 67108864,     // bytes in the DMA pool
    parameter int          AW      = 12,           // FIFO of 2**AW words
    parameter int          BURST   = 16                    // words a read burst: 16 at most
) (
    // memory side
    input  logic         mem_clk,
    input  logic         mem_reset_n,
    input  logic         enable,
    input  logic [31:0]  fb_base, line_length, line_count, line_pitch,
    input  logic [63:0]  horizontal, vertical, // {total, sync end, sync start, active}
    input  logic [1:0]   polarity,             // {positive HS, positive VS}
    output logic [3:0]   events,
    output logic [26:0]  mem_address,      // in 32-byte words
    output logic [4:0]   mem_burstcount,
    output logic         mem_read,
    input  logic [255:0] mem_readdata,
    input  logic         mem_readdatavalid,
    input  logic         mem_waitrequest,
    // pixel side
    input  logic         pix_clk,
    input  logic         pix_pll_locked,
    output logic [23:0]  vid_d,            // {red, green, blue}
    output logic         vid_de,
    output logic         vid_hs,
    output logic         vid_vs,
    output logic         dbg_bad           // this frame ran out of data (pix_clk domain)
);
    wire [26:0] req_word;
    assign mem_address = req_word & 27'h1ff_ffff;

    video_scanout #(
        .DMA_BASE(FB_BASE), .DMA_BYTES(33'(FB_SIZE)), .AW(AW), .BURST(BURST)
    ) u_video_scanout (
        .mem_clk, .mem_reset_n, .enable, .fb_base, .line_length, .line_count, .line_pitch,
        .horizontal, .vertical, .polarity, .events,
        .req_word, .req_beats(mem_burstcount), .req_valid(mem_read),
        .req_ready(!mem_waitrequest), .rsp_data(mem_readdata),
        .rsp_valid(mem_readdatavalid), .rsp_error(1'b0),
        .pix_clk, .pix_ready(pix_pll_locked), .vid_d, .vid_de, .vid_hs, .vid_vs, .dbg_bad
    );
endmodule
