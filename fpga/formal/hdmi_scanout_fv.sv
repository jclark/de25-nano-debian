// Formal harness for the whole of src/video_scanout.sv on two unrelated clocks
// (hdmi_scanout.sby, tasks bmc, good, relock and cover), and on one clock for both sides
// (SAME: tasks same and samecover), which the solver can follow for several frames. A small
// raster and a FIFO of 4 words; the parameters below say which for one clock and for two.
//
// Environment: the pixel clock and the memory clock each have any level at every step, as the
// solver likes (any ratio, any phase, either one stopping for as long as it likes). The memory is an Avalon slave that holds a request off for as long as it likes,
// answers each burst's words in order, each as late as it likes, and gives every pixel of the
// frame buffer its own number (pixel n holds n + 1; black is 0). Both sides are reset at the
// start, the memory side first. With RELOCK the pixel PLL may lose lock at any time after that.
// A reset of the memory side in mid-run is not modelled.
//
// Properties, checked to the depth of each task:
//  E1 Every pixel that comes out is black or the right one for its place, and nothing but
//     black comes out outside the picture. (bmc, relock)
//  E2 The memory port: bursts of BURST words inside the frame; a request held off does not
//     change; never more bursts on their way than the FIFO has room for. (bmc, relock)
//  E3 With a memory that never holds a request off, answers at once, and whose clock is at
//     least as fast as the pixel clock: once a frame has started, no pixel of it is black. (good)
// cover: a whole frame shown; a word late and, later in the same frame, a word shown; a late
// word thrown away; two words late at once. samecover also: a frame with black in it and
// then a whole frame shown.
module hdmi_scanout_fv (
    input logic pix_clk,
`ifndef SAME
    input logic mem_clk,
`endif
    input logic f_wait,                 // the memory holds a request off
    input logic f_give,                 // the memory gives a word
    input logic f_unlock                // RELOCK: the pixel PLL is not locked
);
    // On two clocks, where every step costs the solver dearly: one word a line, 2 a frame,
    // single-word bursts, a FIFO of 4 words (it holds 2 at most: it keeps 2 free), and a line
    // of blanking between the restart and the picture. On one clock, which the solver follows
    // further: two words a line, 4 a frame, bursts of 2, the same FIFO, which is then full
    // again and again, and 12 clocks of blanking after each line, in which a memory that
    // keeps up can fill it.
`ifdef SAME
    localparam int HA = 16, HT = 28, VT = 5, BURST = 2;
`else
    localparam int HA = 8,  HT = 9,  VT = 6, BURST = 1;
`endif
    localparam int HFP = 0, HS = 1, VA = 2, VFP = 1, VS = 1, AW = 2;
    localparam int FW = HA / 8 * VA;

`ifdef SAME
    wire mem_clk = pix_clk;
`endif
    // ---------------------------------------------------------------- the two clocks
    // Inputs, as are the memory's choices: with "multiclock on" the solver gives each any
    // level at every step.
`ifdef GOOD
    // the memory clock has 1 to 3 rising edges between any two of the pixel clock
    logic [1:0] m_edges = 2'd0, m_edges_q = 2'd0;
    always_ff @(posedge mem_clk) m_edges <= m_edges + 1'b1;
    always_ff @(posedge pix_clk) begin
        m_edges_q <= m_edges;
        assume (m_edges != m_edges_q);
    end
