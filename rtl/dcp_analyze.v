`timescale 1ns/1ps
// Pass 1 of dcp_lite.py. Input limits: 1..575 columns, 1..960 rows.
// Start while idle, then send width*height RGB888 pixels in raster order.
// Stalls do not advance the raster. The result is registered 67 clocks
// after the final pixel (2 drain, 64 histogram scan, 1 result).
module dcp_analyze #(parameter FIXED = 0) (
    input  wire       clk,
    input  wire       rst_n,
    input  wire       start,
    input  wire [9:0] width,
    input  wire [9:0] height,
    input  wire       in_valid,
    input  wire [23:0] in_rgb,
    output wire       in_ready,
    output reg        stats_valid,
    output reg  [7:0] airlight,
    output reg  [6:0] veil
);
    localparam [2:0] IDLE = 0, READ = 1, MERGE = 2, COMMIT = 3,
                     SCAN = 4, FINISH = 5;
    reg [2:0] state;
    reg [9:0] x, y, last_x, last_y;
    reg tiny;
    assign in_ready = state == READ;
    wire accept = in_valid && in_ready;
    wire launch = start && state == IDLE;

    // Reduce one 32-pixel horizontal segment. In the sub-tile fallback,
    // accumulate the minimum of the entire frame without restarting.
    wire [7:0] rg_min = in_rgb[23:16] < in_rgb[15:8] ? in_rgb[23:16] : in_rgb[15:8];
    wire [7:0] pixel_min = rg_min < in_rgb[7:0] ? rg_min : in_rgb[7:0];
    reg [7:0] row_min;
    reg row_pending, first_row, last_row;
    reg [4:0] column;

    // The first row of each tile always overwrites its column. The array
    // needs no reset and a partial rightmost segment never addresses it.
    reg [7:0] columns [0:16];
    wire [7:0] old_min = columns[column];
    wire [7:0] tile_min = first_row || row_min < old_min ? row_min : old_min;
    reg vote_valid;
    reg [7:0] vote;
    always @(posedge clk) begin
        if (row_pending) begin
            if (last_row)
                vote <= tile_min;
            else
                columns[column] <= tile_min;
        end
    end

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            x <= 0;
            y <= 0;
            last_x <= 0;
            last_y <= 0;
            tiny <= 0;
            // Use only asynchronous CLEAR cells. The first start loads 255.
            row_min <= 0;
            column <= 0;
            first_row <= 0;
            last_row <= 0;
            row_pending <= 0;
            vote_valid <= 0;
        end else begin
            row_pending <= accept && (&x[4:0]) && !tiny;
            vote_valid <= row_pending && last_row;
            if (launch) begin
                x <= 0;
                y <= 0;
                last_x <= width - 1'b1;
                last_y <= height - 1'b1;
                tiny <= width < 32 || height < 32;
                row_min <= 8'hff;
            end else if (accept) begin
                if ((!tiny && x[4:0] == 0) || pixel_min < row_min)
                    row_min <= pixel_min;
                if (&x[4:0]) begin
                    column <= x[9:5];
                    first_row <= y[4:0] == 0;
                    last_row <= &y[4:0];
                end
                if (x == last_x) begin
                    x <= 0;
                    y <= y + 1'b1;
                end else
                    x <= x + 1'b1;
            end
        end
    end

    // Up to 17*30=510 votes. During scanning each count is read once
    // and cleared for the next frame, using the same address port.
    reg [8:0] histogram [0:63];
    reg [5:0] bin_index;
    wire [5:0] addr = state == SCAN ? bin_index : vote[7:2];
    wire [8:0] freq = histogram[addr];
    integer i;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 64; i = i+1)
                histogram[i] <= 0;
        end else if (state == SCAN || vote_valid)
            histogram[addr] <= state == SCAN ? 9'd0 : freq + 1'b1;
    end

    // Track flatness before quantization. Two distinct minima in the
    // same histogram bin must not trigger the identity fallback.
    reg [7:0] first_dark, max_dark;
    reg flat, have_vote;
    reg [8:0] n;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            n <= 0;
            first_dark <= 0;
            have_vote <= 0;
            max_dark <= 0;
            flat <= 0;
        end else if (launch) begin
            n <= 0;
            have_vote <= 0;
            max_dark <= 0;
            flat <= 1;
        end else if (vote_valid) begin
            if (!have_vote) begin
                first_dark <= vote;
                have_vote <= 1;
            end else begin
                n <= n + 1'b1;
                if (vote != first_dark)
                    flat <= 0;
            end
            if (!FIXED && vote > max_dark)
                max_dark <= vote;
        end
    end

    // n=N-1. Record a bin while its preceding cumulative count is
    // at most the rank. The last such bin is the desired quantile.
    wire [10:0] triple = {1'b0,n,1'b0} + {2'b00,n};
    reg [8:0] cumulative;
    reg [5:0] low_bin, high_bin;
    wire [7:0] maximum = tiny ? row_min : max_dark;
    wire [8:0] rounded = {1'b0,maximum} + 9'd232;
    // Both bin midpoints are 4*i+2. low+22 = 4*i+24, and
    // (high+4)>>3 is ceil(high_bin/2).
    wire [8:0] base = {1'b0,low_bin,2'b00} + 9'd24;
    wire [8:0] correction = {4'b0,high_bin[5:1]} + high_bin[0];
    wire [8:0] diff = base - correction;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state <= IDLE;
            stats_valid <= 0;
            airlight <= FIXED ? 8'd224 : 8'd0;
            veil <= 0;
            bin_index <= 0;
            cumulative <= 0;
            low_bin <= 0;
            high_bin <= 0;
        end else begin
            stats_valid <= 0;
            case (state)
                IDLE: if (start) state <= READ;
                READ: if (accept && x == last_x && y == last_y) state <= MERGE;
                MERGE: state <= COMMIT;
                COMMIT: begin
                    cumulative <= 0;
                    bin_index <= 0;
                    state <= SCAN;
                end
                SCAN: begin
                    if (cumulative <= {3'b0,triple[10:5]})
                        low_bin <= bin_index;
                    if (cumulative <= triple[10:2])
                        high_bin <= bin_index;
                    cumulative <= cumulative + freq;
                    if (bin_index == 63)
                        state <= FINISH;
                    else
                        bin_index <= bin_index + 1'b1;
                end
                FINISH: begin
                    airlight <= FIXED ? 8'd224 :
                                (rounded[8:4] < 26 ? 8'd208 : {rounded[8:4],3'b0});
                    if (flat || base < correction)
                        veil <= 0;
                    else if (diff > 127)
                        veil <= 7'd127;
                    else
                        veil <= diff[6:0];
                    stats_valid <= 1;
                    state <= IDLE;
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
