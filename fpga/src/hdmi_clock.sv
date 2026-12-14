// DE25-Nano HDMI clock mux. Both PLL outputs run continuously. The PIO
// and this sequencer share the 100 MHz register clock. Never withdraw a
// request before its acknowledgement, even if software changes its mind.
module hdmi_clock (
    input  logic clk, slow, locked,
    input  logic fast_clk, slow_clk,
    output logic pix_clk, pix_ready
);
    wire [1:0] wanted = slow ? 2'b10 : 2'b01;
    logic [1:0] request = 0, ack_meta = 0, ack = 0;
    logic settled = 0;
    wire [1:0] gate;
    always_ff @(posedge clk) begin
        ack_meta <= gate;
        ack <= ack_meta;
        settled <= ack == request && request == wanted;
        if (ack == request && request != wanted)
            request <= request == 0 ? wanted : 2'b00;
    end

    // As in the Agilex 5 Clock Control IP, synchronise each enable twice
    // and gate on the falling edge. Keep the ANDs in separate LUTs so only
    // one input of the final OR ever changes at a time. The gates have no
    // asynchronous reset that could truncate a pulse. PIO reset selects fast.
    wire [1:0] sources = {slow_clk, fast_clk};
    (* keep = 1 *) wire [1:0] gated;
    for (genvar i = 0; i < 2; i++) begin : path
        logic req_meta = 0, req_sync = 0, active = 0;
        always_ff @(posedge sources[i]) begin
            req_meta <= request[i];
            req_sync <= req_meta;
        end
        always_ff @(negedge sources[i]) active <= req_sync;
        assign gate[i] = active;
        // Give the falling clock edge time to reach the AND before its
        // enable changes. Check the actual delay after routing in io.tcl.
        wire delayed;
`ifdef ALTERA_RESERVED_QIS
        wire first, second;
        lcell delay1 (.in(active), .out(first));
        lcell delay2 (.in(first), .out(second));
        lcell delay3 (.in(second), .out(delayed));
`else
        assign delayed = active;
`endif
        assign gated[i] = sources[i] & delayed;
    end
    assign pix_clk = |gated;

    // video_scanout asserts reset asynchronously, then waits five selected
    // edges before releasing it. Loss of lock must stop it even without clk.
    assign pix_ready = locked && settled;
endmodule
