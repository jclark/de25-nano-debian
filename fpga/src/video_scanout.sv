// Progressive XRGB8888 framebuffer reader and parallel RGB output.
// Each row starts at fb_base + y * line_pitch. Addresses use the full
// 32-bit DMA address space. DMA_BASE and DMA_BYTES bound all transfers.
// Hold timing and polarity stable while enabled. A plane update takes
// effect at events[2]. line_count is height minus one.
//
// Each req_valid && req_ready commits a burst of req_beats 32-byte
// words at byte address {req_word,5'b0}. Multiple bursts may be in
// flight. Return one rsp_valid per beat, in order, no earlier than the
// next clock. Space is reserved on issue. Failed beats still consume a
// slot and return zero bytes. BURST is a power of two up to 16.
//
// Two clock domains: mem_clk (the memory port) and pix_clk (pixels). The reader fills a FIFO
// one frame at a time; the pixel side empties it. In every vertical blanking interval the two
// sides restart by a handshake: the pixel side raises "flush"; the reader stops asking, lets
// outstanding reads finish, resets its write pointer and answers "ack"; the pixel side then
// resets its read pointer and drops "flush"; the reader starts the next frame at the latched address.
// So a frame that ran short of data cannot disturb the next one. If the answer comes too late
// in the blanking for the FIFO to fill, the next frame is black and the restart happens in the
// blanking after it. Disabling stops the raster.
//
// Running short of data: a word (8 pixels) that is not in the FIFO when its first pixel is due
// is shown black, all 8 pixels, and counted as late. Late words are thrown away as they arrive,
// one a clock, so the pixel side catches up as soon as the memory delivers faster than the
// display takes, and the picture goes on at the right place in the same frame. (Until
// December 2026 the rest of the frame was black.) A pixel shown is always the right one.
//
// The FIFO holds 2**AW words of 8 pixels: by default 4096 words, about 17 lines or 220
// microseconds at 148.5 MHz, to absorb delays on the memory port.
// The reader asks for a burst only when the words in the FIFO, those on their way and the
// burst leave two words free, so at most 2**AW - 2 words are ever held or on their way.
//
// Resets: a reset of the memory side drops the count of reads on their way, so the
// interconnect to memory must be reset with it (use the same synchronised reset), and words asked
// for before the reset must never arrive. If they did, the count would stay wrong, the
// end-of-frame handshake would wait for ever, and the output would stay black until the FPGA
// was loaded again. A reset of either side in mid-frame (the memory reset, or the pixel PLL
// losing lock) never shows wrong pixels: at worst the rest of that frame is black, and the next
// frame's handshake starts afresh.
//
// The memory and HDLCD registers use the same clock. Latch the programmed address and
// signal vblank together, after draining the previous frame, before fetching the next.
// Disable resets only the raster. Even on disable, finish any pending transfer.

