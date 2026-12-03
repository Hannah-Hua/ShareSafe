#!/usr/bin/env python3
"""ShareSafe 測試資料產生器(全部為虛構資料)。

用法:
  python3 Tools/generate_test_data.py all                 # 產生 Excel + log + 答案清單
  python3 Tools/generate_test_data.py excel --rows 5000   # 只產生 Excel (需要 openpyxl)
  python3 Tools/generate_test_data.py log --lines 300     # 只產生終端機 log 檔
  python3 Tools/generate_test_data.py stream --rate 2     # 在終端機持續印出含個資的 log

輸出預設在 Tools/out/:
  customers.xlsx        兩個工作表(客戶名單、訂單),第一列凍結,用來測捲動與切換分頁
  terminal_log.txt      固定內容的 log,可用 `cat` 或 `tail -f` 播放
  ground_truth.json     「哪些字串是敏感的」答案清單(算漏遮率、給洩漏檢查器用)
  keywords.txt          要加到 ShareSafe 設定頁「自訂關鍵字」的詞(一行一個)

相同 --seed 會產生完全相同的資料,方便每次改完程式碼後重測、比較結果。
所有 Email 使用保留網域(example.*),身分證字號為隨機編造且不檢查碼,電話為隨機號碼。
"""
import argparse
import json
import random
import re
import string
import sys
import time
from datetime import datetime, timedelta
from pathlib import Path

# ---------------------------------------------------------------- 假資料素材

SURNAMES = list("王李張劉陳楊黃趙吳周徐孫馬朱胡郭何林羅高鄭梁謝宋唐許")
GIVEN = ["小明", "美華", "大文", "雅婷", "志豪", "淑芬", "家豪", "怡君", "俊宏", "佩珊",
         "建國", "宜庭", "承翰", "欣怡", "冠宇", "佳穎", "柏翰", "詩涵", "宗翰", "筱涵"]
ROMAN_FIRST = ["xiaoming", "meihua", "david", "yating", "zhihao", "shufen", "jiahao",
               "yijun", "junhong", "peishan", "jason", "emily", "kevin", "grace"]
ROMAN_LAST = ["wang", "lee", "chen", "lin", "chang", "huang", "wu", "chou", "hsu", "liu"]
DOMAINS = ["example.com", "example.org", "example.net", "example.co.uk"]
COMPANIES = ["台灣範例科技股份有限公司", "星辰數位有限公司", "遠景資訊股份有限公司",
             "晨曦網路股份有限公司", "北辰顧問有限公司"]
PROJECTS = ["Project-Falcon", "Project-Orion", "Atlas-DB", "Helios-API", "Nebula-ETL"]
LANDLINE_AREAS = [("02", 8), ("03", 7), ("04", 8), ("06", 7), ("07", 7)]

FULLWIDTH = str.maketrans("0123456789-", "０１２３４５６７８９－")


class Truth:
    """收集「哪些字串是敏感的」與「哪些是不該遮的誘餌」。"""

    def __init__(self, money_sensitive=False):
        self.items = []
        self.decoys = []
        # True:金額算敏感(App 開了「金額」字典時用),答案清單記成 money;False:金額是不該遮的誘餌
        self.money_sensitive = money_sensitive

    def add(self, kind, value, normalized, source):
        self.items.append({"kind": kind, "value": value, "normalized": normalized, "source": source})

    def decoy(self, value, source):
        self.decoys.append({"value": value, "source": source})

    def price(self, value, source):
        """金額:依 money_sensitive 記成敏感(normalized = nt$ + 純數字)或誘餌。"""
        if self.money_sensitive:
            self.add("money", value, "nt$" + re.sub(r"\D", "", value), source)
        else:
            self.decoy(value, source)


# ---------------------------------------------------------------- 單項產生器

def digits(rng, n):
    return "".join(rng.choice(string.digits) for _ in range(n))


def make_mobile(rng, hard=False):
    d = "09" + digits(rng, 8)
    style = rng.choice(["dash", "space", "plain", "intl"])
    if style == "dash":
        text = f"{d[:4]}-{d[4:7]}-{d[7:]}"
    elif style == "space":
        text = f"{d[:4]} {d[4:7]} {d[7:]}"
    elif style == "plain":
        text = d
    else:
        text = f"+886 {d[1:4]} {d[4:7]} {d[7:]}"
    if hard and rng.random() < 0.3:
        # 困難格式:全形數字,或帶有 OCR 常混淆的字母(O/l)
        if rng.random() < 0.5:
            text = text.translate(FULLWIDTH)
        else:
            text = text.replace("0", "O", 1) if style != "intl" else text
    return text, d  # (顯示文字, 正規化=純數字,+886 已換回 0)


