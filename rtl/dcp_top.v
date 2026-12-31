`timescale 1ns/1ps
// Two raster passes, external replay buffer. Assert start for one cycle
// with the dimensions while idle. Accept on in_valid && in_ready. During
// replay repeat the SAME frame including all partial edge tiles. No stalls
// on the output. Start the next frame only after the done pulse.
module dcp_top #(parameter FIXED = 0, parameter TABLE_MAP = 0) (
    input clk, rst_n, start,
    input [9:0] width, height,
    input in_valid,
    input [23:0] in_rgb,
    output in_ready,
    output reg replay,
    output out_valid, out_last, done,
    output [23:0] out_rgb
);
    wire analysis_ready, stats_valid, map_go;
    wire [7:0] airlight, gain;
    wire [6:0] veil;
    reg [9:0] end_x, end_y, x, y;
    wire take = replay && in_valid;
    wire final_pixel = x == end_x && y == end_y;
    assign in_ready = analysis_ready || replay;
    assign done = out_last;

    dcp_analyze #(.FIXED(FIXED)) analysis (
        .clk(clk), .rst_n(rst_n), .start(start),
        .width(width), .height(height), .in_valid(in_valid && !replay),
        .in_rgb(in_rgb), .in_ready(analysis_ready),
        .stats_valid(stats_valid), .airlight(airlight), .veil(veil)
    );
    dcp_gain #(.FIXED(FIXED)) rom (.airlight(airlight), .veil(veil), .gain(gain));
    dcp_map #(.FIXED(FIXED), .TABLE_MAP(TABLE_MAP)) mapping (
        .clk(clk), .rst_n(rst_n), .configure(stats_valid),
        .airlight(airlight), .gain(gain), .map_go(map_go),
        .valid(take), .last(final_pixel), .rgb(in_rgb),
        .out_valid(out_valid), .out_last(out_last), .out_rgb(out_rgb)
    );

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            replay <= 0;
            end_x <= 0;
            end_y <= 0;
            x <= 0;
            y <= 0;
        end else if (start) begin
            end_x <= width - 1'b1;
            end_y <= height - 1'b1;
            x <= 0;
            y <= 0;
            replay <= 0;
        end else if (map_go) begin
            replay <= 1;
        end else if (take) begin
            if (x == end_x) begin
                x <= 0;
                y <= y + 1'b1;
                if (y == end_y) replay <= 0;
            end else x <= x + 1'b1;
        end
    end
endmodule
