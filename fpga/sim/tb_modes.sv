// A single run changes modes through HDLCD and flips between two different
// layouts in each. Compare with addresses in bytes, independent of packing.
`timescale 1ps/1ps
module tb_modes;
    logic clk = 0, reset_n = 0, fast_clk = 0, slow_clk = 0;
    logic locked = 0, slow = 0;
    wire pix_clk, pix_ready;
    hdmi_clock mux (.*);
    always #5000 clk = !clk;
    always #3367 fast_clk = !fast_clk;
    initial begin
        #3367;
        forever #6734 slow_clk = !slow_clk;
    end

    // Allow a longer low pulse during the handover. Neither gate can
    // shorten a high pulse, and ready must imply the selected source.
    time rise_time, fall_time;
    always @(posedge pix_clk) begin
        if ($time - fall_time < 3367) $fatal(1, "short low pulse");
        rise_time = $time;
    end
    always @(negedge pix_clk) begin
        if ($time - rise_time != 3367 && $time - rise_time != 6734)
            $fatal(1, "bad high pulse");
        if (enable && pix_ready && $time - rise_time != (slow ? 6734 : 3367))
            $fatal(1, "wrong clock");
        fall_time = $time;
    end
    logic [9:0] address;
    logic read = 0, write = 0;
    logic [31:0] writedata;
    logic [3:0] byteenable = 15;
    wire [31:0] readdata, fb_base, line_length, line_count, line_pitch;
    wire [63:0] horizontal, vertical;
    wire [1:0] polarity;
    wire [3:0] events;
    wire readdatavalid, irq, enable;
    wire [26:0] mem_address;
    wire [4:0] mem_burstcount;
    wire mem_read, vid_de, vid_hs, vid_vs, dbg_bad;
    wire [23:0] vid_d;
    logic [255:0] mem_readdata;
    logic mem_waitrequest = 0, mem_readdatavalid = 0;

    hdlcd_regs regs (.*);
    scanout_fixture dut (.mem_clk(clk), .mem_reset_n(reset_n), .pix_pll_locked(pix_ready), .*);

    task automatic store(input logic [9:0] a, input int value);
        @(negedge clk);
        write = 1;
        address = a;
        writedata = value;
        @(negedge clk);
        write = 0;
    endtask

    function automatic logic [7:0] sample_byte(input int a);
        return 8'(a * 73 ^ (a >> 8) ^ (a >> 17) ^ 'h5a);
    endfunction
    function automatic logic [23:0] rgb(input int a);
        return {sample_byte(a+2), sample_byte(a+1), sample_byte(a)};
    endfunction

    // A queue of byte addresses. A stalled burst must stay unchanged.
    int queue [8192];
    int head, tail, row, next_word, start_byte, stride;
    int w, h, blanks, completions, errors, underruns;
    bit stalled, freeze, invalid;
    logic [31:0] held;
    always @(posedge clk) if (reset_n) begin
        if (events[2]) begin
            if (vid_de || head != tail || mem_read) $fatal(1, "vblank before drain");
            blanks++;
            row = 0;
            start_byte = fb_base - dut.FB_BASE;
            next_word = start_byte / 32;
            stride = line_pitch;
        end
        if (events[3]) underruns++;
        if (events[1]) errors++;
        if (events[0]) begin
            if (row != h || head != tail) $fatal(1, "early DMA end");
            completions++;
        end
        if (stalled && (!mem_read || held != {mem_address,mem_burstcount}))
            $fatal(1, "changed during stall");
        stalled = mem_read && mem_waitrequest;
        held = {mem_address,mem_burstcount};
        if (invalid && mem_read) $fatal(1, "invalid plane fetched");
        if (mem_read && !mem_waitrequest) begin
            int n, limit;
            n = int'(mem_burstcount);
            limit = (start_byte + 4*w + 31) / 32;
            if (row >= h || int'(mem_address) != next_word || n < 1 || n > 16 ||
                next_word + n > limit || next_word % 128 + n > 128)
                $fatal(1, "row %d burst %h+%d expected %h..%h", row,mem_address,n,next_word,limit);
            repeat (n) begin
                queue[tail % 8192] = next_word * 32;
                next_word++;
                tail++;
            end
            if (tail - head > 4096) $fatal(1, "queue overflow");
            if (next_word == limit) begin
                row++;
                start_byte += stride;
                next_word = start_byte / 32;
            end
        end
        mem_waitrequest <= freeze || $urandom_range(3) == 0;
        mem_readdatavalid <= 0;
        if (!freeze && head != tail && $urandom_range(4) != 0) begin
            for (int i = 0; i < 32; i++)
                mem_readdata[8*i +: 8] <= sample_byte(queue[head % 8192]+i);
            mem_readdatavalid <= 1;
            head++;
        end
    end

    task automatic plane(input int base, pitch, length, lines);
        store('h104, length);
        store('h10c, pitch);
        store('h108, lines-1);
        store('h100, dut.FB_BASE + base);
    endtask

    bit target_slow;
    task automatic start_display;
        // PIO write immediately followed by COMMAND on the next bus cycle.
        slow = target_slow;
        store('h230, 1);
        while (!pix_ready) begin
            if (vid_de || !dut.u_video_scanout.pix_rst) $fatal(1, "early restart");
            @(negedge clk);
        end
    endtask

    task automatic timing(input int hs, he, ht, vs, ve, vt, input logic [1:0] pol);
        store('h208, h-1); store('h204, vt-ve-1);
        store('h20c, vs-h-1); store('h200, ve-vs-1);
        store('h218, w-1); store('h214, ht-he-1);
        store('h21c, hs-w-1); store('h210, he-hs-1);
        store('h220, 12 + int'(pol));
        store('h240, 24);
        start_display();
    endtask

    task automatic stop_display;
        store('h230, 0);
        repeat (8) @(negedge clk);
        if (vid_de || vid_d != 0 || events != 0) $fatal(1, "stop");
        wait (!mem_read && head == tail && !mem_readdatavalid);
    endtask

    event flip;
    int new_base, new_pitch;
    always @(flip) begin
        store('h014, 4);
        // Change pitch and address while the first row is visible.
        plane(new_base, new_pitch, new_pitch, h);
        // Leave an unfinished plane update across vblank. Without a new
        // FB_BASE the pending pitch and count must not affect this flip.
        store('h104, 0);
        store('h10c, 1);
        store('h108, h);
        // Timing writes must wait for the next COMMAND start.
        store('h218, 0);
        store('h220, 0);
    end

    int frames = 2;
    task automatic mode(input int width, hs, he, ht, height, vs, ve, vt,
                        input logic [1:0] pol, input int skew);
        int base, pitch, b, c, u, e;
        w = width;
        h = height;
        base = skew;
        pitch = 4*w;
        b = blanks;
        c = completions;
        u = underruns;
        e = errors;
        plane(base, pitch, pitch, h);
        timing(hs,he,ht,vs,ve,vt,pol);
        do @(negedge pix_clk); while (!vid_de);
        for (int frame = 0; frame < frames; frame++) begin
            new_pitch = 4*w + (frame[0] ? 0 : 37);
            new_base = frame[0] ? skew : dut.FB_SIZE - (h-1)*new_pitch - 4*w;
            if (blanks != b+frame+1 || !irq) $fatal(1, "vblank count");
            -> flip;
            for (int y = 0; y < vt; y++)
                for (int x = 0; x < ht; x++) begin
                    bit de, hp, vp;
                    int line;
                    logic [23:0] want;
                    de = x < w && y < h;
                    hp = x >= hs && x < he;
                    line = y + int'(x >= hs);
                    vp = line >= vs && line < ve;
                    want = de ? rgb(base+y*pitch+4*x) : 0;
                    if (vid_de != de || vid_hs != (hp == pol[1]) ||
                        vid_vs != (vp == pol[0]) || vid_d != want)
                        $fatal(1, "%dx%d frame %d (%d,%d) DE HS VS %b got %h want %h",
                               w,h,frame,x,y,{vid_de,vid_hs,vid_vs},vid_d,want);
                    @(negedge pix_clk);
                end
            base = new_base;
            pitch = new_pitch;
        end
        if (blanks != b+frames+1 || completions < c+frames || completions > c+frames+1 ||
            errors != e || underruns != u) $fatal(1, "frame events");
        stop_display();
        $display("PASS %0dx%0d in %0dx%0d at %0d kHz polarity %b, %0d frames",
                 w,h,ht,vt,slow ? 74250 : 148500,pol,frames);
    endtask

    task automatic reject(input int base, pitch, length, lines);
        int e;
        e = errors;
        invalid = 1;
        plane(base,pitch,length,lines);
        timing(72,76,96,5,6,9,3);
        wait (vid_de);
        if (errors != e+1) $fatal(1, "missing bus error");
        repeat (w) begin
            @(posedge pix_clk);
            if (vid_d != 0) $fatal(1, "invalid buffer visible");
        end
        stop_display();
        invalid = 0;
    endtask

    initial begin
        int seed;
        if ($value$plusargs("seed=%d",seed)) void'($urandom(seed));
        void'($value$plusargs("frames=%d",frames));
        repeat (12) @(negedge clk);
        locked = 1;
        wait (pix_ready);
        repeat (16) begin
            @(negedge clk);
            slow = !slow;
        end
        wait (pix_ready);
        reset_n = 1;
        store('h018,4);
        w = 64;
        h = 4;
        reject(-1,256,256,4);
        reject(dut.FB_SIZE-1023,256,256,4);
        reject(0,-1,256,4);
        reject(0,256,255,4);
        reject(0,255,256,4);
        reject(0,256,256,3);
        reject(0,256,256,65540);
        freeze = 1;
        plane(0,256,256,4);
        timing(72,76,96,5,6,9,3);
        wait (mem_read);
        store('h230,0);
        repeat (20) @(negedge clk);
        if (!mem_read || vid_de) $fatal(1, "lost stalled request");
        freeze = 0;
        wait (head != tail);
        freeze = 1;
        plane(32,256,256,4);
        target_slow = 1;
        start_display();
        repeat (20) begin
            @(negedge clk);
            if (mem_read || events != 0) $fatal(1, "restart before drain");
        end
        freeze = 0;
        wait (mem_read);
        stop_display();
        store('h230,1);
        wait (vid_de);
        locked = 0;
        repeat (8) @(negedge pix_clk);
        if (vid_de || pix_ready || !dut.u_video_scanout.pix_rst) $fatal(1, "lock loss");
        locked = 1;
        do @(negedge pix_clk); while (!vid_de);
        if (vid_d != rgb(32)) $fatal(1, "relock");
        stop_display();
        $display("PASS invalid planes, stalled switch/restart and relock");

        mode(1280,1390,1430,1650,720,725,730,750,3,1); // 60
        target_slow = 0;
        mode(1920,2448,2492,2640,1080,1084,1089,1125,3,4);
        mode(1920,2008,2052,2200,1080,1084,1089,1125,3,0);
        target_slow = 1;
        mode(1920,2008,2052,2200,1080,1084,1089,1125,3,0); // 30
        mode(1920,2448,2492,2640,1080,1084,1089,1125,3,4); // 25
        mode(1920,2558,2602,2750,1080,1084,1089,1125,3,27); // 24
        mode(1280,1720,1760,1980,720,725,730,750,3,16); // 50
        mode(1280,3040,3080,3300,720,725,730,750,3,8); // 30
        mode(1280,3700,3740,3960,720,725,730,750,3,12); // 25
        target_slow = 0;
        mode(133,134,139,167,39,40,41,42,0,31);
        mode(257,257,264,280,33,34,35,36,1,7);
        mode(4096,4100,4110,4300,8,9,10,11,2,3);
        mode(1920,2558,2602,2750,1080,1084,1089,1125,3,27);
        mode(1280,1720,1760,1980,720,725,730,750,3,16);
        mode(1280,1390,1430,1650,720,725,730,750,3,1);
        mode(1280,1344,1504,1728,960,961,964,1011,3,29);
        if ($test$plusargs("edges")) begin
            // Partial words, all byte offsets, maximum driver height
            // and either side of a multiple of four full bursts.
            for (int i=1; i<=64; i++)
                mode(i,i+3,i+9,i+128,35,36,37,38,2'(i),31-i%32);
            mode(17,18,19,180,4095,4096,4097,4098,0,31);
            mode(511,514,515,516,35,36,37,38,0,1);
            mode(512,515,516,517,35,36,37,38,1,16);
            mode(513,516,517,518,35,36,37,38,2,31);
        end
        $finish;
    end
    initial #(64'd2_000_000_000_000) $fatal(1,"timeout");
endmodule