def make_landline(rng):
    area, n = rng.choice(LANDLINE_AREAS)
    body = digits(rng, n)
    if rng.random() < 0.5:
        text = f"{area}-{body}"
    else:
        text = f"{area}-{body[:len(body)//2]}-{body[len(body)//2:]}"
    return text, area + body


def make_national_id(rng):
    return rng.choice(string.ascii_uppercase) + rng.choice("12") + digits(rng, 8)


def make_name(rng):
    return rng.choice(SURNAMES) + rng.choice(GIVEN)


def make_email(rng):
    first, last = rng.choice(ROMAN_FIRST), rng.choice(ROMAN_LAST)
    style = rng.choice(["dot", "underscore", "plus", "short"])
    if style == "dot":
        local = f"{first}.{last}"
    elif style == "underscore":
        local = f"{first}_{last}"
    elif style == "plus":
        local = f"{first}.{last}+work"
    else:
        local = f"{first[0]}{last}{rng.randint(1, 99)}"
    return f"{local}@{rng.choice(DOMAINS)}"


def make_decoys(rng):
    """看起來像數字但不該被遮的內容(測誤遮)。"""
    return {
        "date": (datetime(2026, 1, 1) + timedelta(days=rng.randint(0, 330))).strftime("%Y-%m-%d"),
        "price": f"NT$ {rng.randint(100, 99999):,}",
        "version": f"v{rng.randint(1, 4)}.{rng.randint(0, 9)}.{rng.randint(0, 9)}",
        "percent": f"{rng.randint(1, 100)}%",
    }


# ---------------------------------------------------------------- Excel

def build_excel(path, rows, seed, font_size, hard, truth):
    try:
        from openpyxl import Workbook
        from openpyxl.styles import Font
    except ImportError:
        sys.exit("缺少 openpyxl,請先執行: pip3 install openpyxl")

    rng = random.Random(seed)
    wb = Workbook()
    ws = wb.active
    ws.title = "客戶名單"
    header = ["編號", "姓名", "Email", "手機", "市話", "身分證字號", "公司", "專案代號", "金額", "建立日期", "版本", "完成度"]
    ws.append(header)
    ws.freeze_panes = "A2"  # 凍結表頭,測「固定表頭 + 捲動」
    for r in range(2, rows + 2):
        name, email = make_name(rng), make_email(rng)
        mob_text, mob_norm = make_mobile(rng, hard)
        tel_text, tel_norm = make_landline(rng)
        nid = make_national_id(rng)
        project = rng.choice(PROJECTS)
        decoy = make_decoys(rng)
        ws.append([f"C{r - 1:05d}", name, email, mob_text, tel_text, nid,
                   rng.choice(COMPANIES), project,
                   decoy["price"], decoy["date"], decoy["version"], decoy["percent"]])
        src = f"客戶名單!row{r}"
        truth.add("name", name, name, src)
        truth.add("email", email, email.lower(), src)
        truth.add("phone", mob_text, mob_norm, src)
        truth.add("phone", tel_text, tel_norm, src)
        truth.add("nationalID", nid, nid, src)
        truth.add("keyword", project, project.lower(), src)
        truth.price(decoy["price"], src)
        for k in ("date", "version", "percent"):
            truth.decoy(decoy[k], src)

    for col, width in zip("ABCDEFGHIJKL", [10, 10, 34, 18, 16, 14, 26, 18, 14, 12, 8, 8]):
        ws.column_dimensions[col].width = width
    for row in ws.iter_rows():
        for cell in row:
            cell.font = Font(size=font_size)

    # 第二個工作表:測「切換分頁」(整頁內容瞬間改變)
    ws2 = wb.create_sheet("訂單")
    ws2.append(["訂單編號", "聯絡人", "聯絡電話", "聯絡 Email", "狀態"])
    ws2.freeze_panes = "A2"
    for i in range(1, min(rows, 500) + 1):
        name, email = make_name(rng), make_email(rng)
        mob_text, mob_norm = make_mobile(rng, hard)
        ws2.append([f"ORD-{i:05d}", name, mob_text, email, rng.choice(["已出貨", "處理中", "已取消"])])
        src = f"訂單!row{i + 1}"
        truth.add("name", name, name, src)
        truth.add("phone", mob_text, mob_norm, src)
        truth.add("email", email, email.lower(), src)
    for row in ws2.iter_rows():
        for cell in row:
            cell.font = Font(size=font_size)
    wb.save(path)


# ---------------------------------------------------------------- 終端機 log

