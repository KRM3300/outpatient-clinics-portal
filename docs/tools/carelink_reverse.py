#!/usr/bin/env python3
"""الإحالة العكسية لكير لينك — جهاز البيت، بعد تقرير العكسية في المهمة المسائية (27 ديسمبر 2026).

الاستخدام:
    python3 carelink_reverse.py <YYYY-MM-DD> <ملف ب2 الصادرة> [<ملف> ...] [--dry]
    python3 carelink_reverse.py <YYYY-MM-DD> --auto [--dry]   ← كل ملفات موعد_تحميل/<التاريخ>/ (يشغّله opd_upload.py)

- يقرأ ملفات «تحميل القائمة» للإحالات الصادرة (المستشفى ← المراكز الصحية) ويرفع لكل موعد:
  الاسم، الهوية، الجوال، العيادة المحيلة، المركز الصحي، تاريخ ووقت الموعد، الحالة، يوم الحجز.
- الصادرة فقط: نوع الموعد «إحالة»، المحيل «مستشفى»، والمحال إليها منشأة غير مستشفى الرس.
- الرفع لجدول المنصة opd_cl_reverse عبر دالة carelink (clRevImport بمفتاح x-import-key). الموجود يتحدّث موعده وحالته فقط.
- يطبع سطراً واحداً بالأرقام فقط: CAREREV OK added=X updated=Y sent=Z أو CAREREV FAIL ... (بدون بيانات مرضى).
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
HOSP = "مستشفى الرس العام"
URL = "https://omugonzzrulsdpnycact.supabase.co/functions/v1/carelink"
PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs"
NEED = {"رقم الموعد": "id", "يوم الحجز": "bookDay", "اسم المراجع": "name", "رقم هوية المراجع": "nid", "رقم التواصل للمراجع": "mobile",
        "التخصص المحال منه": "fromSpec", "اسم المنشأة المُحال إليها": "center", "تاريخ الموعد بالميلادي": "date",
        "وقت بداية الموعد": "time", "حالة الموعد": "status"}


def fail(msg):
    print("CAREREV FAIL " + str(msg)[:200])
    sys.exit(1)


def load(files, auto=False):
    out = []
    for f in files:
        d = pd.read_excel(f, dtype=str)
        d.columns = [str(c).strip() for c in d.columns]
        miss = [c for c in NEED if c not in d.columns]
        if miss:
            if auto:
                continue
            fail("أعمدة غير متوقعة في " + os.path.basename(f))
        if "نوع الموعد" in d.columns:
            d = d[d["نوع الموعد"].fillna("").str.strip() == "إحالة"]
        if "نوع المنشأة المُحال منها" in d.columns:
            d = d[d["نوع المنشأة المُحال منها"].fillna("").str.contains("مستشفى")]
        to = d["اسم المنشأة المُحال إليها"].fillna("").str.strip()
        d = d[(to != "") & (to != HOSP)]
        x = d[list(NEED)].copy()
        x.columns = list(NEED.values())
        out.append(x.fillna("").apply(lambda s: s.astype(str).str.replace(r"\s+", " ", regex=True).str.strip()))
    return pd.concat(out, ignore_index=True) if out else pd.DataFrame(columns=list(NEED.values()))


def main():
    a = [x for x in sys.argv[1:] if x not in ("--dry", "--auto")]
    dry, auto = "--dry" in sys.argv, "--auto" in sys.argv
    if not a or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", a[0]) or (not auto and len(a) < 2):
        fail("usage: carelink_reverse.py YYYY-MM-DD (file.xlsx [...] | --auto) [--dry]")
    files = sorted(glob.glob(os.path.join(DL, "موعد_تحميل", a[0], "*appts*.xlsx"))) if auto else a[1:]
    if not files:
        fail("ما فيه ملفات موعد لهذا اليوم")
    d = load(files, auto)
    d = d[d["id"].str.fullmatch(r"\d+")].drop_duplicates("id", keep="last")
    d["date"], d["bookDay"] = d["date"].str[:10], d["bookDay"].str[:10]
    d["doctor"] = ""
    rows = d.to_dict("records")
    if dry:
        print("CAREREV DRY rows=%d centers=%d specs=%d" % (len(rows), d["center"].nunique(), d["fromSpec"].nunique()))
        return
    if not rows:
        print("CAREREV OK added=0 updated=0 sent=0")
        return
    with open(os.path.join(HERE, "overdue_key.txt"), encoding="utf-8") as f:
        key = f.read().strip()
    req = urllib.request.Request(URL, data=json.dumps({"action": "clRevImport", "file": {"rows": rows}}, ensure_ascii=False).encode("utf-8"), method="POST",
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
    print("CAREREV OK added=%s updated=%s sent=%d" % (r.get("added"), r.get("updated"), len(rows)))


if __name__ == "__main__":
    main()
