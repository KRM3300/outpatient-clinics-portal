/*******************************************************
 * EsDirect.gs: حفظ طلبات الخدمات الإلكترونية في المنصة مباشرة (إضافة فقط)
 * ما يشتغل إلا إذا خاصية ES_DIRECT = on. غير كذا كل شي على الوضع الحالي، والرجوع بإطفاء الخاصية.
 * - esSubmit_: من صفحة المراجعين والمساعد. إذا ما ردت المنصة ينحفظ الطلب في «طلبات معلقة» ويُعاد إرساله بنفس المفتاح.
 * - esFlush: يرفع المعلّق. esNightly: يحدّث تبويبات الشيت وسجل الرسائل مرة آخر اليوم.
 *******************************************************/
const ES = { QUEUE: 'طلبات معلقة', QHEAD: ['المفتاح', 'وقت الطلب', 'البيانات', 'الحالة', 'رقم الطلب', 'آخر محاولة'] };

function esOn_() { return PropertiesService.getScriptProperties().getProperty('ES_DIRECT') === 'on'; }

/* يرجع رد المنصة، ويرمي خطأ فقط إذا ما وصلها الطلب أو تعطلت (مو إذا رفضت البيانات) */
function esCall_(action, body) {
  const p = PropertiesService.getScriptProperties();
  const r = UrlFetchApp.fetch(p.getProperty('ES_GATE_URL'), {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    payload: JSON.stringify(Object.assign({ action: action, secret: p.getProperty('ES_KEY') }, body))
  });
  if (r.getResponseCode() !== 200) throw new Error('gate ' + r.getResponseCode());
  return JSON.parse(r.getContentText());
}

function esQueueSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(ES.QUEUE);
  if (!sh) { sh = ss.insertSheet(ES.QUEUE); sh.getRange(1, 1, 1, ES.QHEAD.length).setValues([ES.QHEAD]); sh.hideSheet(); }
  return sh;
}

/* رقم مؤقت للمراجع إذا انحفظ طلبه «معلّق». يبقى مع الطلب، ويتعرّف عليه المساعد */
function esTemp_() { return 'W' + Date.now().toString(36).toUpperCase(); }

/* من صفحة المراجعين. تُفحص قبل القفل وبعده، علشان طلب وصل لحظة التحويل ما يروح للشيت بعد ما انتقلت الخدمة */
function esWeb_(d) { return { ref: esSubmit_(d, 'صفحة المريض').ref }; }
/* حفظ موظف وصل للسكربت لحظة التحويل: ما نكتبه في الشيت، ونطلب منه يعيد الحفظ */
function esMoved_() { if (esOn_()) throw new Error('انتقلت الخدمة للحفظ المباشر في المنصة. حدّث الصفحة وأعد الحفظ'); }

function esSubmit_(d, source, key, extra) {
  const now = new Date().toISOString();
  const data = Object.assign({}, d, { source: source, key: key || Utilities.getUuid(), ts: now, extra: extra || {} });
  let res;
  try { res = esCall_('submit', { data: data }); }
  catch (err) {
    console.log('es submit queued: ' + err);
    data.extra = Object.assign({}, data.extra, { temp: esTemp_() });
    const lock = LockService.getScriptLock();
    lock.waitLock(25000);
    try { esQueueSheet_().appendRow([data.key, now, JSON.stringify(data), 'معلّق', '', now]); SpreadsheetApp.flush(); }
    finally { lock.releaseLock(); }
    return { ref: data.extra.temp, queued: true };
  }
  if (!res.ok) throw new Error(res.error || 'تعذر حفظ الطلب');
  return { ref: res.ref, duplicate: !!res.duplicate, queued: false };
}

