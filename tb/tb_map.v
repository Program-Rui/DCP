`timescale 1ns/1ps
// Every legal (A,V,x) on every channel, compared to the independent
// integer expression. The division is in this testbench only.
module tb_map;
    reg clk, rst_n, configure, valid, last;
    reg [7:0] a;
    reg [6:0] v;
    reg [23:0] data;
    wire [7:0] gf, ga;
    wire [3:0] go, ov, ol;
    wire [23:0] fm, am, ft, atab;
    dcp_gain #(1) f(a,v,gf);
    dcp_gain #(0) ad(a,v,ga);
    dcp_map #(1,0) F0(clk,rst_n,configure,a,gf,go[0],valid,last,data,ov[0],ol[0],fm);
    dcp_map #(0,0) A0(clk,rst_n,configure,a,ga,go[1],valid,last,data,ov[1],ol[1],am);
    dcp_map #(1,1) F1(clk,rst_n,configure,a,gf,go[2],valid,last,data,ov[2],ol[2],ft);
    dcp_map #(0,1) A1(clk,rst_n,configure,a,ga,go[3],valid,last,data,ov[3],ol[3],atab);
    always #5 clk=~clk;

    function integer reference_gain;
        input integer air, veil;
        begin
            reference_gain = (128*veil+(air-veil)/2)/(air-veil);
        end
    endfunction
    function [7:0] channel;
        input integer x, air, veil, protect;
        integer z;
        begin
            z=x+(((x-air)*reference_gain(air,veil)+64) >>> 7);
            if (z < 0) z=0;
            if (protect && z < x/4) z=x/4;
            if (z > 255) z=255;
            channel=z;
        end
    endfunction
    function [23:0] ref_rgb;
        input integer x, air, veil, protect;
        begin
            ref_rgb={channel(x,air,veil,protect),channel(255-x,air,veil,protect),
                     channel((53*x+1)%256,air,veil,protect)};
        end
    endfunction

    integer i, j, k, count;
    task fail;
        begin
            $display("FAIL MAP a=%d v=%d k=%d go=%b valid=%b F=%h %h A=%h %h",
                     a,v,k,go,ov,fm,ft,am,atab);
`ifdef __ICARUS__
            $finish_and_return(1);
`else
            $finish;
`endif
        end
    endtask
    initial begin
        clk=0; rst_n=0; configure=0; valid=0; last=0; data=0; count=0;
        repeat(3) @(negedge clk);
        rst_n=1;
        for(i=208;i<=240;i=i+8) for(j=0;j<=127;j=j+1) begin
            a=i; v=j; configure=1;
            @(negedge clk);
            configure=0;
            if(go!==4'b0011 || gf!==reference_gain(224,j) || ga!==reference_gain(i,j)) fail;
            repeat(256) @(negedge clk);
            if(go!==4'b1100) fail;
            for(k=0;k<257;k=k+1) begin
                valid=k<256;
                last=k==255;
                data[23:16]=k;
                data[15:8]=255-k;
                data[7:0]=53*k+1;
                @(negedge clk);
                if (ov !== {4{k!=0}} || ol !== {4{k==256}}) fail;
                if(k>0) begin
                    if(fm!==ft || am!==atab || fm!==ref_rgb(k-1,224,j,0)
                       || am!==ref_rgb(k-1,i,j,1)) fail;
                    count=count+1;
                end
            end
        end
        $display("PASS MAP RGB cases=%0d per architecture",count);
        $finish;
    end
endmodule
