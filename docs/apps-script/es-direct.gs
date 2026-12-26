/*******************************************************
 * EsDirect.gs: حفظ طلبات الخدمات الإلكترونية في المنصة مباشرة (إضافة فقط)
 * ما يشتغل إلا إذا خاصية ES_DIRECT = on. غير كذا كل شي على الوضع الحالي، والرجوع بإطفاء الخاصية.
 * - esSubmit_: من صفحة المراجعين والمساعد. إذا ما ردت المنصة ينحفظ الطلب في «طلبات معلقة» ويُعاد إرساله بنفس المفتاح.
 * - esFlush: يرفع المعلّق ويبلّغ المنصة بعدده. esNightly: يحدّث خانات الموظف في الشيت ويضيف الطلبات الجديدة مرة آخر اليوم.
 * - esRollback: الرجوع للشيت، والمنصة شغالة أو طايحة.
 *******************************************************/
const ES = { QUEUE: 'طلبات معلقة', QHEAD: ['المفتاح', 'وقت الطلب', 'البيانات', 'الحالة', 'رقم الطلب', 'آخر محاولة'] };

function esOn_() { return PropertiesService.getScriptProperties().getProperty('ES_DIRECT') === 'on'; }

/* يرجع رد المنصة، ويرمي خطأ فقط إذا ما وصلها الطلب أو تعطلت (مو إذا رفضت البيانات) */
function esCall_(action, body) {
  const p = PropertiesService.getScriptProperties();
  const r = UrlFetchApp.fetch(p.getProperty('ES_GATE_URL'), {
    method: 'post', contentType: 'application/json', muteHttpExceptions: true,
    payload: JSON.stringify(esSafe_(Object.assign({ action: action, secret: p.getProperty('ES_KEY') }, body)))
  });
  if (r.getResponseCode() === 400) return { ok: false, error: 'بيانات الطلب غير مقروءة' };
  if (r.getResponseCode() !== 200) throw new Error('gate ' + r.getResponseCode());
  return JSON.parse(r.getContentText());
}

/* رمز تالف (نصف إيموجي أو حرف فارغ) ترفضه القاعدة، فينشال من النص قبل الإرسال */
function esSafe_(v) {
  if (typeof v === 'string') return v.replace(/\u0000/g, '').replace(/[\uD800-\uDBFF](?![\uDC00-\uDFFF])/g, '').replace(/(^|[^\uD800-\uDBFF])[\uDC00-\uDFFF]+/g, '$1');
  if (Array.isArray(v)) return v.map(esSafe_);
  if (v && typeof v === 'object' && !(v instanceof Date)) { const o = {}; Object.keys(v).forEach(k => { o[k] = esSafe_(v[k]); }); return o; }
  return v;
}

function esQueueSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(ES.QUEUE);
  if (!sh) { sh = ss.insertSheet(ES.QUEUE); sh.getRange(1, 1, 1, ES.QHEAD.length).setValues([ES.QHEAD]); sh.hideSheet(); }
  return sh;
}

function esHash_(t) { return Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, t, Utilities.Charset.UTF_8).map(b => ((b + 256) % 256).toString(16).padStart(2, '0')).join(''); }
/* رقم مؤقت للمراجع إذا انحفظ طلبه «معلّق». ثابت لنفس الطلب، ويتعرّف عليه المساعد */
function esTemp_(key) { return 'W' + parseInt(esHash_(String(key)).slice(0, 10), 16).toString(36).toUpperCase(); }
/* نفس النموذج إذا انرسل مرتين خلال 10 دقائق (ضغطة ثانية أو انقطاع) ياخذ نفس المفتاح، فما يتكرر الطلب.
   المفتاح محسوب من النموذج والوقت، فضغطتين بنفس اللحظة تاخذ نفس المفتاح بدون انتظار الذاكرة المؤقتة */
function esKey_(d, source) {
  const h = esHash_(source + JSON.stringify(d)), k = 'f' + esHash_(h + Math.floor(Date.now() / 6e5)).slice(0, 40);
  try {
    const c = CacheService.getScriptCache(), old = c.get('es' + h);
    if (old) return old;
    c.put('es' + h, k, 600);
  } catch (e) { /* بدون ذاكرة مؤقتة يكفي المفتاح المحسوب */ }
  return k;
}

/* من صفحة المراجعين. تُفحص قبل القفل وبعده، علشان طلب وصل لحظة التحويل ما يروح للشيت بعد ما انتقلت الخدمة */
function esWeb_(d) { return { ref: esSubmit_(d, 'صفحة المريض').ref }; }
/* حفظ موظف وصل للسكربت لحظة التحويل: ما نكتبه في الشيت، ونطلب منه يعيد الحفظ */
function esMoved_() { if (esOn_()) throw new Error('انتقلت الخدمة للحفظ المباشر في المنصة. حدّث الصفحة وأعد الحفظ'); }

