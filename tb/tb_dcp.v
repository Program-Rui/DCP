`timescale 1ns/1ps
// Standalone regression for dcp_top. No file I/O is needed for input or expected pixels.
// The default configuration matches the synthesis results in the README.
`ifndef FIXED
`define FIXED 1
`endif
`ifndef TABLE_MAP
`define TABLE_MAP 0
`endif

module tb_dcp;
    reg clk, rst_n, start, in_valid;
    reg [9:0] width, height;
    reg [23:0] in_rgb;
    wire in_ready, replay, out_valid, out_last, done;
    wire [23:0] out_rgb;

    dcp_top #(.FIXED(`FIXED), .TABLE_MAP(`TABLE_MAP)) dut (
        .clk(clk), .rst_n(rst_n), .start(start), .width(width), .height(height),
        .in_valid(in_valid), .in_rgb(in_rgb), .in_ready(in_ready), .replay(replay),
        .out_valid(out_valid), .out_rgb(out_rgb), .out_last(out_last), .done(done)
    );
    always #5 clk = ~clk;

    // The largest synthetic frame is 96 x 64. Both passes use the same pixels.
    reg [23:0] image [0:96*64-1];
    integer id, npix, pass1, pass2, checked, cycles, frames, total, gaps;
    integer air, gain;

    task fail;
        input [8*80-1:0] reason;
        begin
            $display("FAIL DCP %0s id=%0d cycle=%0d pass1=%0d pass2=%0d checked=%0d",
                     reason, id, cycles, pass1, pass2, checked);
`ifdef __ICARUS__
            $finish_and_return(1);
`else
            $finish;
`endif
        end
    endtask

    // A and V come from the independent software reference, never from the DUT.
    // Use signed integer arithmetic to predict each channel, including clipping.
    function [7:0] channel;
        input integer x;
        integer y, lower;
        begin
            y = x + (((x - air) * gain + 64) >>> 7);
            lower = `FIXED ? 0 : x/4;
            channel = y < lower ? lower : (y > 255 ? 255 : y);
        end
    endfunction

    task check_pixel;
        reg [23:0] expected;
        begin
            if (checked >= pass2 || checked >= npix)
                fail("extra or premature output");
            if (out_last !== (checked == npix-1))
                fail("incorrect out_last");
            expected = {channel(image[checked][23:16]), channel(image[checked][15:8]),
                        channel(image[checked][7:0])};
            if (^out_rgb === 1'bx || out_rgb !== expected) begin
                $display("pixel=%0d got=%h expected=%h", checked, out_rgb, expected);
                fail("RGB mismatch");
            end
            checked = checked + 1;
        end
    endtask

    // Each full tile reaches its requested minimum at its last pixel.
    // Dark partial borders must be mapped but must not affect the histogram.
    task make_pixels;
        input [47:0] minima;
        integer x, y, i, tile, m, base, c;
        begin
            for (i = 0; i < npix; i = i+1) begin
                x = i % width;
                y = i / width;
                if (x >= (width/32)*32 || y >= (height/32)*32)
                    image[i] = {i[7:0], ~i[7:0], 8'd0};
                else begin
                    tile = (y/32)*(width/32) + x/32;
                    m = minima[47-8*tile -: 8];
                    base = (m == 255) ? 255 : m+1;
                    for (c = 0; c < 3; c = c+1)
                        image[i][23-8*c -: 8] = base + (17*i+37*c) % (256-base);
                    if (x%32 == 31 && y%32 == 31)
                        image[i][23-8*(tile%3) -: 8] = m;
                end
            end
        end
    endtask

    task run_frame;
        input integer frame_id, w, h;
        input [47:0] minima;
        input integer adaptive_air, veil;
        begin : run
            id = frame_id;
            width = w;
            height = h;
            npix = w*h;
            pass1 = 0;
            pass2 = 0;
            checked = 0;
            air = `FIXED ? 224 : adaptive_air;
            gain = (128*veil + (air-veil)/2) / (air-veil);
            make_pixels(minima);
            #1 start = 1;
            // Sample on falling edges and drive the next input one ns later.
            for (cycles = 0; cycles <= 8*npix+4096; cycles = cycles+1) begin
                @(negedge clk);
                if (^{in_ready,replay,out_valid,out_last,done} === 1'bx)
                    fail("unknown handshake");
                if (done != out_last || (out_last && !out_valid))
                    fail("incorrect completion flags");
                if (out_valid)
                    check_pixel;
                if (done) begin
                    if (pass1 != npix || pass2 != npix || checked != npix)
                        fail("wrong pixel count");
                    if (!gaps && cycles != 2*npix + 70 + 256*`TABLE_MAP)
                        fail("unexpected latency");
                    total = total + checked;
                    frames = frames + 1;
                    $display("Frame %0d  %0dx%0d  pixels=%0d  cycles=%0d", id,w,h,checked,cycles);
                    #1 in_valid = 0;
                    @(negedge clk);
                    if ({out_valid,out_last,done} !== 3'b000)
                        fail("output after completion");
                    disable run;
                end
                if (replay && pass1 != npix)
                    fail("premature replay");
                if (!replay && pass2 > 0 && pass2 < npix)
                    fail("short replay");
                #1;
                start = 0;
                in_valid = 0;
                if (in_ready && !(gaps && cycles % 13 < 2)) begin
                    if (replay) begin
                        if (pass2 >= npix)
                            fail("extra replay request");
                        in_rgb = image[pass2];
                        pass2 = pass2 + 1;
                    end else begin
                        if (pass1 >= npix)
                            fail("extra first-pass request");
                        in_rgb = image[pass1];
                        pass1 = pass1 + 1;
                    end
                    if (^in_rgb === 1'bx)
                        fail("unknown input");
                    in_valid = 1;
                end
            end
            fail("frame timeout");
        end
    endtask

    initial begin
        clk = 0;
        rst_n = 0;
        start = 0;
        in_valid = 0;
        in_rgb = 0;
        width = 0;
        height = 0;
        frames = 0;
        total = 0;
        gaps = $test$plusargs("GAPS");
        if ($test$plusargs("VCD")) begin
            $dumpfile("dcp_top.vcd");
            $dumpvars(0, dut);
        end
        repeat (6) @(negedge clk);
        #1 rst_n = 1;
        @(negedge clk);
        // ID, width, height, tile minima in raster order (MSB first), adaptive A, V
        run_frame(9001,  1,  1, 48'd0,                                    208,   0);
        run_frame(9002, 31, 33, 48'd0,                                    208,   0);
        run_frame(9003, 65, 33, {8'd254,8'd255,32'd0},                    240, 127);
        run_frame(9004, 96, 64, {8'd0,8'd1,8'd100,8'd254,8'd255,8'd255}, 240,   0);
        run_frame(9005, 96, 64, {8'd145,8'd184,8'd124,8'd231,8'd181,8'd153},224,125);
        run_frame(9006, 64, 32, {8'd130,8'd140,32'd0},                    208, 127);
        run_frame(9007, 64, 32, {8'd41,8'd201,32'd0},                     216,  59);
        run_frame(9008, 69, 35, {8'd65,8'd232,32'd0},                     232,  80);
        run_frame(9009, 64, 32, {8'd126,8'd126,32'd0},                    208,   0);
        $display("PASS DCP frames=%0d checked=%0d", frames, total);
        $finish;
    end
endmodule
