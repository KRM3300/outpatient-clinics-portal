/* حساب مؤشرات أداء الموسّعة من ملف ADAA - OPD (فيدا) — يشتغل داخل المتصفح اللي فيه الملف، أو في node للاختبار.
   المدخل: صفوف الملف كما هي (كائنات بعناوين الأعمدة، صف العناوين هو الخامس في الملف).
   المخرج: { ext } أرقام مجمّعة فقط (أسماء العيادات والأطباء مسموحة)، و{ elderly } قائمة المرضى فوق 65 للرفع لشيت كير لينك فقط.
   ضوابط (قرار المدير 2026-12-23):
   - Arrived on و Seen on و Appointment created date بتوقيت UTC: تُضاف 3 ساعات. Scheduled time بالتوقيت المحلي.
   - التكرار بين التحميلات: المفتاح Mrn + Scheduled time + Clinic، والأخير في الملف هو الأحدث.
   - الفترات حسب وقت الموعد: 7:30 (قبل 11:30)، 11:30 (قبل 3:30)، 3:30 (بعدها).
   - المريض اللي ما دخل (Seen by doctor name فاضي) يُنسب للطبيب اللي كشف أغلب مرضى نفس العيادة واليوم والفترة.
   - الإضافات = Appointment type WALKIN، وأكثر من 5 في الفترة تنبيه (ق-010). */