function esSubmit_(d, source, key, extra) {
  const now = new Date().toISOString();
  const data = Object.assign({}, d, { source: source, key: key || esKey_(d, source), ts: now });
  // الرقم المؤقت ينرسل من أول محاولة: لو انحفظ الطلب وانقطع الرد، نعرف إنه نفسه
  data.extra = Object.assign({}, extra, { temp: esTemp_(data.key) });
  let res;
  try { res = esCall_('submit', { data: data }); }
  catch (err) {
    console.log('es submit queued: ' + err);
    // appendRow عملية وحدة ما تحتاج قفل، فما يتعطل حفظ المراجع إذا القفل مشغول
    esQueueSheet_().appendRow([data.key, now, JSON.stringify(esSafe_(data)), 'معلّق', '', now]); SpreadsheetApp.flush();
    return { ref: data.extra.temp, queued: true };
  }
  if (!res.ok) throw new Error(res.error || 'تعذر حفظ الطلب');
  return { ref: res.ref, duplicate: !!res.duplicate, queued: false };
}

function esUp_() { try { return esCall_('byNid', { nid: '', days: 90 }).ok === true; } catch (e) { return false; } }
/* يرفع المعلّق. اللي ترفضه المنصة يبقى ظاهراً «مرفوض» وما ينحذف، وطلب واحد خربان ما يوقف اللي بعده.
   بدون قفل: الصفوف تنضاف بس وما تنحذف، وإعادة الإرسال بنفس المفتاح ما تكرر الطلب */
function esFlush() {
  const p = PropertiesService.getScriptProperties(), shut = p.getProperty('ES_CLOSING');
  if (!esOn_()) { const o = p.getProperty('ES_SYNC') ? esSync_() : esQueueToSheet_(); esRevive_(); return o; }
  // رجوع وقف في نصه والمنصة مقفلة (أطول تشغيل للسكربت 6 دقائق): نفتحها، فما تبقى معلّقة بين الاثنين
  if (shut && Date.now() - Number(shut) > 42e4) esReopen_();
  const sh = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(ES.QUEUE), n = sh ? sh.getLastRow() - 1 : 0;
  let sent = 0, left = 0, rejected = 0, oldest = '', down = false;
  const rows = n > 0 ? sh.getRange(2, 1, n, ES.QHEAD.length).getValues() : [];
  rows.forEach((row, i) => {
    if (/^مرفوض/.test(row[3])) { rejected++; return; }
    if (row[3] !== 'معلّق') return;
    const wait = () => { left++; const t = esIso_(row[1]); if (t && (!oldest || t < oldest)) oldest = t; };
    if (down) return wait();
    let d = null, res;
    try { d = JSON.parse(row[2]); } catch (e) { res = { ok: false, error: 'بيانات غير مقروءة' }; }
    if (d) try { res = esCall_('submit', { data: d }); }
    catch (err) { down = !esUp_(); return wait(); }
    // بعد ما يوصل المنصة ما نترك بيانات المراجع في الطابور
    sh.getRange(i + 2, 3, 1, 4).setValues([[res.ok ? '' : row[2], res.ok ? 'وصل' : 'مرفوض: ' + res.error, res.ref || '', new Date().toISOString()]]);
    if (res.ok) sent++; else { rejected++; sh.showSheet(); }
  });
  try { esCall_('queue', { data: { pending: left, rejected: rejected, oldest: oldest } }); } catch (e) { console.log('es queue report: ' + e); }
  return { sent: sent, left: left, rejected: rejected };
}

