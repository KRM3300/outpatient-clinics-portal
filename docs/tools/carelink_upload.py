#!/usr/bin/env python3
"""مرضى الأولوية (كير لينك) من ملفات موعد — جهاز البيت، بعد رفع المهمة المسائية.

الاستخدام:
    python3 carelink_upload.py <YYYY-MM-DD> [--all] [--full <من> <إلى> <ملف> [<ملف> ...]] [--dry]

- الافتراضي: ملفات *appts*.xlsx في موعد_تحميل/<التاريخ>/ (الحجوزات الجديدة والملغاة).
- --all: كل المجلدات الموجودة. --full: لقطة كاملة بتاريخ الموعد للفترة، تستبدل مواعيد موعد داخلها.
- كل مريض عمره أكبر من 65 وله موعد قادم في المستشفى ينضاف للسجل، وتُرفع مواعيده ومواعيد المسجلين يدوياً.
- المفتاح من overdue_key.txt (نفس مفتاح الاستيراد). لا يطبع أي بيانات مرضى: سطر واحد OK أو FAIL.
"""
import glob
import hashlib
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
HOSP = "مستشفى الرس العام"
AGE = 65


def fail(msg):
    print("CARELINK FAIL " + str(msg)[:200])
    sys.exit(1)


def call(key, payload):
    req = urllib.request.Request(URL, data=json.dumps(payload, ensure_ascii=False).encode("utf-8"), method="POST",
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
    return res.get("data") or {}


def age(y, now):
    m = re.match(r"\s*(\d{4})", str(y))
    y = int(m.group(1)) if m else 0
    if 1900 <= y <= now:
        return now - y
    if 1310 <= y <= 1500:
        return int(max(0, int((now - 622) * 1.0307) - y) * 0.97)
    return 0


def load(files):
    out = []
    for f in files:
        d = pd.read_excel(f, dtype=str)
        d.columns = [str(c).strip() for c in d.columns]
        spec = next((c for c in ("اسم التخصص", "اسم التخصص المُحال إليه") if c in d.columns), None)
        fac = next((c for c in ("اسم المنشأة", "اسم المنشأة المُحال إليها") if c in d.columns), None)
        need = ["رقم الموعد", "رقم هوية المراجع", "اسم المراجع", "رقم التواصل للمراجع", "تاريخ الموعد بالميلادي",
                "وقت بداية الموعد", "حالة الموعد", "اسم الطبيب", "تاريخ الميلاد"]
        if not spec or not fac or any(c not in d.columns for c in need):
            fail("أعمدة غير متوقعة في " + os.path.basename(f))
        x = d[need].copy()
        x.columns = ["id", "nid", "name", "mobile", "date", "time", "status", "doctor", "dob"]
        x["clinic"], x["fac"] = d[spec], d[fac]
        out.append(x.fillna("").apply(lambda s: s.astype(str).str.replace(r"\s+", " ", regex=True).str.strip()))
    return pd.concat(out, ignore_index=True) if out else None


def main():
    a = sys.argv[1:]
    if not a or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", a[0]):
        fail("usage: carelink_upload.py YYYY-MM-DD [--all] [--full from to files...] [--dry]")
    day, dry, full = a[0], "--dry" in a, None
    if "--full" in a:
        rest = [x for x in a[a.index("--full") + 1:] if x != "--dry"]
        if len(rest) < 3:
            fail("--full يحتاج من وإلى وملف")
        full, files = {"from": rest[0], "to": rest[1]}, rest[2:]
    else:
        files = sorted(glob.glob(os.path.join(DL, "موعد_تحميل", "*" if "--all" in a else day, "*appts*.xlsx")))
    if not files:
        fail("ما فيه ملفات موعد لهذا اليوم")
    d = load(files)
    # آخر ملف هو الأحدث لنفس الموعد
    d = d[d["id"].str.fullmatch(r"\d+") & d["nid"].str.fullmatch(r"[1-9]\d{9}")].drop_duplicates("id", keep="last")
    d["date"] = d["date"].str[:10]
    d = d[(d["fac"] == HOSP) & (d["date"] > day)]
    live = d[d["status"] == "محجوز"]
    removed = d[d["status"].isin(["ملغى", "معاد جدولته"])]["id"].tolist()
    now = int(day[:4])
    old = live[live["dob"].map(lambda y: age(y, now)) > AGE]
    with open(os.path.join(HERE, "overdue_key.txt"), encoding="utf-8") as f:
        key = f.read().strip()
    known = set(call(key, {"action": "clKeys"}).get("keys") or [])
    mine = live[live["nid"].isin(set(old["nid"])) | live["nid"].map(lambda n: hashlib.sha256(n.encode()).hexdigest() in known)]
    pts = old.drop_duplicates("nid", keep="last")[["nid", "name", "mobile", "dob"]].to_dict("records")
    ap = mine[["id", "nid", "date", "time", "clinic", "doctor"]].to_dict("records")
    if dry:
        print("CARELINK DRY patients=%d appts=%d removed=%d known=%d" % (len(pts), len(ap), len(removed), len(known)))
        return
    file = {"source": "موعد", "patients": pts, "appts": ap, "removed": removed}
    if full:
        file["full"] = full
    r = call(key, {"action": "clImport", "file": file})
    print("CARELINK OK added=%s appts=%s loaded=%s" % (r.get("added"), r.get("appts"), r.get("loaded")))


if __name__ == "__main__":
    main()
