// Independent shift-register model. The target may stall any beat,
// but only returns data for commands it has accepted since reset.
module axi_id_queue_fv (
    input logic clk, reset_n,
    input logic [8:0] s_id,
    input logic s_valid, m_ready, response_valid, response_ready, response_last
);
    localparam int LG = 4;
    localparam int N = 1 << LG;
    wire s_ready, m_valid;
    wire [8:0] response_id;
    axi_id_queue #(.LG_DEPTH(LG)) dut (.*);

    logic started = 0;
    logic [LG:0] count;
    logic [8:0] expected [N];
    wire push = s_valid && s_ready;
    wire pop = response_valid && response_ready && response_last;
    always @(posedge clk) begin
        started <= 1;
        if (!started) assume (!reset_n);
        if (!reset_n) begin
            count <= 0;
            P_reset: assert (!m_valid && !s_ready);
            C_reset_busy: cover (started && count > 0);
        end else begin
            if (response_valid) assume (count != 0);
            P_count: assert (count == dut.tail - dut.head && count <= N);
            P_accept: assert (s_ready == (m_ready && count < N));
            P_forward: assert (m_valid == (s_valid && count < N));
            P_handshake: assert (push == (m_valid && m_ready));
            if (count != 0) P_id: assert (response_id == expected[0]);
            for (int i = 0; i < N; i++) begin
                if (i < count)
                    assert (expected[i] == dut.ids[LG'(dut.head + i)]);
                if (pop && i < N-1) expected[i] <= expected[i+1];
            end
            if (push) expected[count-pop] <= s_id;
            count <= count + push - pop;

            C_full: cover (count == N && s_valid && m_ready);
            C_both: cover (push && pop && count > 1 && s_id != response_id);
            C_stall: cover (response_valid && !response_ready && response_last);
            C_middle: cover (response_valid && response_ready && !response_last);
            C_wrap: cover (dut.head[LG] && count == 1 && pop);
        end
    end
endmodule