const ES_COLS = {
  'طابع زمني': r => new Date(r.created_at), 'نوع الخدمة': r => r.service, 'الإسم رباعي': r => r.name, 'رقم الهوية': r => "'" + r.nid,
  'تاريخ الميلاد': r => "'" + r.dob, 'رقم الجوال': r => String(r.mobile).replace(/^0/, ''), 'العيادة': r => r.clinic, 'الفترة': r => r.period,
  'الطبيب': r => r.doctor, 'اسم الطبيب': r => r.doctor, 'سبب عدم الحضور': r => r.reason, 'الغرض من التعديل': r => r.reason,
  'تاريخ الموعد المراد تعديله': r => r.appt_date, 'تاريخ الموعد المراد إلغاؤه': r => r.appt_date, 'ملاحظات أو طلبات خاصة': r => r.notes, 'ملاحظات': r => r.notes,
  'جهة العمل': r => r.employer, 'تاريخ المراجعة': r => "'" + r.visit_date, 'وقت تسجيل الوصول': r => "'" + r.arrival, 'وقت نهاية الموعد': r => "'" + r.end_time,
  'حالة الطلب': r => r.status, 'اسم الموظف': r => r.employee, 'ملاحظات موظف الاستقبال': r => r.staff_note,
  'رقم صف الرد الخام': r => r.ref, 'تاريخ آخر تغيير للحالة': r => (r.final_at ? new Date(r.final_at) : ''),
  'تاريخ الموعد': r => r.appt_date, 'مصدر الطلب': r => r.source, 'مقدم الطلب': r => esX_(r, 'requester'), 'التحقق': r => esX_(r, 'verify'),
  'مفتاح الطلب الخارجي': r => (esX_(r, 'fp') ? r.idem_key || '' : ''), 'بصمة الطلب': r => esX_(r, 'fp'),
  'تم نسخه لسجل الرسائل': r => (r.staff_note && r.sheet !== 'إلغاء الموعد' && (r.status === 'لم يتم' || (r.status === 'تم' && r.sheet === 'الاستعلام عن موعد')) ? 'نعم' : '')
};
function esX_(r, k) { return (r.extra && r.extra[k]) || ''; }
/* في صف موجود نكتب خانات الموظف فقط. بيانات المراجع ما تنلمس */
const ES_STAFF = ['حالة الطلب', 'اسم الموظف', 'ملاحظات موظف الاستقبال', 'تاريخ آخر تغيير للحالة', 'تم نسخه لسجل الرسائل'];
/* رسالة انسحبت بعد تصحيح الطلب إلى «تم»: ما تنضاف للشيت، والموجودة تتعلّم وتنخفي */
const ES_GONE = 'منسحبة', ES_MSG_ST = ['تم', 'لم يتم', 'لا يوجد واتساب (الرجاء التواصل هاتفياً)'];
const ES_MSG_STAFF = ['تاريخ النسخ إلى سجل الرسائل', 'ملاحظات موظف الاستقبال', 'حالة الرسالة', 'اسم الموظف', 'وقت إرسال الرسالة', 'SLA'];
const ES_MSG_COLS = {
  'تاريخ النسخ إلى سجل الرسائل': m => new Date(m.copied_at), 'طابع زمني': m => new Date(m.ts), 'الإسم رباعي': m => m.name, 'رقم الجوال': m => String(m.mobile).replace(/^0/, ''),
  'العيادة': m => m.clinic, 'ملاحظات موظف الاستقبال': m => m.note, 'حالة الرسالة': m => (m.hidden && m.status !== 'تم' ? ES_GONE : m.status), 'اسم الموظف': m => m.employee,
  'وقت إرسال الرسالة': m => (m.sent_at ? new Date(m.sent_at) : ''), 'SLA': m => (m.sla_hours == null ? '' : m.sla_hours),
  'رقم صف الرد الخام': m => m.ref || '', 'مفتاح سجل الرسائل': m => m.key
};
/* نص المراجع اللي يبدأ بـ = أو + أو - أو @ ما ينحسب معادلة في الشيت */
function esCell_(v) { return typeof v === 'string' && /^[-=+@]/.test(v) ? "'" + v : v; }

/* يحدّث خانات الموظف في الصف الموجود، أو يضيف صف جديد كامل.
   الصف ما ينكتب إلا إذا الرقم مطابق وصاحبه نفسه (الهوية، أو الاسم إذا ما فيه هوية)، لأن فيه أرقام قديمة مكررة في الشيت */
