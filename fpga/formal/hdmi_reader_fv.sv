// Production geometry and FIFO. Cut the pixel side at its two synchronisers
// so the reader sees arbitrary flushes and space. Even spurious responses
// must not make it address another part of the chip.
module hdmi_reader_fv (
    input logic clk, reset_n, waitrequest, valid, locked
);
    wire [26:0] address;
    wire [4:0] burst;
    wire read;
    /* verilator lint_off PINCONNECTEMPTY */
    hdmi_scanout dut (
        .mem_clk(clk), .mem_reset_n(reset_n), .mem_address(address),
        .mem_burstcount(burst), .mem_read(read), .mem_readdata('0),
        .mem_readdatavalid(valid), .mem_waitrequest(waitrequest),
        .pix_clk(clk), .pix_pll_locked(locked),
        .vid_d(), .vid_de(), .vid_hs(), .vid_vs(), .dbg_bad()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // Independently translate the CPU address by subtracting the window base.
    // Scanout.lean proves the translation and bounds for any valid frame.
    wire [31:0] BASE = (dut.FB_BASE - (1 << 30)) / 32;
    wire [31:0] WORDS = dut.H_ACTIVE * dut.V_ACTIVE / 8;
    wire [31:0] STEP = dut.BURST;
    wire [31:0] next_word = 32'(dut.next_addr);
    wire [31:0] left = 32'(dut.words_left);
    logic past = 0, interrupted = 0;

    always_ff @(posedge clk) begin
        past <= 1;
        if (!past) assume (!reset_n);
        if (past) begin
            if (!$past(reset_n)) begin
                P_reset: assert (!read && !dut.armed && !dut.flush_ack);
            end
            if (!reset_n && read) interrupted <= 1;
            if ($past(reset_n && read && waitrequest))
                P_hold: assert (read && address == $past(address));

            if (dut.flush_ack || dut.armed) begin
                A_count: assert (left <= WORDS && left % STEP == 0);
                A_end: assert (next_word + left == BASE + WORDS);
            end
            if (dut.flush_ack) A_first: assert (next_word == BASE && !read);
            if (read) begin
                P_burst: assert (32'(burst) == STEP && (32'(address) - BASE) % STEP == 0);
                P_frame: assert (32'(address) >= BASE && 32'(address) + STEP <= BASE + WORDS);
                P_chip: assert (32'(address) + STEP <= (1 << 25));
                P_next: assert (next_word == 32'(address) + STEP);
            end
            C_first: cover (reset_n && read && !waitrequest && 32'(address) == BASE);
            C_second: cover (reset_n && read && waitrequest && 32'(address) == BASE + STEP);
            C_again: cover (interrupted && reset_n && read && !waitrequest && 32'(address) == BASE);
        end
    end
endmodule
