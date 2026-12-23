// Test bench for src/ptp_refclk.sv, at the parameters it is built with (Verilator 5, --binary
// --timing; run by run-ptp-refclk.sh). Eleven scenarios run side by side, each its own instance
// with its own bus driver, inputs and PLL stand-in:
//   0 nothing written: OFF, the PLL held in reset, the MAC on the system clock; ID and EXPECT
//   1 a good 10 MHz on JP1 pin 3: IN_USE on that pin, the MAC on the PLL's 400 MHz; a second
//     write is ignored; then the reference stops: LOST, still IN_USE, the MAC still on the PLL
//   2 nothing on JP1 pin 1 (the pull-up): NO_SIGNAL, count 0; IN_USE on the board's clock
//   3 9.9 MHz on JP2 pin 1 (1% low): NO_SIGNAL; IN_USE on the board's clock
//   4 a good 10 MHz on JP2 pin 3, the PLL never locks on a pin: NO_LOCK; the board's clock
//   5 the PLL's lock chatters on everything: NO_LOCK, then FAILED; the PLL back in reset
//   6 writes of 0, 6, 7, and of 2 with byte 0 not enabled, are ignored; then 1 is taken
//   7 a reset while the PLL is locking: OFF again; a new request is then taken and succeeds
//   8 the lock drops once while settling and comes back: IN_USE on the pin
//   9 the board's clock asked for: IN_USE on it
//  10 the board's clock asked for, the PLL never locks: FAILED
// Each checks every outcome within 80 ms of its write, and, all through, that the PLL's
// reference mux changes only after its reset has been held for 16 clocks, and that the
// reference is released only 16 clocks after the mux changed. A good run ends with
// "RESULT: 0 errors".
`timescale 1ps/1ps

module refgen (output logic o);
    time period = 100000, high = 50000, ofs = 3333;
    bit  on = 1'b0;
    initial begin
        o = 1'b1;                                  // the pin's pull-up
        #(ofs);
        forever if (on) begin o = 1'b1; #(high); o = 1'b0; #(period - high); end
                else begin o = 1'b1; #1000; end
    end
endmodule

// The PLL: locks after 20 consecutive reference periods of 100 ns +-1%, loses the lock on a bad
// period or 200 ns without an edge, never locked in reset; refuse: never locks; chatter: the
// lock goes up and down every 2 us; drop_once: one drop of 1 us, 2 us after the first lock.
// Its output runs at 400 MHz only while locked (the pessimistic case).
// Unlike the real PLL it locks whatever its reference did before: on a board a PLL whose reference
// was a constant from configuration until it was released never locked (src/ptp_refclk.sv).
module pll_model (input logic refin, input logic rst, input logic refuse, input logic chatter,
                  input logic drop_once, output logic locked, output logic clk_out);
    time tr = 0, rel = 0, first_lock = 0;
    int  good = 0;
    logic free = 1'b0;
    always #1250 free = ~free;
    always @(negedge rst) rel = $time;
    always @(posedge refin) begin
        if (rst || tr < rel) good = 0;
        else if (tr != 0) begin
            if ($time - tr >= 99000 && $time - tr <= 101000) good = good + 1; else good = 0;
        end
        tr = $time;
    end
    logic raw;
    always @(posedge free or posedge rst)
        if (rst) raw <= 1'b0;
        else     raw <= !refuse && good >= 20 && ($time - tr) < 200000;
    always @(posedge raw) if (first_lock == 0) first_lock = $time;
    wire chat = chatter && (($time / 2000000) % 2 == 1);
    wire dropped = drop_once && first_lock != 0 && $time >= first_lock + 2000000
                   && $time < first_lock + 3000000;
    assign locked  = raw && !chat && !dropped;
    assign clk_out = free & locked;
endmodule

module scenario #(parameter int N = 0) (input logic clk, output int errors, output bit done);
    logic        rst_n = 1'b0;
    logic [3:0]  pin;
    logic        pll_ref, pll_rst, pll_locked, pll_clk, emac_clk;
    logic        refuse_all = 0, refuse_pin = 0, chatter = 0, drop_once = 0;
    logic [4:0]  address = 0;
    logic        read = 0, write = 0;
    logic [31:0] writedata = 0;
    logic [3:0]  byteenable = 4'hf;
    logic [31:0] readdata;
    logic        readdatavalid, waitrequest;

    refgen g0 (pin[0]);
    refgen g1 (pin[1]);
    refgen g2 (pin[2]);
    refgen g3 (pin[3]);
    wire refuse = refuse_all || (refuse_pin && dut.mux != 3'd5);
    pll_model pll (.refin(pll_ref), .rst(pll_rst), .refuse(refuse), .chatter(chatter),
                   .drop_once(drop_once), .locked(pll_locked), .clk_out(pll_clk));
    ptp_refclk dut (.clk(clk), .rst_n(rst_n), .pin(pin), .pll_ref(pll_ref), .pll_rst(pll_rst),
                    .pll_locked(pll_locked), .pll_clk(pll_clk), .emac_clk(emac_clk),
                    .avs_address(address), .avs_read(read), .avs_write(write),
                    .avs_writedata(writedata), .avs_byteenable(byteenable),
                    .avs_readdata(readdata), .avs_readdatavalid(readdatavalid),
                    .avs_waitrequest(waitrequest));

    task automatic fail(input string s);
        $display("scenario %0d at %0t ns: ERROR: %s", N, $time / 1000, s);
        errors++;
    endtask
    task automatic wr(input logic [4:0] a, input logic [31:0] d, input logic [3:0] be = 4'hf);
        @(negedge clk); address = a; writedata = d; byteenable = be; write = 1;
        @(negedge clk); write = 0; byteenable = 4'hf;
    endtask
    task automatic rd(input logic [4:0] a, output logic [31:0] d);
        @(negedge clk); address = a; read = 1;
        @(negedge clk); read = 0;
        if (!readdatavalid) fail("no readdatavalid one clock after the read");
        d = readdata;
    endtask
    // Edges of the MAC's clock in 1 us: 100 on the system clock, 400 on the PLL's.
    int emac_edges = 0;
    always @(posedge emac_clk) emac_edges++;
    task automatic expect_rate(input int want, input string what);
        int n0 = emac_edges;
        #1000000;
        if (emac_edges - n0 < want - 2 || emac_edges - n0 > want + 2)
            fail($sformatf("the MAC's clock: %0d edges in 1 us, wanted %0d (%s)", emac_edges - n0, want, what));
    endtask
    // Wait for STATUS to leave CHECKING, at most 80 ms; return it and the time taken.
    task automatic wait_done(output logic [31:0] st, output time took);
        time t0 = $time;
        do begin
            #100000000;                            // 100 us
            rd(5'h08, st);
        end while (st[2:0] == 3'd1 && $time - t0 < 64'd80_000_000_000);
        took = $time - t0;
        if (st[2:0] == 3'd1) fail("still CHECKING 80 ms after the write");
        $display("scenario %0d: STATUS %h after %0d ms", N, st, took / 64'd1_000_000_000);
    endtask
    // STATUS: STATE 2:0, SOURCE 6:4, PIN 9:8, bit 16 locked, 17 LOST, 18 the MAC on the PLL.
    task automatic expect_status(input logic [31:0] st, input logic [2:0] state,
                                 input logic [2:0] src, input logic [1:0] pres, input string what);
        if (st[2:0] != state || st[6:4] != src || st[9:8] != pres || st[18] != (state == 3'd2))
            fail($sformatf("STATUS %h: wanted state %0d source %0d pin %0d (%s)", st, state, src, pres, what));
    endtask

    // Monitor: the reference mux changes only after 16 clocks of reset; release only 16 clocks
    // after the mux changed.
    int rst_clocks = 0, mux_clocks = 0;
    logic [2:0] mux_was = 3'd5;                    // the mux starts on the board's clock
    logic rst_was = 1;
    always @(posedge clk) begin
        if (dut.mux != mux_was) begin
            if (!pll_rst || rst_clocks < 16) fail("the mux changed without 16 clocks of reset");
            mux_clocks = 0;
        end else mux_clocks++;
        if (rst_was && !pll_rst && mux_clocks < 16) fail("released less than 16 clocks after the mux changed");
        rst_clocks = pll_rst ? rst_clocks + 1 : 0;
        mux_was = dut.mux; rst_was = pll_rst;
    end
    // Times the lock dropped while settling (the wait starts again).
    int redrops = 0;
    always @(posedge clk) if (dut.st == dut.S_SETTLE && !dut.lk[1]) redrops++;

    logic [31:0] d, st;
    time took;
    initial begin
        errors = 0;
        case (N)
            1, 5, 8: begin g1.on = 1; g1.ofs = 12345; end
            3:       begin g2.on = 1; g2.period = 101010; g2.high = 50505; end
            4:       begin g3.on = 1; refuse_pin = 1; end
            6, 7:    begin g0.on = 1; g0.ofs = 777; end
            10:      refuse_all = 1;
            default: ;
        endcase
        if (N == 5) chatter = 1;
        if (N == 8) drop_once = 1;
        repeat (20) @(posedge clk);
        rst_n = 1;
        repeat (20) @(posedge clk);
        case (N)
            0: begin
                rd(5'h00, d); if (d != 32'h3043_4b32) fail($sformatf("ID %h", d));
                rd(5'h10, d); if (d != 32'd100_000) fail($sformatf("EXPECT %0d", d));
                #(64'd60_000_000_000);
                rd(5'h08, st); expect_status(st, 3'd0, 3'd0, 2'd0, "nothing written");
                rd(5'h04, d); if (d != 0) fail("SEL not 0");
                if (!pll_rst) fail("the PLL is not held in reset");
                expect_rate(100, "nothing written");
            end
            1, 8: begin
                wr(5'h04, 2);
                rd(5'h08, st); if (st[2:0] != 3'd1) fail("not CHECKING just after the write");
                wait_done(st, took);
                expect_status(st, 3'd2, 3'd2, 2'd1, "a good 10 MHz on JP1 pin 3");
                if (!st[16] || st[17]) fail($sformatf("STATUS %h: wanted locked, not lost", st));
                rd(5'h0c, d); if (d < 99_750 || d > 100_250) fail($sformatf("COUNT %0d", d));
                rd(5'h14, d); if (d[15:0] == 0) fail($sformatf("LOCKS %h: no rise", d));
                if (N == 8 && d[31:16] == 0) fail($sformatf("LOCKS %h: no fall", d));
                rd(5'h18, d); if (d < (1 << 17)) fail($sformatf("RUN %0d, shorter than the settle", d));
                rd(5'h1c, d); if (d == 0 || d > 100_000) fail($sformatf("FIRST %0d", d));
                expect_rate(400, "IN_USE");
                wr(5'h04, 4);
                rd(5'h04, d); if (d != 2) fail($sformatf("a second write changed SEL to %0d", d));
                if (N == 8 && redrops == 0) fail("the lock never dropped while settling");
                if (N == 1) begin
                    g1.on = 0;                     // the reference stops
                    #10000000;
                    rd(5'h08, st);
                    if (st[2:0] != 3'd2 || !st[17] || !st[18] || st[16])
                        fail($sformatf("STATUS %h after the reference stopped: wanted IN_USE, LOST, not locked", st));
                    g1.on = 1;                     // back: LOST stays
                    #10000000;
                    rd(5'h08, st);
                    if (!st[17] || !st[16]) fail($sformatf("STATUS %h: LOST must stay, locked again", st));
                    expect_rate(400, "after LOST");
                end
            end
            2, 3: begin
                wr(5'h04, N == 2 ? 1 : 3);
                wait_done(st, took);
                expect_status(st, 3'd2, 3'd5, 2'd2, "no 10 MHz: the board's clock");
                rd(5'h0c, d);
                if (N == 2 && d != 0) fail($sformatf("COUNT %0d with nothing on the pin", d));
                if (N == 3 && (d < 98_800 || d > 99_200)) fail($sformatf("COUNT %0d at 9.9 MHz", d));
                expect_rate(400, "the board's clock");
            end
            4: begin
                wr(5'h04, 4);
                wait_done(st, took);
                expect_status(st, 3'd2, 3'd5, 2'd3, "no lock on the pin: the board's clock");
                expect_rate(400, "the board's clock after NO_LOCK");
            end
            5: begin
                wr(5'h04, 2);
                wait_done(st, took);
                expect_status(st, 3'd3, 3'd0, 2'd3, "nothing locks");
                if (!pll_rst) fail("the PLL is not back in reset");
                expect_rate(100, "FAILED");
            end
            6: begin
                wr(5'h04, 0); wr(5'h04, 6); wr(5'h04, 7); wr(5'h04, 2, 4'b1110);
                #1000000;
                rd(5'h08, st); expect_status(st, 3'd0, 3'd0, 2'd0, "ignored writes");
                rd(5'h04, d); if (d != 0) fail("an ignored write set SEL");
                wr(5'h04, 1);
                wait_done(st, took);
                expect_status(st, 3'd2, 3'd1, 2'd1, "after the ignored writes");
            end
            7: begin
                wr(5'h04, 1);
                wait(pll_rst == 0);
                #3000000;
                rst_n = 0; repeat (5) @(posedge clk); rst_n = 1;
                repeat (2) @(posedge clk);
                rd(5'h08, st); expect_status(st, 3'd0, 3'd0, 2'd0, "after the reset");
                rd(5'h04, d); if (d != 0) fail("SEL not cleared by the reset");
                if (!pll_rst) fail("the reset did not hold the PLL in reset");
                expect_rate(100, "after the reset");
                wr(5'h04, 1);
                wait_done(st, took);
                expect_status(st, 3'd2, 3'd1, 2'd1, "a request after the reset");
            end
            9, 10: begin
                wr(5'h04, 5);
                wait_done(st, took);
                if (N == 9) begin
                    expect_status(st, 3'd2, 3'd5, 2'd0, "the board's clock asked for");
                    expect_rate(400, "the board's clock");
                end else begin
                    expect_status(st, 3'd3, 3'd0, 2'd0, "the board's clock does not lock");
                    rd(5'h14, d); if (d != 0) fail($sformatf("LOCKS %h with no lock", d));
                    rd(5'h1c, d); if (d < (1 << 21)) fail($sformatf("FIRST %0d: wanted the whole timeout", d));
                    if (!pll_rst) fail("the PLL is not back in reset");
                    expect_rate(100, "FAILED");
                end
            end
            default: ;
        endcase
        done = 1;
    end
endmodule

module tb_ptp_refclk;
    logic clk = 0;
    always #5000 clk = ~clk;                       // 100 MHz
    localparam int NS = 11;
    int errors [NS];
    bit done [NS];
    for (genvar i = 0; i < NS; i++) begin : s
        scenario #(.N(i)) u (.clk(clk), .errors(errors[i]), .done(done[i]));
    end
    initial begin
        int total;
        bit all;
        do begin
            #(64'd1_000_000_000);
            all = 1;
            for (int i = 0; i < NS; i++) all &= done[i];
        end while (!all && $time < 64'd400_000_000_000);
        total = 0;
        for (int i = 0; i < NS; i++) begin
            if (!done[i]) begin $display("scenario %0d did not finish", i); total++; end
            total += errors[i];
        end
        $display("RESULT: %0d errors", total);
        $finish;
    end
endmodule
