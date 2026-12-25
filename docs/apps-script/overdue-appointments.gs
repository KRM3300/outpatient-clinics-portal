/*******************************************************
 * مواعيد تحتاج حجز — قسم في آخر ملف OpsCoord.gs بسكربت شيت «OPD Services Responses»
 * (إضافة فقط — لا يغيّر أي منطق موجود)
 *
 * - المصدر: المهمة المسائية (تقارير موعد) تستورد ملف JSON من صفحة المهام (للمدير) عبر دالة Supabase «overdue».
 * - التخزين: شيت مستقل «مواعيد تحتاج حجز – العيادات الخارجية» في درايف صاحب السكربت (يُنشأ تلقائياً).
 *   المفتاح «رقم الموعد». بيانات المرضى هنا فقط، ولا تُخزَّن في Supabase.
 * - الحالات: مفتوح · تعذر · تم التقديم · انحلت · انتهت المهلة · بطلب المريض (رجع لموعده السابق بطلبه، ما ينحسب)
 * - «تم التقديم» يضيف رسالة للمريض في «سجل رسائل العمليات» (يرسلها موظف تنسيق العمليات).
 ********************************************************/
const OVD = {
  PROP_ID: 'OVERDUE_SHEET_ID',
  FILE: 'مواعيد تحتاج حجز – العيادات الخارجية',
  TAB: 'الحالات',
  HEAD: ['رقم الموعد', 'رقم المريض', 'السجل المدني', 'الاسم', 'الجوال', 'العيادة', 'يوم الحجز', 'الموعد الحالي', 'آخر تاريخ',
         'الباقي (يوم)', 'الأولوية', 'الحالة', 'الموعد الجديد', 'السبب', 'الموظف', 'تاريخ الإضافة', 'آخر تحديث', 'تاريخ الإقفال'],
  OPEN: ['مفتوح', 'تعذر'],
  SVC: 'مواعيد تحتاج حجز',
  CLOSED_SHOW_DAYS: 3
};

function ovdSheet_() {
  const props = PropertiesService.getScriptProperties();
  let id = props.getProperty(OVD.PROP_ID), ss;
  if (id) ss = SpreadsheetApp.openById(id);
  else {
    ss = SpreadsheetApp.create(OVD.FILE);
    props.setProperty(OVD.PROP_ID, ss.getId());
    const sh0 = ss.getSheets()[0];
    sh0.setName(OVD.TAB);
    sh0.getRange(1, 1, 1, OVD.HEAD.length).setValues([OVD.HEAD]).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
    sh0.setFrozenRows(1);
    sh0.setRightToLeft(true);
    sh0.getRange(2, 1, sh0.getMaxRows() - 1, OVD.HEAD.length).setNumberFormat('@');
  }
  return ss.getSheetByName(OVD.TAB);
}

function ovdC_(v, max) { return String(v === null || v === undefined ? '' : v).replace(/\s+/g, ' ').trim().slice(0, max || 120); }
function ovdNow_() { return Utilities.formatDate(new Date(), 'Asia/Riyadh', 'yyyy-MM-dd HH:mm'); }
function ovdToday_() { return Utilities.formatDate(new Date(), 'Asia/Riyadh', 'yyyy-MM-dd'); }

/* الباقي والأولوية تُحسب يومياً من «آخر تاريخ» إذا كان بصيغة YYYY-MM-DD، وإلا تبقى قيمة آخر استيراد */
function ovdLive_(due, remaining, priority) {
  const m = String(due || '').match(/^(\d{4})-(\d{2})-(\d{2})/);
  if (!m) return { remaining: remaining, priority: priority };
  const t = new Date(ovdToday_() + 'T00:00:00Z').getTime(), d = Date.UTC(+m[1], +m[2] - 1, +m[3]);
  const r = Math.round((d - t) / 86400000);
  return { remaining: String(r), priority: r <= 5 ? 'عاجل' : r <= 10 ? 'قريب' : 'متاح' };
}

