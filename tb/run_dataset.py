"""Run the two-pass Verilog core on the supplied image pairs using Icarus Verilog."""
import argparse
import csv
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from PIL import Image, ImageChops


ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "dataset"
OUT = ROOT / "sim_results"


def run(cmd, work):
    # A short, private temporary path and a real stdin pipe also work on Windows.
    env = dict(os.environ, TEMP=str(work), TMP=str(work), TMPDIR=str(work))
    result = subprocess.run(cmd, cwd=work, env=env, input=b"", stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=300)
    log = result.stdout.decode(errors="replace")
    if result.returncode or "FAIL" in log:
        raise RuntimeError(" ".join(map(str, cmd)) + "\n" + log)
    return log


def write_hex(path, image):
    digits = image.tobytes().hex().encode("ascii")
    words = bytearray(b"000000\n" * (len(digits) // 6))
    for i in range(6):
        words[i::7] = digits[i::6]
    path.write_bytes(words)


def simulate(row, work):
    key = row["id"]
    frame = work / key
    frame.mkdir()
    w, h = int(row["width"]), int(row["height"])
    with Image.open(DATA / "hazy" / (key + ".jpg")) as src:
        hazy = src.convert("RGB")
    with Image.open(DATA / "gt" / (key + ".png")) as src:
        gt = src.convert("RGB")
    if hazy.size != (w, h) or gt.size != (w, h):
        raise ValueError(f"{key}: expected a pair of {w} x {h} images")
    write_hex(frame / "input.hex", hazy)
    write_hex(frame / "gt.hex", gt)
    log = run(["vvp", "../core.vvp", f"+W={w}", f"+H={h}"], frame)
    status = re.search(r"PASS DATASET pixels=(\d+) sse=(\d+) cycles=(\d+)", log)
    if not status:
        raise RuntimeError(f"{key}: missing simulation result\n{log}")
    pixels, sse, cycles = map(int, status.groups())
    raw = bytes.fromhex((frame / "output.hex").read_text(encoding="ascii"))
    if pixels != w*h or len(raw) != 3*pixels or cycles != 2*pixels+70:
        raise ValueError(f"{key}: unexpected output length or latency")
    result = Image.frombytes("RGB", (w, h), raw)
    # Independently check the Verilog SSE against the exported RGB values.
    histogram = ImageChops.difference(result, gt).histogram()
    if sum(n*(i % 256)**2 for i, n in enumerate(histogram)) != sse:
        raise RuntimeError(f"{key}: exported RGB values disagree with the testbench SSE")
    if sse != int(row["rtl_sse"]):
        raise RuntimeError(f"{key}: RGB SSE {sse} differs from the archived RTL result "
                           f"{row['rtl_sse']}. Check the RTL and the decoded input pixels.")
    psnr = 10*math.log10(255**2 * 3*pixels / sse) if sse else math.inf
    result.save(OUT / (key + ".png"))
    for name in ("input.hex", "gt.hex", "output.hex"):
        (frame / name).unlink()
    return key, pixels, cycles, sse, psnr


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--id", help="run one image, e.g. 0004 (default: all 80)")
    parser.add_argument("--jobs", type=int, default=1, help="parallel simulations")
    args = parser.parse_args()
    if not 1 <= args.jobs <= 32:
        parser.error("--jobs must be between 1 and 32")
    for program in ("iverilog", "vvp"):
        if not shutil.which(program):
            parser.error(f"Install Icarus Verilog and add {program} to PATH")
    with (DATA / "reference.csv").open(encoding="ascii", newline="") as f:
        rows = list(csv.DictReader(f))
    ids = {r["id"] for r in rows}
    if len(rows) != 80 or len(ids) != 80 or any(not re.fullmatch("[0-9]{4}", k) for k in ids):
        parser.error("expected 80 distinct four-digit image IDs in reference.csv")
    if args.id is not None:
        rows = [r for r in rows if r["id"] == args.id]
        if not rows:
            parser.error("unknown image ID, see dataset/reference.csv")
    OUT.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as temp:
        work = Path(temp)
        run(["iverilog", "-g2005", "-s", "tb_dataset", "-o", "core.vvp",
             "-y", str(ROOT / "rtl"), str(ROOT / "tb" / "tb_dataset.v")], work)
        with ThreadPoolExecutor(max_workers=args.jobs) as pool:
            results = []
            for item in pool.map(lambda row: simulate(row, work), rows):
                results.append(item)
                print(f"[{len(results)}/{len(rows)}] {item[0]}  PSNR {item[4]:.4f} dB", flush=True)
    csv_path = OUT / (f"{args.id}.csv" if args.id else "scores.csv")
    with csv_path.open("w", newline="", encoding="ascii") as f:
        writer = csv.writer(f)
        writer.writerow(["id", "pixels", "cycles", "rtl_sse", "psnr_db"])
        writer.writerows(results)
    mean = math.fsum(r[4] for r in results)/len(results)
    print(f"PASS frames={len(results)} pixels={sum(r[1] for r in results)} mean PSNR={mean:.4f} dB")
    print(f"Output: {OUT}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as error:
        sys.exit(str(error))
