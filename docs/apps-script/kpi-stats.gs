/* KpiStats.gs — أعداد لوحة المؤشرات من الشيتات (10 ديسمبر 2026).
   ملف جديد في مشروع سكربت «OPD Services Responses». يُستدعى من doPost (بعد التحقق من المفتاح السري) بسطر:
     if (/^kpi/.test(String(req.action || ''))) return out(kpiPortal_(req));
   يرجّع أعداداً فقط: لا أسماء مرضى ولا هويات ولا جوالات.
   يعيد استخدام دوال الإحصائية الموجودة كما هي (portalStats_، opsStats_، pbStats_، ovdStats_) ولا يغيّرها. */

const KPI = { CACHE_SEC: 300, TZ: 'Asia/Riyadh', NOTE_MIN: 3 };

function kpiPortal_(req) {
  if (String(req.action) !== 'kpiAll') return { ok: false, error: 'unknown action' };
  const iso = (s) => (/^\d{4}-\d{2}-\d{2}$/.test(String(s || '')) ? String(s) : '');
  const from = iso(req.from), to = iso(req.to);
  if (!from || !to || to < from) return { ok: false, error: 'bad range' };
  const key = 'kpi_all_' + from + '_' + to;
  const cache = CacheService.getScriptCache();
  const hit = cache.get(key);
  if (hit) return { ok: true, data: JSON.parse(hit) };
  const safe = (fn) => { try { return fn(); } catch (e) { return { error: String(e && e.message || e) }; } };
  const r = { from: from, to: to, at: new Date().toISOString() };
  r.esvc = safe(() => portalStats_({ from: from, to: to }));
  r.esvcX = safe(() => kpiEsvcExtra_(from, to));
  r.ops = safe(() => opsStats_({ from: from, to: to }));
  r.pb = safe(() => pbStats_({ from: from, to: to }));
  r.ovd = safe(() => ovdStats_({ from: from, to: to }));
  r.rep = safe(() => kpiReports_(from, to));
  if (r.esvc && r.esvc.employees) delete r.esvc.employees; // الإنتاجية مكانها صفحة الإنتاجية
  if (r.ops && r.ops.employees) delete r.ops.employees;
  const json = JSON.stringify(r);
  if (json.length < 95000) cache.put(key, json, KPI.CACHE_SEC);
  return { ok: true, data: r };
}

function kpiDay_(v) {
  if (!v) return '';
  const d = v instanceof Date ? v : new Date(v);
  return isNaN(d.getTime()) ? '' : Utilities.formatDate(d, KPI.TZ, 'yyyy-MM-dd');
}
function kpiCol_(h, re) {
  for (let i = 0; i < h.length; i++) if (re.test(String(h[i] || '').trim())) return i;
  return -1;
}
function kpiInc_(o, k, n) { o[k] = (o[k] || 0) + (n || 1); }
function kpiList_(o) { return Object.keys(o).map((k) => [k, o[k]]).sort((a, b) => b[1] - a[1]); }

