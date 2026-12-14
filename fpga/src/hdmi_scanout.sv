// DE25-Nano framebuffer pool, also read by overlay/build.sh.
// Linux maps LPDDR4B in the first GiB of the full HPS bridge. After
// the reader checks the entire frame, send the low 30 byte address
// bits to the chip. Keep the portable controller in CPU coordinates.
package hdmi_scanout;
    localparam logic [31:0] FB_BASE = 32'h4000_0000;
    localparam int          FB_SIZE = 67108864;     // bytes in the DMA pool

    /* verilator lint_off UNUSEDSIGNAL */  // Bits 31:30 select the HPS window.
    function automatic logic [29:0] offset(input logic [31:0] cpu_address);
        return cpu_address[29:0];
    endfunction
    /* verilator lint_on UNUSEDSIGNAL */
endpackage