/* يرفع المعلّق. اللي ترفضه المنصة يبقى ظاهراً «مرفوض» وما ينحذف */
function esFlush() {
  const sh = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(ES.QUEUE);
  if (!sh || sh.getLastRow() < 2) return { sent: 0, left: 0 };
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(5000)) return { busy: true };
  let sent = 0, left = 0;
  try {
    const rows = sh.getRange(2, 1, sh.getLastRow() - 1, ES.QHEAD.length).getValues();
    for (let i = 0; i < rows.length; i++) {
      if (rows[i][3] !== 'معلّق') continue;
      let res;
      try { res = esCall_('submit', { data: JSON.parse(rows[i][2]) }); }
      catch (err) { left = rows.slice(i).filter(r => r[3] === 'معلّق').length; break; }
      // بعد ما يوصل المنصة ما نترك بيانات المراجع في الطابور
      sh.getRange(i + 2, 3, 1, 4).setValues([[res.ok ? '' : rows[i][2], res.ok ? 'وصل' : 'مرفوض: ' + res.error, res.ref || '', new Date().toISOString()]]);
      if (res.ok) sent++;
    }
  } finally { lock.releaseLock(); }
  return { sent: sent, left: left };
}

const ES_COLS = {
  'طابع زمني': r => new Date(r.created_at), 'نوع الخدمة': r => r.service, 'الإسم رباعي': r => r.name, 'رقم الهوية': r => "'" + r.nid,
  'تاريخ الميلاد': r => "'" + r.dob, 'رقم الجوال': r => String(r.mobile).replace(/^0/, ''), 'العيادة': r => r.clinic, 'الفترة': r => r.period,
  'الطبيب': r => r.doctor, 'اسم الطبيب': r => r.doctor, 'سبب عدم الحضور': r => r.reason, 'الغرض من التعديل': r => r.reason,
  'تاريخ الموعد المراد تعديله': r => r.appt_date, 'تاريخ الموعد المراد إلغاؤه': r => r.appt_date, 'ملاحظات أو طلبات خاصة': r => r.notes, 'ملاحظات': r => r.notes,
  'جهة العمل': r => r.employer, 'تاريخ المراجعة': r => "'" + r.visit_date, 'وقت تسجيل الوصول': r => "'" + r.arrival, 'وقت نهاية الموعد': r => "'" + r.end_time,
  'حالة الطلب': r => r.status, 'اسم الموظف': r => r.employee, 'ملاحظات موظف الاستقبال': r => r.staff_note,
  'رقم صف الرد الخام': r => r.ref, 'تاريخ آخر تغيير للحالة': r => (r.final_at ? new Date(r.final_at) : '')
};
const ES_MSG_COLS = {
  'تاريخ النسخ إلى سجل الرسائل': m => new Date(m.copied_at), 'طابع زمني': m => new Date(m.ts), 'الإسم رباعي': m => m.name, 'رقم الجوال': m => String(m.mobile).replace(/^0/, ''),
  'العيادة': m => m.clinic, 'ملاحظات موظف الاستقبال': m => m.note, 'حالة الرسالة': m => m.status, 'اسم الموظف': m => m.employee,
  'رقم صف الرد الخام': m => m.ref || '', 'مفتاح سجل الرسائل': m => m.key
};
/* نص المراجع اللي يبدأ بـ = أو + أو @ ما ينحسب معادلة في الشيت */
function esCell_(v) { return typeof v === 'string' && /^[=+@]/.test(v) ? "'" + v : v; }

