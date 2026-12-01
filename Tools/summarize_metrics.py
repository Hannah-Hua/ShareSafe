#!/usr/bin/env python3
"""整理 ShareSafe 的 metrics CSV:每次執行的 OCR 時間,以及 OCR 以外(Detector + Compositor)的時間。

用法:python3 Tools/summarize_metrics.py [CSV 資料夾]
預設讀 ~/Library/Application Support/ShareSafe/metrics-*.csv。
只處理有 width/height 欄位的新格式;跳過第一幀(暖機)和 OCR 失敗的行(total_ms = 0)。
"""

import csv
import statistics
import sys
from pathlib import Path


def percentile(values, p):
    values = sorted(values)
    return values[min(len(values) - 1, round(p / 100 * (len(values) - 1)))]


def summarize(path):
    with open(path, newline="") as f:
        rows = list(csv.DictReader(f))
    if not rows or "width" not in rows[0]:
        return None
    rows = [r for r in rows[1:] if float(r["total_ms"]) > 0]
    if len(rows) < 5:
        return None
    ocr = [float(r["ocr_ms"]) for r in rows]
    total = [float(r["total_ms"]) for r in rows]
    rest = [t - o for t, o in zip(total, ocr)]
    masks = [int(r["masks"]) for r in rows]
    return {
        "file": path.name,
        "size": f'{rows[0]["width"]}x{rows[0]["height"]}',
        "frames": len(rows),
        "masks_median": statistics.median(masks),
        "masks_max": max(masks),
        "ocr_median": statistics.median(ocr),
        "rest_median": statistics.median(rest),
        "rest_p95": percentile(rest, 95),
        "rest_max": max(rest),
        "rest_share": statistics.median(rest) / statistics.median(total) * 100,
        "fps": 1000 / statistics.median(total),
    }


def main():
    folder = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / "Library/Application Support/ShareSafe"
    results = [s for p in sorted(folder.glob("metrics-*.csv")) if (s := summarize(p))]
    if not results:
        print(f"{folder} 裡沒有可用的 CSV(需要有 width 欄位、至少 5 幀)")
        return
    print("檔案                               解析度      幀數  遮蔽框(中位/最大)  OCR中位  OCR以外 中位/p95/最大      佔比    fps")
    for s in results:
        print(f'{s["file"]:<34} {s["size"]:<11} {s["frames"]:>4}  {s["masks_median"]:>6.0f} / {s["masks_max"]:<6}'
              f'  {s["ocr_median"]:>6.1f}  {s["rest_median"]:>6.1f} / {s["rest_p95"]:>5.1f} / {s["rest_max"]:>5.1f} ms'
              f'  {s["rest_share"]:>4.1f}%  {s["fps"]:>4.1f}')


if __name__ == "__main__":
    main()
