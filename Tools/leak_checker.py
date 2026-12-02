#!/usr/bin/env python3
"""ShareSafe 洩漏檢查器。

把「觀眾端看到的畫面」(錄影或圖片資料夾)逐格 OCR,再和答案清單比對,
只要任何一格還認得出敏感字串,就記為一次洩漏。

用法:
  python3 Tools/leak_checker.py recording.mov
  python3 Tools/leak_checker.py recording.mp4 --fps 10 --truth Tools/out/ground_truth.json
  python3 Tools/leak_checker.py frames_dir/            # 已經切好的 png/jpg 資料夾

  # 校準檢查器本身(重要):對「沒有遮蔽的來源視窗錄影」跑一次,
  # 看檢查器自己能讀出多少敏感字串(= 檢查器的能力上限),才知道「0 洩漏」有多可信
  python3 Tools/leak_checker.py source_recording.mov --label baseline

輸出(Tools/out/leak_report/<label>/):
  summary.md      彙總(洩漏格數、各類別、洩漏時間區段、誤遮估計)
  leaks.csv       每一筆洩漏:第幾格、時間、類別、字串、該行文字
  leak_frames/    有洩漏的那幾格原圖(當證據)

只用標準函式庫;需要 ffmpeg(切幀)與 swiftc(編譯 Tools/vision_ocr.swift)。
"""
import argparse
import csv
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
IMAGE_EXT = {".png", ".jpg", ".jpeg"}

FULL_TO_HALF = str.maketrans("０１２３４５６７８９－＋＠", "0123456789-+@")
OCR_CONFUSABLE = str.maketrans({"O": "0", "o": "0", "l": "1", "I": "1", "|": "1"})


# ---------------------------------------------------------------- 切幀與 OCR

def extract_frames(video, fps, frames_dir):
    if not shutil.which("ffmpeg"):
        sys.exit("找不到 ffmpeg,請先安裝: brew install ffmpeg")
    frames_dir.mkdir(parents=True, exist_ok=True)
    for old in frames_dir.glob("*.png"):
        old.unlink()
    cmd = ["ffmpeg", "-loglevel", "error", "-i", str(video), "-vf", f"fps={fps}",
           str(frames_dir / "%05d.png")]
    subprocess.run(cmd, check=True)
    return sorted(frames_dir.glob("*.png"))


def build_vision_tool(work):
    exe = work / "vision_ocr"
    src = TOOLS / "vision_ocr.swift"
    if exe.exists() and exe.stat().st_mtime >= src.stat().st_mtime:
        return exe
    if not shutil.which("swiftc"):
        sys.exit("找不到 swiftc,請先安裝 Xcode 或 Command Line Tools")
    print("編譯 vision_ocr ...", flush=True)
    subprocess.run(["swiftc", "-O", str(src), "-o", str(exe)], check=True)
    return exe


def ocr_vision(images, work):
    exe = build_vision_tool(work)
    result = {}
    batch = 40
    for i in range(0, len(images), batch):
        chunk = images[i:i + batch]
        out = subprocess.run([str(exe), *map(str, chunk)], capture_output=True, text=True, check=True).stdout
        for line in out.splitlines():
            obj = json.loads(line)
            result[Path(obj["file"]).name] = [l["text"] for l in obj.get("lines", [])]
        print(f"  OCR {min(i + batch, len(images))}/{len(images)}", flush=True)
    return result


def ocr_tesseract(images, _work):
    if not shutil.which("tesseract"):
        sys.exit("找不到 tesseract,請先安裝: brew install tesseract tesseract-lang")
    result = {}
    for n, img in enumerate(images, 1):
        out = subprocess.run(["tesseract", str(img), "-", "-l", "chi_tra+eng", "--psm", "6"],
                             capture_output=True, text=True).stdout
        result[img.name] = [l for l in out.splitlines() if l.strip()]
        if n % 20 == 0:
            print(f"  OCR {n}/{len(images)}", flush=True)
    return result


# ---------------------------------------------------------------- 比對

