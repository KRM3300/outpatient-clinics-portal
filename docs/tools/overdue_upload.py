#!/usr/bin/env python3
"""رفع «مواعيد تحتاج حجز» للمنصة مباشرة (بدون متصفح) — جهاز البيت، المهمة المسائية.

الاستخدام:
    python overdue_upload.py <ملف JSON>

- الملف بالصيغة: {"date": "...", "open": [...], "closed": [...]}
- مفتاح الاستيراد يُقرأ من ملف overdue_key.txt بجانب هذا السكربت (أو متغير البيئة OPD_OVERDUE_KEY).
  المفتاح يسمح بالاستيراد فقط، ولا يُرفع للمستودع.
- يطبع سطراً واحداً: OK added=X updated=Y closed=Z  أو  FAIL <السبب>، ويخرج برمز 1 عند الفشل.
"""
import json
import os
import sys
import urllib.error
import urllib.request

URL = "https://omugonzzrulsdpnycact.supabase.co/functions/v1/overdue"
PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs"


def fail(msg):
    print("FAIL " + msg)
    sys.exit(1)


def main():
    if len(sys.argv) != 2:
        fail("usage: overdue_upload.py <file.json>")
    key = os.environ.get("OPD_OVERDUE_KEY", "").strip()
    if not key:
        kf = os.path.join(os.path.dirname(os.path.abspath(__file__)), "overdue_key.txt")
        try:
            with open(kf, encoding="utf-8") as f:
                key = f.read().strip()
        except OSError:
            fail("missing key file overdue_key.txt")
    try:
        with open(sys.argv[1], encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        fail("bad json: " + str(e))
    if not isinstance(data.get("open"), list) or not isinstance(data.get("closed"), list):
        fail("json must have open and closed lists")
    body = json.dumps({"action": "ovdImport", "file": data}, ensure_ascii=False).encode("utf-8")
    req = urllib.request.Request(URL, data=body, method="POST", headers={
        "Content-Type": "application/json", "apikey": PUBLIC_KEY, "x-import-key": key})
    try:
        with urllib.request.urlopen(req, timeout=90) as r:
            res = json.loads(r.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        try:
            res = json.loads(e.read().decode("utf-8"))
        except ValueError:
            fail("http " + str(e.code))
    except (urllib.error.URLError, TimeoutError, ValueError) as e:
        fail("network: " + str(e))
    if not res.get("ok"):
        fail(str(res.get("error")))
    d = res.get("data") or {}
    print("OK added=%s updated=%s closed=%s at=%s" % (d.get("added"), d.get("updated"), d.get("closed"), d.get("at")))


if __name__ == "__main__":
    main()
