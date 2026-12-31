`timescale 1ns/1ps
// One RGB888 frame per run. The reference is used only for the PSNR error sum.
// input.hex, gt.hex and output.hex contain one RRGGBB word per raster position.
module tb_dataset;
    localparam MAX_PIXELS = 575*960;
    reg clk = 0, rst_n = 0, start = 0, in_valid = 0;
    reg [23:0] in_rgb = 0;
    wire in_ready, replay, out_valid, out_last, done;
    wire [23:0] out_rgb;
    reg [23:0] image [0:MAX_PIXELS-1];
    reg [23:0] gt [0:MAX_PIXELS-1];
    integer w, h, n, fd, cycles, pass1, pass2, received;
    integer dr, dg, db, squared;
    reg [63:0] sse;

    always #5 clk = ~clk;
    dcp_top #(.FIXED(1), .TABLE_MAP(0)) dut (
        .clk(clk), .rst_n(rst_n), .start(start), .width(w[9:0]), .height(h[9:0]),
        .in_valid(in_valid), .in_rgb(in_rgb), .in_ready(in_ready), .replay(replay),
        .out_valid(out_valid), .out_rgb(out_rgb), .out_last(out_last), .done(done)
    );

    task fail;
        input [8*64-1:0] reason;
        begin
            $display("FAIL DATASET %0s cycle=%0d pass1=%0d pass2=%0d received=%0d",
                     reason, cycles, pass1, pass2, received);
`ifdef __ICARUS__
            $finish_and_return(1);
`else
            $finish;
`endif
        end
    endtask

    initial begin
        pass1 = 0;
        pass2 = 0;
        received = 0;
        cycles = 0;
        sse = 0;
        if (!$value$plusargs("W=%d", w) || !$value$plusargs("H=%d", h))
            fail("supply +W and +H");
        if (^{w,h} === 1'bx || w < 1 || w > 575 || h < 1 || h > 960)
            fail("invalid dimensions");
        n = w*h;
        $readmemh("input.hex", image, 0, n-1);
        $readmemh("gt.hex", gt, 0, n-1);
        fd = $fopen("output.hex", "w");
        if (!fd) fail("cannot open output.hex");

        repeat (4) @(negedge clk);
        rst_n = 1;
        @(negedge clk);
        start = 1;
        // With continuous input, the final output is due 2*n+70 clocks after start.
        // Drive at the falling edge so every input is stable before the rising edge.
        for (cycles = 0; cycles <= 2*n+70; cycles = cycles+1) begin
            @(negedge clk);
            start = 0;
            if (^{in_ready,replay,out_valid,out_last,done} === 1'bx)
                fail("unknown handshake");
            if (done != out_last || (out_last && !out_valid))
                fail("incorrect completion flags");
            if (out_valid != (cycles >= n+71))
                fail("incorrect output timing");
            if (out_valid) begin
                if (received >= pass2 || received >= n || out_last != (received == n-1))
                    fail("incorrect output sequence");
                if (^{out_rgb,gt[received]} === 1'bx)
                    fail("unknown output or missing reference pixel");
                dr = out_rgb[23:16] - gt[received][23:16];
                dg = out_rgb[15:8]  - gt[received][15:8];
                db = out_rgb[7:0]   - gt[received][7:0];
                // Square signed differences before widening to the unsigned accumulator.
                squared = dr*dr + dg*dg + db*db;
                sse = sse + squared;
                $fdisplay(fd, "%06x", out_rgb);
                received = received + 1;
            end
            if (done) begin
                if (pass1 != n || pass2 != n || received != n || cycles != 2*n+70)
                    fail("incorrect frame length");
                $fclose(fd);
                @(negedge clk);
                if ({out_valid,out_last,done} !== 3'b000)
                    fail("output after completion");
                $display("PASS DATASET pixels=%0d sse=%0d cycles=%0d", received, sse, cycles);
                $finish;
            end
            if (replay && (pass1 != n || !in_ready))
                fail("invalid replay request");
            if (!replay && pass2 > 0 && pass2 < n)
                fail("truncated replay");
            in_valid = in_ready;
            if (in_ready) begin
                if (replay) begin
                    if (pass2 >= n) fail("extra replay pixel");
                    in_rgb = image[pass2];
                    pass2 = pass2 + 1;
                end else begin
                    if (pass1 >= n) fail("extra first pass pixel");
                    in_rgb = image[pass1];
                    pass1 = pass1 + 1;
                end
                if (^in_rgb === 1'bx) fail("unknown or missing input pixel");
            end
        end
        fail("timeout");
    end
endmodule