/* الطلبات المستلمة لكل خدمة (كل الأنواع) + سجل الرسائل حسب النوع والحالة والفئة */
function kpiEsvcExtra_(from, to) {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const raw = ss.getSheetByName(OPD.RAW_SHEET);
  const byType = {}, bySource = {}, daily = {}, typeOfRow = {};
  if (raw && raw.getLastRow() >= 2) {
    const v = raw.getRange(1, 1, raw.getLastRow(), raw.getLastColumn()).getValues();
    const h = v[0];
    const tC = kpiCol_(h, /^(طابع زمني|Timestamp)$/i), sC = kpiCol_(h, /^نوع الخدمة$/), srcC = kpiCol_(h, /مصدر الطلب/);
    for (let i = 1; i < v.length; i++) {
      const type = sC >= 0 ? String(v[i][sC] || '').trim() || 'غير محدد' : 'غير محدد';
      typeOfRow[i + 1] = type;
      const d = tC >= 0 ? kpiDay_(v[i][tC]) : '';
      if (!d || d < from || d > to) continue;
      kpiInc_(byType, type);
      kpiInc_(daily, d);
      if (srcC >= 0) kpiInc_(bySource, String(v[i][srcC] || '').trim() || 'صفحة المريض');
    }
  }
  const msg = { total: 0, sent: 0, fail: 0, noWa: 0, pending: 0, byService: {}, byCat: {}, notes: {}, daily: {} };
  const ms = ss.getSheetByName(OPD.SHEET_MESSAGES);
  if (ms && ms.getLastRow() >= 2) {
    const v = ms.getRange(1, 1, ms.getLastRow(), ms.getLastColumn()).getValues();
    const h = v[0];
    const cC = kpiCol_(h, /^تاريخ النسخ إلى سجل الرسائل$/), stC = kpiCol_(h, /^حالة الرسالة$/), nC = kpiCol_(h, /^ملاحظات موظف الاستقبال$/);
    const rC = kpiCol_(h, new RegExp('^' + OPD.TECH_RAW_ROW + '$'));
    for (let i = 1; i < v.length; i++) {
      const d = cC >= 0 ? kpiDay_(v[i][cC]) : '';
      if (!d || d < from || d > to) continue;
      msg.total++;
      const st = stC >= 0 ? String(v[i][stC] || '').trim() : '';
      if (st === 'تم') { msg.sent++; kpiInc_(msg.daily, d); }
      else if (/واتساب/.test(st)) msg.noWa++;
      else if (st) msg.fail++;
      else msg.pending++;
      const svc = rC >= 0 ? typeOfRow[Number(v[i][rC])] || 'غير محدد' : 'غير محدد';
      const b = msg.byService[svc] || (msg.byService[svc] = { total: 0, sent: 0 });
      b.total++; if (st === 'تم') b.sent++;
      const note = nC >= 0 ? String(v[i][nC] || '').replace(/\s+/g, ' ').trim() : '';
      kpiInc_(msg.byCat, kpiCat_(note));
      if (note) kpiInc_(msg.notes, note.slice(0, 80));
    }
  }
  // الملاحظات: القوالب المتكررة فقط (3 مرات فأكثر) — النص الحر الفردي لا يُرجع
  const notes = kpiList_(msg.notes).filter((x) => x[1] >= KPI.NOTE_MIN).slice(0, 15);
  return {
    received: kpiList_(byType), receivedTotal: Object.keys(byType).reduce((s, k) => s + byType[k], 0),
    receivedDaily: daily, bySource: kpiList_(bySource),
    msg: { total: msg.total, sent: msg.sent, fail: msg.fail, noWa: msg.noWa, pending: msg.pending,
      byService: Object.keys(msg.byService).map((k) => [k, msg.byService[k].total, msg.byService[k].sent]).sort((a, b) => b[1] - a[1]),
      byCat: kpiList_(msg.byCat), notes: notes, daily: msg.daily }
  };
}
function kpiCat_(note) {
  if (!note) return 'بدون ملاحظة';
  if (/تعذر|لا يمكن|غير متاح|غير متوفر|لم يتم|نعتذر|يرجى مراجعة/.test(note)) return 'تعذر تقديم الخدمة';
  if (/موعد/.test(note)) return 'موعد';
  return 'أخرى';
}

/* التقارير الطبية الصادرة (السمعيات والبصريات) */
function kpiReports_(from, to) {
  const out = { total: 0, kinds: {}, daily: {} };
  Object.keys(REP.KINDS).forEach((k) => {
    let n = 0;
    repRows_(k).forEach((r) => {
      const d = kpiDay_(r[1]);
      if (!d || d < from || d > to) return;
      n++; kpiInc_(out.daily, d);
    });
    out.kinds[REP.KINDS[k].tab] = n;
    out.total += n;
  });
  out.kinds = kpiList_(out.kinds);
  return out;
}

/* تشغيل من المحرر للتحقق: يطبع ملخص الأعداد فقط */
function kpiSelfTest() {
  const r = kpiPortal_({ action: 'kpiAll', from: '2026-12-01', to: '2026-12-10' });
  const d = r.data || {};
  const brief = {
    ok: r.ok, esvc: d.esvc && (d.esvc.error || { total: d.esvc.total, done: d.esvc.done, pending: d.esvc.pending, msgSent: d.esvc.msgSent }),
    received: d.esvcX && (d.esvcX.error || d.esvcX.receivedTotal), types: d.esvcX && d.esvcX.received,
    msg: d.esvcX && d.esvcX.msg && { total: d.esvcX.msg.total, sent: d.esvcX.msg.sent, byCat: d.esvcX.msg.byCat },
    ops: d.ops && (d.ops.error || d.ops.total), progs: d.ops && d.ops.services && d.ops.services.map((x) => x.key + ':' + x.total),
    pb: d.pb && (d.pb.error || d.pb.total), ovd: d.ovd && (d.ovd.error || d.ovd.total), rep: d.rep && (d.rep.error || d.rep.total)
  };
  console.log(JSON.stringify(brief));
}
