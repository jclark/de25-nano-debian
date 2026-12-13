// HDLCD registers on the lightweight bridge, in the reader's 100 MHz domain.
// The first core uses fixed 1080p60 timing and packed 32-bit pixels. Keep the
// other mode settings for readback. FB_BASE takes effect at the next vblank.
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
    output logic [31:0] fb_base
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
    assign irq = |(raw & mask);

    always_ff @(posedge clk) begin
        if (!reset_n) begin
            mask <= '0;
            raw <= '0;
            enable <= 0;
            fb_base <= '0;
            for (int i = 0; i < N; i++) mode[i] <= '0;
        end else begin
            // New events win over acknowledgement. DRM masks vblank when
            // idle. On re-enabling it, discard any old masked frame edge.
            raw <= (raw & ~clear) | events;
            if (low && addr == MASK) begin
                mask <= writedata[3:0];
                if (writedata[2] && !mask[2]) raw[2] <= events[2];
            end
            if (low && addr == COMMAND) enable <= writedata[0];
            if (write && addr == BASE)
                fb_base <= (fb_base & ~lanes) | (writedata & lanes);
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