/* يحدّث الصف الموجود بمفتاحه أو يضيفه. ما يلمس عموداً ما نعرفه */
function esUpsert_(sh, items, cols, keyHeader, keyOf) {
  if (!items.length) return 0;
  const norm = h => String(h || '').replace(/[\u200B-\u200F\u202A-\u202E\u2066-\u2069\u00A0\uFEFF]/g, ' ').replace(/\s+/g, ' ').trim();
  const h = sh.getRange(1, 1, 1, sh.getLastColumn()).getValues()[0].map(norm);
  const kC = h.indexOf(keyHeader);
  if (kC < 0) throw new Error('عمود «' + keyHeader + '» غير موجود في ' + sh.getName());
  const n = sh.getLastRow() - 1, at = {};
  if (n > 0) sh.getRange(2, kC + 1, n, 1).getValues().forEach((r, i) => { at[String(r[0]).trim()] = i + 2; });
  const add = [];
  items.forEach(it => {
    // رقم منتهي برقم الصف: نرجع لنفس الصف إذا اسمه ما تغيّر، ونترك رقمه الأصلي
    const key = String(keyOf(it)), m = at[key] ? null : /[-#]r(\d+)$/.exec(key), nC = h.indexOf('الإسم رباعي');
    const byRow = m && Number(m[1]) <= n + 1 && nC >= 0 && String(sh.getRange(Number(m[1]), nC + 1).getValue()).trim() === String(it.name).trim();
    const row = at[key] || (byRow ? Number(m[1]) : 0);
    const base = row ? sh.getRange(row, 1, 1, h.length).getValues()[0] : new Array(h.length).fill('');
    const out = base.map((v, i) => (cols[h[i]] && !(byRow && i === kC) ? (/^'/.test(cols[h[i]](it)) ? cols[h[i]](it) : esCell_(cols[h[i]](it))) : v));
    // القوائم المنسدلة ترفض اسم موظف جديد أو رد موعد، فتنشال من الصف المكتوب فقط (الصف 2 يبقى، منه تُقرأ القوائم)
    if (row) { const g = sh.getRange(row, 1, 1, h.length); if (row > 2) g.clearDataValidations(); g.setValues([out]); } else add.push(out);
  });
  if (add.length) {
    const at0 = sh.getLastRow() + 1, lack = at0 + add.length - 1 - sh.getMaxRows();
    if (lack > 0) sh.insertRowsAfter(sh.getMaxRows(), lack);
    sh.getRange(at0, 1, add.length, h.length).clearDataValidations().setValues(add);
  }
  return items.length;
}

function esNightly() {
  if (!esOn_()) return { off: true };
  const flushed = esFlush();
  const p = PropertiesService.getScriptProperties();
  const res = esCall_('export', { since: p.getProperty('ES_LAST_EXPORT') || '2026-12-01T00:00:00Z' });
  if (!res.ok) throw new Error('export: ' + res.error);
  const ss = SpreadsheetApp.getActiveSpreadsheet(), by = {};
  res.data.requests.forEach(r => (by[r.sheet] = by[r.sheet] || []).push(r));
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    Object.keys(by).forEach(name => {
      const sh = ss.getSheetByName(name);
      if (!sh) throw new Error('تبويب غير موجود: ' + name);
      esUpsert_(sh, by[name], ES_COLS, 'رقم صف الرد الخام', r => r.ref);
    });
    esUpsert_(ss.getSheetByName('سجل الرسائل'), res.data.messages, ES_MSG_COLS, 'مفتاح سجل الرسائل', m => m.key);
    SpreadsheetApp.flush();
    // ما يتقدم التاريخ إلا بعد ما ينكتب كل شي، فلو فشل يعيد من نفس النقطة
    p.setProperty('ES_LAST_EXPORT', res.data.at);
  } finally { lock.releaseLock(); }
  return { requests: res.data.requests.length, messages: res.data.messages.length, flushed: flushed };
}

/* ================= النقل والتشغيل ================= */
const ES_TABS = ['تجديد الموعد', 'إعادة جدولة تعطل النظام', 'تعديل الموعد', 'إلغاء الموعد', 'الاستعلام عن موعد', 'إثبات المراجعة'];
function esIso_(v) { const t = v instanceof Date ? v : new Date(v); return v === '' || v == null || isNaN(t.getTime()) ? '' : t.toISOString(); }
function esMob_(v) { const d = String(v == null ? '' : v).replace(/\D/g, '').replace(/^(00966|966)/, ''); return /^5\d{8}$/.test(d) ? '0' + d : d; }
function esText_(v) { return v instanceof Date ? esIso_(v) : String(v == null ? '' : v).replace(/^'/, '').trim(); }

/* يقرأ الشيت كما هو. أي صف له وقت طلب ينحسب، ولو ناقص رقم ياخذ رقم صفه */
function esReadSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet(), requests = [], messages = [];
  const hiddenMap = typeof getHiddenMap_ === 'function' ? getHiddenMap_(ss) : null;
  const hid = (name, row) => (hiddenMap && hiddenMap[name] && hiddenMap[name][row - 1] ? 'true' : '');
  const rowsOf = sh => {
    if (!sh || sh.getLastRow() < 2) return [];
    const v = sh.getRange(1, 1, sh.getLastRow(), sh.getLastColumn()).getValues();
    const h = v[0].map(x => String(x || '').replace(/[\u200B-\u200F\u202A-\u202E\u2066-\u2069\u00A0\uFEFF]/g, ' ').replace(/\s+/g, ' ').trim());
    return v.slice(1).map((r, i) => ({ row: i + 2, g: (...n) => { for (const k of n) { const c = h.indexOf(k); if (c >= 0 && r[c] !== '') return r[c]; } return ''; } }));
  };
  ES_TABS.forEach(name => rowsOf(ss.getSheetByName(name)).forEach(o => {
    const g = o.g, ts = esIso_(g('طابع زمني'));
    if (g('طابع زمني') === '') return;
    if (!ts) throw new Error('وقت غير مقروء في ' + name + ' صف ' + o.row);
    requests.push({ row: o.row, ref: esText_(g('رقم صف الرد الخام')) || name + '-r' + o.row, sheet: name, service: esText_(g('نوع الخدمة')), ts: ts, name: esText_(g('الإسم رباعي')), nid: esText_(g('رقم الهوية')),
      dob: esText_(g('تاريخ الميلاد')), mobile: esMob_(g('رقم الجوال')), clinic: esText_(g('العيادة')), period: esText_(g('الفترة')), doctor: esText_(g('الطبيب', 'اسم الطبيب')),
      reason: esText_(g('سبب عدم الحضور', 'الغرض من التعديل')), apptDate: esText_(g('تاريخ الموعد المراد تعديله', 'تاريخ الموعد المراد إلغاؤه', 'تاريخ الموعد')), notes: esText_(g('ملاحظات أو طلبات خاصة', 'ملاحظات')),
      employer: esText_(g('جهة العمل')), visitDate: esText_(g('تاريخ المراجعة')), arrival: esText_(g('وقت تسجيل الوصول')), endTime: esText_(g('وقت نهاية الموعد')),
      status: esText_(g('حالة الطلب')), staffNote: esText_(g('ملاحظات موظف الاستقبال')), employee: esText_(g('اسم الموظف')), changed: esIso_(g('تاريخ آخر تغيير للحالة')),
      source: esText_(g('مصدر الطلب')), key: esText_(g('مفتاح الطلب الخارجي')), fp: esText_(g('بصمة الطلب')), requester: esText_(g('مقدم الطلب')), verify: esText_(g('التحقق')), hidden: '' });
    // مخفي وبدون حالة = طلب قديم مقفل في الشيت، ينتقل للبحث والأرقام وما يطلع للموظفين كأنه جديد
    const q = requests[requests.length - 1]; if (esOpen_(q)) q.hidden = hid(name, o.row);
  }));
  rowsOf(ss.getSheetByName('سجل الرسائل')).forEach(o => {
    const g = o.g, copied = esIso_(g('تاريخ النسخ إلى سجل الرسائل'));
    if (!copied) return;
    const sla = Number(g('SLA', 'مدة الإنجاز (ساعة)'));
    messages.push({ row: o.row, key: esText_(g('مفتاح سجل الرسائل')) || 'سجل الرسائل#ROW#' + o.row, ref: esText_(g('رقم صف الرد الخام')), copied: copied, ts: esIso_(g('طابع زمني')), name: esText_(g('الإسم رباعي')),
      mobile: esMob_(g('رقم الجوال')), clinic: esText_(g('العيادة')), note: esText_(g('ملاحظات موظف الاستقبال')), status: esText_(g('حالة الرسالة')), employee: esText_(g('اسم الموظف')), sentAt: '', sla: sla > 0 ? String(sla) : '', hidden: esText_(g('حالة الرسالة')) === 'تم' ? '' : hid('سجل الرسائل', o.row) });
  });
  return { requests: esUnique_(requests, 'ref', '-r'), messages: esUnique_(messages, 'key', '#r') };
}
/* رقم مكرر في الشيت: الأول يحتفظ برقمه، والثاني ياخذ الرقم مع رقم صفه (مثل 57-r88)، وبه يرجع لصفه في تحديث نهاية اليوم */
function esUnique_(list, field, sep) {
  const seen = {};
  list.forEach(x => { if (seen[x[field]]) { x[field] += sep + x.row; x.dup = true; } seen[x[field]] = 1; });
  return list;
}
function esOpen_(r) { return !r.hidden && !(r.status === 'تم' || (r.status === 'لم يتم' && (r.staffNote !== '' || r.sheet === 'إلغاء الموعد'))); }
/* الدفعات بالتوازي: الطلبات أول، ثم رسائلها (الرسالة مربوطة بطلبها) */
function esPush_(d) {
  const p = PropertiesService.getScriptProperties(), url = p.getProperty('ES_GATE_URL'), key = p.getProperty('ES_KEY'), N = 400;
  ['requests', 'messages'].forEach(k => {
    const reqs = [];
    for (let i = 0; i < d[k].length; i += N) reqs.push({ url: url, method: 'post', contentType: 'application/json', muteHttpExceptions: true, payload: JSON.stringify({ action: 'import', secret: key, data: { [k]: d[k].slice(i, i + N) } }) });
    for (let i = 0; i < reqs.length; i += 5) UrlFetchApp.fetchAll(reqs.slice(i, i + 5)).forEach(x => { if (x.getResponseCode() !== 200 || !JSON.parse(x.getContentText()).ok) throw new Error('import ' + x.getResponseCode()); });
  });
}
/* قوائم ملاحظات الموظف من الشيت كما هي */
function esNotes_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet(), out = {};
  ES_TABS.forEach(n => { const sh = ss.getSheetByName(n); out[n] = sh && typeof portalNoteOptions_ === 'function' ? portalNoteOptions_(sh) : []; });
  return out;
}
/* الخطوة 1: نسخ كامل والخدمة شغالة (بدون قفل، ويُعاد بأمان) */
function esPreload() { const d = esReadSheet_(); esPush_(d); return { requests: d.requests.length, messages: d.messages.length }; }

/* الخطوة 2: التحويل. القفل نفسه اللي يمسكه استقبال الطلبات، فاللي يرسل وقتها ينتظر ثواني.
   ينقل ما تغيّر، يطابق كل المفتوح بالاسم، وإذا اختلف طلب واحد يلغي التحويل ويبقى كل شي على وضعه. */
function esCutover() {
  if (esOn_()) return { already: true };
  if (!esCall_('notes', { data: esNotes_() }).ok) throw new Error('notes');
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    const d = esReadSheet_(), since = Date.now() - 2 * 864e5;
    const open = d.requests.filter(esOpen_), unsent = d.messages.filter(m => m.status !== 'تم' && !m.hidden);
    esPush_({ requests: d.requests.filter(r => esOpen_(r) || new Date(r.changed || r.ts).getTime() > since), messages: d.messages.filter(m => m.status !== 'تم' || new Date(m.copied).getTime() > since) });
    const c = esCall_('check', {}).data;
    const miss = (want, have) => { const s = new Set(have); return want.filter(x => !s.has(x)).length; };
    const lost = miss(open.map(r => r.sheet + '#' + r.ref), c.open) + miss(unsent.map(m => m.key), c.unsent);
    if (lost || c.open.length !== open.length || c.unsent.length !== unsent.length || c.total !== d.requests.length || c.messages !== d.messages.length)
      return { live: false, reason: 'ما تطابق', lost: lost, sheet: [d.requests.length, open.length, d.messages.length, unsent.length], portal: [c.total, c.open.length, c.messages, c.unsent.length] };
    if (!esCall_('live', { on: true }).ok) throw new Error('live');
    PropertiesService.getScriptProperties().setProperties({ ES_DIRECT: 'on', ES_LAST_EXPORT: new Date(Date.now() - 6e5).toISOString() });
    return { live: true, open: open.length, unsent: unsent.length };
  } finally { lock.releaseLock(); }
}
/* الرجوع: يكتب آخر حالة في الشيت أول، ثم يطفي. اللي وصل المنصة يصير في الشيت */
function esRollback() {
  const r = esNightly();
  esCall_('live', { on: false });
  PropertiesService.getScriptProperties().setProperty('ES_DIRECT', 'off');
  return r;
}

/* مرة وحدة من المحرر: يولّد المفتاح ويطبع بصمته فقط (تتسجل في opd_es_settings.gate_hash) */
function esSetup() {
  const p = PropertiesService.getScriptProperties();
  if (!p.getProperty('ES_KEY')) p.setProperty('ES_KEY', (Utilities.getUuid() + Utilities.getUuid()).replace(/-/g, ''));
  p.setProperty('ES_GATE_URL', 'https://omugonzzrulsdpnycact.supabase.co/functions/v1/esgate');
  const h = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, p.getProperty('ES_KEY'), Utilities.Charset.UTF_8);
  console.log('gate hash ' + h.map(b => ((b + 256) % 256).toString(16).padStart(2, '0')).join(''));
}

/* ================= مساعد الواتساب =================
   نفس شروط BotApi.gs ونفس شكل الرد، والقراءة من المنصة بدل الشيت. في BotApi.gs سطر واحد أول كل دالة:
     botSubmit_: if (esOn_()) return esBotSubmit_(req);     botStatus_: if (esOn_()) return esBotStatus_(req); */
function esBotSubmit_(req) {
  const key = botKey_(req), wa = normalizeSaMobile_(req.waFrom), d = botValidate_(req.data, req.waFrom), fp = botFingerprint_(d, wa);
  const rk = botRecentGet_('k', key), rf = botRecentGet_('f', fp);
  if (rk) return { ok: true, ref: rk.ref, duplicate: true, reason: 'same_key', routed: rk.routed };
  if (rf) return { ok: true, ref: rf.ref, duplicate: true, reason: 'same_content', routed: rf.routed };
  const affects = d.service === 'إلغاء الموعد' || d.service === 'تعديل الموعد';
  let rows = null, known = false;
  try { rows = esCall_('byNid', { nid: d.nid, days: null }).data; } catch (e) { console.log('es bot read: ' + e); }
  if (rows) {
    const k = rows.find(r => r.key === key);
    if (k) return { ok: true, ref: k.ref, duplicate: true, reason: 'same_key', routed: true };
    const f = rows.find(r => r.fp === fp && new Date(r.ts).getTime() >= Date.now() - BOT_API.FP_WINDOW_MS);
    if (f) return { ok: true, ref: f.ref, duplicate: true, reason: 'same_content', routed: true };
    if (req.confirmNew !== true) {
      const o = rows.find(r => r.sheet === botTabOf_(d.service) && r.status === '' && r.clinic === String(d.clinic || '') && (d.service !== 'إثبات مراجعة' || r.visitDate === d.visitDate));
      if (o) return { ok: false, error: 'similar_open', openRef: o.ref };
    }
    known = rows.some(r => normalizeSaMobile_(r.mobile) === wa);
  }
  // المنصة ما ردت: ما نقدر نتأكد من الرقم، فيبقى الطلب محتاج تأكيد الموظف
  const verify = known ? 'رقم معروف' : (affects ? 'يلزم تأكيد من المراجع قبل التنفيذ' : 'رقم جديد');
  const res = esSubmit_(d, BOT_API.SOURCE_VALUE, key, { fp: fp, requester: botRequester_(req.requester), verify: verify });
  const rec = { ref: String(res.ref), routed: true };
  botRecentPut_('k', key, rec); botRecentPut_('f', fp, rec);
  return { ok: true, ref: rec.ref, duplicate: !!res.duplicate, routed: true, verification: known ? 'known_number' : (affects ? 'staff_confirmation' : 'new_number') };
}

function esBotStatus_(req) {
  const nid = botClean_(req.nid, 20).replace(/\D/g, ''), wa = normalizeSaMobile_(req.waFrom), refIn = botClean_(req.ref, 20).toUpperCase();
  const none = { ok: true, verified: false, requests: [] };
  if (!/^[12]\d{9}$/.test(nid) || !wa || !botParseDob_(req.dob)) return none;
  const ss = SpreadsheetApp.getActiveSpreadsheet(), notes = {}, NAMES = { 'الاستعلام عن موعد': 'استعلام عن موعد', 'إثبات المراجعة': 'إثبات مراجعة' };
  const found = esCall_('byNid', { nid: nid }).data.filter(r => {
    if (normalizeSaMobile_(r.mobile) !== wa || new Date(r.ts).getTime() < Date.now() - BOT_API.STATUS_DAYS * 864e5) return false;
    const m = botDobMatch_(req.dob, r.dob);
    return m === 'full' || (m === 'year' && refIn && (refIn === String(r.ref).toUpperCase() || refIn === r.temp));
  }).map(r => {
    const sh = ss.getSheetByName(r.sheet), note = r.noteOk ? r.staffNote : (sh ? botPatientNote_(sh, r.staffNote, notes) : '');
    let status = 'قيد المعالجة', show = '';
    if (r.status === 'تم') { status = 'تم'; show = r.sheet === OPD.SHEET_INQUIRY ? note : ''; }
    else if (r.status === 'لم يتم' && (r.staffNote || !isPendingService_(r.sheet, r.status, r.staffNote))) { status = 'لم يتم'; show = note || 'تم التواصل معكم بخصوص طلبكم عبر رسالة من العيادات الخارجية.'; }
    return { ref: String(r.ref).toUpperCase(), service: NAMES[r.sheet] || r.sheet, clinic: r.clinic, submittedAt: Utilities.formatDate(new Date(r.ts), 'Asia/Riyadh', 'yyyy-MM-dd'), status: status, note: show };
  });
  return found.length ? { ok: true, verified: true, requests: found.slice(0, BOT_API.STATUS_MAX) } : none;
}

/* المواعيد المقدّمة من شيت «مواعيد تحتاج حجز» (تبقى في مكانها)، تقرأها المنصة كل 10 دقائق */
function esAdv_() { return ovdAdvanced_(); }

/* بروفة: نسخ ومطابقة بدون تحويل ولا قفل. تطبع أعداداً فقط */
function esDryRun() {
  if (esOn_()) throw new Error('الخدمة محوّلة');
  let t = Date.now(); const d = esReadSheet_(), read = Date.now() - t;
  t = Date.now(); esPush_(d); const push = Date.now() - t;
  const c = esCall_('check', {}).data, open = d.requests.filter(esOpen_), unsent = d.messages.filter(m => m.status !== 'تم' && !m.hidden);
  const miss = (w, h) => { const s = new Set(h); return w.filter(x => !s.has(x)).length; };
  console.log(JSON.stringify({ sheet: { requests: d.requests.length, open: open.length, messages: d.messages.length, unsent: unsent.length, hiddenOpen: d.requests.filter(r => r.hidden).length, hiddenMsg: d.messages.filter(m => m.hidden).length, dupRef: d.requests.filter(r => r.dup).length, dupRefOpen: open.filter(r => r.dup).length, dupKey: d.messages.filter(m => m.dup).length },
    portal: { requests: c.total, open: c.open.length, messages: c.messages, unsent: c.unsent.length }, missing: { open: miss(open.map(r => r.sheet + '#' + r.ref), c.open), unsent: miss(unsent.map(m => m.key), c.unsent) }, ms: { read: read, push: push } }));
}

/* مرة وحدة بعد التحويل: رفع المعلّق كل 10 دقائق، وتحديث الشيت الساعة 1 بعد منتصف الليل */
function esTriggers() {
  const have = ScriptApp.getProjectTriggers().map(t => t.getHandlerFunction());
  if (have.indexOf('esFlush') === -1) ScriptApp.newTrigger('esFlush').timeBased().everyMinutes(10).create();
  if (have.indexOf('esNightly') === -1) ScriptApp.newTrigger('esNightly').timeBased().atHour(1).everyDays(1).inTimezone('Asia/Riyadh').create();
  console.log('triggers ' + ScriptApp.getProjectTriggers().map(t => t.getHandlerFunction()).join(', '));
}
