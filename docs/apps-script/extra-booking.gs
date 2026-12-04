/*******************************************************
 * حجز موعد إضافي (تجربة المريض) — قسم في آخر ملف OpsCoord.gs بسكربت شيت «OPD Services Responses»
 * (إضافة فقط — لا يغيّر أي منطق موجود؛ نموذج Google القديم يبقى شغّالاً)
 *
 * - المنصة: صفحة «حجز موعد إضافي» عبر دالة Supabase «pebook» (صلاحية pe_book، والمدير).
 * - التخزين: شيت مستقل «حجز موعد إضافي – تجربة المريض» في درايف صاحب السكربت (يُنشأ تلقائياً)،
 *   فيه تبويب «الحجوزات» وتبويب «سجل رسائل تجربة المريض». بيانات المرضى هنا فقط، ولا تُخزَّن في Supabase.
 * - كل حجز يضيف رسالة (بطاقة الموعد) في سجل الرسائل، والموظف يرسلها بواتساب ويعلّمها «تم الإرسال».
 ********************************************************/
const PB = {
  PROP_ID: 'PE_BOOK_SHEET_ID',
  FILE: 'حجز موعد إضافي – تجربة المريض',
  TAB: 'الحجوزات',
  TAB_MSG: 'سجل رسائل تجربة المريض',
  HEAD: ['رقم الحجز', 'تاريخ الإدخال', 'الموظف', 'اسم المراجع', 'الهوية أو الملف', 'الجوال', 'العيادة', 'الطبيب',
         'التاريخ', 'اليوم', 'الفترة', 'وقت الحضور', 'سبب الحجز', 'ملاحظة الجدول', 'رقم العيادة'],
  HEAD_MSG: ['رقم الحجز', 'تاريخ الإدخال', 'الاسم', 'الجوال', 'نص الرسالة', 'الحالة', 'أرسلها', 'وقت الإرسال'],
  DAYS: ['الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت'],
  LIST_MAX: 300
};

function pbBook_() {
  const props = PropertiesService.getScriptProperties();
  const id = props.getProperty(PB.PROP_ID);
  let ss;
  if (id) ss = SpreadsheetApp.openById(id);
  else {
    ss = SpreadsheetApp.create(PB.FILE);
    props.setProperty(PB.PROP_ID, ss.getId());
    const first = ss.getSheets()[0];
    pbTab_(ss, PB.TAB, PB.HEAD);
    pbTab_(ss, PB.TAB_MSG, PB.HEAD_MSG);
    ss.deleteSheet(first);
  }
  return ss;
}

function pbTab_(ss, name, head) {
  let sh = ss.getSheetByName(name);
  if (sh) return sh;
  sh = ss.insertSheet(name);
  sh.getRange(1, 1, 1, head.length).setValues([head]).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
  sh.setFrozenRows(1);
  sh.setRightToLeft(true);
  sh.getRange(2, 1, sh.getMaxRows() - 1, head.length).setNumberFormat('@');
  return sh;
}

function pbC_(v, max) { return String(v === null || v === undefined ? '' : v).replace(/\s+/g, ' ').trim().slice(0, max || 120); }
function pbNow_() { return Utilities.formatDate(new Date(), 'Asia/Riyadh', 'yyyy-MM-dd HH:mm'); }

function pbRows_(sh, n) {
  const last = sh.getLastRow();
  return last < 2 ? [] : sh.getRange(2, 1, last - 1, n).getValues().map(r => r.map(v => String(v)));
}

function pbAppend_(sh, row) {
  const r = sh.getLastRow() + 1;
  if (r > sh.getMaxRows()) sh.insertRowsAfter(sh.getMaxRows(), 200);
  sh.getRange(r, 1, 1, row.length).setNumberFormat('@').setValues([row]);
}