def make_log_lines(count, seed, truth, start=None, hard=False):
    rng = random.Random(seed)
    ts = start or datetime(2026, 11, 25, 9, 0, 0)
    lines = []
    for i in range(1, count + 1):
        ts += timedelta(seconds=rng.randint(1, 5))
        stamp = ts.strftime("%H:%M:%S")
        src = f"log:line{i}"
        kind = rng.choice(["login", "sms", "kyc", "deploy", "payment", "plain", "contact"])
        if kind == "login":
            email = make_email(rng)
            lines.append(f"[{stamp}] INFO  login ok user={email} ip=10.0.{rng.randint(0, 9)}.{rng.randint(1, 254)}")
            truth.add("email", email, email.lower(), src)
        elif kind == "sms":
            text, norm = make_mobile(rng, hard)
            lines.append(f"[{stamp}] WARN  sms sent to {text} (order #{rng.randint(1000, 9999)})")
            truth.add("phone", text, norm, src)
        elif kind == "kyc":
            nid, name = make_national_id(rng), make_name(rng)
            lines.append(f"[{stamp}] INFO  kyc id={nid} name={name} status=verified")
            truth.add("nationalID", nid, nid, src)
            truth.add("name", name, name, src)
        elif kind == "deploy":
            project = rng.choice(PROJECTS)
            d = make_decoys(rng)
            lines.append(f"[{stamp}] INFO  deploy {project} {d['version']} ok in {rng.uniform(5, 60):.1f}s")
            truth.add("keyword", project, project.lower(), src)
            truth.decoy(d["version"], src)
        elif kind == "payment":
            d = make_decoys(rng)
            lines.append(f"[{stamp}] INFO  payment {d['price']} date={d['date']} progress={d['percent']}")
            truth.price(d["price"], src)
            for k in ("date", "percent"):
                truth.decoy(d[k], src)
        elif kind == "contact":
            name, (tel, norm) = make_name(rng), make_landline(rng)
            lines.append(f"[{stamp}] DEBUG contact {name} {tel} {rng.choice(COMPANIES)}")
            truth.add("name", name, name, src)
            truth.add("phone", tel, norm, src)
        else:
            d = make_decoys(rng)
            lines.append(f"[{stamp}] DEBUG cache hit ratio={d['percent']} build={d['version']}")
            truth.decoy(d["percent"], src)
            truth.decoy(d["version"], src)
    return lines


# ---------------------------------------------------------------- 輸出

def write_truth(out, truth, seed):
    path = out / "ground_truth.json"
    path.write_text(json.dumps({"seed": seed, "items": truth.items, "decoys": truth.decoys},
                               ensure_ascii=False, indent=1), encoding="utf-8")
    return path


def write_keywords(out):
    path = out / "keywords.txt"
    path.write_text(", ".join(PROJECTS + [c for c in COMPANIES[:1]]) + "\n", encoding="utf-8")
    return path


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("command", nargs="?", default="all", choices=["all", "excel", "log", "stream"])
    p.add_argument("--out", default=str(Path(__file__).parent / "out"), help="輸出資料夾")
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--rows", type=int, default=2000, help="Excel 列數")
    p.add_argument("--lines", type=int, default=300, help="log 行數")
    p.add_argument("--font-size", type=int, default=12, help="Excel 字級(測不同字級)")
    p.add_argument("--hard", action="store_true", help="加入困難格式(全形數字、O/0 混淆)")
    p.add_argument("--money-sensitive", action="store_true",
                   help="金額(NT$ 1,234)記成敏感答案(kind=money)而不是誘餌;App 開了「金額」字典時用,檢查器加 --kinds ...,money")
    p.add_argument("--rate", type=float, default=2.0, help="stream 每秒行數")
    p.add_argument("--count", type=int, default=200, help="stream 總行數")
    a = p.parse_args()

    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    truth = Truth(a.money_sensitive)

    if a.command in ("all", "excel"):
        build_excel(out / "customers.xlsx", a.rows, a.seed, a.font_size, a.hard, truth)
        print(f"已產生 {out / 'customers.xlsx'}  ({a.rows} 列 + 訂單分頁)")

    if a.command in ("all", "log"):
        lines = make_log_lines(a.lines, a.seed, truth, hard=a.hard)
        (out / "terminal_log.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"已產生 {out / 'terminal_log.txt'}  ({a.lines} 行)")

    if a.command == "stream":
        truth = Truth(a.money_sensitive)
        lines = make_log_lines(a.count, a.seed, truth, start=datetime.now(), hard=a.hard)
        write_truth(out, truth, a.seed)  # 先寫答案,再慢慢印
        write_keywords(out)
        try:
            for line in lines:
                print(line, flush=True)
                time.sleep(1.0 / a.rate)
        except KeyboardInterrupt:
            pass
        return

    print(f"已產生 {write_truth(out, truth, a.seed)}  ({len(truth.items)} 筆敏感、{len(truth.decoys)} 筆誘餌)")
    print(f"已產生 {write_keywords(out)}  → 內容貼到 ShareSafe 的自訂關鍵字欄位")


if __name__ == "__main__":
    main()
