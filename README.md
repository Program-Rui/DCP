# Image Dehazing Hardware Based on the Dark Channel Prior

本專案以 Verilog 實作暗通道先驗（DCP）影像除霧電路。電路先從各個 32 × 32 區塊的最小值估算霧量，再查表取得增益。第二次讀取同一張影像時，電路同步調整 R、G、B 三個通道，每個時脈週期可輸出一個像素。

以資料集全部 80 張影像進行 RTL 模擬，平均 PSNR 為 **25.81 dB**。

## Top-Level Architecture

![dcp_top 頂層架構，包含 dcp_analyze、dcp_gain、dcp_map 與影像重讀控制電路](docs/dcp_top.svg)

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
