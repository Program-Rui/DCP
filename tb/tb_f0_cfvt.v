`timescale 1ns/1ps
`ifdef CFVT_STUB
// Simulation-only sink. This models the CFVT handshake, not the classifier.
// The tag on ans is arbitrary. Hold do high until the next frame arrives.
module CFVT(input clk, rst, in_valid, input [23:0] img_in,
            output reg do, output reg [9:0] ans);
    integer count;
    always @(posedge clk) begin
        if (rst) begin
            count <= 0;
            do <= 0;
            ans <= 0;
        end else if (in_valid) begin
            do <= (count == 75*75-1);
            if (count == 75*75-1) begin
                count <= 0;
                ans <= 10'h2a5;
            end else begin
                count <= count + 1;
                ans <= 0;
            end
        end
    end
endmodule

module tb_f0_cfvt;
    localparam N = 75*75;
    reg clk = 0, rst_n = 0, start = 0, in_valid = 0;
    reg [23:0] in_rgb = 0;
    wire in_ready, replay, busy, done;
    wire [9:0] ans;
    integer frame, pass, sent, received;
    reg [23:0] expected;
    always #5 clk = ~clk;
    f0_cfvt dut(.clk(clk), .rst_n(rst_n), .start(start),
                .in_valid(in_valid), .in_rgb(in_rgb), .in_ready(in_ready),
                .replay(replay), .busy(busy), .done(done), .ans(ans));

    // Both patterns have sorted tile minima 64,64,96,96. V=76 gives G=66.
    function [23:0] pixel;
        input integer i;
        begin
            pixel[23:16] = 64 + i%75;
            pixel[15:8]  = 96 + i/75;
            pixel[7:0]   = frame == 0 ? 181 + i%75 : 255 - i%75;
        end
    endfunction

    function [7:0] recover;
        input integer x;
        integer y;
        begin
            y = x + (((x-224)*66 + 64) >>> 7);
            recover = y < 0 ? 0 : (y > 255 ? 255 : y);
        end
    endfunction

    task fail;
        input [8*40-1:0] why;
        begin
            $display("FAIL CFVT_STUB %0s frame=%0d received=%0d", why, frame, received);
`ifdef __ICARUS__
            $finish_and_return(1);
`else
            $finish;
`endif
        end
    endtask

    // Compare the actual receiver ports on the edge that samples the pixel.
    always @(posedge clk) if (rst_n) begin
        if (dut.u_cfvt.in_valid !== dut.f0_valid) fail("valid mismatch");
        if (dut.u_cfvt.in_valid) begin
            if (received >= N || pass == 0) fail("unexpected pixel");
            expected = pixel(received);
            expected = {recover(expected[23:16]), recover(expected[15:8]), recover(expected[7:0])};
            if (dut.u_cfvt.img_in !== expected) fail("pixel mismatch");
            received = received + 1;
        end
    end

    initial begin
        repeat (30000) @(posedge clk);
        fail("timeout");
    end

    initial begin
        repeat (4) @(negedge clk);
        rst_n = 1;
        for (frame = 0; frame < 2; frame = frame+1) begin
            received = 0;
            if ({busy,done} !== 2'b00) fail("not idle");
            start = 1;
            @(negedge clk);
            start = 0;
            for (pass = 0; pass < 2; pass = pass+1) begin
                sent = 0;
                while (sent < N) begin
                    if ({busy,done} !== 2'b10) fail("premature completion");
                    if (in_ready) begin
                        if (replay !== pass[0]) fail("wrong pass");
                        in_valid = 1;
                        in_rgb = pixel(sent);
                        sent = sent + 1;
                    end
                    @(negedge clk);
                    in_valid = 0;
                end
            end
            while (received < N) begin
                if ({busy,done} !== 2'b10) fail("pipeline drain");
                @(negedge clk);
            end
            if ({busy,done,ans} !== {2'b11,10'h2a5}) fail("completion or tag");
            repeat (3) begin
                @(negedge clk);
                if ({busy,done} !== 2'b00) fail("done must pulse once");
            end
        end
        $display("PASS CFVT_STUB frames=2 checked=%0d", 2*N);
        $finish;
    end
endmodule
`endif
