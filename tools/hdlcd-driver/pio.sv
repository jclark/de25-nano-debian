// Exercise the generated HDMI PIO as gpio-altera and gpio-mux-clock use it.
// A read of the direction register must still say output after either
// selection. Linux caches that answer when GPIO debugfs is read.
`timescale 1ns/1ps
module tb_hdmi_pio;
    bit clk, reset_n, chipselect;
    bit write_n = 1;
    bit [1:0] address;
    bit [31:0] writedata;
    wire [31:0] readdata;
    tri0 hdmi_select;
    hdmi_select pio (.bidir_port(hdmi_select), .*);
    always #5 clk = !clk;

    task automatic store(input bit regnum, value);
        chipselect = 1;
        write_n = 0;
        address = {1'b0, regnum};
        writedata = {31'b0, value};
        @(negedge clk);
        write_n = 1;
    endtask

    task automatic check(input bit output_enabled, slow);
        chipselect = 1;
        address = 1;
        @(negedge clk);
        if (readdata !== {31'b0, output_enabled}) $fatal(1, "PIO direction");
        address = 0;
        @(negedge clk);
        if (readdata !== {31'b0, slow} || hdmi_select !== slow)
            $fatal(1, "PIO data or clock selection");
    endtask

    initial begin
        @(negedge clk);
        reset_n = 1;
        check(0, 0);
        store(0, 0);
        store(1, 1);
        check(1, 0);
        repeat (3) begin
            store(0, 1);
            check(1, 1);
            store(0, 0);
            check(1, 0);
        end
        store(0, 1);
        reset_n = 0;
        check(0, 0);
        $display("PASS HDMI PIO reset, direction, selection and readback");
        $finish;
    end
endmodule