function pbPortal_(req) {
  try {
    const a = String(req.action || '');
    if (a === 'pbSave') return { ok: true, data: pbSave_(req) };
    if (a === 'pbList') return { ok: true, data: pbList_(req) };
    if (a === 'pbMsgs') return { ok: true, data: pbMsgs_() };
    if (a === 'pbSent') return { ok: true, data: pbSent_(req) };
    if (a === 'pbStats') return { ok: true, data: pbStats_(req) };
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('pb ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function pbSave_(req) {
  const d = req.data && typeof req.data === 'object' ? req.data : {};
  const by = pbC_(req.actor, 80);
  const name = pbC_(d.pt_name, 150), pid = pbC_(d.pt_id, 30).replace(/\s/g, ''), phone = pbC_(d.phone, 15).replace(/\D/g, '');
  const room = pbC_(d.room, 10), clinic = pbC_(d.clinic, 120), doctor = pbC_(d.doctor, 150), date = pbC_(d.date, 10), time = pbC_(d.time, 20), period = pbC_(d.period, 30);
  if (name.split(' ').filter(Boolean).length < 3) throw new Error('اكتب اسم المراجع (ثلاثي على الأقل)');
  if (pid.length < 4) throw new Error('اكتب رقم الهوية أو رقم الملف');
  if (!/^05\d{8}$/.test(phone)) throw new Error('رقم الجوال لازم يبدأ بـ 05 ويتكون من 10 أرقام');
  if (!clinic) throw new Error('اختر العيادة');
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date)) throw new Error('اختر التاريخ');
  if (!time) throw new Error('اختر الفترة');
  const day = PB.DAYS[new Date(date + 'T12:00:00Z').getUTCDay()];
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    const ss = pbBook_(), sh = pbTab_(ss, PB.TAB, PB.HEAD), msh = pbTab_(ss, PB.TAB_MSG, PB.HEAD_MSG);
    const year = Utilities.formatDate(new Date(), 'Asia/Riyadh', 'yyyy');
    const prefix = 'EXB-' + year + '-';
    let n = 0;
    const last = sh.getLastRow();
    if (last >= 2) sh.getRange(Math.max(2, last - 50), 1, Math.min(51, last - 1), 1).getValues()
      .forEach(r => { const s = String(r[0]); if (s.indexOf(prefix) === 0) n = Math.max(n, parseInt(s.slice(prefix.length), 10) || 0); });
    const ref = prefix + ('000' + (n + 1)).slice(-4), now = pbNow_();
    pbAppend_(sh, [ref, now, by, name, pid, phone, clinic, doctor, date, day, period, time, pbC_(d.reason, 300), pbC_(d.note, 200), room]);
    const text = 'مستشفى الرس العام – العيادات الخارجية\nتم حجز موعد لكم في عيادة ' + clinic + (room ? ' (رقم ' + room + ')' : '') +
      ' يوم ' + day + ' ' + date + '، وقت الحضور ' + time + '. مرفق بطاقة الموعد.\nنتمنى لكم دوام الصحة والعافية.';
    pbAppend_(msh, [ref, now, name, phone, text, 'بانتظار الإرسال', '', '']);
    return { ref: ref, at: now, by: by, day: day, text: text };
  } finally {
    lock.releaseLock();
  }
}

function pbList_(req) {
  const q = pbC_(req.q, 80).toLowerCase();
  const rows = pbRows_(pbTab_(pbBook_(), PB.TAB, PB.HEAD), PB.HEAD.length).filter(r => r[0]);
  const out = rows.filter(r => !q || r.join(' ').toLowerCase().indexOf(q) !== -1).reverse().slice(0, PB.LIST_MAX)
    .map(pbObj_);
  return { rows: out, total: rows.length };
}

function pbObj_(r) {
  return { ref: r[0], at: r[1], by: r[2], name: r[3], pid: r[4], phone: r[5], clinic: r[6], doctor: r[7],
           date: r[8], day: r[9], period: r[10], time: r[11], reason: r[12], note: r[13], room: r[14] };
}

