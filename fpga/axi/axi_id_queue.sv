// One direction of an AXI4 ID serializer. The target sees a constant
// ID, so it returns bursts in issue order. Insert this on AR and AW,
// wire the payloads straight through, and drive RID and BID from the
// respective queue heads. RLAST ends a read, each B ends one write.
// Both sides must reset together. For ordinary memory, no exclusives.
module axi_id_queue #(
    parameter int ID_WIDTH = 9,
    parameter int LG_DEPTH = 4
) (
    input  logic clk, reset_n,
    input  logic [ID_WIDTH-1:0] s_id,
    input  logic s_valid,
    output logic s_ready,
    output logic m_valid,
    input  logic m_ready,
    output logic [ID_WIDTH-1:0] response_id,
    input  logic response_valid, response_ready, response_last
);
    localparam int DEPTH = 1 << LG_DEPTH;
    logic [ID_WIDTH-1:0] ids [DEPTH];
    logic [LG_DEPTH:0] head, tail;
    wire full = (head ^ tail) == (LG_DEPTH+1)'(DEPTH);
    wire pop = response_valid && response_ready && response_last;

    // No path from the response handshake back to address valid.
    assign s_ready = reset_n && !full && m_ready;
    assign m_valid = reset_n && !full && s_valid;
    assign response_id = ids[head[LG_DEPTH-1:0]];

    always_ff @(posedge clk) begin
        if (!reset_n) begin
            head <= 0;
            tail <= 0;
        end else begin
            if (s_valid && s_ready) begin
                ids[tail[LG_DEPTH-1:0]] <= s_id;
                tail <= tail + 1'b1;
            end
            if (pop) head <= head + 1'b1;
        end
    end
endmodule
