// Formal harness for src/ptp_refclk.sv (ptp_refclk.sby). One formal clock: clk.
//
// Environment: every input is free, at every clock: the reset (a reset during anything), the
// four pins (no signal, noise, a good 10 MHz, one off frequency), the PLL's locked output,
// and the bus (any read or write, any value, at any time). One assumption: a PLL held in
// reset for LKD clocks or more is not locked. The PLL is never assumed to lock.
//
// Properties (prove task: unbounded, by k-induction):
//  P1 The PLL's reference mux changes only while the PLL is held in reset, and only after W
//     clocks of it; the reset is released only W clocks or more after the mux last changed.
//  P2 The MAC's clock changes to the PLL's only when: the selected input's edges, counted by
//     the harness's own synchroniser and gates, were within the window in both gates since
//     the selection; the PLL is out of reset; its synchronised lock has been high for 2^SETTLE
//     clocks or more. NO_SIGNAL only after a gate whose count was outside the window.
//  P3 Once in use, the MAC's clock stays the PLL's, and LOST, once set, stays set, until a
//     reset. LOST only in use.
//  P4 The selection is taken once: SEL changes only from none, while OFF, on a write of 1 to 4;
//     after that only a reset clears it. The mux changes at most once between resets, and
//     always to the selection.
//  P5 Outcomes: OFF, NO_SIGNAL and NO_LOCK have the PLL held in reset and the MAC on the
//     system clock; IN_USE has the PLL out of reset. STATUS's state and bit 10 say so.
//  P6 The bus: every read is answered on the next clock, and ID, SEL, STATUS read what they say.
//  P7 The reference is the selected pin, or 0 with no selection.
// bmc task (to its depth): P8, with no reset, a selection ends (IN_USE, NO_SIGNAL or NO_LOCK)
// within RESP clocks. The A_* assertions are auxiliary invariants for the induction.
// cover task: every outcome, LOST, an ignored second write.
module ptp_refclk_fv (
    input logic        clk,
    input logic        rst_n,
    input logic [3:0]  pin,
    input logic        pll_locked,
    input logic        pll_clk,
    input logic [4:0]  avs_address,
    input logic        avs_read,
    input logic        avs_write,
    input logic [31:0] avs_writedata,
    input logic [3:0]  avs_byteenable
);
    localparam int GATE = 8, EXPECT = 2, TOL = 1, WAIT_LOG2 = 1, BLANK = 3, SETTLE_LOG2 = 2,
                   TIMEOUT_LOG2 = 4, LKD = 3;
    localparam int W = 1 << WAIT_LOG2, SETTLE = 1 << SETTLE_LOG2;
    // Selection to an outcome: two gates, the hold and mux waits, the timeout, and slack.
    localparam int RESP = 2 * GATE + 2 * (W + 1) + (1 << TIMEOUT_LOG2) + 6;

    logic        pll_ref, pll_rst, emac_clk, avs_readdatavalid, avs_waitrequest;
    logic [31:0] avs_readdata;
    ptp_refclk #(.GATE(GATE), .EXPECT(EXPECT), .TOL(TOL), .WAIT_LOG2(WAIT_LOG2), .BLANK(BLANK),
                 .SETTLE_LOG2(SETTLE_LOG2), .TIMEOUT_LOG2(TIMEOUT_LOG2)) dut (
        .clk(clk), .rst_n(rst_n), .pin(pin), .pll_ref(pll_ref), .pll_rst(pll_rst),
        .pll_locked(pll_locked), .pll_clk(pll_clk), .emac_clk(emac_clk),
        .avs_address(avs_address), .avs_read(avs_read), .avs_write(avs_write),
        .avs_writedata(avs_writedata), .avs_byteenable(avs_byteenable),
        .avs_readdata(avs_readdata), .avs_readdatavalid(avs_readdatavalid),
        .avs_waitrequest(avs_waitrequest));

    logic past = 1'b0;
    always_ff @(posedge clk) past <= 1'b1;
    function automatic logic [7:0] inc(input logic [7:0] x);
        return (x != 8'hff) ? x + 1'b1 : x;
    endfunction
    function automatic logic pick(input logic [2:0] s, input logic [3:0] p);
        pick = 1'b0;
        for (int k = 1; k <= 4; k++) if (s == 3'(k)) pick = p[k-1];
    endfunction
    function automatic logic in_window(input logic [7:0] c);
        return (32'(c) >= EXPECT - TOL) && (32'(c) <= EXPECT + TOL);
    endfunction
    wire [3:0] st = dut.st;
    wire use_pll = dut.use_pll, lost = dut.lost;
    wire [2:0] sel = dut.sel, mux = dut.mux;
    wire terminal = st == dut.V_USE || st == dut.V_NO_SIGNAL || st == dut.V_NO_LOCK;

    // ------------------------------------------------------------ environment
    logic [7:0] rst_age = '0;                    // clocks the PLL's reset has been held
    always_ff @(posedge clk) rst_age <= pll_rst ? inc(rst_age) : '0;
    always_comb if (pll_rst && 32'(rst_age) >= LKD) assume (!pll_locked);

    // ------------------------------------------------------------ the harness's own view
    // Its synchroniser, the selection's gates and their counts, the lock's run.
    logic [3:0] hm1 = '0, hm2 = '0, hm3 = '0;
    always_ff @(posedge clk) begin hm1 <= pin; hm2 <= hm1; hm3 <= hm2; end
    wire accept = rst_n && st == dut.V_OFF && avs_write && avs_address[4:2] == 3'd1
                  && avs_byteenable[0] && avs_writedata[2:0] >= 3'd1 && avs_writedata[2:0] <= 3'd4;
    logic [7:0] hg = '0, hc = '0;                // gate position, edges in it
    logic [1:0] hn = '0;                         // gates completed (to 3)
    logic       hgood = 1'b1;                    // every completed gate was in the window
    logic       hbad_last = 1'b0;                // the last completed gate was not
    logic       measuring = 1'b0;
    wire        he = pick(sel, hm2) && !pick(sel, hm3);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            measuring <= 1'b0; hn <= '0; hgood <= 1'b1; hbad_last <= 1'b0;
        end else if (accept) begin
            measuring <= 1'b1; hg <= '0; hc <= '0; hn <= '0; hgood <= 1'b1; hbad_last <= 1'b0;
        end else if (measuring && st == dut.V_MEAS) begin
            if (32'(hg) == GATE - 1) begin
                hg <= '0; hc <= '0;
                if (hn != 2'd3) hn <= hn + 1'b1;
                if (!in_window(hc + 8'(he))) begin hgood <= 1'b0; hbad_last <= 1'b1; end
                else hbad_last <= 1'b0;
            end else begin
                hg <= hg + 1'b1; hc <= hc + 8'(he);
            end
        end
    end
    logic [7:0] lk_run = '0;                     // clocks the synchronised lock has been high
    always_ff @(posedge clk) lk_run <= dut.lk[1] ? inc(lk_run) : '0;
    logic [7:0] rel_age = '0;                    // clocks since the PLL's reset was released
    always_ff @(posedge clk) rel_age <= pll_rst ? '0 : inc(rel_age);
    logic [7:0] mux_age = '0;
    logic [1:0] mux_changes = '0;                // since the last reset
    always_ff @(posedge clk) begin
        mux_age <= (past && mux != $past(mux)) ? '0 : inc(mux_age);
        if (!rst_n) mux_changes <= '0;
        else if (past && mux != $past(mux) && mux_changes != 2'd3) mux_changes <= mux_changes + 1'b1;
    end

    // ------------------------------------------------------------ properties
    always_ff @(posedge clk) if (past) begin
        // P1
        if (mux != $past(mux))
            P1_mux: assert (pll_rst && $past(pll_rst) && 32'(rst_age) >= W);
        if ($past(pll_rst) && !pll_rst)
            P1_rel: assert (32'(mux_age) >= W);
        // P2
        if (use_pll && !$past(use_pll)) begin
            P2_freq:   assert (hn >= 2'd2 && hgood);
            P2_rst:    assert (!pll_rst && !$past(pll_rst) && 32'(rel_age) >= BLANK);
            P2_settle: assert (32'(lk_run) >= SETTLE);
        end
        if (st == dut.V_NO_SIGNAL && $past(st) != dut.V_NO_SIGNAL)
            P2_nosig: assert (hbad_last);
        // P3
        if ($past(use_pll) && $past(rst_n)) P3_use:  assert (use_pll);
        if ($past(lost) && $past(rst_n))    P3_lost: assert (lost);
        // P4
        if (sel != $past(sel))
            P4_sel: assert (!$past(rst_n) ? sel == 3'd0
                                          : ($past(sel) == 3'd0 && $past(st) == dut.V_OFF
                                             && sel >= 3'd1 && sel <= 3'd4));
        if (mux != $past(mux)) P4_mux: assert (mux == sel && $past(st) == dut.V_HOLD);
        P4_once: assert (mux_changes <= 2'd1);
        // P6
        P6_rdv: assert (avs_readdatavalid == $past(avs_read));
        if ($past(avs_read) && $past(avs_address[4:2]) == 3'd0) P6_id: assert (avs_readdata == 32'h3043_4b31);
        if ($past(avs_read) && $past(avs_address[4:2]) == 3'd1) P6_sel: assert (avs_readdata == 32'($past(sel)));
        if ($past(avs_read) && $past(avs_address[4:2]) == 3'd2) begin
            P6_st_use: assert (avs_readdata[10] == $past(use_pll) && avs_readdata[9] == $past(lost));
            P6_st_code: assert ((avs_readdata[2:0] == 3'd2) == ($past(st) == dut.V_USE));
        end
    end
    always_comb begin
        // P2: not used without a selection
        if (use_pll) P2_sel: assert (sel != 3'd0);
        // P3
        if (lost) P3_lostuse: assert (use_pll);
        // P5
        if (st == dut.V_OFF || st == dut.V_NO_SIGNAL || st == dut.V_NO_LOCK || st == dut.V_MEAS
            || st == dut.V_HOLD)
            P5_rst: assert (pll_rst && !use_pll);
        if (st == dut.V_USE) P5_use: assert (!pll_rst && use_pll);
        if (use_pll) P5_emac: assert (emac_clk == pll_clk);
        P5_wait: assert (avs_waitrequest == 1'b0);
        // P7
        P7_ref: assert (pll_ref == pick(mux, pin));
`ifndef NOAUX
        // A: auxiliary invariants (left out with NOAUX, to see the properties alone catch a fault)
        A_state: assert (st <= dut.V_NO_LOCK);
        A_sel: assert ((st == dut.V_OFF) == (sel == 3'd0) && sel <= 3'd4);
        A_use: assert (use_pll == (st == dut.V_USE));
        A_rst: assert (pll_rst == !(st == dut.V_LOCK || st == dut.V_SETTLE || st == dut.V_USE));
        if (st == dut.V_LOCK || st == dut.V_SETTLE || st == dut.V_USE || st == dut.V_MUX)
            A_mux: assert (mux == sel);
        if (st == dut.V_MEAS) begin
            A_meas: assert (measuring && hg == 8'(dut.gate) && hc == 8'(dut.cnt)
                            && 32'(dut.gate) < GATE && hgood && hn == 2'(dut.good1));
        end
        if (st == dut.V_HOLD || st == dut.V_MUX || st == dut.V_LOCK || st == dut.V_SETTLE
            || st == dut.V_USE)
            A_passed: assert (measuring && hn >= 2'd2 && hgood);
        if (st == dut.V_NO_SIGNAL) A_bad: assert (measuring && !hgood);
        if (st == dut.V_OFF) A_off: assert (!measuring && mux_changes == 2'd0);
        if (st == dut.V_MEAS || st == dut.V_HOLD || st == dut.V_NO_SIGNAL) A_nomux: assert (mux_changes == 2'd0);
        if (st == dut.V_MUX || st == dut.V_LOCK || st == dut.V_SETTLE || st == dut.V_USE || st == dut.V_NO_LOCK)
            A_onemux: assert (mux_changes <= 2'd1);
        if (st == dut.V_HOLD) A_hold: assert (32'(dut.t) <= W && 32'(rst_age) >= 32'(dut.t));
        if (st == dut.V_MUX) A_muxw: assert (32'(dut.t) <= W && 32'(mux_age) + 1 >= 32'(dut.t)
                                             && 32'(rst_age) >= W);
        if (st == dut.V_LOCK || st == dut.V_SETTLE || st == dut.V_USE)
            A_rel: assert (32'(mux_age) >= W);
        if (st == dut.V_LOCK || st == dut.V_SETTLE)
            A_to: assert (32'(dut.to) == 32'(rel_age) && 32'(dut.to) <= (1 << TIMEOUT_LOG2));
        if (st == dut.V_SETTLE)
            A_settle: assert (32'(dut.t) <= SETTLE && 32'(lk_run) >= 32'(dut.t)
                              && 32'(rel_age) >= BLANK);
        if (st == dut.V_USE) A_userel: assert (32'(rel_age) >= BLANK);
`endif
    end

`ifdef BMC
    // P8: with no reset, a selection is over within RESP clocks.
    logic [7:0] since = '0;
    always_ff @(posedge clk) since <= (st == dut.V_OFF || terminal) ? '0 : inc(since);
    always_comb assume (rst_n || !past);
    always_comb P8_resp: assert (32'(since) <= RESP);
`endif

    // ------------------------------------------------------------ covers
    logic wrote_again = 1'b0;
    always_ff @(posedge clk)
        if (!rst_n) wrote_again <= 1'b0;
        else if (st != dut.V_OFF && avs_write && avs_address[4:2] == 3'd1 && avs_byteenable[0]
                 && avs_writedata[2:0] != sel && avs_writedata[2:0] >= 3'd1 && avs_writedata[2:0] <= 3'd4)
            wrote_again <= 1'b1;
    always_comb begin
        C_use:      cover (st == dut.V_USE);
        C_use_jp23: cover (st == dut.V_USE && sel == 3'd4);
        C_nosig:    cover (st == dut.V_NO_SIGNAL);
        C_nosig2:   cover (st == dut.V_NO_SIGNAL && hn == 2'd2);   // the second gate failed
        C_nolock:   cover (st == dut.V_NO_LOCK);
        C_lost:     cover (lost);
        C_again:    cover (st == dut.V_USE && wrote_again);
        C_redrop:   cover (st == dut.V_LOCK && dut.t != '0 && 32'(dut.to) > BLANK + 2);
    end
endmodule