function pbMsgs_() {
  const ss = pbBook_();
  const rows = pbRows_(pbTab_(ss, PB.TAB_MSG, PB.HEAD_MSG), PB.HEAD_MSG.length).filter(r => r[0]);
  const bk = {};
  pbRows_(pbTab_(ss, PB.TAB, PB.HEAD), PB.HEAD.length).forEach(r => { if (r[0]) bk[r[0]] = pbObj_(r); });
  const cut = Utilities.formatDate(new Date(Date.now() - 7 * 86400000), 'Asia/Riyadh', 'yyyy-MM-dd');
  return {
    rows: rows.filter(r => r[5] !== 'تم الإرسال' || String(r[7]).slice(0, 10) >= cut).reverse().slice(0, PB.LIST_MAX)
      .map(r => ({ ref: r[0], at: r[1], name: r[2], phone: r[3], text: r[4], status: r[5], sent_by: r[6], sent_at: r[7], booking: bk[r[0]] || null }))
  };
}

function pbSent_(req) {
  const ref = pbC_(req.ref, 30);
  const lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    const sh = pbTab_(pbBook_(), PB.TAB_MSG, PB.HEAD_MSG), rows = pbRows_(sh, PB.HEAD_MSG.length);
    const i = rows.findIndex(r => r[0] === ref);
    if (i === -1) throw new Error('الرسالة غير موجودة');
    sh.getRange(i + 2, 6, 1, 3).setNumberFormat('@').setValues([['تم الإرسال', pbC_(req.actor, 80), pbNow_()]]);
    return { ref: ref };
  } finally {
    lock.releaseLock();
  }
}

/* مؤشرات (أعداد فقط): الحجوزات خلال الفترة حسب تاريخ الإدخال، لكل عيادة ولكل موظف، والرسائل المرسلة والمعلّقة */
function pbStats_(req) {
  const from = /^\d{4}-\d{2}-\d{2}$/.test(String(req.from)) ? String(req.from) : '0000-00-00';
  const to = /^\d{4}-\d{2}-\d{2}$/.test(String(req.to)) ? String(req.to) : '9999-99-99';
  const ss = pbBook_();
  const rows = pbRows_(pbTab_(ss, PB.TAB, PB.HEAD), PB.HEAD.length).filter(r => r[0] && r[1].slice(0, 10) >= from && r[1].slice(0, 10) <= to);
  const refs = {};
  rows.forEach(r => { refs[r[0]] = 1; });
  let sent = 0, pending = 0;
  pbRows_(pbTab_(ss, PB.TAB_MSG, PB.HEAD_MSG), PB.HEAD_MSG.length).forEach(m => {
    if (!refs[m[0]]) return;
    if (m[5] === 'تم الإرسال') sent++; else pending++;
  });
  const count = idx => {
    const o = {};
    rows.forEach(r => { const k = r[idx] || '—'; o[k] = (o[k] || 0) + 1; });
    return Object.keys(o).map(k => ({ name: k, n: o[k] })).sort((a, b) => b.n - a.n);
  };
  return { total: rows.length, sent: sent, pending: pending, clinics: count(6), staff: count(2), from: from, to: to };
}

/* تشغيل من المحرر للتجربة فقط: يحذف الحجوزات التجريبية (الاسم يبدأ بـ «اختبار») ورسائلها */
function pbClearTests() {
  const ss = pbBook_();
  let n = 0;
  [[PB.TAB, 4], [PB.TAB_MSG, 3]].forEach(([tab, col]) => {
    const sh = ss.getSheetByName(tab);
    if (!sh) return;
    for (let i = sh.getLastRow(); i >= 2; i--) if (String(sh.getRange(i, col).getValue()).indexOf('اختبار') === 0) { sh.deleteRow(i); n++; }
  });
  return 'حُذف ' + n;
}