`endif

    // ---------------------------------------------------------------- resets
    // The memory side is held in reset for its first two clocks; the pixel PLL locks only
    // after that, as on the board, where the system reset ends long before the PLL has locked.
    logic [1:0] mcnt = 2'd0;
    always_ff @(posedge mem_clk) if (mcnt != 2'd3) mcnt <= mcnt + 1'b1;
    wire mem_reset_n = (mcnt == 2'd3);
`ifdef RELOCK
    wire locked = (mcnt == 2'd3) && !f_unlock;
`else
    wire locked = (mcnt == 2'd3);
`endif

    // ---------------------------------------------------------------- the block
    wire [26:0]  mem_address;
    wire [4:0]   mem_burstcount;
    wire         mem_read;
    logic [255:0] mem_readdata = '0;
    logic        mem_readdatavalid = 1'b0, mem_waitrequest = 1'b0;
    wire [23:0]  vid_d;
    wire         vid_de, vid_hs, vid_vs;
    /* verilator lint_off PINCONNECTEMPTY */
    scanout_fixture #(.AW(AW), .BURST(BURST)) dut (
        .line_length(4*HA), .line_pitch(4*HA), .line_count(VA-1),
        .horizontal({16'(HT), 16'(HA+HFP+HS), 16'(HA+HFP), 16'(HA)}),
        .vertical({16'(VT), 16'(VA+VFP+VS), 16'(VA+VFP), 16'(VA)}),
        .polarity(2'b11),
        .enable(1'b1), .fb_base(1 << 30), .events(),
        .mem_clk(mem_clk), .mem_reset_n(mem_reset_n), .mem_address(mem_address),
        .mem_burstcount(mem_burstcount), .mem_read(mem_read),
        .mem_readdata(mem_readdata), .mem_readdatavalid(mem_readdatavalid),
        .mem_waitrequest(mem_waitrequest),
        .pix_clk(pix_clk), .pix_pll_locked(locked),
        .vid_d(vid_d), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs), .dbg_bad()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // ---------------------------------------------------------------- the memory
    function automatic logic [255:0] word_at(input logic [26:0] w);
        logic [255:0] d;
        for (int k = 0; k < 8; k++) d[32*k +: 32] = 32'(w) * 8 + k + 1;
        return d;
    endfunction
    logic [26:0] qa [4];                // the bursts taken and not yet answered in full
    logic [2:0]  qn = 3'd0;
    logic [4:0]  qi = 5'd0;             // the word of the first of them to give next
`ifdef GOOD
    wire         hold = 1'b0, give = 1'b1;
`else
    wire         hold = f_wait, give = f_give;
`endif
    wire         taken   = mem_read && !mem_waitrequest;
    wire         deliver = (qn != 3'd0) && give;
    wire         done    = deliver && (32'(qi) == BURST - 1);
    wire [2:0]   qn_d    = qn - 3'(done);
    logic        was_held = 1'b0;
    logic [26:0] held_addr;
    always_ff @(posedge mem_clk) begin
        mem_waitrequest   <= hold;
        mem_readdatavalid <= 1'b0;
        was_held  <= mem_read && mem_waitrequest;
        held_addr <= mem_address;
        if (!mem_reset_n) begin
            qn <= 3'd0; qi <= 5'd0;
        end else begin
            if (deliver) begin
                mem_readdatavalid <= 1'b1;
                mem_readdata      <= word_at(qa[0] + 27'(qi));
                qi <= done ? 5'd0 : qi + 1'b1;
                if (done) begin qa[0] <= qa[1]; qa[1] <= qa[2]; qa[2] <= qa[3]; end
            end
            if (taken) begin
                qa[qn_d[1:0]] <= mem_address;
            end
            qn <= qn_d + 3'(taken);
        end
    end
`ifndef GOOD
    always_ff @(posedge mem_clk) if (mem_reset_n) begin
        if (taken) begin
            E2_burst: assert (32'(mem_burstcount) == BURST);
            E2_addr:  assert (32'(mem_address) < FW && 32'(mem_address) % BURST == 0);
            E2_room:  assert (32'(qn_d) * BURST + BURST <= (1 << AW) - 2);
        end
        if (was_held) E2_hold: assert (mem_read && mem_address == held_addr);
    end
`endif

    // ---------------------------------------------------------------- the pixels
    wire [15:0] hcnt = dut.u_video_scanout.hcnt;
    wire [15:0] vcnt = dut.u_video_scanout.vcnt;
    wire        active = (32'(hcnt) < HA) && (32'(vcnt) < VA);
    logic [23:0] want = '0;             // the number of the pixel now on the outputs
    logic        seen = 1'b0;           // the pixel side has been reset: its outputs mean something
    logic        bad_q = 1'b1;          // no frame was being shown when that pixel was formed
    logic        clean = 1'b0;          // no pixel of this frame has been black
    logic        miss = 1'b0;           // a pixel of this frame has been black
    logic [1:0]  frames = 2'd0;         // frames started
    logic        missed_once = 1'b0;    // some frame so far has had black in it
    always_ff @(posedge pix_clk) begin
        want  <= 24'(32'(vcnt) * HA + 32'(hcnt) + 1);
        bad_q <= dut.u_video_scanout.bad || dut.u_video_scanout.pix_rst;
        if (dut.u_video_scanout.pix_rst) seen <= 1'b1;
        if (dut.u_video_scanout.pix_rst) begin
            clean <= 1'b0; miss <= 1'b0;
        end else if (dut.u_video_scanout.restart) begin
            clean <= 1'b1; miss <= 1'b0;
            if (frames != 2'd3) frames <= frames + 1'b1;
        end else if (vid_de && !bad_q && vid_d == 24'h0) begin
            clean <= 1'b0; miss <= 1'b1; missed_once <= 1'b1;
        end
    end
    always_ff @(posedge pix_clk) if (seen) begin
`ifdef GOOD
        if (vid_de && !bad_q) E3: assert (vid_d == want);
`else
        if (vid_de) E1_pix:   assert (vid_d == 24'h0 || vid_d == want);
        else        E1_blank: assert (vid_d == 24'h0);
`endif
        C_frame:  cover (clean && !dut.u_video_scanout.bad && 32'(vcnt) == VA && hcnt == 16'd0);
        C_resume: cover (miss && vid_de && !bad_q && vid_d != 24'h0);
        C_drop:   cover (dut.u_video_scanout.drop);
        C_late2:  cover (dut.u_video_scanout.late == 22'd2);
`ifdef SAME
        C_after:  cover (missed_once && clean && !dut.u_video_scanout.bad && 32'(vcnt) == VA && hcnt == 16'd0);
`endif
    end
endmodule
