// HDLCD register port in the reader's clock domain. Each read or write
// strobe lasts one cycle. Provide one byte address per transfer.
// The driver writes timing while stopped and writes FB_BASE last on each
// plane update. Publish complete sets, even when a flip straddles vblank.
module hdlcd_regs (
    input  logic clk, reset_n,
    input  logic [9:0] address,           // byte address
    input  logic read, write,
    input  logic [3:0] byteenable,
    input  logic [31:0] writedata,
    output logic [31:0] readdata,
    output logic readdatavalid,
    input  logic [3:0] events,            // underrun, vblank, bus error, DMA end
    output logic irq,
    output logic enable,
    output logic [31:0] fb_base, line_length, line_count, line_pitch,
    output logic [63:0] horizontal, vertical,
    output logic [1:0] polarity
);
    localparam logic [9:0] VERSION = 'h000, RAW = 'h010, CLEAR = 'h014,
        MASK = 'h018, STATUS = 'h01c, BASE = 'h100, COMMAND = 'h230;
    localparam int N = 17;
    // Line length/count/pitch, bus options, V and H timing, polarities, format and RGB.
    function automatic logic [9:0] offset(input int i);
        if (i < 4)       offset = 10'('h104 + 4*i);
        else if (i < 13) offset = 10'('h200 + 4*(i-4));
        else             offset = 10'('h240 + 4*(i-13));
    endfunction

    logic [31:0] mode [0:N-1];
    logic [3:0] raw, mask;
    wire [9:0] addr = address & 10'h3fc;
    wire low = write && byteenable[0];
    wire [3:0] clear = low && addr == CLEAR ? writedata[3:0] : '0;
    wire [31:0] lanes = {{8{byteenable[3]}}, {8{byteenable[2]}},
                         {8{byteenable[1]}}, {8{byteenable[0]}}};
    // Each field is programmed as length minus one. A zero porch is
    // written as -1. DRM's mode coordinates are 16-bit exclusive ends.
    function automatic logic [63:0] timing(input logic [15:0] sync, back, data_len, front);
        logic [15:0] active, first, last;
        active = data_len + 1'b1;
        first = active + front + 1'b1;
        last = first + sync + 1'b1;
        return {last + back + 16'd1, last, first, active};
    endfunction

    assign irq = |(raw & mask);

    always_ff @(posedge clk) begin
        if (!reset_n) begin
            mask <= '0;
            raw <= '0;
            enable <= 0;
            fb_base <= '0;
            line_length <= '0;
            line_pitch <= '0;
            line_count <= '0;
            horizontal <= '0;
            vertical <= '0;
            polarity <= '0;
            for (int i = 0; i < N; i++) mode[i] <= '0;
        end else begin
            // New events win over acknowledgement. DRM masks vblank when
            // idle. On re-enabling it, discard any old masked frame edge.
            raw <= (raw & ~clear) | events;
            if (low && addr == MASK) begin
                mask <= writedata[3:0];
                if (writedata[2] && !mask[2]) raw[2] <= events[2];
            end
            if (low && addr == COMMAND) begin
                enable <= writedata[0];
                if (!enable && writedata[0]) begin
                    vertical <= timing(mode[4][15:0], mode[5][15:0], mode[6][15:0], mode[7][15:0]);
                    horizontal <= timing(mode[8][15:0], mode[9][15:0], mode[10][15:0], mode[11][15:0]);
                    polarity <= mode[12][1:0];
                end
            end
            if (write && addr == BASE && |byteenable) begin
                fb_base <= (fb_base & ~lanes) | (writedata & lanes);
                line_length <= mode[0];
                line_count <= mode[1];
                line_pitch <= mode[2];
            end
            for (int i = 0; i < N; i++)
                if (write && addr == offset(i))
                    mode[i] <= (mode[i] & ~lanes) | (writedata & lanes);
        end
    end

    // Always ready. One registered response per read.
    always_ff @(posedge clk) begin
        readdatavalid <= read && reset_n;
        case (addr)
            VERSION: readdata <= 32'h1cdc_0100;
            RAW:     readdata <= 32'(raw);
            MASK:    readdata <= 32'(mask);
            STATUS:  readdata <= 32'(raw & mask);
            BASE:    readdata <= fb_base;
            COMMAND: readdata <= 32'(enable);
            default: begin
                readdata <= '0;
                for (int i = 0; i < N; i++)
                    if (addr == offset(i)) readdata <= mode[i];
            end
        endcase
    end
endmodule