/* عناوين وأسماء فيها رموز مخفية أو مسافات زايدة */
function esNorm_(v) { return String(v == null ? '' : v).replace(/[\u200B-\u200F\u202A-\u202E\u2066-\u2069\u00A0\uFEFF]/g, ' ').replace(/\s+/g, ' ').trim(); }
function esUpsert_(sh, items, cols, staff, keyHeader, keyOf, mode) {
  if (!items.length) return [];
  const norm = esNorm_;
  const h = sh.getRange(1, 1, 1, sh.getLastColumn()).getValues()[0].map(norm);
  const kC = h.indexOf(keyHeader), nC = h.indexOf('الإسم رباعي'), iC = h.indexOf('رقم الهوية'), bC = h.indexOf('تاريخ الميلاد'), isMsg = staff === ES_MSG_STAFF;
  if (kC < 0 || nC < 0) throw new Error('عمود «' + (kC < 0 ? keyHeader : 'الإسم رباعي') + '» غير موجود في ' + sh.getName());
  // العنوان المكرر يُكتب في أول عمود فقط، والعمود القديم المرادف يبقى كما هو
  const old = { 'تاريخ الموعد': ['تاريخ الموعد المراد تعديله', 'تاريخ الموعد المراد إلغاؤه'], 'ملاحظات': ['ملاحظات أو طلبات خاصة'] };
  const use = h.map((x, i) => !!cols[x] && h.indexOf(x) === i && !(old[x] || []).some(y => h.indexOf(y) >= 0));
  const n = sh.getLastRow() - 1, all = n > 0 ? sh.getRange(2, 1, n, h.length).getValues() : [], at = {};
  all.forEach((r, i) => { const k = String(r[kC]).trim(); if (k) (at[k] = at[k] || []).push(i); });
  const id = v => String(v == null ? '' : v).replace(/\D/g, ''), same = (it, i) => {
    const r = all[i]; if (!r) return false;
    const a = iC >= 0 ? id(r[iC]) : '', b = id(it.nid);
    return a && b ? a === b : norm(r[nC]) === norm(it.name);
  };
  const cell = (i, x) => { const c = h.indexOf(x); return c < 0 ? '' : norm(all[i][c]); }, stN = isMsg ? 'حالة الرسالة' : 'حالة الطلب';
  const add = [], left = [], gone = [];
  items.forEach(it => {
    const key = String(keyOf(it)), m = (isMsg ? /#(?:r|ROW#)(\d+)$/ : /-r(\d+)$/).exec(key), temp = esX_(it, 'temp');
    let i = (at[key] || []).find(x => same(it, x));
    if (i === undefined && temp) {
      i = (at[temp] || []).find(x => same(it, x));
      // نزل في الشيت برقمه المؤقت وقت الانقطاع: ياخذ رقمه في المنصة، فما ينحسب طلب ثاني
      if (i !== undefined && mode !== 'skip') { esRenameMsg_(sh.getName(), temp, key); sh.getRange(i + 2, kC + 1).setValue(key); }
    }
    // رقم منتهي برقم الصف: نرجع لنفس الصف إذا صاحبه نفسه، ونترك رقمه الأصلي
    if (i === undefined && m && same(it, Number(m[1]) - 2)) i = Number(m[1]) - 2;
    if (i === undefined && isMsg && it.hidden) return;
    // رسالة من المنصة لطلب خلّصه موظف في الشيت: ما تنرسل، وتنزل «منسحبة» مخفية علشان يتطابق العدد لو رجعنا للمنصة. اللي انرسلت أو انسحبت في المنصة تتحدّث
    if (it.kept) {
      if (i === undefined && it.status !== 'تم') { it = Object.assign({}, it, { hidden: true }); gone.push(add.length); }
      else if (i !== undefined && !((it.hidden || it.status === 'تم') && cell(i, 'ملاحظات موظف الاستقبال') === norm(it.note))) { left.push(key); return; }
    }
    if (i === undefined) { add.push(h.map((x, c) => { if (!use[c]) return ''; const v = cols[x](it); return /^'/.test(v) ? v : esCell_(v); })); return; }
    if (mode === 'skip') return;
    // بعد رجوع طارئ: صف تغيّر في الشيت عن آخر نقل يعني عدّله موظف، فما نكتب فوقه (إلا إذا اللي فيه هو نفسه المنقول من محاولة سابقة)
    if (mode === 'guard' && it.was) {
      const now = cell(i, stN), st = (isMsg ? ES_MSG_ST.indexOf(now) < 0 : now === esX_(it, 'oldStatus')) ? '' : now;
      const is = (a, b, c) => st === norm(a) && cell(i, 'اسم الموظف') === norm(b) && (isMsg || cell(i, 'ملاحظات موظف الاستقبال') === norm(c));
      if (!is(it.was.status, it.was.employee, it.was.note) && !is(it.status, it.employee, it.staff_note)) { left.push(key); return; }
    }
    const put = (c, v) => { const g = sh.getRange(i + 2, c + 1), dv = i > 0 ? null : g.getDataValidation(); g.clearDataValidations(); g.setValue(v); if (dv) g.setDataValidation(dv); };
    staff.forEach(x => { const c = h.indexOf(x); if (c < 0) return; const v = cols[x](it); if (x !== 'تم نسخه لسجل الرسائل' || v) put(c, esCell_(v)); });
    if (isMsg && it.hidden) sh.hideRows(i + 2); else if (isMsg && cell(i, stN) === ES_GONE) sh.showRows(i + 2);
    // تاريخ ميلاد انكتب قبل الإصلاح بصيغة تقنية يرجع لصيغته الصحيحة
    if (bC >= 0 && it.dob && /^\d{4}-\d\d-\d\dT/.test(String(all[i][bC]))) put(bC, "'" + it.dob);
  });
  if (add.length) {
    const at0 = sh.getLastRow() + 1, lack = at0 + add.length - 1 - sh.getMaxRows();
    if (lack > 0) sh.insertRowsAfter(sh.getMaxRows(), lack);
    sh.getRange(at0, 1, add.length, h.length).clearDataValidations().setValues(add);
    gone.forEach(x => sh.hideRows(at0 + x));
  }
  return left;
}

function esWriteRequests_(list, mode) {
  const ss = SpreadsheetApp.getActiveSpreadsheet(), by = {};
  let kept = [];
  list.forEach(r => (by[r.sheet] = by[r.sheet] || []).push(r));
  Object.keys(by).forEach(name => {
    const sh = ss.getSheetByName(name);
    if (!sh) throw new Error('تبويب غير موجود: ' + name);
    kept = kept.concat(esUpsert_(sh, by[name], ES_COLS, ES_STAFF, 'رقم صف الرد الخام', r => r.ref, mode));
  });
  return kept;
}
/* كل ما تغيّر في المنصة بعد آخر نقل ينكتب في الشيت. نرجع 10 دقائق زيادة علشان ما يفوت حفظ كان يكتمل وقت النقل السابق،
   أو من وقت أقدم طلب معلّق، علشان نعرف إذا وصل المنصة وانقطع رده */
function esExport_(mode) {
  const p = PropertiesService.getScriptProperties(), last = p.getProperty('ES_LAST_EXPORT') || '2026-12-01T00:00:00Z';
  const wait = esQueueRows_().filter(r => r.v[3] === 'معلّق').map(r => new Date(r.v[1]).getTime()).filter(t => t > 0);
  const since = Math.min.apply(null, [new Date(last).getTime()].concat(wait)) - 6e5;
  const res = esCall_('export', { since: new Date(since).toISOString(), last: mode === 'guard' ? last : null });
  if (!res.ok) throw new Error('export: ' + res.error);
  const lock = LockService.getScriptLock();
  let kept = [];
  lock.waitLock(30000);
  try {
    // تحوّل الوضع أو اكتمل نقل ثاني وقت الانتظار: بياناتنا صارت قديمة، فما نكتبها
    if (mode !== '' && ((mode === 'guard' ? !p.getProperty('ES_SYNC') : !esOn_()) || (p.getProperty('ES_LAST_EXPORT') || last) !== last)) return { skipped: true, requests: 0, messages: 0, notes: [], kept: 0 };
    kept = esWriteRequests_(res.data.requests, mode);
    const mine = new Set(kept), msgs = res.data.messages.map(m => (m.ref && mine.has(String(m.ref)) ? Object.assign({}, m, { kept: true }) : m));
    kept = kept.concat(esUpsert_(SpreadsheetApp.getActiveSpreadsheet().getSheetByName('سجل الرسائل'), msgs, ES_MSG_COLS, ES_MSG_STAFF, 'مفتاح سجل الرسائل', m => m.key, mode));
    // معلّق وصل المنصة وانقطع رده، ونزل في الشيت برقمه: ما ينزل مرة ثانية
    const got = {};
    res.data.requests.forEach(r => { if (r.idem_key) got[r.idem_key] = r.ref; });
    esQueueRows_().forEach(q => { if (q.v[3] === 'معلّق' && got[q.v[0]]) esQueueMark_(q.row, 'وصل', got[q.v[0]], ''); });
    SpreadsheetApp.flush();
    // ما يتقدم التاريخ إلا بعد ما ينكتب كل شي، فلو فشل يعيد من نفس النقطة
    p.setProperty('ES_LAST_EXPORT', res.data.at);
  } finally { lock.releaseLock(); }
  return { requests: res.data.requests.length, messages: res.data.messages.length, notes: res.data.notes || [], kept: kept.length };
}
function esQueueMark_(row, state, ref, data) { esQueueSheet_().getRange(row, 3, 1, 4).setValues([[data, state, ref, new Date().toISOString()]]); }
function esQueueRows_() {
  const sh = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(ES.QUEUE), n = sh ? sh.getLastRow() - 1 : 0;
  return n < 1 ? [] : sh.getRange(2, 1, n, ES.QHEAD.length).getValues().map((v, i) => ({ v: v, row: i + 2 }));
}
function esNightly() {
  if (!esOn_()) return { off: true };
  const flushed = esFlush(), r = esExport_();
  return { requests: r.requests, messages: r.messages, flushed: flushed };
}

/* ================= النقل والتشغيل ================= */
const ES_TABS = ['تجديد الموعد', 'إعادة جدولة تعطل النظام', 'تعديل الموعد', 'إلغاء الموعد', 'الاستعلام عن موعد', 'إثبات المراجعة'];
function esIso_(v) { const t = v instanceof Date ? v : new Date(v); return v === '' || v == null || isNaN(t.getTime()) ? '' : t.toISOString(); }
function esMob_(v) { const d = String(v == null ? '' : v).replace(/\D/g, '').replace(/^(00966|966)/, ''); return /^5\d{8}$/.test(d) ? '0' + d : d; }
/* خلية تاريخ: اليوم كما يظهر في الرياض (قبل 1947 فرق التوقيت 3:06:52). خلية فيها وقت تبقى بصيغتها */
function esDay_(d) {
  const t = d.getTime(); if (isNaN(t)) return '';
  const x = new Date(t + (t < Date.UTC(1947, 2, 13, 20, 53, 8) ? 11212e3 : 108e5)).toISOString();
  return /T00:00:00\.000Z$/.test(x) ? x.slice(0, -14) : d.toISOString();
}
function esText_(v) { return v instanceof Date ? esDay_(v) : String(v == null ? '' : v).replace(/^'/, '').trim(); }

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
      mobile: esMob_(g('رقم الجوال')), clinic: esText_(g('العيادة')), note: esText_(g('ملاحظات موظف الاستقبال')), status: esText_(g('حالة الرسالة')), employee: esText_(g('اسم الموظف')), sentAt: '', sla: sla > 0 ? String(sla) : '', hidden: esText_(g('حالة الرسالة')) === ES_GONE ? 'true' : esText_(g('حالة الرسالة')) === 'تم' ? '' : hid('سجل الرسائل', o.row) });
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
    for (let i = 0; i < d[k].length; i += N) reqs.push({ url: url, method: 'post', contentType: 'application/json', muteHttpExceptions: true, payload: JSON.stringify({ action: 'import', secret: key, data: esSafe_({ [k]: d[k].slice(i, i + N) }) }) });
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
function esPreload() { if (!esOn_()) esRevive_(); const d = esReadSheet_(); esPush_(d); return { requests: d.requests.length, messages: d.messages.length }; }

/* الخطوة 2: التحويل. القفل نفسه اللي يمسكه استقبال الطلبات، فاللي يرسل وقتها ينتظر ثواني.
   ينقل ما تغيّر، يطابق كل المفتوح بالاسم، وإذا اختلف طلب واحد يلغي التحويل ويبقى كل شي على وضعه. */
function esCutover() {
  if (esOn_()) return { already: true };
  if (PropertiesService.getScriptProperties().getProperty('ES_SYNC')) esSync_();
  if (PropertiesService.getScriptProperties().getProperty('ES_SYNC')) throw new Error('الرجوع السابق ما اكتمل. شغّل esFlush أول');
  if (!esCall_('notes', { data: esNotes_() }).ok) throw new Error('notes');
  const lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    esRevive_();
    const d = esReadSheet_(), since = Date.now() - 2 * 864e5;
    const open = d.requests.filter(esOpen_), unsent = d.messages.filter(m => m.status !== 'تم' && !m.hidden);
    esPush_({ requests: d.requests.filter(r => esOpen_(r) || new Date(r.changed || r.ts).getTime() > since), messages: d.messages.filter(m => m.status !== 'تم' || new Date(m.copied).getTime() > since) });
    // الرسالة المنسحبة ما تنزل في الشيت، فالمقارنة على الظاهر فقط
    const c = esCall_('check', {}).data, shown = d.messages.filter(m => !m.hidden).length;
    const miss = (want, have) => { const s = new Set(have); return want.filter(x => !s.has(x)).length; };
    const lost = miss(open.map(r => r.sheet + '#' + r.ref), c.open) + miss(unsent.map(m => m.key), c.unsent);
    if (lost || c.open.length !== open.length || c.unsent.length !== unsent.length || c.total !== d.requests.length || c.messages !== shown)
      return { live: false, reason: 'ما تطابق', lost: lost, sheet: [d.requests.length, open.length, shown, unsent.length], portal: [c.total, c.open.length, c.messages, c.unsent.length] };
    const live = esCall_('live', { on: true });
    if (!live.ok) throw new Error('live');
    PropertiesService.getScriptProperties().setProperties({ ES_DIRECT: 'on', ES_LAST_EXPORT: (live.data && live.data.at) || new Date().toISOString() });
    return { live: true, open: open.length, unsent: unsent.length };
  } finally { lock.releaseLock(); }
}
/* الرجوع للشيت.
   المنصة شغالة: تنقفل عن أي طلب أو حفظ (الطلب الجديد يصير «معلّق»)، ثم ينتقل كل شي مرة وحدة، ثم نحوّل للشيت وينزل المعلّق فيه.
   المنصة طايحة: نحوّل للشيت فوراً وينزل المعلّق فيه، ويكمّل النقل لحاله أول ما ترجع (esFlush كل 10 دقائق) بدون ما يكتب فوق شغل الموظفين.
   ES_CLOSING: وقت بداية الإقفال. لو وقف السكربت في النص يفتح esFlush المنصة من جديد وكأن الرجوع ما صار */
function esRollback() {
  const p = PropertiesService.getScriptProperties();
  if (!esOn_()) return p.getProperty('ES_SYNC') ? esSync_() : { off: true };
  // رجوع ثاني والأول شغال: ما نبدأ، علشان ما يفتح واحد اللي يقفله الثاني
  if (Date.now() - Number(p.getProperty('ES_CLOSING') || 0) < 42e4) return { busy: true };
  p.setProperty('ES_CLOSING', String(Date.now()));
  let closed = false;
  try { closed = esCall_('live', { on: false }).ok === true; } catch (e) { console.log('rollback, portal down: ' + e); }
  if (!closed) {
    p.setProperties({ ES_DIRECT: 'off', ES_SYNC: 'emergency' });
    p.deleteProperty('ES_CLOSING');
    return Object.assign({ off: true, emergency: true }, esQueueToSheet_());
  }
  let r;
  try { r = esExport_(''); }
  catch (e) {
    // ما اكتمل النقل: ترجع المنصة تستقبل، وما تغيّر شي على أحد. لو ما رجعت، الطلبات تنحفظ «معلّقة» ويعيد esFlush فتحها
    p.setProperty('ES_CLOSING', '0');
    esReopen_();
    throw e;
  }
  p.setProperty('ES_DIRECT', 'off');
  p.deleteProperty('ES_CLOSING');
  esNotesBack_(r.notes);
  const q = esQueueToSheet_();
  // أول esFlush بعده يتأكد إن المنصة مقفلة وما فات شي
  p.setProperty('ES_SYNC', 'check');
  return Object.assign({ off: true, done: true }, q);
}
function esReopen_() {
  if (!esOn_()) return;
  try {
    const ok = esCall_('live', { on: true }).ok === true;
    // تحوّلنا للشيت في نفس اللحظة: نقفلها من جديد
    if (!esOn_()) { PropertiesService.getScriptProperties().setProperty('ES_SYNC', 'emergency'); return; }
    if (ok) PropertiesService.getScriptProperties().deleteProperty('ES_CLOSING');
  } catch (e) { console.log('reopen: ' + e); }
}
/* يكمّل بعد الرجوع الطارئ */
function esSync_() {
  try { if (esCall_('live', { on: false }).ok !== true) throw new Error('live'); } catch (e) { return Object.assign({ waiting: true }, esQueueToSheet_()); }
  const r = esExport_('guard');
  esNotesBack_(r.notes);
  PropertiesService.getScriptProperties().deleteProperty('ES_SYNC');
  return Object.assign({ off: true, done: true, kept: r.kept }, esQueueToSheet_());
}
/* صف أخذ رقمه في المنصة: رسالته اللي كتبها الشيت بالرقم المؤقت تاخذ الرقم نفسه، فما تصير رسالتين */
function esRenameMsg_(tab, from, to) {
  const log = SpreadsheetApp.getActiveSpreadsheet().getSheetByName('سجل الرسائل'), n = log ? log.getLastRow() - 1 : 0;
  if (n < 1) return;
  const h = log.getRange(1, 1, 1, log.getLastColumn()).getValues()[0].map(esNorm_), k = h.indexOf('مفتاح سجل الرسائل'), ref = h.indexOf('رقم صف الرد الخام');
  log.getRange(2, k + 1, n, 1).getValues().forEach((x, i) => {
    if (esNorm_(x[0]) !== tab + '#RAW#' + from) return;
    log.getRange(i + 2, k + 1).setValue(tab + '#RAW#' + to);
    if (ref >= 0) log.getRange(i + 2, ref + 1).setValue(to);
  });
}
/* على الشيت: موظف اعتذر عن طلب رسالته «منسحبة» من قبل. سكربت الشيت يحدّث نصها فقط، فنرجّعها ظاهرة وغير مرسلة علشان توصل المراجع */
function esRevive_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet(), log = ss.getSheetByName('سجل الرسائل'), tabs = {}, clean = esNorm_;
  const read = sh => { const v = sh && sh.getLastRow() > 1 ? sh.getRange(1, 1, sh.getLastRow(), sh.getLastColumn()).getValues() : [[]], h = v[0].map(clean); return { rows: v.slice(1), col: n => h.indexOf(n) }; };
  const m = read(log), st = m.col('حالة الرسالة');
  let n = 0;
  m.rows.forEach((x, i) => {
    if (clean(x[st]) !== ES_GONE) return;
    const k = /^(.+)#RAW#(.+)$/.exec(clean(x[m.col('مفتاح سجل الرسائل')])), name = clean(x[m.col('الإسم رباعي')]);
    if (!k || k[1] === 'إلغاء الموعد') return;
    const t = (tabs[k[1]] = tabs[k[1]] || read(ss.getSheetByName(k[1])));
    const q = t.rows.find(y => clean(y[t.col('رقم صف الرد الخام')]) === k[2] && clean(y[t.col('الإسم رباعي')]) === name);
    if (!q || !clean(q[t.col('ملاحظات موظف الاستقبال')])) return;
    const s = clean(q[t.col('حالة الطلب')]);
    if (s === 'لم يتم' || (s === 'تم' && k[1] === 'الاستعلام عن موعد')) { log.getRange(i + 2, st + 1).setValue(''); log.showRows(i + 2); n++; }
  });
  if (n) SpreadsheetApp.flush();
  return n;
}
function esNotesBack_(list) {
  if (typeof portalEditNote_ === 'function') list.forEach(x => { try { portalEditNote_(x); } catch (e) { /* معدّلة من قبل */ } });
}
/* المعلّق بعد الرجوع ينزل في تبويب خدمته في الشيت، لأن الموظفين صاروا عليه */
function esQueueToSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet(), got = {};
  // اكتمل الرجوع وانكتب «معلّق» متأخر: نتأكد أول إنه ما وصل المنصة، لأن اللي وصلها نزل في الشيت برقمه
  if (!PropertiesService.getScriptProperties().getProperty('ES_SYNC')) {
    try {
      esQueueRows_().forEach(q => {
        if (q.v[3] !== 'معلّق') return;
        let d; try { d = JSON.parse(q.v[2]); } catch (e) { return; }
        const x = (esCall_('byNid', { nid: d.nid, days: null }).data || []).find(y => y.key === q.v[0]);
        if (x) got[q.v[0]] = x.ref;
      });
    } catch (e) { console.log('es queue check: ' + e); }
  }
  const TAB = { 'استعلام عن موعد': 'الاستعلام عن موعد', 'إثبات مراجعة': 'إثبات المراجعة' }, lock = LockService.getScriptLock();
  lock.waitLock(30000);
  try {
    const all = esQueueRows_(), done = [], items = [], seen = {};
    all.forEach(q => {
      if (q.v[3] !== 'معلّق') return;
      // وصل المنصة وانقطع رده، ونزل في الشيت مع النقل برقمه
      if (got[q.v[0]]) { done.push([q.row, 'وصل', got[q.v[0]], '']); return; }
      let d; try { d = JSON.parse(q.v[2]); } catch (e) { done.push([q.row, 'مرفوض: بيانات غير مقروءة', '', q.v[2]]); return; }
      const temp = (d.extra && d.extra.temp) || esTemp_(d.key), out = d.service === 'تجديد الموعد' && /^إعادة جدولة بعد تعطل النظام/.test(String(d.notes || '').trim());
      const tab = out ? 'إعادة جدولة تعطل النظام' : TAB[d.service] || d.service;
      if (ES_TABS.indexOf(tab) < 0 || !ss.getSheetByName(tab)) { done.push([q.row, 'مرفوض: خدمة غير معروفة', '', q.v[2]]); return; }
      done.push([q.row, 'نزل في الشيت', temp, '']);
      // نفس النموذج انرسل مرتين وقت الانقطاع: صف واحد
      if (seen[temp]) return;
      seen[temp] = true;
      items.push({ ref: temp, sheet: tab, service: d.service, source: d.source, created_at: d.ts, name: d.name || '', nid: d.nid || '', dob: d.dob || '', mobile: d.mobile || '',
        clinic: d.clinic || '', period: d.period || '', doctor: d.doctor || '', reason: d.reason || d.purpose || '', appt_date: d.apptDate || '', notes: d.notes || '', employer: d.employer || '', visit_date: d.visitDate || '', arrival: d.arrival || '', end_time: d.endTime || '',
        status: '', employee: '', staff_note: '', final_at: '', idem_key: d.key, extra: d.extra || {} });
    });
    // موجود في الشيت من محاولة سابقة: ما نلمسه
    esWriteRequests_(items, 'skip');
    done.forEach(x => esQueueMark_(x[0], x[1], x[2], x[3]));
    SpreadsheetApp.flush();
    // المرفوض يحتاج شخص يشوفه: التبويب يبقى ظاهر
    const rejected = all.filter(q => /^مرفوض/.test(q.v[3])).length + done.filter(x => /^مرفوض/.test(x[1])).length;
    if (rejected) esQueueSheet_().showSheet();
    return { moved: items.length, rejected: rejected };
  } finally { lock.releaseLock(); }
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
      const o = rows.find(r => !r.hidden && r.sheet === botTabOf_(d.service) && r.status === '' && r.clinic === String(d.clinic || '') && (d.service !== 'إثبات مراجعة' || r.visitDate === d.visitDate));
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
