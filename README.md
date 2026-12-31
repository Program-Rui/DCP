# Image Dehazing Hardware Based on the Dark Channel Prior

This Verilog core removes haze from RGB images in two passes. The first pass estimates haze from a histogram of the minimum RGB values in 32 × 32 tiles. A lookup table converts that estimate into a single gain for the frame. The second pass applies the gain to all three channels in parallel, producing one pixel per clock.

## Dehazing Results

The core achieved a mean PSNR of **25.81 dB** across [80 image pairs](dataset). Each score compares the RTL output with the corresponding haze-free reference. The reported mean gives each image equal weight.

| Image | Hazy input | RTL output | Ground truth (GT) |
| :---: | :---: | :---: | :---: |
| 0001 | ![Hazy skyline](dataset/hazy/0001.jpg) | ![Dehazed skyline](docs/0001_rtl.png)<br>**25.75 dB** | ![Reference skyline](dataset/gt/0001.png) |
| 0004 | ![Hazy cityscape](dataset/hazy/0004.jpg) | ![Dehazed cityscape](docs/0004_rtl.png)<br>**35.18 dB** | ![Reference cityscape](dataset/gt/0004.png) |

The [hazy images](dataset/hazy) and [reference images](dataset/gt) share the same four-digit IDs. [reference.csv](dataset/reference.csv) lists the image dimensions and archived RTL error and PSNR for each pair.

## Top-Level Architecture

![The dcp_top datapath. The first pass estimates the frame gain. The second pass replays the original RGB pixels through dcp_map.](docs/dcp_top.svg)

## Dehazing Core Synthesis Results

| Metric | Result |
| --- | ---: |
| Process Technology | 16 nm (N16ADFP) |
| Combinational Cell Area | 1,635.55 |
| Sequential Cell Area | 1,027.26 |
| **Total Cell Area** | **2,662.81** |
| Clock Period | 3.00 ns |
| Operating Frequency | **333.33 MHz** |
| Worst Setup Slack | +0.07302 ns |
| Worst Hold Slack | 0.00000 ns |

These pre-layout results cover the dehazing core only (`FIXED=1`, `TABLE_MAP=0`). Design Compiler reported no setup or hold violations with a 2 ns I/O budget and 0.05 ns clock uncertainty. Areas use N16ADFP library units.

At 3 ns, the gate-level simulation matched the RTL on all **477,766 pixels** from images 0001 and 0084 and nine synthetic tests. Maximum-delay SDF annotation reported 0 errors and 83 warnings. Some negative timing limits could not be applied. Post-layout timing remains unverified.

## 本機執行方式

先安裝 Icarus Verilog，確認可以執行 `iverilog` 和 `vvp`。以下指令都在專案根目錄執行。

### 使用圖片資料集

安裝 Python 3 和 Pillow 後，先用 0004 測試單張圖片。

```sh
python -m pip install Pillow
python tb/run_dataset.py --id 0004
```

開啟 `sim_results/0004.png` 即可查看除霧結果，這張圖的 PSNR 約為 **35.18 dB**。要跑完全部 80 張，可同時執行 4 個模擬程序。

```sh
python tb/run_dataset.py --jobs 4
```

程式會把每組圖片轉成暫存的 RGB888 HEX 檔。`tb_dataset.v` 將有霧圖送進除霧核心兩次，無霧圖只用於計算誤差。輸出的 PNG 來自 RTL 的 `out_rgb`。逐張結果記錄在 `sim_results/scores.csv`，預期平均 PSNR 為 **25.81 dB**。

### 快速測試

只需 Icarus Verilog。測試程式會自行產生 9 組人工測資，檢查兩次影像輸入、每個輸出像素和結束訊號。

```sh
iverilog -g2005 -s tb_dcp -o sim.vvp -y rtl tb/tb_dcp.v
vvp sim.vvp
```

看到 `PASS DCP frames=9 checked=24016` 即表示 24,016 個像素全部通過。這項測試不讀取圖片，也不計算 PSNR。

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
