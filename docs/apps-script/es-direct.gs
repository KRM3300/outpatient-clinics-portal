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
    payload: JSON.stringify(Object.assign({ action: action, secret: p.getProperty('PORTAL_SECRET') }, body))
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

function esSubmit_(d, source, key) {
  const now = new Date().toISOString();
  const data = Object.assign({}, d, { source: source, key: key || Utilities.getUuid(), ts: now });
  let res;
  try { res = esCall_('submit', { data: data }); }
  catch (err) {
    console.log('es submit queued: ' + err);
    const lock = LockService.getScriptLock();
    lock.waitLock(25000);
    try { esQueueSheet_().appendRow([data.key, now, JSON.stringify(data), 'معلّق', '', now]); SpreadsheetApp.flush(); }
    finally { lock.releaseLock(); }
    return { ref: '', queued: true };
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
    const row = at[String(keyOf(it))];
    const base = row ? sh.getRange(row, 1, 1, h.length).getValues()[0] : new Array(h.length).fill('');
    const out = base.map((v, i) => (cols[h[i]] ? (/^'/.test(cols[h[i]](it)) ? cols[h[i]](it) : esCell_(cols[h[i]](it))) : v));
    if (row) sh.getRange(row, 1, 1, h.length).setValues([out]); else add.push(out);
  });
  if (add.length) sh.getRange(sh.getLastRow() + 1, 1, add.length, h.length).setValues(add);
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
