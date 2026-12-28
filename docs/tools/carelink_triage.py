#!/usr/bin/env python3
"""غياب عيادات الفرز لكير لينك — جهاز البيت، يشغّله opd_upload.py بعد رفع المؤشرات (28 ديسمبر 2026، قرار خالد).

الاستخدام:
    python3 carelink_triage.py <YYYY-MM-DD> --auto [--dry]       ← ملفات موعد_تحميل/<التاريخ>/ فقط
    python3 carelink_triage.py <YYYY-MM-DD> --backfill [--dry]   ← كل مجلدات موعد_تحميل الموجودة (مرة وحدة)

- يقرأ ملفات «تحميل القائمة» للمواعيد (اللي فيها عمود «اسم التخصص»: بحث ب4 وب5).
- يأخذ فقط: العيادة اسمها فيه «فرز»، والحالة «لم يحضر»، وتاريخ الموعد قبل التاريخ المعطى.
- يرفع لجدول المنصة opd_cl_triage_ns عبر دالة carelink (clTriImport بمفتاح x-import-key). الموجود ما يتكرر ولا يتغيّر.
- يطبع سطراً واحداً بالأرقام فقط: CARETRI OK added=X existing=Y sent=Z أو CARETRI FAIL ... (بدون بيانات مرضى).
"""
import glob
import json
import os
import re
import sys
import urllib.error
import urllib.request

import pandas as pd

HERE = os.path.dirname(os.path.abspath(__file__))
DL = os.path.dirname(HERE)
URL = "https://omugonzzrulsdpnycact.supabase.co/functions/v1/carelink"
PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs"
NEED = {"رقم الموعد": "id", "تاريخ الموعد بالميلادي": "date", "وقت بداية الموعد": "time", "اسم التخصص": "clinic",
        "اسم الطبيب": "doctor", "اسم المراجع": "name", "رقم هوية المراجع": "nid", "رقم التواصل للمراجع": "mobile", "حالة الموعد": "status"}


def fail(msg):
    print("CARETRI FAIL " + str(msg)[:200])
    sys.exit(1)


def load(files, before):
    out = []
    for f in files:
        try:
            d = pd.read_excel(f, dtype=str)
        except Exception:
            continue
        d.columns = [str(c).strip() for c in d.columns]
        if any(c not in d.columns for c in NEED):
            continue
        d = d[d["اسم التخصص"].fillna("").str.contains("فرز") & d["حالة الموعد"].fillna("").str.contains("لم يحضر")]
        d = d[d["تاريخ الموعد بالميلادي"].fillna("").str[:10] < before]
        x = d[list(NEED)].copy()
        x.columns = list(NEED.values())
        out.append(x.fillna("").apply(lambda s: s.astype(str).str.replace(r"\s+", " ", regex=True).str.strip()))
    return pd.concat(out, ignore_index=True) if out else pd.DataFrame(columns=list(NEED.values()))


def main():
    a = [x for x in sys.argv[1:] if not x.startswith("--")]
    dry, auto, back = "--dry" in sys.argv, "--auto" in sys.argv, "--backfill" in sys.argv
    if not a or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", a[0]) or not (auto or back):
        fail("usage: carelink_triage.py YYYY-MM-DD (--auto | --backfill) [--dry]")
    root = os.path.join(DL, "موعد_تحميل")
    files = sorted(glob.glob(os.path.join(root, "*" if back else a[0], "*appts*.xlsx")))
    if not files:
        fail("ما فيه ملفات موعد لهذا اليوم")
    d = load(files, a[0])
    d = d[d["id"].str.fullmatch(r"\d+")].drop_duplicates("id", keep="last")
    d["date"] = d["date"].str[:10]
    rows = d.drop(columns=["status"]).to_dict("records")
    if dry:
        print("CARETRI DRY rows=%d clinics=%d days=%d files=%d" % (len(rows), d["clinic"].nunique(), d["date"].nunique(), len(files)))
        return
    if not rows:
        print("CARETRI OK added=0 existing=0 sent=0")
        return
    with open(os.path.join(HERE, "overdue_key.txt"), encoding="utf-8") as f:
        key = f.read().strip()
    req = urllib.request.Request(URL, data=json.dumps({"action": "clTriImport", "file": {"rows": rows}}, ensure_ascii=False).encode("utf-8"), method="POST",
                                 headers={"Content-Type": "application/json", "apikey": PUBLIC_KEY, "x-import-key": key})
    try:
        with urllib.request.urlopen(req, timeout=150) as r:
            res = json.loads(r.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        try:
            res = json.loads(e.read().decode("utf-8"))
        except ValueError:
            fail("http %s" % e.code)
    except (urllib.error.URLError, TimeoutError, ValueError) as e:
        fail("network: %s" % type(e).__name__)
    if not res.get("ok"):
        fail(res.get("error"))
    r = res.get("data") or {}
    print("CARETRI OK added=%s existing=%s sent=%d" % (r.get("added"), r.get("existing"), len(rows)))


if __name__ == "__main__":
    main()
