`timescale 1ns/1ps
// 75x75 RGB888. The source sends the same frame again when replay is high.
// Accept start only when idle. The source may pause between input pixels.
module f0_cfvt (
    input clk, rst_n, start,
    input in_valid,
    input [23:0] in_rgb,
    output in_ready, replay,
    output reg busy,
    output done,
    output [9:0] ans
);
    wire launch = start && !busy;
    wire f0_valid, f0_last;
    wire [23:0] f0_rgb;
    wire cfvt_do;
    reg do_q;

    dcp_top #(.FIXED(1), .TABLE_MAP(0)) u_f0 (
        .clk(clk), .rst_n(rst_n), .start(launch),
        .width(10'd75), .height(10'd75),
        .in_valid(in_valid), .in_rgb(in_rgb),
        .in_ready(in_ready), .replay(replay),
        .out_valid(f0_valid), .out_rgb(f0_rgb), .out_last(f0_last), .done()
    );

    // CFVT can take every valid pixel while in IDLE or INPUT.
    // Do not gate the last two pipeline outputs with replay.
    CFVT u_cfvt (
        .clk(clk), .rst(~rst_n),
        .img_in(f0_rgb), .in_valid(f0_valid),
        .do(cfvt_do), .ans(ans)
    );

    // CFVT holds do high until the next input frame. Report one pulse.
    assign done = cfvt_do && !do_q;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            do_q <= 0;
            busy <= 0;
        end else begin
            do_q <= cfvt_do;
            if (launch) busy <= 1;
            else if (done) busy <= 0;
        end
    end
endmodule