def digits_only(s):
    s = s.translate(FULL_TO_HALF).translate(OCR_CONFUSABLE)
    return re.sub(r"\D", "", s)


def norm_text(s):
    return s.translate(FULL_TO_HALF).lower()


# 沒有答案清單、或答案清單沒涵蓋時的通用規則(與主程式 Detector 刻意分開寫,維持獨立)
GENERIC = [
    ("email", re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+")),
    ("nationalID", re.compile(r"(?<![A-Za-z])[A-Z][12]\d{8}(?!\d)")),
]


def load_truth(path, kinds):
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    items = [i for i in data["items"] if i["kind"] in kinds]
    # 去重,避免同一個字串重複比對
    seen, uniq = set(), []
    for i in items:
        key = (i["kind"], i["normalized"])
        if key not in seen:
            seen.add(key)
            uniq.append(i)
    return uniq, data.get("decoys", [])


def check_line(line, truth_items):
    """回傳這一行中洩漏的 [(kind, value)]。"""
    hits = []
    low = norm_text(line)
    digits = digits_only(line)
    for it in truth_items:
        k, n = it["kind"], it["normalized"]
        if k == "phone":
            # 答案清單把 +886 9xx 正規化成 09xx,畫面上則可能是 886 9xx,兩種都要比
            variants = {n}
            if n.startswith("0"):
                variants.add("886" + n[1:])
            if len(n) >= 8 and any(v in digits for v in variants):
                hits.append((k, it["value"]))
        elif k == "nationalID":
            if n.lower() in low.replace(" ", ""):
                hits.append((k, it["value"]))
        elif k == "money":
            # 答案 normalized = "nt$" + 數字;畫面上有逗號、空白,OCR 可能把 $ 讀成 S 或 5
            compact = re.sub(r"[\s,]", "", low)
            if re.search(r"nt[$s5]" + re.escape(n[3:]) + r"(?!\d)", compact):
                hits.append((k, it["value"]))
        elif n.lower() in low:
            hits.append((k, it["value"]))
    return hits


def check_generic(line, enabled):
    hits = []
    for kind, rx in GENERIC:
        if kind in enabled:
            for m in rx.finditer(line.translate(FULL_TO_HALF)):
                hits.append((kind, m.group(0)))
    return hits


def decoy_visible(line, decoys):
    low = norm_text(line)
    return {d["value"] for d in decoys if d["value"].lower() in low}


# ---------------------------------------------------------------- 主流程

def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("input", help="錄影檔,或已切好的圖片資料夾")
    p.add_argument("--truth", default=str(TOOLS / "out" / "ground_truth.json"), help="答案清單")
    p.add_argument("--fps", type=float, default=10, help="切幀頻率(錄影檔才有效)")
    p.add_argument("--engine", choices=["vision", "tesseract"], default="vision")
    p.add_argument("--kinds", default="email,phone,nationalID,keyword",
                   help="要檢查的類別,逗號分隔;可加 name(中文姓名 OCR 較不穩,預設不含)、money(需用 generate_test_data.py --money-sensitive 產生答案)")
    p.add_argument("--label", default=None, help="報告資料夾名稱(預設用輸入檔名)")
    p.add_argument("--out", default=str(TOOLS / "out" / "leak_report"))
    a = p.parse_args()

    src = Path(a.input)
    if not src.exists():
        sys.exit(f"找不到 {src}")
    label = a.label or src.stem
    report_dir = Path(a.out) / label
    report_dir.mkdir(parents=True, exist_ok=True)
    kinds = set(a.kinds.split(","))

    if not Path(a.truth).exists():
        sys.exit(f"找不到答案清單 {a.truth};請先執行 generate_test_data.py")
    truth_items, decoys = load_truth(a.truth, kinds)
    print(f"答案清單: {len(truth_items)} 筆要檢查的敏感字串({', '.join(sorted(kinds))})")

    # 1. 取得每一格圖片
    if src.is_dir():
        images = sorted(p for p in src.iterdir() if p.suffix.lower() in IMAGE_EXT)
        fps = a.fps  # 資料夾輸入時,時間只是估計值
    else:
        print(f"切幀 {src.name} @ {a.fps} fps ...", flush=True)
        images = extract_frames(src, a.fps, report_dir / "frames")
        fps = a.fps
    if not images:
        sys.exit("沒有任何畫面可以檢查")
    print(f"共 {len(images)} 格,開始 OCR ({a.engine}) ...", flush=True)

    # 2. OCR
    ocr = (ocr_vision if a.engine == "vision" else ocr_tesseract)(images, report_dir)

    # 3. 比對
    leaks = []                       # (frame_idx, time, kind, value, line)
    leak_frames = set()
    by_kind, leaked_values = {}, {}
    decoys_seen = set()
    for idx, img in enumerate(images):
        t = idx / fps
        frame_hit = False
        for line in ocr.get(img.name, []):
            found = check_line(line, truth_items) + check_generic(line, kinds)
            for kind, value in dict.fromkeys(found):
                leaks.append((idx + 1, t, kind, value, line))
                by_kind[kind] = by_kind.get(kind, 0) + 1
                leaked_values.setdefault(value, []).append(idx + 1)
                frame_hit = True
            decoys_seen |= decoy_visible(line, decoys)
        if frame_hit:
            leak_frames.add(idx + 1)

    # 4. 輸出
    with open(report_dir / "leaks.csv", "w", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        w.writerow(["frame", "time_s", "kind", "value", "ocr_line"])
        for row in leaks:
            w.writerow([row[0], f"{row[1]:.2f}", row[2], row[3], row[4]])

    evidence = report_dir / "leak_frames"
    evidence.mkdir(exist_ok=True)
    for old in evidence.iterdir():
        old.unlink()
    for n in sorted(leak_frames)[:200]:
        shutil.copy(images[n - 1], evidence / images[n - 1].name)

    # 洩漏時間區段(連續的洩漏格合併)
    segments, start, prev = [], None, None
    for n in sorted(leak_frames):
        if start is None:
            start = prev = n
        elif n == prev + 1:
            prev = n
        else:
            segments.append((start, prev)); start = prev = n
    if start is not None:
        segments.append((start, prev))

    total = len(images)
    lines = [
        f"# 洩漏檢查報告:{label}", "",
        f"- 輸入:`{src}`",
        f"- OCR 引擎:{a.engine};切幀 {fps} fps;共檢查 **{total}** 格",
        f"- 有洩漏的格數:**{len(leak_frames)}** / {total}({len(leak_frames) / total:.1%})",
        f"- 洩漏事件總數:{len(leaks)};不同的洩漏字串:{len(leaked_values)}", "",
        "## 各類別洩漏次數", "",
    ]
    lines += [f"- {k}: {v}" for k, v in sorted(by_kind.items(), key=lambda kv: -kv[1])] or ["- (無)"]
    lines += ["", "## 洩漏時間區段", ""]
    lines += [f"- 第 {s}–{e} 格({(s - 1) / fps:.1f}s – {e / fps:.1f}s,約 {(e - s + 1) / fps:.1f}s)"
              for s, e in segments] or ["- (無)"]
    lines += ["", "## 誤遮估計", "",
              f"- 畫面中仍清楚可見的「不該遮」誘餌:{len(decoys_seen)} 種",
              "  (誘餌出現越多,代表遮蔽越準;這只是粗略指標,精確誤遮率請用人工標註)", "",
              "## 解讀提醒", "",
              "- **洩漏 0 不等於安全**:要先用 `--label baseline` 對未遮蔽的來源錄影跑一次,",
              "  確認檢查器自己讀得出這些字串,否則可能只是檢查器看不到。",
              "- 錄影壓縮與解析度會影響 OCR;錄影越模糊,洩漏數越會被低估。",
              "- 中文姓名預設不檢查(OCR 較不穩);需要時加 `--kinds ...,name`。"]
    (report_dir / "summary.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

    print("\n" + "\n".join(lines))
    print(f"\n完整報告: {report_dir / 'summary.md'}")


if __name__ == "__main__":
    main()
