// Formal harness for the pixel side of src/video_scanout.sv (hdmi_scanout.sby, task prove).
// One formal clock. A small raster: 13x2 pixels in 18x6, so 2 words a line and 4 a frame.
//
// Environment: the pixel side is cut off from the memory side: the write pointer and the
// answer to the flush that it sees (wgray_p1, ack_p1) are free at every clock, so the FIFO
// looks empty or not, and a restart is allowed or not, whenever the solver likes; so is the
// pixel PLL's lock (a reset at any time). What is proved therefore holds whatever the memory
// side and the memory do.
//
// Properties (unbounded, by k-induction), from the first reset of the pixel side on:
//  P1 The raster never stops and does not depend on the memory: the counters step every clock,
//     and data enable and horizontal sync are the counters' one clock later.
//  P2 A pixel that is not shown from the FIFO is black; nothing is shown outside the picture,
//     and nothing between the flush and the restart.
//  P3 The words taken from the FIFO since the restart (shown or thrown away), the words still
//     to be thrown away, and the word being shown add up to the words whose turn has come:
//     no word is lost or counted twice, however often the FIFO runs empty.
//  P4 So a word that is shown is the word of that place: the n-th word of the frame is shown
//     only in the n-th word's 8 pixels, and only when nothing is waiting to be thrown away.
//  P5 The count of late words never exceeds the frame's words.
// The A_* assertions are auxiliary invariants for the induction.
module hdmi_scanout_pix_fv (
    input logic         clk,
    input logic         pll_locked,
    input logic         mem_reset_n,
    input logic [255:0] mem_readdata,
    input logic         mem_readdatavalid,
    input logic         mem_waitrequest
);
    localparam int HA = 13, HFP = 1, HS = 1, HT = 18, VA = 2, VFP = 1, VS = 1, VT = 6;
    localparam int BURST = 2, AW = 2;
    localparam int WPL = (HA + 7) / 8, FW = WPL * VA;

    wire [23:0] vid_d;
    wire        vid_de, vid_hs, vid_vs;
    /* verilator lint_off PINCONNECTEMPTY */
    scanout_fixture #(.AW(AW), .BURST(BURST)) dut (
        .line_length(4*HA), .line_pitch(4*HA), .line_count(VA-1),
        .horizontal({16'(HT), 16'(HA+HFP+HS), 16'(HA+HFP), 16'(HA)}),
        .vertical({16'(VT), 16'(VA+VFP+VS), 16'(VA+VFP), 16'(VA)}),
        .polarity(2'b11),
        .enable(1'b1), .fb_base(1 << 30), .events(),
        .mem_clk(clk), .mem_reset_n(mem_reset_n), .mem_address(), .mem_burstcount(), .mem_read(),
        .mem_readdata(mem_readdata), .mem_readdatavalid(mem_readdatavalid),
        .mem_waitrequest(mem_waitrequest),
        .pix_clk(clk), .pix_pll_locked(pll_locked),
        .vid_d(vid_d), .vid_de(vid_de), .vid_hs(vid_hs), .vid_vs(vid_vs), .dbg_bad()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    logic past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    always_ff @(posedge clk) if (!past) assume (!pll_locked);

    wire [15:0] hcnt = dut.u_video_scanout.hcnt;
    wire [15:0] vcnt = dut.u_video_scanout.vcnt;
    wire [2:0]  px   = dut.u_video_scanout.px;
    wire [21:0] late = dut.u_video_scanout.late;
    wire rst = dut.u_video_scanout.pix_rst, bad = dut.u_video_scanout.bad, show = dut.u_video_scanout.show, first = dut.u_video_scanout.first;
    wire drop = dut.u_video_scanout.drop, fifo_rd = dut.u_video_scanout.fifo_rd, restart = dut.u_video_scanout.restart, word_ok = dut.u_video_scanout.word_ok;
    wire active = (32'(hcnt) < HA) && (32'(vcnt) < VA);

    // from the first reset of the pixel side on
    logic seen = 1'b0;
    always_ff @(posedge clk) if (rst) seen <= 1'b1;
    wire ok = seen && !rst;

    // the harness's own counts, since the restart: words whose turn has come, words taken
    logic [7:0] g_slots, g_pops;
    always_ff @(posedge clk) begin
        if (rst || restart) begin
            g_slots <= '0; g_pops <= '0;
        end else begin
            if (first && !bad) g_slots <= g_slots + 1'b1;
            if (fifo_rd)       g_pops  <= g_pops + 1'b1;
        end
    end
    // the words whose turn has come, from the raster's position alone
    wire [31:0] by_raster =
        (32'(vcnt) < VA) ? 32'(vcnt) * WPL + ((32'(hcnt) < HA) ? (32'(hcnt) + 7) / 8 : WPL)
      : (32'(vcnt) == VA && hcnt == 0) ? FW : 0;
    wire inprog = word_ok && px != 3'd0;                    // a word is being shown
    wire [31:0] this_word = 32'(vcnt) * WPL + 32'(hcnt) / 8;

    always_ff @(posedge clk) if (ok) begin
        A_cnt:   assert (32'(hcnt) < HT && 32'(vcnt) < VT);
        A_px:    assert (px == (active ? hcnt[2:0] : 3'd0));
        A_none:  assert (dut.u_video_scanout.none_late == (late == 0));
        A_flush: assert (!dut.u_video_scanout.flush_pix || bad);
        A_stale: assert (!(bad && active && px != 3'd0) || !word_ok);
        if (!bad) begin
            A_slots: assert (32'(g_slots) == by_raster);
            P3:      assert (32'(g_pops) + 32'(late) + 32'(inprog) == 32'(g_slots));
            P5:      assert (32'(late) <= FW);
        end
        if (show) begin
            P2_show: assert (active && !bad);
            P4:      assert (late == 0 && 32'(g_pops) == this_word);
        end
        if (fifo_rd) P2_take: assert (!bad);
    end

    always_ff @(posedge clk) if (past && ok && $past(ok)) begin
        P1_h:   assert (32'(hcnt) == ((32'($past(hcnt)) == HT - 1) ? 0 : 32'($past(hcnt)) + 1));
        P1_v:   assert (32'(vcnt) == ((32'($past(hcnt)) != HT - 1) ? 32'($past(vcnt))
                                      : (32'($past(vcnt)) == VT - 1) ? 0 : 32'($past(vcnt)) + 1));
        P1_de:  assert (vid_de == $past(active));
        P1_hs:  assert (vid_hs == (32'($past(hcnt)) >= HA + HFP && 32'($past(hcnt)) < HA + HFP + HS));
        P1_vs:  assert (vid_vs == ($past(vcnt) + 32'($past(hcnt) >= HA + HFP) == VA + VFP));
        if (!$past(show)) P2_black: assert (vid_d == 24'h0);
    end

    // not vacuous (task pixcover): a word shown after another was late in the same frame; the
    // frame's last word shown with none late; two words late at once; a late word thrown away
    always_ff @(posedge clk) if (ok) begin
        C_resume: cover (show && dut.u_video_scanout.ran_out);
        C_last:   cover (show && hcnt == HA-1 && 32'(g_pops) == FW - 1 && !dut.u_video_scanout.ran_out);
        C_late2:  cover (late == 22'd2);
        C_drop:   cover (drop);
    end
endmodule
