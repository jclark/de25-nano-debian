// Cut the pixel side at its synchronisers. Even arbitrary flushes, FIFO
// space and spurious replies must never cause an out-of-pool request.
// Check both full 1080p and two rows with arbitrary width and stride.
module hdmi_reader_fv (
    input logic clk, reset_n, waitrequest, valid, locked, enable,
`ifdef STRIDE
    input logic [12:0] width_px,
    input logic [31:0] pitch,
`endif
    input logic [31:0] fb_base
);
`ifdef STRIDE
    localparam int HEIGHT = 2;
`else
    localparam int HEIGHT = 1080;
    wire [12:0] width_px = 1920;
    wire [31:0] pitch = 4 * width_px;
`endif
    wire [26:0] address;
    wire [4:0] burst;
    wire read;
    wire [3:0] events;
    scanout_fixture dut (
        .enable(enable), .fb_base(fb_base), .events(events),
        .line_length(pitch), .line_pitch(pitch), .line_count(HEIGHT-1),
        .horizontal(64'(width_px)), .vertical(64'(HEIGHT)), .polarity(2'b11),
        .mem_clk(clk), .mem_reset_n(reset_n), .mem_address(address),
        .mem_burstcount(burst), .mem_read(read), .mem_readdata('0),
        .mem_readdatavalid(valid), .mem_waitrequest(waitrequest),
        .pix_clk(clk), .pix_pll_locked(locked),
        .vid_d(), .vid_de(), .vid_hs(), .vid_vs(), .dbg_bad()
    );

    // Calculate the reference row from the frame origin, independently
    // of the reader's incremental address and word counts.
    logic [31:0] base;
    wire [31:0] bytes = 4 * width_px;
    wire [32:0] limit = 33'(dut.FB_BASE) + dut.FB_SIZE;
    wire [33:0] frame_end = 34'(base) + (HEIGHT-1)*pitch + bytes;
    wire allowed = width_px != 0 && width_px <= 4096 && pitch >= bytes &&
                   base >= dut.FB_BASE && frame_end <= limit;
    wire [31:0] rows = 32'(dut.u_video_scanout.rows_left);
    wire [31:0] row_addr = base + (HEIGHT-rows)*pitch;
    wire [31:0] first = row_addr / 32;
    wire [31:0] stop = (row_addr + bytes + 31) / 32;
    wire [31:0] next_word = 32'(dut.u_video_scanout.next_addr);
    wire [31:0] issued = 32'(dut.req_word);
    wire [31:0] left = 32'(dut.u_video_scanout.words_left);
    logic past = 0, interrupted = 0;

    always_ff @(posedge clk) begin
        past <= 1;
        if (!past) assume (!reset_n);
`ifdef STRIDE
        if (past) assume ($stable(width_px) && $stable(pitch));
`endif
        if (events[2]) base <= fb_base;
        if (past) begin
            if (!$past(reset_n)) P_reset: assert (!read && !dut.u_video_scanout.armed && !dut.u_video_scanout.flush_ack);
            if (!reset_n && read) interrupted <= 1;
            if ($past(reset_n && read && waitrequest))
                P_hold: assert (read && address == $past(address) && burst == $past(burst));

            if (events[2]) P_drain: assert (!read && dut.u_video_scanout.outstanding == 0 && enable && reset_n);
            if (events[1]) P_reject: assert (!allowed);
            if (dut.u_video_scanout.flush_ack || dut.u_video_scanout.armed) begin
                A_count: assert (rows <= HEIGHT && (allowed || rows == 0));
                A_pitch: assert (dut.u_video_scanout.pitch == pitch);
                if (rows != 0) begin
                    A_row: assert (dut.u_video_scanout.row_addr == row_addr);
                    A_range: assert (first <= next_word && left > 0 && next_word + left == stop);
                end
                if (dut.u_video_scanout.flush_ack) begin
                    A_first: assert (!read && rows == (allowed ? HEIGHT : 0));
                    if (allowed) A_start: assert (next_word == first);
                end
            end
            if (read) begin
                P_allowed: assert (allowed);
                P_translate: assert (dut.req_word == (1 << 25) + address);
                P_burst: assert (burst > 0 && burst <= dut.BURST &&
                                 32'(address) % dut.BURST + burst <= dut.BURST);
                P_pool: assert (32'(address) >= (dut.FB_BASE - (1 << 30))/32 &&
                                32'(address) + burst <= (limit - (1 << 30))/32);
                if (!$past(read)) begin
                    P_issued: assert ($past(rows) != 0 && issued == $past(next_word) &&
                                      issued + burst <= $past(stop));
                    if (issued + burst == $past(stop)) begin
                        P_row: assert (rows + 1 == $past(rows) && (rows == 0 || next_word == first));
                    end else P_next: assert (rows == $past(rows) && next_word == issued + burst);
                end
            end
            C_invalid: cover (events[1]);
            C_flip: cover (read && base > dut.FB_BASE && base[4:0] != 0);
            C_first: cover (reset_n && read && !waitrequest && address == 0);
            C_second: cover (reset_n && read && waitrequest && address == dut.BURST);
            C_again: cover (interrupted && reset_n && read && !waitrequest && address == 0);
`ifdef STRIDE
            C_row: cover (read && rows == 0 && pitch[4:0] != 0 && burst < dut.BURST);
`endif
        end
    end
endmodule
