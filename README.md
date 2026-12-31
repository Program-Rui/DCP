# Image Dehazing Hardware Based on the Dark Channel Prior

This Verilog core removes haze from RGB images in two passes. The first pass estimates haze from a histogram of the minimum RGB values in 32 × 32 tiles. A lookup table converts that estimate into a single gain for the frame. The second pass applies the gain to all three channels in parallel, producing one pixel per clock.

The core achieved a mean PSNR of **25.81 dB** across all 80 images in RTL simulation.

## Top-Level Architecture

![The dcp_top datapath. The first pass estimates the frame gain. The second pass replays the original RGB pixels through dcp_map.](docs/dcp_top.svg)

## Dehazing Core Synthesis Results

| Metric | Result |
| --- | ---: |
| Process Technology | 16 nm (N16ADFP) |
| Combinational Cell Area | 1,635.55 |
| Sequential Cell Area | 1,027.26 |
| **Total Cell Area** | **2,662.81** |
| Clock Period | 10 ns |
| Operating Frequency | 100 MHz |

*Areas are in N16ADFP library units. The results cover the dehazing core only (`FIXED=1`, `TABLE_MAP=0`).*

## 本機執行方式

安裝 Icarus Verilog 後，在專案根目錄執行以下兩行。測試程式會自行產生 9 組測資，檢查兩次影像輸入、每個輸出像素和結束訊號。

```sh
iverilog -g2005 -s tb_dcp -o sim.vvp -y rtl tb/tb_dcp.v
vvp sim.vvp
```

看到 `PASS DCP frames=9 checked=24016` 即表示 24,016 個像素全部通過。這項測試不需要下載資料集。若要重算上方的 PSNR，則需要另備原始的 80 張影像和對應的無霧參考圖。

<details>
<summary>波形、間斷輸入與其他模組測試</summary>

編譯完成後，執行 `vvp sim.vvp +GAPS +VCD` 可在兩次輸入期間插入停頓，並產生 `dcp_top.vcd`。用 GTKWave 開啟後可觀察 `replay`、`out_valid`、`out_rgb` 與 `done`。

```sh
iverilog -g2005 -s tb_analyze -o analyze.vvp -y rtl tb/tb_analyze.v
vvp analyze.vvp

iverilog -g2005 -s tb_map -o map.vvp -y rtl tb/tb_map.v
vvp map.vvp
```

下列測試以 `CFVT_STUB` 模擬 CNNTransformer 接收端，檢查像素傳輸、`busy` 與 `done`。實際的 CNNTransformer 模型未包含在專案中，這項測試不執行分類。

```sh
iverilog -g2005 -DCFVT_STUB -s tb_f0_cfvt -o wrapper.vvp -y rtl tb/tb_f0_cfvt.v
vvp wrapper.vvp
```

</details>
