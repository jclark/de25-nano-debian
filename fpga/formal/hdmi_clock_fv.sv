// All three clocks, PIO writes and loss of lock are independent inputs.
// Sample every solver step, including while the selected clock is stopped.
module hdmi_clock_fv (
    input logic monitor, fast_clk, slow_clk, clk, slow, locked
);
    wire pix_clk, pix_ready;
    hdmi_clock dut (.*);

    logic past_valid = 0, fast_seen = 0, slow_seen = 0, lost = 0;
    always @(posedge monitor) begin
        past_valid <= 1;
        P_gates: assert (dut.gate != 2'b11);
        P_requests: assert (dut.request != 2'b11);
        if (pix_ready) begin
            P_ready: assert (locked && |dut.gate && dut.gate == dut.request);
            P_source: assert (pix_clk == (dut.gate[1] ? slow_clk : fast_clk));
        end
        if (past_valid && $rose(pix_clk))
            P_rise: assert ($rose(fast_clk) || $rose(slow_clk));
        if (past_valid && $fell(pix_clk))
            P_fall: assert ($fell(fast_clk) || $fell(slow_clk));
        if (pix_ready && dut.gate[0]) fast_seen <= 1;
        if (fast_seen && pix_ready && dut.gate[1]) slow_seen <= 1;
        if (slow_seen && !locked) lost <= 1;
        C_fast: cover (fast_seen);
        C_slow: cover (slow_seen);
        C_again: cover (lost && pix_ready && dut.gate[0]);
    end
endmodule
