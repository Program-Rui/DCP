`timescale 1ns/1ps
// Independent scoreboard: keep each complete tile separately, sort the
// exact minima, then quantize only the two selected order statistics.
module tb_analyze;
    reg clk = 0;
    always #5 clk = ~clk;
    reg rst_n, start, in_valid;
    reg [9:0] width, height;
    reg [23:0] in_rgb;
    wire ready, valid, fixed_ready, fixed_valid;
    wire [7:0] a, fixed_a;
    wire [6:0] v, fixed_v;
    integer tile [0:509];
    integer frames, pixels, expected_a, expected_v;
    integer t;

    dcp_analyze dut(clk,rst_n,start,width,height,in_valid,in_rgb,ready,valid,a,v);
    dcp_analyze #(.FIXED(1)) fixed_dut(
        clk,rst_n,start,width,height,in_valid,in_rgb,
        fixed_ready,fixed_valid,fixed_a,fixed_v);

    task fail;
        begin
            $display("FAIL frame=%0d pixel=%0d expected A,V=%0d,%0d",
                     frames,pixels,expected_a,expected_v);
            $display("ready/valid=%b%b %b%b A,V=%d,%d fixed=%d,%d",
                     ready,valid,fixed_ready,fixed_valid,a,v,fixed_a,fixed_v);
`ifdef __ICARUS__
            $finish_and_return(1);
`else
            $finish;
`endif
        end
    endtask

    task tick;
        input expect_ready, expect_valid;
        begin
            @(posedge clk);
            #1;
            if (ready !== expect_ready || fixed_ready !== expect_ready ||
                valid !== expect_valid || fixed_valid !== expect_valid)
                fail;
        end
    endtask

    task launch;
        input integer w, h;
        begin
            width = w;
            height = h;
            start = 1;
            in_valid = 0;
            tick(1,0);
            start = 0;
            width = 10'hxxx;
            height = 10'hxxx;
        end
    endtask

    task check_data;
        begin
            if (a !== expected_a[7:0] || fixed_a !== 8'd224 ||
                v !== expected_v[6:0] || fixed_v !== expected_v[6:0])
                fail;
        end
    endtask

    task run_frame;
        input integer w, h, mode, gaps;
        integer x, y, n, b, i, j, k, value, low, high, seed;
        begin
            launch(w,h);
            n = (w/32)*(h/32);
            if (n == 0) n = 1;
            for (i = 0; i < n; i = i+1)
                tile[i] = 255;
            seed = 1973;
            for (y = 0; y < h; y = y+1)
                for (x = 0; x < w; x = x+1) begin
                    if (gaps && (x == 0 || x == 31 || x == w-1 ||
                                 ((x+13*y) % 29) == 0)) begin
                        in_valid = 0;
                        in_rgb = 24'hxxxxxx;
                        tick(1,0);
                    end
                    b = (y/32)*(w/32) + x/32;
                    if (w < 32 || h < 32)
                        b = 0;
                    else if (x >= (w/32)*32 || y >= (h/32)*32)
                        b = -1;
                    case (mode)
                        0: value = 255;
                        1: value = 100 + (b % 4); // non-flat, same bin
                        2: value = b == 0 ? 0 : 255; // lower clamp
                        3: value = b == 0 ? 254 : 255; // upper clamp
                        4: value = (b*73+31) % 256;
                        5: value = b == n-1 ? 232 : 102; // 509 in one bin
                        6: value = 236; // flat
                        7: value = 203;
                        default: value = mode;
                    endcase
                    // Make each tile's last pixel decide the minimum.
                    in_rgb = 24'hffffff;
                    if (b < 0)
                        in_rgb = 0;
                    else if (mode == 7)
                        in_rgb = ($random(seed) & 24'h3f3f3f) | 24'h808080;
                    else if ((x%32 == 31 && y%32 == 31) || (x == w-1 && y == h-1))
                        in_rgb[8*(b%3) +: 8] = value[7:0];
                    if (b >= 0)
                        for (k = 0; k < 3; k = k+1)
                            if (in_rgb[8*k +: 8] < tile[b])
                                tile[b] = in_rgb[8*k +: 8];
                    in_valid = 1;
                    pixels = pixels + 1;
                    tick(x != w-1 || y != h-1,0);
                end
            in_valid = 0;
            in_rgb = 24'hxxxxxx;
            for (i = 0; i < n; i = i+1)
                for (j = i+1; j < n; j = j+1)
                    if (tile[j] < tile[i]) begin
                        value = tile[i];
                        tile[i] = tile[j];
                        tile[j] = value;
                    end
            low = 4*(tile[3*(n-1)/32]/4)+2;
            high = 4*(tile[3*(n-1)/4]/4)+2;
            expected_v = low + 22 - (high+4)/8;
            if (expected_v < 0 || tile[0] == tile[n-1]) expected_v = 0;
            if (expected_v > 127) expected_v = 127;
            expected_a = ((tile[n-1]+232)/16)*8;
            if (expected_a < 208) expected_a = 208;
            if (expected_a > 240) expected_a = 240;
            repeat (66) tick(0,0);
            tick(0,1);
            check_data;
            if (gaps) begin
                repeat (3) tick(0,0);
                check_data;
            end
            frames = frames + 1;
        end
    endtask

    initial begin
        frames = 0;
        pixels = 0;
        rst_n = 0;
        start = 0;
        in_valid = 0;
        in_rgb = 0;
        tick(0,0);
        rst_n = 1;
        // Abort during the scan, leaving an unprocessed high bin.
        launch(32,32);
        in_valid = 1;
        in_rgb = 24'hfafafa;
        repeat (1023) tick(1,0);
        tick(0,0);
        repeat (10) tick(0,0);
        rst_n = 0;
        tick(0,0);
        rst_n = 1;
        run_frame(1,1,0,1);
        run_frame(31,960,216,0);
        run_frame(575,1,199,1);
        for (t = 200; t <= 248; t = t+16) begin
            run_frame(32,32,t-1,0);
            run_frame(32,32,t,0);
        end
        run_frame(63,63,232,1);
        run_frame(64,32,1,0);
        run_frame(96,32,2,0);
        run_frame(96,32,3,1);
        run_frame(33,145,6,0);
        run_frame(129,193,7,1);
        run_frame(550,413,4,1);
        run_frame(575,960,5,0);
        run_frame(544,960,4,0);
        $display("PASS dcp_analyze both modes, frames=%0d pixels=%0d",frames,pixels);
        $finish;
    end
endmodule
