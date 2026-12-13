// Production geometry and FIFO. Cut the pixel side at its two synchronisers
// so the reader sees arbitrary flushes and space. Even spurious responses
// must not make it address another part of the chip.
module hdmi_reader_fv (
    input logic clk, reset_n, waitrequest, valid, locked, enable,
    input logic [31:0] fb_base
);
    wire [26:0] address;
    wire [4:0] burst;
    wire read;
    /* verilator lint_off PINCONNECTEMPTY */
    wire [3:0] events;
    hdmi_scanout dut (
        .enable(enable), .fb_base(fb_base), .events(events),
        .mem_clk(clk), .mem_reset_n(reset_n), .mem_address(address),
        .mem_burstcount(burst), .mem_read(read), .mem_readdata('0),
        .mem_readdatavalid(valid), .mem_waitrequest(waitrequest),
        .pix_clk(clk), .pix_pll_locked(locked),
        .vid_d(), .vid_de(), .vid_hs(), .vid_vs(), .dbg_bad()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // Independently translate the CPU address by subtracting the window base.
    // Scanout.lean proves the translation and bounds for any valid frame.
    wire [31:0] START = (dut.FB_BASE - (1 << 30)) / 32;
    wire [31:0] LIMIT = START + dut.FB_SIZE / 32;
    logic [31:0] base;
    logic allowed;
    wire [31:0] WORDS = dut.H_ACTIVE * dut.V_ACTIVE / 8;
    wire [31:0] STEP = dut.BURST;
    wire [31:0] next_word = 32'(dut.next_addr);
    wire [31:0] left = 32'(dut.words_left);
    logic past = 0, interrupted = 0;

    always_ff @(posedge clk) begin
        if (events[2]) begin
            base <= (fb_base - (1 << 30)) / 32;
            allowed <= fb_base % 32 == 0 && fb_base >= dut.FB_BASE &&
                       fb_base <= dut.FB_BASE + dut.FB_SIZE - WORDS * 32;
        end
        past <= 1;
        if (!past) assume (!reset_n);
        if (past) begin
            if (!$past(reset_n)) begin
                P_reset: assert (!read && !dut.armed && !dut.flush_ack);
            end
            if (!reset_n && read) interrupted <= 1;
            if ($past(reset_n && read && waitrequest))
                P_hold: assert (read && address == $past(address));

            if (events[2]) begin
                P_drain: assert (!read && dut.outstanding == 0 && enable && reset_n);
                C_invalid: cover (events[1]);
                C_flip: cover (!events[1] && fb_base > dut.FB_BASE);
            end
            if ((dut.flush_ack || dut.armed) && !allowed)
                A_invalid: assert (left == 0 && !read);
            if ((dut.flush_ack || dut.armed || read) && allowed) begin
                A_pool: assert (base >= START && base <= LIMIT - WORDS);
                A_count: assert (left <= WORDS && left % STEP == 0);
                A_end: assert (next_word + left == base + WORDS);
            end
            if (dut.flush_ack && allowed) A_first: assert (next_word == base && !read);
            if (read) begin
                A_allowed: assert (allowed);
                P_burst: assert (32'(burst) == STEP && (32'(address) - base) % STEP == 0);
                P_frame: assert (32'(address) >= base && 32'(address) + STEP <= base + WORDS);
                P_chip: assert (32'(address) + STEP <= (1 << 25));
                P_next: assert (next_word == 32'(address) + STEP);
            end
            C_first: cover (reset_n && read && !waitrequest && 32'(address) == base);
            C_second: cover (reset_n && read && waitrequest && 32'(address) == base + STEP);
            C_again: cover (interrupted && reset_n && read && !waitrequest && 32'(address) == base);
        end
    end
endmodule
