// The EMACs' PTP reference clock from the FPGA (fpga/README.md, "EMAC0's PTP clock from the FPGA").
// All on the system clock (clk, 100 MHz) and its reset.
//
// References: pin[0] JP1 pin 1, pin[1] JP1 pin 3, pin[2] JP2 pin 1, pin[3] JP2 pin 3 (10 MHz
// inputs), and the board's clock: clk divided by 10, a 10 MHz with an even duty cycle, from a
// register. SEL values 1 to 4 name the pins in that order, 5 the board's clock. The pins are
// synchronised to clk for counting (m1 is the first stage).
//
// Out of reset nothing is asked for: the PLL is held in reset and the MAC's clock (emac_clk) is
// clk, as the base always gave it. A request is taken once, by a write to SEL of 1 to 5 while
// nothing has been asked for; any other write to SEL is ignored until the next reset, so nothing
// changes under a MAC that is using the clock. Then, in order, with no retry:
//  1. A pin's frequency: its rising edges are counted over two consecutive gates of GATE clocks
//     (10 ms: an input of 10 MHz gives 100,000). Both counts must be within TOL of EXPECT, or the
//     pin has failed (NO_SIGNAL) and the board's clock is used instead. A pin with nothing on it
//     is held high by its pull-up and counts 0. The board's clock is not counted.
//  2. The lock: the PLL, held in reset since the reset, is held 2^WAIT_LOG2 clocks more, its
//     reference mux is set, and 2^WAIT_LOG2 clocks later its reset is released. Its locked
//     output (synchronised) is looked at from BLANK clocks after the release and must then stay
//     high for 2^SETTLE_LOG2 clocks; a drop starts that wait again. If that has not happened
//     2^TIMEOUT_LOG2 clocks after the release, the PLL is put back in reset: a pin has failed
//     (NO_LOCK) and the same is done with the board's clock; if the board's clock fails, the
//     request has failed (FAILED) and emac_clk stays clk.
//  3. In use: emac_clk changes to the PLL's output, and stays there until the next reset. If the
//     lock drops after that, LOST is set and stays set until the next reset; nothing else
//     changes (the MAC keeps the PLL's clock, whatever it does).
// The reference mux changes only while the PLL has been held in reset for 2^WAIT_LOG2 clocks:
// the glitch of the change never reaches a running PLL. It starts on the board's clock, changes
// at most twice after a reset (to a pin, then back to the board's clock) and keeps its value
// through a reset.
//
// Registers (byte offsets; 32 bits; reads have one clock of latency; no wait states):
//  0x00 ID      read: ID_VALUE
//  0x04 SEL     write: bits 2:0, the reference asked for (1 to 4 a pin, 5 the board's clock),
//               taken only while STATE is OFF; read: what was asked for, 0 for nothing
//  0x08 STATUS  read: bits 2:0 STATE: 0 OFF (nothing asked), 1 CHECKING, 2 IN_USE, 3 FAILED;
//                     bits 6:4 SOURCE, the reference in use (1 to 5, as SEL), 0 if none;
//                     bits 9:8 PIN, what became of a pin asked for: 0 nothing yet, 1 in use,
//                     2 NO_SIGNAL, 3 NO_LOCK;
//                     bit 16 the PLL's locked output now (synchronised); bit 17 LOST (the lock
//                     dropped while in use); bit 18 emac_clk is the PLL's output
//  0x0C COUNT   read: the pin's edges in the last gate counted (0 before one)
//  0x10 EXPECT  read: EXPECT, the count of a 10 MHz input
//  0x14 LOCKS   read: in the last attempt (since the PLL's reset was last released, frozen when
//               it is held again): bits 15:0 the synchronised lock's rises, 31:16 its falls
//  0x18 RUN     read: in the last attempt, the longest the lock stayed high, in clocks
//  0x1C FIRST   read: in the last attempt, the clocks from the release to the first lock
// (each saturates). LOCKS, RUN and FIRST are for diagnosis only: nothing depends on them.
// Other offsets read 0.
module ptp_refclk #(
    parameter int GATE         = 1_000_000,  // clocks a gate: 10 ms of 100 MHz
    parameter int EXPECT       = 100_000,    // 10 MHz's edges in a gate
    parameter int TOL          = 250,        // 0.25%
    parameter int WAIT_LOG2    = 4,          // the PLL's reset held before and after its mux changes
    parameter int BLANK        = 64,         // clocks after the release before the lock is looked at
    parameter int SETTLE_LOG2  = 17,         // the lock must hold this long: 1.3 ms
    parameter int TIMEOUT_LOG2 = 21,         // from the release to giving up: 21 ms
    parameter int DIV          = 10          // the board's reference: clk / DIV (even)
) (
    input  logic        clk,
    input  logic        rst_n,               // synchronous, low: reset
    input  logic [3:0]  pin,
    // The PLL
    output logic        pll_ref,             // its reference, through the mux
    output logic        pll_rst,             // high: held in reset
    input  logic        pll_locked,          // asynchronous
    input  logic        pll_clk,             // its output
    // The MAC's PTP reference clock
    output logic        emac_clk,
    // Registers (Avalon-MM slave); the bus's other bits are not needed
    /* verilator lint_off UNUSEDSIGNAL */
    input  logic [4:0]  avs_address,         // byte address
    input  logic        avs_read,
    input  logic        avs_write,
    input  logic [31:0] avs_writedata,
    input  logic [3:0]  avs_byteenable,
    /* verilator lint_on UNUSEDSIGNAL */
    output logic [31:0] avs_readdata,
    output logic        avs_readdatavalid,
    output logic        avs_waitrequest
);
    localparam logic [31:0] ID_VALUE = 32'h3043_4b32;    // "0CK2"
    localparam logic [2:0]  BOARD = 3'd5;
    localparam int CW = $clog2(GATE + 1);                // gate and count width
    localparam int TW = (TIMEOUT_LOG2 > SETTLE_LOG2 ? TIMEOUT_LOG2 : SETTLE_LOG2) + 1;
    localparam int DW = $clog2(DIV);
    localparam logic [2:0] ST_OFF = 3'd0, ST_CHECKING = 3'd1, ST_IN_USE = 3'd2, ST_FAILED = 3'd3;
    localparam logic [1:0] PIN_NONE = 2'd0, PIN_USED = 2'd1, PIN_NO_SIGNAL = 2'd2,
                           PIN_NO_LOCK = 2'd3;
    initial assert (EXPECT > TOL && EXPECT + TOL < GATE && WAIT_LOG2 >= 1 && BLANK >= 1
                    && BLANK < (1 << TIMEOUT_LOG2) && SETTLE_LOG2 < TIMEOUT_LOG2
                    && DIV >= 2 && DIV % 2 == 0)
        else $fatal(1, "ptp_refclk: parameters out of range");

    // ------------------------------------------------ inputs, synchronised
    logic [3:0] m1 = '0, m2 = '0, m3 = '0;
    logic [1:0] lk = '0;                                 // pll_locked: lk[1]
    always_ff @(posedge clk) begin
        m1 <= pin; m2 <= m1; m3 <= m2;
        lk <= {lk[0], pll_locked};
    end

    // ------------------------------------------------ the board's reference: clk / DIV
    logic [DW-1:0] dv = '0;
    logic          board = 1'b0;
    always_ff @(posedge clk) begin
        dv    <= (32'(dv) == DIV - 1) ? '0 : dv + 1'b1;
        board <= (32'(dv) < DIV / 2);
    end

    // ------------------------------------------------ the state
    typedef enum logic [3:0] {S_OFF, S_MEAS, S_HOLD, S_MUX, S_LOCK, S_SETTLE, S_USE,
                              S_FAILED} state_t;
    state_t st = S_OFF;
    // The states' values by name, for the formal harness.
    /* verilator lint_off UNUSEDPARAM */
    localparam logic [3:0] V_OFF = S_OFF, V_MEAS = S_MEAS, V_HOLD = S_HOLD, V_MUX = S_MUX,
                           V_LOCK = S_LOCK, V_SETTLE = S_SETTLE, V_USE = S_USE,
                           V_FAILED = S_FAILED;
    /* verilator lint_on UNUSEDPARAM */
    logic [2:0]    sel = '0;                             // what was asked for, 0 for nothing
    logic [2:0]    want = '0;                            // the reference being tried
    // The PLL's reference: no reset. From configuration on it is the board's clock, so that the
    // PLL, held in reset, has a running reference from the start: on a board a PLL whose
    // reference was a constant until U-Boot asked never locked (7 December 2026).
    logic [2:0]    mux = BOARD;
    logic [1:0]    pin_res = PIN_NONE;
    logic          use_pll = 1'b0;
    logic          lost = 1'b0;
    logic          good1 = 1'b0;                         // the first gate's count was good
    logic [CW-1:0] gate = '0, cnt = '0, count = '0;
    logic [TW-1:0] t = '0;                               // the waits, the settle and the timeout
    logic [TW-1:0] to = '0;                              // since the release
    initial pll_rst = 1'b1;

    // Diagnosis: the lock in the last attempt.
    logic [15:0] d_rise = '0, d_fall = '0;
    logic [23:0] d_run = '0, d_best = '0, d_first = '0;
    logic        d_seen = 1'b0, lk_was = 1'b0;
    always_ff @(posedge clk) begin
        lk_was <= lk[1];
        if (st == S_MUX) begin                           // about to release: start afresh
            d_rise <= '0; d_fall <= '0; d_run <= '0; d_best <= '0; d_first <= '0;
            d_seen <= 1'b0;
        end else if (!pll_rst) begin
            if (lk[1] && !lk_was && !(&d_rise)) d_rise <= d_rise + 1'b1;
            if (!lk[1] && lk_was && !(&d_fall)) d_fall <= d_fall + 1'b1;
            d_run <= lk[1] ? (&d_run ? d_run : d_run + 1'b1) : '0;
            if (d_run > d_best) d_best <= d_run;
            if (lk[1]) d_seen <= 1'b1;
            else if (!d_seen && !(&d_first)) d_first <= d_first + 1'b1;
        end
    end

    function automatic logic pick(input logic [2:0] s, input logic [3:0] p, input logic b);
        pick = 1'b0;
        for (int k = 1; k <= 4; k++) if (s == 3'(k)) pick = p[k-1];
        if (s == BOARD) pick = b;
    endfunction
    function automatic logic in_window(input logic [CW-1:0] c);
        return (32'(c) >= EXPECT - TOL) && (32'(c) <= EXPECT + TOL);
    endfunction
    wire        edge_now = pick(sel, m2, 1'b0) && !pick(sel, m3, 1'b0);
    wire [CW-1:0] cnt_now = cnt + CW'(edge_now);
    wire        sel_write = avs_write && avs_address[4:2] == 3'd1 && avs_byteenable[0]
                            && avs_writedata[2:0] >= 3'd1 && avs_writedata[2:0] <= BOARD;

    always_ff @(posedge clk) begin
        t <= t + 1'b1;
        if (!(&to)) to <= to + 1'b1;
        if (!rst_n) begin
            // mux keeps its value: it changes only after the PLL's reset has been held.
            st <= S_OFF; sel <= '0; want <= '0; pll_rst <= 1'b1; use_pll <= 1'b0;
            lost <= 1'b0; good1 <= 1'b0; count <= '0; pin_res <= PIN_NONE;
        end else case (st)
            S_OFF:
                if (sel_write) begin
                    sel <= avs_writedata[2:0]; want <= avs_writedata[2:0];
                    gate <= '0; cnt <= '0; good1 <= 1'b0; t <= '0;
                    st <= (avs_writedata[2:0] == BOARD) ? S_HOLD : S_MEAS;
                end
            S_MEAS:
                if (32'(gate) == GATE - 1) begin
                    count <= cnt_now; gate <= '0; cnt <= '0;
                    if (!in_window(cnt_now)) begin       // the pin fails: the board's clock
                        pin_res <= PIN_NO_SIGNAL; want <= BOARD; t <= '0; st <= S_HOLD;
                    end else if (good1) begin
                        t <= '0; st <= S_HOLD;
                    end else good1 <= 1'b1;
                end else begin
                    gate <= gate + 1'b1; cnt <= cnt_now;
                end
            S_HOLD:                                      // the PLL's reset is held
                if (t[WAIT_LOG2]) begin mux <= want; t <= '0; st <= S_MUX; end
            S_MUX:
                if (t[WAIT_LOG2]) begin pll_rst <= 1'b0; t <= '0; to <= '0; st <= S_LOCK; end
            S_LOCK, S_SETTLE:
                if (to[TIMEOUT_LOG2]) begin              // no lasting lock in time
                    pll_rst <= 1'b1; t <= '0;
                    if (want != BOARD) begin             // the pin fails: the board's clock
                        pin_res <= PIN_NO_LOCK; want <= BOARD; st <= S_HOLD;
                    end else
                        st <= S_FAILED;
                end else if (st == S_LOCK) begin
                    if (32'(to) >= BLANK && lk[1]) begin t <= '0; st <= S_SETTLE; end
                end else if (!lk[1])
                    st <= S_LOCK;                        // dropped: wait again
                else if (t[SETTLE_LOG2]) begin
                    use_pll <= 1'b1; st <= S_USE;
                    if (want != BOARD) pin_res <= PIN_USED;
                end
            S_USE:
                if (!lk[1]) lost <= 1'b1;
            S_FAILED: ;
            default: begin                               // only after an upset
                pll_rst <= 1'b1; use_pll <= 1'b0; st <= S_FAILED;
            end
        endcase
    end

    // ------------------------------------------------ the clock muxes
    // Each one cell, kept, so that synthesis cannot merge or restructure them. The PLL's
    // changes only while the PLL is held in reset; the MAC's once, from clk to the PLL's
    // output while both run, before Linux has started the MAC.
    (* keep = 1 *) logic ref_mux;
    assign ref_mux = pick(mux, pin, board);
    assign pll_ref = ref_mux;
    (* keep = 1 *) logic emac_mux;
    assign emac_mux = use_pll ? pll_clk : clk;
    assign emac_clk = emac_mux;

    // ------------------------------------------------ registers
    logic [2:0] state_code;
    always_comb case (st)
        S_OFF:    state_code = ST_OFF;
        S_USE:    state_code = ST_IN_USE;
        S_FAILED: state_code = ST_FAILED;
        default:  state_code = ST_CHECKING;
    endcase
    wire [2:0] source = use_pll ? mux : 3'd0;
    logic [31:0] rdata;
    always_comb case (avs_address[4:2])
        3'd0:    rdata = ID_VALUE;
        3'd1:    rdata = 32'(sel);
        3'd2:    rdata = {13'd0, use_pll, lost, lk[1], 6'd0, pin_res, 1'b0, source, 1'b0, state_code};
        3'd3:    rdata = 32'(count);
        3'd4:    rdata = 32'(EXPECT);
        3'd5:    rdata = {d_fall, d_rise};
        3'd6:    rdata = 32'(d_best);
        3'd7:    rdata = 32'(d_first);
    endcase
    assign avs_waitrequest = 1'b0;
    initial begin avs_readdata = '0; avs_readdatavalid = 1'b0; end
    always_ff @(posedge clk) begin
        avs_readdatavalid <= avs_read;               // every read is answered, also in reset
        avs_readdata      <= rdata;
    end
endmodule