function ovdPortal_(req) {
  try {
    const a = String(req.action || '');
    if (a === 'ovdImport') return { ok: true, data: ovdImport_(req) };
    if (a === 'ovdList') return { ok: true, data: ovdList_(req) };
    if (a === 'ovdCounts') return { ok: true, data: ovdCounts_() };
    if (a === 'ovdStats') return { ok: true, data: ovdStats_(req) };
    if (a === 'ovdDone') return { ok: true, data: ovdAct_(req, 'done') };
    if (a === 'ovdFail') return { ok: true, data: ovdAct_(req, 'fail') };
    if (a === 'ovdBack') return { ok: true, data: ovdBack_(req) };
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('ovd ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function ovdRead_(sh) {
  const last = sh.getLastRow();
  return last < 2 ? [] : sh.getRange(2, 1, last - 1, OVD.HEAD.length).getValues().map(r => r.map(v => String(v)));
}

function ovdImport_(req) {
  if (req.admin !== true) throw new Error('الاستيراد للمدير فقط');
  const f = req.file && typeof req.file === 'object' ? req.file : null;
  if (!f || !Array.isArray(f.open) || !Array.isArray(f.closed)) throw new Error('صيغة الملف غير صحيحة (open و closed)');
  const lock = LockService.getScriptLock();
  lock.waitLock(25000);
  try {
    const sh = ovdSheet_(), rows = ovdRead_(sh), now = ovdNow_();
    const idx = {};
    rows.forEach((r, i) => { if (r[0]) idx[r[0]] = i; });
    let added = 0, updated = 0, closed = 0;
    const seen = {};
    f.open.forEach(o => {
      const mid = ovdC_(o.mid, 40);
      if (!mid || seen[mid]) return;
      seen[mid] = 1;
      const vals = [mid, ovdC_(o.pid, 30), ovdC_(o.reg, 30), ovdC_(o.name, 120), ovdC_(o.phone, 20), ovdC_(o.clinic, 80), ovdC_(o.book, 20),
                    ovdC_(o.appt, 30), ovdC_(o.due, 20), ovdC_(o.remaining, 6), ovdC_(o.priority, 10)];
      if (idx[mid] === undefined) {
        rows.push(vals.concat(['مفتوح', '', '', '', now, now, '']));
        idx[mid] = rows.length - 1; added++;
      } else {
        const r = rows[idx[mid]];
        if (OVD.OPEN.indexOf(r[11]) === -1) return; // مقفلة (تم التقديم/انحلت/انتهت) لا تُعاد فتحها
        let ch = false;
        for (let k = 1; k < vals.length; k++) if (vals[k] && r[k] !== vals[k]) { r[k] = vals[k]; ch = true; }
        if (ch) { r[16] = now; updated++; }
      }
    });
    f.closed.forEach(o => {
      const mid = ovdC_(o.mid, 40);
      if (!mid || idx[mid] === undefined) return;
      const r = rows[idx[mid]];
      if (OVD.OPEN.indexOf(r[11]) === -1) return;
      r[11] = String(o.status) === 'resolved' ? 'انحلت' : 'انتهت المهلة';
      if (o.new_appt) r[12] = ovdC_(o.new_appt, 30);
      r[16] = now; r[17] = now; closed++;
    });
    if (rows.length) {
      if (rows.length + 1 > sh.getMaxRows()) sh.insertRowsAfter(sh.getMaxRows(), rows.length + 200 - sh.getMaxRows());
      sh.getRange(2, 1, rows.length, OVD.HEAD.length).setNumberFormat('@').setValues(rows);
    }
    return { added: added, updated: updated, closed: closed, date: ovdC_(f.date, 20), at: now };
  } finally {
    lock.releaseLock();
  }
}

function ovdList_(req) {
  const rows = ovdRead_(ovdSheet_()), today = ovdToday_();
  const cutoff = new Date(Date.now() - OVD.CLOSED_SHOW_DAYS * 86400000);
  const cut = Utilities.formatDate(cutoff, 'Asia/Riyadh', 'yyyy-MM-dd');
  const out = [];
  rows.forEach(r => {
    if (!r[0]) return;
    const open = OVD.OPEN.indexOf(r[11]) !== -1;
    if (!open && String(r[17]).slice(0, 10) < cut) return;
    const live = ovdLive_(r[8], r[9], r[10]);
    out.push({ mid: r[0], pid: r[1], reg: r[2], name: r[3], phone: r[4], clinic: r[5], book: r[6], appt: r[7], due: r[8],
               remaining: live.remaining, priority: live.priority, status: r[11], new_appt: r[12], reason: r[13],
               employee: r[14], added: r[15], updated: r[16], closed: r[17] });
  });
  const n = v => { const x = parseInt(v, 10); return isNaN(x) ? 9999 : x; };
  out.sort((a, b) => (OVD.OPEN.indexOf(a.status) === -1) - (OVD.OPEN.indexOf(b.status) === -1) || n(a.remaining) - n(b.remaining));
  return { rows: out, today: today };
}

function ovdCounts_() {
  let open = 0, urgent = 0, failed = 0;
  ovdRead_(ovdSheet_()).forEach(r => {
    if (OVD.OPEN.indexOf(r[11]) === -1) return;
    open++;
    if (r[11] === 'تعذر') failed++;
    if (ovdLive_(r[8], r[9], r[10]).priority === 'عاجل') urgent++;
  });
  return { open: open, urgent: urgent, failed: failed };
}

function ovdAct_(req, kind) {
  const mid = ovdC_(req.mid, 40), actor = ovdC_(req.actor, 80);
  if (!mid) throw new Error('رقم الموعد ناقص');
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    const sh = ovdSheet_(), rows = ovdRead_(sh);
    const i = rows.findIndex(r => r[0] === mid);
    if (i === -1) throw new Error('الحالة غير موجودة');
    const r = rows[i], now = ovdNow_();
    if (OVD.OPEN.indexOf(r[11]) === -1) throw new Error('الحالة مقفلة: ' + r[11]);
    if (kind === 'done') {
      const nd = ovdC_(req.new_appt, 20);
      if (!/^\d{4}-\d{2}-\d{2}$/.test(nd)) throw new Error('اختر تاريخ الموعد الجديد');
      r[11] = 'تم التقديم'; r[12] = nd; r[13] = ''; r[14] = actor; r[16] = now; r[17] = now;
      sh.getRange(i + 2, 1, 1, OVD.HEAD.length).setNumberFormat('@').setValues([r]);
      const msgSh = opsSheet_(OPS.SHEET_MSG);
      if (req.nomsg === true && req.admin === true) return { mid: mid, status: r[11] }; // الرسالة تنرسل من خارج السجل، فلا تتكرر
      const text = 'تم تقديم الموعد إلى ' + nd + (r[5] ? ' في ' + r[5] : '') + '.\nالعيادات الخارجية – مستشفى الرس العام';
      opsAppendMsg_(msgSh, { 'رقم الطلب': mid, 'تاريخ الدخول': new Date(), 'الخدمة': OVD.SVC, 'الاسم': r[3], 'رقم الجوال': "'" + r[4], 'نص الرسالة': text });
      return { mid: mid, status: r[11] };
    }
    const reason = ovdC_(req.reason, 300);
    if (reason.length < 3) throw new Error('اكتب سبب التعذر');
    r[11] = 'تعذر'; r[13] = reason; r[14] = actor; r[16] = now;
    sh.getRange(i + 2, 1, 1, OVD.HEAD.length).setNumberFormat('@').setValues([r]);
    return { mid: mid, status: r[11] };
  } finally {
    lock.releaseLock();
  }
}

/* [2026-12-25] المريض طلب يرجع لموعده السابق بعد التقديم: تُقفل «بطلب المريض» مع التاريخ (للمدير فقط) */
function ovdBack_(req) {
  if (req.admin !== true) throw new Error('الإرجاع للمدير فقط');
  const mid = ovdC_(req.mid, 40), actor = ovdC_(req.actor, 80), lock = LockService.getScriptLock();
  if (!mid) throw new Error('رقم الموعد ناقص');
  lock.waitLock(20000);
  try {
    const sh = ovdSheet_(), rows = ovdRead_(sh), i = rows.findIndex(r => r[0] === mid);
    if (i === -1) throw new Error('الحالة غير موجودة');
    const r = rows[i], now = ovdNow_();
    if (r[11] !== 'تم التقديم') throw new Error('الإرجاع للمواعيد المقدّمة فقط. الحالة: ' + r[11]);
    r[13] = 'قُدّم إلى ' + r[12] + '، ورجع إلى ' + r[7] + ' بطلب المريض بتاريخ ' + now.slice(0, 10);
    r[11] = 'بطلب المريض'; r[12] = r[7]; r[14] = actor; r[16] = now; r[17] = now;
    sh.getRange(i + 2, 1, 1, OVD.HEAD.length).setNumberFormat('@').setValues([r]);
    CacheService.getScriptCache().remove(PORTAL_API.CACHE_LIST);
    return { mid: mid, status: r[11], clinic: r[5], back_to: r[7] };
  } finally {
    lock.releaseLock();
  }
}

/* المواعيد المقدّمة اللي مهلتها ما انتهت، مفهرسة بالسجل المدني (لعلامة «موعد مقدّم» في طلبات التعديل). الخطأ هنا ما يوقف القائمة */
function ovdAdvanced_() {
  const map = {};
  try {
    const today = ovdToday_();
    ovdRead_(ovdSheet_()).forEach(r => {
      if (r[11] !== 'تم التقديم' || !/^\d{4}-\d{2}-\d{2}/.test(r[8]) || r[8].slice(0, 10) < today) return;
      const id = ovdDigits_(r[2]);
      if (id) (map[id] = map[id] || []).push({ mid: r[0], clinic: r[5], due: r[8].slice(0, 10), old: r[7], cur: r[12] });
    });
  } catch (e) { console.log('ovdAdvanced: ' + e); }
  return map;
}
function ovdDigits_(v) { return String(v || '').replace(/[٠-٩]/g, d => '٠١٢٣٤٥٦٧٨٩'.indexOf(d)).replace(/\D/g, ''); }
function ovdWords_(v) {
  return String(v || '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').split(/[^\u0621-\u064A]+/).map(w => w.replace(/^ال/, ''))
    .filter(w => w.length > 2 && ['عياده', 'عيادات', 'فرز', 'تخصص', 'عامه', 'طب'].indexOf(w) === -1);
}
/* نفس المريض ونفس العيادة (كلمة مشتركة تكفي لأن أسماء العيادات تختلف بين موعد والنموذج)، أو عيادة الطلب فاضية */
function ovdMatch_(map, nid, clinic) {
  const list = map[ovdDigits_(nid)], w = ovdWords_(clinic);
  if (!list) return null;
  return list.find(a => !w.length || ovdWords_(a.clinic).some(x => w.indexOf(x) !== -1)) || null;
}

/* مؤشرات (أعداد فقط، بدون بيانات مرضى): المقفلة خلال الفترة حسب تاريخ الإقفال + الوضع الحالي */
function ovdStats_(req) {
  const from = /^\d{4}-\d{2}-\d{2}$/.test(String(req.from)) ? String(req.from) : '0000-00-00';
  const to = /^\d{4}-\d{2}-\d{2}$/.test(String(req.to)) ? String(req.to) : '9999-99-99';
  const T = { added: 0, back: 0, done: 0, doneInTime: 0, resolved: 0, expired: 0, open: 0, urgent: 0, failed: 0 };
  const by = {};
  const k = c => (by[c || '—'] = by[c || '—'] || { clinic: c || '—', added: 0, done: 0, resolved: 0, expired: 0, open: 0 });
  ovdRead_(ovdSheet_()).forEach(r => {
    if (!r[0]) return;
    const added = String(r[15]).slice(0, 10), closed = String(r[17]).slice(0, 10), st = r[11], c = k(r[5]);
    if (added >= from && added <= to) { T.added++; c.added++; }
    if (OVD.OPEN.indexOf(st) !== -1) {
      T.open++; c.open++;
      if (st === 'تعذر') T.failed++;
      if (ovdLive_(r[8], r[9], r[10]).priority === 'عاجل') T.urgent++;
      return;
    }
    if (closed < from || closed > to) return;
    if (st === 'تم التقديم') { T.done++; c.done++; if (r[12] && r[8] && r[12] <= r[8]) T.doneInTime++; }
    else if (st === 'انحلت') { T.resolved++; c.resolved++; }
    else if (st === 'بطلب المريض') T.back++; // للعلم فقط، ما يدخل نسبة الحل
    else if (st === 'انتهت المهلة') { T.expired++; c.expired++; }
  });
  const fin = T.done + T.resolved + T.expired;
  T.rate = fin ? Math.round((T.done + T.resolved) * 100 / fin) : null;
  const clinics = Object.keys(by).map(x => by[x]).filter(x => x.added || x.done || x.resolved || x.expired || x.open)
    .sort((a, b) => b.open - a.open || b.expired - a.expired);
  return { total: T, clinics: clinics, from: from, to: to };
}

/* تشغيل من المحرر للتجربة فقط: يحذف الحالات التجريبية (رقم الموعد يبدأ بـ TEST) ورسائلها */
function ovdClearTests() {
  const sh = ovdSheet_();
  let n = 0;
  for (let i = sh.getLastRow(); i >= 2; i--) if (String(sh.getRange(i, 1).getValue()).indexOf('TEST') === 0) { sh.deleteRow(i); n++; }
  const m = opsSheet_(OPS.SHEET_MSG), mc = m.getRange(1, 1, 1, m.getLastColumn()).getValues()[0].indexOf('رقم الطلب') + 1;
  if (mc > 0) for (let i = m.getLastRow(); i >= 2; i--) if (String(m.getRange(i, mc).getValue()).indexOf('TEST') === 0) { m.deleteRow(i); n++; }
  return 'حُذف ' + n;
}
