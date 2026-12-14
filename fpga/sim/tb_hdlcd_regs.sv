`timescale 1ns/1ps
module tb_hdlcd_regs;
    logic clk = 0, reset_n = 0, read = 0, write = 0;
    logic [9:0] address = 0;
    logic [31:0] writedata = 0;
    logic [3:0] byteenable = '1, events = 0;
    wire [31:0] readdata, fb_base;
    wire [31:0] line_length, line_count, line_pitch;
    wire [63:0] horizontal, vertical;
    wire [1:0] polarity;
    wire readdatavalid, irq, enable;
    always #5 clk = !clk;
    hdlcd_regs dut (.*);

    task automatic load(input logic [9:0] a, input logic [31:0] want);
        address = a;
        read = 1;
        @(negedge clk);
        if (!readdatavalid || readdata !== want)
            $fatal(1, "read %h gave %h, expected %h", a, readdata, want);
        read = 0;
    endtask
    task automatic store(input logic [9:0] a, input logic [31:0] value,
                         input logic [3:0] lanes = 15);
        address = a;
        write = 1;
        writedata = value;
        byteenable = lanes;
        @(negedge clk);
        if (readdatavalid) $fatal(1, "spurious response");
        write = 0;
    endtask
    initial begin
        repeat (2) @(negedge clk);
        reset_n = 1;
        if (irq || enable || fb_base) $fatal(1, "reset");
        for (int a = 0; a < 1024; a += 4) begin
            load(10'(a), a == 0 ? 32'h1cdc0100 : 0);
            if (a == 10'h18 || a == 10'h230) continue;
            store(10'(a), 'h76543210);
            store(10'(a), 'hfedcba98, 5);
            if ((a >= 'h100 && a <= 'h110) || (a >= 'h200 && a <= 'h220) ||
                (a >= 'h240 && a <= 'h24c))
                load(10'(a), 'h76dc3298);
            else load(10'(a), a == 0 ? 32'h1cdc0100 : 0);
        end
        if (fb_base != 'h76dc3298) $fatal(1, "base");
        store('h230, 1, 2);
        load('h230, 0);
        store('h230, '1);
        if (!enable) $fatal(1, "command");
        events = '1;
        @(negedge clk);
        events = 0;
        load('h10, 15);
        load('h1c, 0);
        store('h18, 4);
        if (irq) $fatal(1, "stale vblank");
        events = 4;
        store('h14, 15);
        events = 0;
        if (!irq) $fatal(1, "lost vblank");
        load('h1c, 4);
        store('h14, 4, 2);
        load('h10, 4);
        store('h14, 4);
        if (irq) $fatal(1, "ack");
        store('h230, 0);
        if (enable) $fatal(1, "disable");
        $display("HDLCD register checks passed");
        $finish;
    end
endmodule
