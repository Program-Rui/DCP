`timescale 1ns/1ps
// RGB888, no backpressure on outputs. Arithmetic and table paths both
// register the conversion, then the output, including any bubbles.
module dcp_map #(parameter FIXED = 0, parameter TABLE_MAP = 0) (
    input clk, rst_n, configure,
    input [7:0] airlight, gain,
    output reg map_go,
    input valid, last,
    input [23:0] rgb,
    output reg out_valid, out_last,
    output reg [23:0] out_rgb
);
    // acc is 64 + (x - A)*G, in [-48176,9511] within the allowed domain.
    function [7:0] clip;
        input [7:0] x;
        input signed [16:0] acc;
        reg signed [10:0] y;
        reg [7:0] floor_x;
        begin
            y = $signed({3'b0,x}) + $signed(acc[16:7]);
            floor_x = FIXED ? 8'd0 : {2'b0,x[7:2]};
            if (y[10] || y[9:0] < {2'b0,floor_x}) clip = floor_x;
            else if (y[9:8] != 0) clip = 8'hff;
            else clip = y[7:0];
        end
    endfunction

    function [7:0] mac;
        input [7:0] x, a, g;
        reg signed [8:0] diff;
        reg signed [16:0] product;
        begin
            diff = $signed({1'b0,x}) - $signed({1'b0,a});
            product = diff * $signed({1'b0,g});
            mac = clip(x, product + 17'sd64);
        end
    endfunction

    reg [7:0] a, g;
    wire [23:0] mapped;
    always @(posedge clk)
        if (configure) begin
            a <= FIXED ? 8'd224 : airlight;
            g <= gain;
        end

    generate
        if (TABLE_MAP) begin : by_table
            // One write and three independent reads. No table reset is
            // needed: each configuration overwrites all 256 addresses.
            reg [7:0] curve [0:255];
            reg filling, up;
            reg [7:0] x;
            reg signed [16:0] acc;
            wire signed [16:0] step = $signed({9'b0,g});
            always @(posedge clk)
                if (filling) curve[x] <= clip(x, acc);
            always @(posedge clk or negedge rst_n) begin
                if (!rst_n) begin
                    map_go <= 0;
                    filling <= 0;
                    up <= 0;
                    x <= 0;
                    acc <= 0;
                end else begin
                    map_go <= 0;
                    if (configure) begin
                        filling <= 1;
                        up <= 0;
                        x <= FIXED ? 8'd224 : airlight;
                        acc <= 17'sd64;
                    end else if (filling) begin
                        if (!up && x == 0) begin
                            up <= 1;
                            x <= a + 1'b1;
                            acc <= 17'sd64 + step;
                        end else if (up && x == 255) begin
                            filling <= 0;
                            map_go <= 1;
                        end else begin
                            x <= up ? x + 1'b1 : x - 1'b1;
                            acc <= up ? acc + step : acc - step;
                        end
                    end
                end
            end
            assign mapped = {curve[rgb[23:16]],curve[rgb[15:8]],curve[rgb[7:0]]};
        end else begin : by_mac
            always @(posedge clk or negedge rst_n)
                if (!rst_n) map_go <= 0;
                else map_go <= configure;
            assign mapped = {mac(rgb[23:16],a,g), mac(rgb[15:8],a,g), mac(rgb[7:0],a,g)};
        end
    endgenerate

    reg valid_q, last_q;
    reg [23:0] rgb_q;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_q <= 0;
            last_q <= 0;
            out_valid <= 0;
            out_last <= 0;
        end else begin
            valid_q <= valid;
            last_q <= valid && last;
            out_valid <= valid_q;
            out_last <= last_q;
        end
    end
    always @(posedge clk) begin
        if (valid) rgb_q <= mapped;
        if (valid_q) out_rgb <= rgb_q;
    end
endmodule