(function (root) {
  "use strict";
  const MON = { JAN: 1, FEB: 2, MAR: 3, APR: 4, MAY: 5, JUN: 6, JUL: 7, AUG: 8, SEP: 9, OCT: 10, NOV: 11, DEC: 12 };
  const SUPPORT = /blood|ultrasound|mammo|echo|weapon|x-?ray|radiolog|home health|anesth|neonat|fitness|efada|iqama|disability evaluation|psychological evaluation|lab/i;
  const PERIODS = ["7:30", "11:30", "3:30"];
  const pad = (n) => String(n).padStart(2, "0");
  const iso = (d) => d.getUTCFullYear() + "-" + pad(d.getUTCMonth() + 1) + "-" + pad(d.getUTCDate());
  const hm = (m) => (m == null ? null : pad(Math.floor(m / 60) % 24) + ":" + pad(Math.round(m % 60)));
  const str = (v) => (v == null ? "" : String(v).replace(/\s+/g, " ").trim());

  /* كل التواريخ تُخزَّن كـ Date بالتوقيت المحلي مكتوب في UTC (يعني getUTCHours = ساعة الرياض) */
  function parseLocal(v) {
    if (v == null || v === "") return null;
    if (v instanceof Date) return isNaN(v) ? null : new Date(Date.UTC(v.getFullYear(), v.getMonth(), v.getDate(), v.getHours(), v.getMinutes(), v.getSeconds()));
    const s = String(v).trim();
    let m = s.match(/^(\d{1,2})-([A-Za-z]{3})-(\d{4})\s+(\d{1,2}):(\d{2})(?::(\d{2}))?/);
    if (m) return new Date(Date.UTC(+m[3], MON[m[2].toUpperCase()] - 1, +m[1], +m[4], +m[5], +(m[6] || 0)));
    m = s.match(/^(\d{4})-(\d{2})-(\d{2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?/);
    if (m) return new Date(Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +(m[6] || 0)));
    return null;
  }
  const parseUtc = (v) => { const d = parseLocal(v); return d ? new Date(d.getTime() + 3 * 3600e3) : null; };
  const minOfDay = (d) => d.getUTCHours() * 60 + d.getUTCMinutes();
  const periodOf = (d) => { const m = minOfDay(d); return m < 690 ? 0 : m < 930 ? 1 : 2; };
  const median = (a) => { if (!a.length) return null; const s = a.slice().sort((x, y) => x - y), h = s.length >> 1; return s.length % 2 ? s[h] : (s[h - 1] + s[h]) / 2; };
  const r1 = (v) => (v == null ? null : Math.round(v * 10) / 10);
  const pct = (n, d) => (d ? r1((n / d) * 100) : null);
  const inc = (o, k, by) => { o[k] = (o[k] || 0) + (by == null ? 1 : by); };

  function compute(rows, opts) {
    opts = opts || {};
    const from = opts.from || null, to = opts.to || null, refYear = opts.year || new Date().getFullYear();
    // 1) تنظيف وحذف التكرار
    const map = new Map();
    let bad = 0;
    for (const r of rows || []) {
      const sch = parseLocal(r["Scheduled time"]);
      const clinic = str(r["Clinic"]);
      if (!sch || !clinic) { bad++; continue; }
      const day = iso(sch);
      if ((from && day < from) || (to && day > to)) continue;
      const key = str(r["Mrn"]) + "|" + sch.getTime() + "|" + clinic;
      map.set(key, r);
    }
    const V = [];
    for (const r of map.values()) {
      const sch = parseLocal(r["Scheduled time"]);
      V.push({
        sch, day: iso(sch), p: periodOf(sch), clinic: str(r["Clinic"]), type: str(r["Appointment type"]).toUpperCase(),
        status: str(r["Status"]), doc: str(r["Seen by doctor name"]), arr: parseUtc(r["Arrived on"]), seen: parseUtc(r["Seen on"]),
        created: parseUtc(r["Appointment created date"]), age: parseInt(str(r["Age"]), 10), dx: str(r["Diagnosis"]),
        nid: str(r["Id number"]).replace(/\D/g, ""), name: str(r["Patient name"]), mobile: str(r["Mobile number"]).replace(/\D/g, ""),
        mrn: str(r["Mrn"]),
      });
    }
    // 2) الطبيب لكل عيادة/يوم/فترة (من المكشوفين)، لنسبة اللي ما دخلوا
    const sess = new Map();
    const sk = (c, d, p) => c + "|" + d + "|" + p;
    for (const v of V) if (v.doc && v.seen) { const k = sk(v.clinic, v.day, v.p); const o = sess.get(k) || {}; inc(o, v.doc); sess.set(k, o); }
    const docOfSession = (k) => { const o = sess.get(k); if (!o) return ""; return Object.entries(o).sort((a, b) => b[1] - a[1])[0][0]; };
    // الطبيب المعتاد لعيادة + يوم الأسبوع + فترة (للفترة اللي كلها مؤجلة)
    const usual = new Map();
    for (const [k, o] of sess) { const [c, d, p] = k.split("|"); const wd = new Date(d + "T12:00:00Z").getUTCDay(); const uk = c + "|" + wd + "|" + p; const u = usual.get(uk) || {}; for (const [n, x] of Object.entries(o)) inc(u, n, x); usual.set(uk, u); }
    for (const v of V) v.who = v.doc || docOfSession(sk(v.clinic, v.day, v.p));

    // 3) جلسات الأطباء: بداية الكشف والتأخر والانتظار والمرضى في الساعة والإضافات
    const S = new Map();
    for (const v of V) {
      if (!v.who || /^lab doctor$/i.test(v.who)) continue;
      const k = v.who + "|" + v.day + "|" + v.p;
      const s = S.get(k) || { d: v.who, cl: {}, dt: v.day, p: v.p, sch: [], arr: [], seen: [], wait: [], wi: 0 };
      inc(s.cl, v.clinic);
      if (v.type === "WALKIN") s.wi++;
      if (v.type !== "WALKIN") s.sch.push(minOfDay(v.sch));
      if (v.arr && v.arr.getUTCDate() === v.sch.getUTCDate()) s.arr.push(minOfDay(v.arr));
      if (v.seen && v.doc === v.who) {
        s.seen.push(minOfDay(v.seen));
        if (v.arr) { const w = (v.seen - v.arr) / 6e4; if (w >= 0 && w <= 480) s.wait.push(w); }
      }
      S.set(k, s);
    }
    const sessions = [];
    for (const s of S.values()) {
      if (!s.seen.length) continue;
      const fs = Math.min(...s.seen), ls = Math.max(...s.seen);
      const fsch = s.sch.length ? Math.min(...s.sch) : null, farr = s.arr.length ? Math.min(...s.arr) : null;
      const ref = Math.max(fsch == null ? -1 : fsch, farr == null ? -1 : farr);
      const late = ref >= 0 ? Math.max(0, fs - ref) : null;
      const hrs = Math.max(1, (ls - fs) / 60);
      sessions.push({ d: s.d, c: Object.entries(s.cl).sort((a, b) => b[1] - a[1])[0][0], dt: s.dt, p: s.p, fs: hm(fs), late: late == null ? null : Math.round(late),
        wait: s.wait.length ? Math.round(median(s.wait)) : null, n: s.seen.length, ph: r1(s.seen.length / hrs), wi: s.wi, over5: s.wi > 5 });
    }
    sessions.sort((a, b) => (a.d < b.d ? -1 : a.d > b.d ? 1 : a.dt < b.dt ? -1 : a.dt > b.dt ? 1 : a.p - b.p));
    // ملخص الطبيب لكل فترة على مستوى الأسبوع
    const DP = new Map();
    for (const s of sessions) {
      const k = s.d + "|" + s.p;
      const o = DP.get(k) || { d: s.d, c: s.c, p: s.p, days: 0, fs: [], late: [], wait: [], ph: [], n: 0, wi: 0, over5: 0 };
      o.days++; o.fs.push(parseInt(s.fs, 10) * 60 + parseInt(s.fs.slice(3), 10)); if (s.late != null) o.late.push(s.late); if (s.wait != null) o.wait.push(s.wait);
      o.ph.push(s.ph); o.n += s.n; o.wi += s.wi; if (s.over5) o.over5++;
      DP.set(k, o);
    }
    const doctors = [...DP.values()].map((o) => ({ d: o.d, c: o.c, p: PERIODS[o.p], days: o.days, fs: hm(median(o.fs)), late: o.late.length ? Math.round(median(o.late)) : null,
      wait: o.wait.length ? Math.round(median(o.wait)) : null, ph: r1(median(o.ph)), n: o.n, wi: o.wi, over5: o.over5 }));

    // 4) لكل عيادة: الحضور، والرؤية خلال 30 د، والموعد خلال 14 يوم، والمؤجل والملغى، واللي سجّل وما دخل، وفوق 65، والتشخيصات
    const C = new Map();
    const cOf = (n) => { let o = C.get(n); if (!o) { o = { name: n, sup: SUPPORT.test(n), tot: 0, seen: 0, arrived: 0, noshow: 0, resch: 0, canc: 0, w30n: 0, w30d: 0, d14n: 0, d14d: 0, old: new Set(), dx: {} }; C.set(n, o); } return o; };
    const D = new Map(); // لكل طبيب: اللي ما دخل والمؤجل والملغى
    const dOf = (n, c) => { const k = n || "غير محدد"; let o = D.get(k + "|" + c); if (!o) { o = { d: k, c, arrived: 0, resch: 0, canc: 0 }; D.set(k + "|" + c, o); } return o; };
    const peak = {}, peakDay = {};
    const per = new Map(); // عيادة/يوم/فترة: كم موعد وكم مؤجل أو ملغى
    for (const v of V) {
      const c = cOf(v.clinic);
      const st = v.status.toLowerCase();
      if (st === "booked" || st === "confirmed" || !st) continue; // مواعيد ما حان وقتها
      c.tot++;
      const isSeen = st === "seen", isArr = st === "arrived", isNs = st === "no show", isRe = st.startsWith("resched"), isCa = st === "cancelled";
      if (isSeen) c.seen++; else if (isArr) c.arrived++; else if (isNs) c.noshow++; else if (isRe) c.resch++; else if (isCa) c.canc++;
      if (isSeen && v.arr && v.seen) { const w = (v.seen - v.arr) / 6e4; if (w >= 0 && w <= 480) { c.w30d++; if (w <= 30) c.w30n++; } }
      if (v.type === "REGULAR" && v.created && (isSeen || isArr || isNs)) { const lag = (v.sch - v.created) / 864e5; if (lag >= 0) { c.d14d++; if (lag <= 14) c.d14n++; } }
      if ((isSeen || isArr) && v.age > 65 && v.mrn) c.old.add(v.mrn);
      if (isSeen && v.dx) inc(c.dx, v.dx.slice(0, 120));
      if (isArr && !v.seen) dOf(v.who, v.clinic).arrived++;
      if (isRe) dOf(v.who, v.clinic).resch++;
      if (isCa) dOf(v.who, v.clinic).canc++;
      if (v.arr && (isSeen || isArr)) { inc(peak, v.arr.getUTCHours()); const wd = v.arr.getUTCDay(); peakDay[wd] = peakDay[wd] || {}; inc(peakDay[wd], v.arr.getUTCHours()); }
      const pk = sk(v.clinic, v.day, v.p), q = per.get(pk) || { c: v.clinic, dt: v.day, p: v.p, n: 0, off: 0, re: 0, ca: 0 };
      q.n++; if (isRe || isCa) q.off++; if (isRe) q.re++; if (isCa) q.ca++;
      per.set(pk, q);
    }
    const clinics = [...C.values()].filter((o) => o.tot).map((o) => ({
      name: o.name, sup: o.sup, tot: o.tot, seen: o.seen, arrived: o.arrived, noshow: o.noshow, resch: o.resch, canc: o.canc,
      att: o.sup ? null : pct(o.seen + o.arrived, o.seen + o.arrived + o.noshow), w30: pct(o.w30n, o.w30d), d14: pct(o.d14n, o.d14d), old: o.old.size,
      dx: Object.entries(o.dx).sort((a, b) => b[1] - a[1]).slice(0, 10),
    })).sort((a, b) => b.tot - a.tot);
    const byDoctor = [...D.values()].filter((o) => o.arrived || o.resch || o.canc).sort((a, b) => b.arrived + b.resch + b.canc - (a.arrived + a.resch + a.canc));
    // فترة كاملة مؤجلة أو ملغاة (3 مواعيد فأكثر وكلها مؤجلة/ملغاة)
    const fullOff = [...per.values()].filter((q) => q.n >= 3 && q.off === q.n).map((q) => {
      const wd = new Date(q.dt + "T12:00:00Z").getUTCDay(), u = usual.get(q.c + "|" + wd + "|" + q.p);
      const d = u ? Object.entries(u).sort((a, b) => b[1] - a[1])[0][0] : "";
      return { c: q.c, dt: q.dt, p: PERIODS[q.p], n: q.n, re: q.re, ca: q.ca, d };
    }).sort((a, b) => (a.dt < b.dt ? -1 : 1));
    // فوق 65: قائمة للرفع (هوية 10 أرقام)، بدون تكرار
    const seenNid = new Set(), elderly = [];
    for (const v of V) {
      const st = v.status.toLowerCase();
      if (!(v.age > 65) || !/^[12]\d{9}$/.test(v.nid) || !v.name || seenNid.has(v.nid) || st === "cancelled" || st.startsWith("resched")) continue;
      seenNid.add(v.nid);
      elderly.push({ nid: v.nid, name: v.name, mobile: /^5\d{8}$/.test(v.mobile) ? "0" + v.mobile : v.mobile, dob: String(refYear - v.age) });
    }
    const totOld = clinics.reduce((a, c) => a + c.old, 0);
    const ext = {
      v: 1, periods: PERIODS, rows: V.length, bad,
      doctors, sessions, clinics, byDoctor, fullOff,
      peak: Object.fromEntries(Object.entries(peak).sort((a, b) => a[0] - b[0])), peakDay,
      elderly: { visits: totOld, patients: elderly.length },
    };
    return { ext, elderly };
  }

  /* رفع قائمة فوق 65 لشيت كير لينك (مرضى الأولوية) بجلسة المدير في صفحة المنصة نفسها */
  async function uploadElderly(patients) {
    if (!patients || !patients.length) return { ok: true, added: 0 };
    let token = "";
    try {
      for (let i = 0; i < localStorage.length; i++) {
        const k = localStorage.key(i);
        if (/^sb-.*-auth-token$/.test(k)) { const j = JSON.parse(localStorage.getItem(k)); token = j && (j.access_token || (j.currentSession && j.currentSession.access_token)) || ""; }
      }
    } catch (e) { /* تجاهل */ }
    if (!token) return { ok: false, error: "افتح المنصة وسجّل دخول المدير في نفس المتصفح" };
    const res = await fetch("https://omugonzzrulsdpnycact.supabase.co/functions/v1/carelink", {
      method: "POST",
      headers: { "Content-Type": "application/json", apikey: "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs", Authorization: "Bearer " + token },
      body: JSON.stringify({ action: "clImportAdaa", patients }),
    });
    let j = {};
    try { j = await res.json(); } catch (e) { j = { ok: false, error: "رد غير متوقع " + res.status }; }
    return j.ok ? { ok: true, added: j.data && j.data.added, tagged: j.data && j.data.tagged } : { ok: false, error: j.error || res.status };
  }

  const api = { compute, uploadElderly, parseLocal, parseUtc, PERIODS };
  if (typeof module === "object" && module.exports) module.exports = api;
  else root.ADAACalc = api;
})(typeof window !== "undefined" ? window : globalThis);