module video_scanout #(
    parameter logic [31:0] DMA_BASE = 0,
    parameter logic [32:0] DMA_BYTES = 33'h1_0000_0000,
    parameter int          AW      = 12,           // FIFO of 2**AW words
    parameter int          BURST   = 16                    // words a read burst: 16 at most
) (
    // memory side
    input  logic         mem_clk,
    input  logic         mem_reset_n,
    input  logic         enable,
    input  logic [31:0]  fb_base, line_length, line_count, line_pitch,
    input  logic [63:0]  horizontal, vertical, // {total, sync end, sync start, active}
    input  logic [1:0]   polarity,             // {positive HS, positive VS}
    output logic [3:0]   events,
    output logic [26:0]  req_word,      // in 32-byte words
    output logic [4:0]   req_beats,
    output logic         req_valid,
    input  logic [255:0] rsp_data,
    input  logic         rsp_valid,
    input  logic         rsp_error,
    input  logic         req_ready,
    // pixel side
    input  logic         pix_clk,
    input  logic         pix_ready,
    output logic [23:0]  vid_d,            // {red, green, blue}
    output logic         vid_de,
    output logic         vid_hs,
    output logic         vid_vs,
    output logic         dbg_bad           // this frame ran out of data (pix_clk domain)
);
    localparam int DEPTH = 1 << AW;
    localparam logic [33:0] DMA_END = 34'(DMA_BASE) + 34'(DMA_BYTES);
    // A partial edge beat must never read outside the permitted range.
    initial begin
        if (DMA_BASE[4:0] != 0 || DMA_BYTES[4:0] != 0 || DMA_BYTES == 0 ||
            DMA_END > 34'h1_0000_0000) $fatal(1, "invalid DMA window");
        if (BURST < 1 || BURST > 16 || (BURST & (BURST-1)) != 0 ||
            DEPTH < BURST + 2) $fatal(1, "invalid burst or FIFO depth");
    end

    function automatic logic [AW:0] gray2bin(input logic [AW:0] g);
        logic [AW:0] b;
        b[AW] = g[AW];
        for (int i = AW - 1; i >= 0; i--) b[i] = b[i+1] ^ g[i];
        return b;
    endfunction

    // ---------------------------------------------------------------- FIFO storage and pointers
    logic [255:0] fifo_mem [0:DEPTH-1];   // block RAM: written on mem_clk, read on pix_clk
    logic [AW:0]  wbin, wgray;          // mem_clk
    logic [AW:0]  rbin, rgray;          // pix_clk
    logic [AW:0]  rgray_m1, rgray_m2;   // read pointer seen from mem_clk
    logic [AW:0]  wgray_p1, wgray_p2;   // write pointer seen from pix_clk
    logic         flush_pix;            // pix_clk
    logic         flush_m1, flush_m2;   // seen from mem_clk
    logic         flush_ack;            // mem_clk: write side stopped and reset, read side may restart
    logic         ack_p1, ack_p2;       // seen from pix_clk

    // ---------------------------------------------------------------- memory side (mem_clk)
    logic flush_m3, flush_m4, armed, pending;
    logic [AW:0] outstanding;
    wire [AW:0] wused = wbin - gray2bin(rgray_m2);
    wire burst_accepted = req_valid && req_ready;
    wire running = enable && armed && !flush_m2;

    always_ff @(posedge mem_clk) begin
        rgray_m1 <= rgray;       rgray_m2 <= rgray_m1;
        flush_m1 <= flush_pix;   flush_m2 <= flush_m1;
    end

    // Snapshot the plane at vblank. Check the exclusive end of the last
    // visible row before allowing ANY read. Keep the full product, even
    // for a bogus pitch. Linux writes pitch to LINE_LENGTH too, including
    // padding, so use the raster width for the actual transfer.
    wire [15:0] width_px = horizontal[15:0], height = vertical[15:0];
    wire [14:0] width_bytes = {width_px[12:0], 2'b0};
    logic [31:0] pitch, row_addr;
    logic [43:0] displacement;
    logic [44:0] end_addr;
    logic [1:0] checking;
    logic geometry_ok;
    wire above_base;
    if (DMA_BASE == 0) begin : from_zero
        assign above_base = 1'b1;
    end else begin : from_offset
        assign above_base = fb_base >= DMA_BASE;
    end
    wire valid_frame = geometry_ok && end_addr <= 45'(DMA_END);
    wire latch_frame = enable && flush_m2 && flush_m3 && !flush_ack && !armed &&
                       checking == 0 && !req_valid && outstanding == 0 && !rsp_valid;
    wire bus_error = (checking[1] && !valid_frame) || (running && rsp_valid && rsp_error);

    function automatic logic [9:0] row_words(input logic [14:0] bytes, input logic [4:0] skip);
        return 10'((bytes + 15'(skip) + 15'd31) >> 5);
    endfunction

    // Issue just the intersecting 32-byte beats. Split at aligned BURST
    // boundaries so a short first burst can never cross an AXI 4 KiB page.
    logic [12:0] rows_left;
    logic [9:0] words_left;
    logic [26:0] next_addr;
    wire [31:0] next_row = row_addr + pitch;
    wire [4:0] room = 5'(BURST) - (next_addr[4:0] & 5'(BURST-1));
    wire [4:0] count = words_left < 10'(room) ? words_left[4:0] : room;
    wire dma_end = running && rsp_valid && outstanding == 1 && !req_valid && rows_left == 0;

    // The pixel side holds ran_out until restart. Report the first miss once.
    logic ran_out, miss_m1, miss_m2, miss_m3;
    always_ff @(posedge mem_clk) begin
        miss_m1 <= ran_out;
        miss_m2 <= miss_m1;
        miss_m3 <= miss_m2;
    end
    assign events = mem_reset_n && enable ?
        {miss_m2 && !miss_m3, latch_frame, bus_error, dma_end} : '0;

    always_ff @(posedge mem_clk) begin
        flush_m3 <= flush_m2; flush_m4 <= flush_m3;
        if (!mem_reset_n) begin
            req_valid <= 1'b0; req_word <= '0; req_beats <= '0;
            armed <= 1'b0; flush_ack <= 1'b0; checking <= '0; outstanding <= '0;
            words_left <= '0; rows_left <= '0; next_addr <= '0;
        end else begin
            outstanding <= outstanding + (burst_accepted ? (AW+1)'(req_beats) : '0)
                                       - (AW+1)'(rsp_valid);
            if (burst_accepted) req_valid <= 1'b0;
            if (!enable || (flush_m2 && !flush_m3)) begin
                // Even a stopped reader must hold stalled requests and drain replies.
                armed <= 1'b0; flush_ack <= 1'b0; checking <= '0;
            end else if (latch_frame) begin
                pitch <= line_pitch;
                row_addr <= fb_base;
                displacement <= line_pitch * line_count[11:0];
                geometry_ok <= width_px >= 1 && width_px <= 4096 && height >= 1 && height <= 4096 &&
                               line_count == 32'(height) - 1 && above_base &&
                               line_length >= 32'(width_bytes) && line_pitch >= line_length;
                checking <= 2'b01;
            end else if (checking[0]) begin
                end_addr <= 45'(row_addr) + displacement + 45'(width_bytes);
                checking <= 2'b10;
            end else if (checking[1]) begin
                checking <= '0;
                next_addr <= row_addr[31:5];
                rows_left <= valid_frame ? height[12:0] : '0;
                words_left <= valid_frame ? row_words(width_bytes, row_addr[4:0]) : '0;
                flush_ack <= 1'b1;
            end else if (flush_ack) begin
                // Wait for the reset read pointer to settle before using wused.
                if (!flush_m2 && !flush_m3 && !flush_m4) begin
                    armed <= 1'b1; flush_ack <= 1'b0;
                end
            end else if (running && !req_valid && rows_left != 0 &&
                         32'(wused) + 32'(outstanding) + 32'(pending) + 32'(count) <= DEPTH - 2) begin
                req_valid <= 1'b1;
                req_word <= next_addr;
                req_beats <= count;
                if (words_left == 10'(count)) begin
                    rows_left <= rows_left - 1'b1;
                    row_addr <= next_row;
                    next_addr <= next_row[31:5];
                    words_left <= row_words(width_bytes, next_row[4:0]);
                end else begin
                    next_addr <= next_addr + 27'(count);
                    words_left <= words_left - 10'(count);
                end
            end
        end
    end

    // Responses arrive in order. An output word starts in the previous
    // beat and may end in this one. The final beat can either finish a
    // split word or start a partial word of its own. In the latter case
    // write it even if the next row never arrives. Extra lanes are ignored.
    logic [255:0] previous;
    logic [4:0] shift_bytes, offset;
    logic [9:0] rx_words, groups;
    logic tail;
    wire [4:0] next_offset = offset + pitch[4:0];
    wire [9:0] line_groups = row_words(width_bytes, 0);
    wire fifo_wr = running && pending && (tail || rsp_valid);
    wire [255:0] beat = rsp_error ? '0 : rsp_data;
    wire [511:0] pair = {beat, previous};
    always_ff @(posedge mem_clk) begin
        if (fifo_wr) fifo_mem[wbin[AW-1:0]] <= pair[8*shift_bytes +: 256];
        if (!mem_reset_n || latch_frame) begin
            wbin <= '0; wgray <= '0;
            offset <= fb_base[4:0];
            rx_words <= row_words(width_bytes, fb_base[4:0]);
            groups <= line_groups;
        end else if (fifo_wr) begin
            wbin  <= wbin + 1'b1;
            wgray <= (wbin + 1'b1) ^ ((wbin + 1'b1) >> 1);
        end
        if (!mem_reset_n || !running) pending <= 1'b0;
        else if (rsp_valid) begin
            previous <= beat;
            shift_bytes <= offset;
            pending <= groups != 0;
            tail <= rx_words == 1;
            if (rx_words == 1) begin
                rx_words <= row_words(width_bytes, next_offset);
                groups <= line_groups;
                offset <= next_offset;
            end else begin
                rx_words <= rx_words - 1'b1;
                groups <= groups - 1'b1;
            end
        end else if (tail) pending <= 1'b0;
    end

    // ---------------------------------------------------------------- pixel side (pix_clk)
    logic        pix_rst;
    logic [4:0]  pix_rst_sr;
    wire pix_run = pix_ready && enable && mem_reset_n;
    always_ff @(posedge pix_clk or negedge pix_run) begin
        if (!pix_run) pix_rst_sr <= '1;
        else                 pix_rst_sr <= {pix_rst_sr[3:0], 1'b0};
    end
    assign pix_rst = pix_rst_sr[4];

    // The bus is frozen while enabled. Allow two
    // sampling stages and a further clock to initialise the counters
    // before releasing pixel reset, including after a short stop.
    logic [129:0] timing_p1, timing_p2;
    always_ff @(posedge pix_clk) begin
        timing_p1 <= {polarity, horizontal, vertical};
        timing_p2 <= timing_p1;
    end
    wire [15:0] ht, he, hs, ha, vt, ve, vs, va;
    wire pos_h, pos_v;
    assign {pos_h, pos_v, ht, he, hs, ha, vt, ve, vs, va} = timing_p2;
    logic [15:0] hcnt, vcnt;
    wire last_pixel = hcnt == ha - 1'b1;
    logic [2:0]  px;                    // pixel within the 256-bit word
    logic        bad;                   // no frame is being shown: from the flush to the restart
    logic        word_ok;               // the word of the current 8 pixels is being shown
    logic [21:0] late;                  // words of this frame still to be thrown away: they were
                                        // not there when they were due
    logic        none_late;             // late == 0
    logic        fifo_rd;

    always_ff @(posedge pix_clk) begin
        wgray_p1 <= wgray;  wgray_p2 <= wgray_p1;
        ack_p1 <= flush_ack; ack_p2 <= ack_p1;
    end
    wire         rempty  = (rgray == wgray_p2);
    wire         active  = (hcnt < ha) && (vcnt < va);
    wire         first   = active && (px == 3'd0);          // the first pixel of a word
    wire         avail   = !bad && !rempty && none_late;    // the FIFO's head is the word due now
    wire         show    = active && (first ? avail : word_ok);
    wire         missed  = first && !avail && !bad;         // a word is due and is not there
    wire         drop    = !bad && !show && !rempty && !none_late;   // the head is a late word
    wire [21:0]  late_n  = (missed && !drop) ? late + 1'b1 : (drop && !missed) ? late - 1'b1 : late;
    assign fifo_rd = (show && (px == 3'd7 || last_pixel)) || drop;
    assign dbg_bad = bad || ran_out;
    // Restart only in blanking. A late answer during active video
    // waits for the next blank. Short porches need no fixed line guard.
    wire restart = flush_pix && ack_p2 && vcnt >= va;
    // Read the next head synchronously. Registering the data infers
    // dual-clock block RAM in Quartus and Yosys with no extra pixel delay.
    wire [AW:0]  rbin_n  = (pix_rst || restart) ? '0 : fifo_rd ? rbin + 1'b1 : rbin;
    logic [255:0] rword;
    always_ff @(posedge pix_clk) begin
        rbin    <= rbin_n;
        rgray   <= rbin_n ^ (rbin_n >> 1);
        rword <= fifo_mem[rbin_n[AW-1:0]];
    end

    always_ff @(posedge pix_clk) begin
        if (pix_rst) begin
            hcnt <= '0; vcnt <= va;   // start in the blanking, so a flush comes first
            px <= '0; bad <= 1'b1; flush_pix <= 1'b1;
            word_ok <= 1'b0; ran_out <= 1'b0; late <= '0; none_late <= 1'b1;
            vid_d <= '0; vid_de <= 1'b0; vid_hs <= !pos_h; vid_vs <= !pos_v;
        end else begin
            // raster counters
            if (hcnt == ht - 1'b1) begin
                hcnt <= '0;
                vcnt <= (vcnt == vt - 1'b1) ? '0 : vcnt + 1'b1;
            end else begin
                hcnt <= hcnt + 1'b1;
            end

            // pixel within the word (discard unused lanes at line end), and running out of data
            if (active) px <= last_pixel ? '0 : px + 1'b1;
            if (first)  word_ok <= avail;
            if (missed) ran_out <= 1'b1;
            late <= late_n; none_late <= (late_n == '0);

            // end of frame (in the vertical blanking, so nothing above touches these): ask the
            // memory side to stop and reset; the frame after this one is black unless it answers
            if (hcnt == 0 && vcnt == va && !flush_pix) begin
                flush_pix <= 1'b1; bad <= 1'b1;
            end
            if (restart) begin
                px <= '0; bad <= 1'b0; flush_pix <= 1'b0;
                word_ok <= 1'b0; ran_out <= 1'b0; late <= '0; none_late <= 1'b1;
            end

            // outputs, one clock after the counters
            vid_de <= active;
            vid_d  <= show ? rword[32*px +: 24] : 24'h0;
            vid_hs <= ((hcnt >= hs) && (hcnt < he)) == pos_h;
            // VS changes on the leading HS edge at the end of each
            // specified line, including when the front porch is one line.
            if (hcnt == hs)
                vid_vs <= ((vcnt >= vs - 1'b1) && (vcnt < ve - 1'b1)) == pos_v;
        end
    end
endmodule
