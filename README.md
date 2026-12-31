# Dark Channel Prior dehazing in Verilog

This RGB888 dehazing core estimates one haze level per frame. It reads the frame twice so it only needs to store tile minima and a histogram on chip. The source must be able to replay the frame. During the second pass, three parallel datapaths recover one RGB pixel per clock when the input is continuous.

The synthesis results below use **`dcp_top` with `FIXED=1` and `TABLE_MAP=0`**. This is the configuration used by the CNNTransformer wrapper. Set `FIXED` explicitly because the standalone module defaults to adaptive atmospheric light.

## Hardware architecture

```text
Pass 1   RGB888 --> RGB min --> 32 x 32 tile min --> 64-bin histogram
                                                            |
                                                  frame haze level V
                                                            |
                                                      gain LUT
                                                            |
Pass 2   RGB888 --> three parallel multiply-add paths <------+
                               |
                         clip to 8 bits --> RGB888 --> optional CFVT
```

### 1. Estimate the haze level

[`dcp_analyze`](rtl/dcp_analyze.v) compares R, G and B to find the darkest channel in each pixel. It keeps a running minimum for each 32-pixel row segment. An array of 17 registers combines these minima across 32 rows. Each complete tile contributes one vote to a 64-bin histogram. The upper six bits of the tile minimum select the bin.

After the last pixel, the controller scans and clears one bin per clock. For `N` complete tiles it finds the bins `L` and `H` containing the zero-based ranks `floor(3(N−1)/32)` and `floor(3(N−1)/4)`. The lower bin sets the base estimate. The upper bin reduces the correction for brighter scenes.

```text
V = clamp(4 × L + 24 − ceil(H / 2), 0, 127)
```

If all tile minima are identical or the frame has no complete tile, the core sets `V = 0` and passes the pixels through unchanged. Partial tiles at the right and bottom edges do not vote. Their pixels still pass through the recovery stage.

### 2. Recover the RGB values

[`dcp_gain`](rtl/dcp_gain.v) uses the 7-bit haze level to address a 128-entry lookup table. With atmospheric light fixed at 224, each entry stores the gain scaled by 128. The table removes division from the datapath.

[`dcp_map`](rtl/dcp_map.v) latches the gain once per frame. For each input channel `X`, it computes the signed difference from 224, multiplies by the gain, adds 64 for rounding and shifts right by seven bits. The final sum saturates to the 8-bit output range.

```text
G = round(128 × V / (224 − V))                precomputed LUT entry
Y = clamp(X + (((X − 224) × G + 64) >>> 7), 0, 255)
```

For example, the first pixel in the CNNTransformer simulation was `0x48A76D`. With `G = 48`, the red channel changed from 72 to 15. The three channels together produced `0x0F9242`, the value captured by CFVT at address 0.

### 3. Stream a frame through the core

[`dcp_top`](rtl/dcp_top.v) controls both passes. It supports widths of 1–575 pixels and heights of 1–960 pixels.

1. Release the active-low reset `rst_n`. While idle, pulse `start` for one clock with `width` and `height` valid.
2. Send RGB888 pixels in raster order. Each rising edge with `in_valid && in_ready` transfers one pixel.
3. When `replay` goes high, send the same frame again in the same order. With continuous input, the two passes take `2 × width × height + 70` clocks from `start` to `done`.
4. Capture every pixel marked by `out_valid`. The output has no backpressure. The pipeline continues to drain after `replay` falls. The last valid pixel asserts `out_last` and `done` together.

### CNNTransformer interface

[`f0_cfvt`](rtl/f0_cfvt.v) fixes the frame size at 75 × 75 and connects `out_rgb` and `out_valid` directly to the CFVT input. It inverts the reset polarity and converts the rising edge of CFVT's `do` signal into a one-cycle `done` pulse. At that point the 10-bit `ans` is ready. The wrapper requires the external CFVT design and its memory models.

## Synthesis report

Synopsys Design Compiler W-2024.09-SP2 synthesized the dehazing core using the N16ADFP standard-cell library. The target clock period was **10 ns (100 MHz)** with 0.05 ns clock uncertainty and a 2 ns maximum delay budget on each input and output. The run used ZeroWireload and excluded the asynchronous reset from timing analysis.

| Area report | Leaf cells | Cell area in library units |
| --- | ---: | ---: |
| Combinational | 4,844 | 1,635.552 |
| Sequential | 937 | 1,027.261 |
| **Total** | **5,781** | **2,662.814** |

The analysis block accounts for **77.2%** of cell area. It holds the 64 nine-bit histogram counters and the 17 eight-bit column minima. The three RGB recovery paths use 15.9%, the gain LUT uses 1.7%, and top-level logic uses the remaining 5.2%. The external replay buffer and CNNTransformer are outside the synthesized core.

| Timing check | Operating corner | Worst slack | Violating paths |
| --- | --- | ---: | ---: |
| Setup | SS, 0.72 V, −40 °C | +7.07302 ns | 0 |
| Hold | FF, 0.88 V, 125 °C | 0.00000 ns | 0 |

The longest setup path runs from `in_rgb[1]` to the bit 4 register in `mapping/rgb_q`. The design met the 10 ns constraint before layout. Hold slack was effectively zero, so timing needs to be checked again after routing. The area report flags the zero-area optimization target set by `set_max_area 0`.

## Verification scope

| Simulation | Coverage | Result |
| --- | --- | --- |
| Dehazing RTL | 80 images, 20,901,118 pixels | All pixel checks passed |
| Gate-level | 2 images and 9 synthetic frames, 477,766 pixels | All pixel checks passed. Delay annotation reported 0 errors and 83 warnings, including unsupported negative timing checks. |
| CNNTransformer RTL | One 75 × 75 frame | All 5,625 SRAM writes matched. All 25 stages completed. This test checked data transfer and completion only. |

## Check the standalone RTL

Run this command from the repository root with Icarus Verilog. It elaborates the synthesized configuration without the optional CFVT dependency.

```sh
iverilog -g2005 -Wall -tnull -s dcp_top "-Pdcp_top.FIXED=1" "-Pdcp_top.TABLE_MAP=0" rtl/dcp_analyze.v rtl/dcp_gain.v rtl/dcp_map.v rtl/dcp_top.v
```
