/*******************************************************
 * كير لينك: مرضى الأولوية وتوحيد مواعيدهم — ملف CareLink.gs في سكربت شيت «OPD Services Responses»
 * (إضافة فقط، يستخدم أدوات OpsCoord.gs كما هي)
 *
 * - المنصة: صفحة «كير لينك» (/carelink/) عبر دالة Supabase «carelink» (الإجراءات cl*).
 *   الصلاحية: cl_staff أو cl_supervisor أو المدير (تُفحص في الدالة).
 * - بيانات المرضى هنا في الشيت فقط (لا تُنسخ للمنصة):
 *   «مرضى الأولوية»: سطر لكل مريض. كبار السن (أكبر من 65) ينضافون تلقائياً من ملفات موعد، وباقي الفئات إدخال يدوي من المنصة.
 *   «متابعات مرضى الأولوية»: كل اتصال أو توحيد مواعيد أو تنسيق، بالاسم والوقت.
 *   «مواعيد مرضى الأولوية»: مواعيدهم القادمة، يعبيها تشغيل موعد المسائي (وتقرير الأداء من فيدا) لأرقام الهوية الموجودة
 *     في «مرضى الأولوية». الأعمدة: رقم الهوية، تاريخ الموعد (yyyy-mm-dd)، الوقت، العيادة / القسم، الطبيب، المصدر، تاريخ التحميل.
 *     التحميل (clImport من سكربت جهاز البيت carelink_upload.py) يحدّث كل موعد برقمه، ويشيل الملغي والمنتهي.
 *     اللقطة الكاملة (full) تستبدل كل مواعيد المصدر داخل فترتها.
 * - «مواعيد متفرقة» = موعدين أو أكثر في أيام مختلفة خلال 14 يوماً القادمة ← مرشح لتوحيد المواعيد.
 * - التوجيه في doPost: أي إجراء يبدأ بـ cl يروح لـ clPortal_.
 ********************************************************/
const CL = {
  REG: 'مرضى الأولوية',
  LOG: 'متابعات مرضى الأولوية',
  APPT: 'مواعيد مرضى الأولوية',
  REG_HEAD: ['رقم السجل', 'طابع زمني', 'الاسم', 'رقم الهوية', 'رقم الجوال', 'رقم الملف', 'تاريخ الميلاد', 'الفئات', 'المدينة', 'ملاحظة',
             'الحالة', 'أُضيف بواسطة', 'سجل التعديل'],
  LOG_HEAD: ['طابع زمني', 'رقم السجل', 'رقم الهوية', 'النوع', 'التفاصيل', 'الموعد الموحد', 'بواسطة'],
  APPT_HEAD: ['رقم الهوية', 'تاريخ الموعد', 'الوقت', 'العيادة / القسم', 'الطبيب', 'المصدر', 'تاريخ التحميل', 'رقم الموعد'],
  ELDER: 'كبار السن (أكبر من 65)', ELDER_AGE: 65,
  CATS: ['كبار السن (أكبر من 65)', 'ذوي الإعاقة', 'الطب المنزلي', 'التأهيل الشامل', 'الغسيل الكلوي', 'من خارج الرس'],
  STATUS: ['نشط', 'موقوف'],
  LOG_TYPES: ['اتصال بالمريض', 'توحيد مواعيد', 'تنسيق دخول', 'ملاحظة'],
  SPLIT_DAYS: 14, AHEAD_DAYS: 365
};

function clPortal_(req) {
  try {
    const a = String(req.action || '');
    if (a === 'clList') return { ok: true, data: clList_() };
    if (a === 'clAdd') return { ok: true, data: clAdd_(req) };
    if (a === 'clEdit') return { ok: true, data: clEdit_(req) };
    if (a === 'clLog') return { ok: true, data: clLog_(req) };
    if (a === 'clKeys') return { ok: true, data: clKeys_() };
    if (a === 'clImport') return { ok: true, data: clImport_(req) };
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('cl ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function clSheet_(name, head) {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(name);
  if (sh) return sh;
  sh = ss.insertSheet(name);
  sh.getRange(1, 1, 1, head.length).setValues([head]).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
  sh.setFrozenRows(1);
  sh.setRightToLeft(true);
  sh.getRange(2, 1, sh.getMaxRows() - 1, head.length).setNumberFormat('@'); // كل الأعمدة نص (الهوية والجوال والتواريخ)
  return sh;
}
function clReg_() { return clSheet_(CL.REG, CL.REG_HEAD); }
function clLogSh_() { return clSheet_(CL.LOG, CL.LOG_HEAD); }
function clApptSh_() { return clSheet_(CL.APPT, CL.APPT_HEAD); }

function clToday_() { return Utilities.formatDate(new Date(), 'Asia/Riyadh', 'yyyy-MM-dd'); }
function clDate_(v) {
  if (v instanceof Date) return isNaN(v.getTime()) ? '' : Utilities.formatDate(v, 'Asia/Riyadh', 'yyyy-MM-dd');
  const s = String(v == null ? '' : v).trim();
  const m = s.match(/^(\d{4})[-/](\d{1,2})[-/](\d{1,2})/);
  if (m) return m[1] + '-' + ('0' + m[2]).slice(-2) + '-' + ('0' + m[3]).slice(-2);
  const n = s.match(/^(\d{1,2})[-/](\d{1,2})[-/](\d{4})/); // dd/mm/yyyy
  if (n) return n[3] + '-' + ('0' + n[2]).slice(-2) + '-' + ('0' + n[1]).slice(-2);
  return '';
}
function clAddDays_(iso, d) {
  const t = new Date(iso + 'T12:00:00Z'); t.setUTCDate(t.getUTCDate() + d);
  return t.toISOString().slice(0, 10);
}
function clCats_(v) {
  const list = Array.isArray(v) ? v : String(v || '').split(/[،,]/);
  return list.map(x => String(x).trim()).filter(x => CL.CATS.indexOf(x) !== -1).filter((x, i, a) => a.indexOf(x) === i);
}

/* العمر بالسنوات من سنة الميلاد (ميلادي أو هجري)، و0 إذا غير معروف */
function clAge_(dob) {
  const m = String(dob || '').match(/\d{4}/), y = m ? Number(m[0]) : 0, now = Number(clToday_().slice(0, 4));
  if (y >= 1900 && y <= now) return now - y;
  if (y >= 1310 && y <= 1500) return Math.max(0, Math.floor((now - 622) * 1.0307 - y) * 0.97 | 0);
  return 0;
}

function clPatients_() {
  const sh = clReg_();
  if (sh.getLastRow() < 2) return [];
  const t = opsRead_(sh, true), c = n => opsCol_(t.headers, n);
  return t.data.map((r, i) => {
    const g = n => (c(n) ? r[c(n) - 1] : '');
    return { row: t.start + i, ref: String(g('رقم السجل')), ts: opsIso_(g('طابع زمني')), name: opsClean_(g('الاسم'), 120), nid: opsDigits_(g('رقم الهوية')),
      mobile: opsMobile_(g('رقم الجوال')), fileNo: opsDigits_(g('رقم الملف')), dob: opsClean_(g('تاريخ الميلاد'), 20), cats: clCats_(g('الفئات')),
      city: opsClean_(g('المدينة'), 60), note: opsClean_(g('ملاحظة'), 500), status: opsClean_(g('الحالة'), 20) || 'نشط', by: opsClean_(g('أُضيف بواسطة'), 80) };
  }).filter(p => p.nid && p.ref);
}

function clAppts_() {
  const sh = clApptSh_(), map = {};
  if (sh.getLastRow() < 2) return map;
  const t = opsRead_(sh, true), c = n => opsCol_(t.headers, n);
  const today = clToday_(), until = clAddDays_(today, CL.AHEAD_DAYS);
  t.data.forEach(r => {
    const g = n => (c(n) ? r[c(n) - 1] : '');
    const nid = opsDigits_(g('رقم الهوية')), d = clDate_(g('تاريخ الموعد'));
    if (!nid || !d || d < today || d > until) return;
    (map[nid] = map[nid] || []).push({ date: d, time: opsClean_(g('الوقت'), 20), clinic: opsClean_(g('العيادة / القسم'), 80),
      doctor: opsClean_(g('الطبيب'), 80), source: opsClean_(g('المصدر'), 30) });
  });
  Object.keys(map).forEach(k => map[k].sort((a, b) => (a.date + a.time < b.date + b.time ? -1 : 1)));
  return map;
}

function clLogs_() {
  const sh = clLogSh_(), map = {};
  if (sh.getLastRow() < 2) return map;
  const t = opsRead_(sh, true), c = n => opsCol_(t.headers, n);
  t.data.forEach(r => {
    const g = n => (c(n) ? r[c(n) - 1] : '');
    const nid = opsDigits_(g('رقم الهوية'));
    if (!nid) return;
    (map[nid] = map[nid] || []).push({ at: opsIso_(g('طابع زمني')), type: opsClean_(g('النوع'), 40), details: opsClean_(g('التفاصيل'), 500),
      date: clDate_(g('الموعد الموحد')), by: opsClean_(g('بواسطة'), 80) });
  });
  Object.keys(map).forEach(k => map[k].sort((a, b) => (a.at < b.at ? 1 : -1)));
  return map;
}

function clList_() {
  const pts = clPatients_(), appts = clAppts_(), logs = clLogs_();
  const today = clToday_(), splitTo = clAddDays_(today, CL.SPLIT_DAYS);
  const apptSh = clApptSh_();
  const loaded = apptSh.getLastRow() >= 2 ? opsIso_(apptSh.getRange(2, 7).getValue()) : '';
  pts.forEach(p => {
    p.appts = appts[p.nid] || [];
    const near = p.appts.filter(a => a.date <= splitTo).map(a => a.date).filter((d, i, a) => a.indexOf(d) === i);
    p.splitDays = near.length;
    p.split = near.length >= 2;
    p.logs = (logs[p.nid] || []).slice(0, 15);
    p.age = clAge_(p.dob);
    delete p.row;
  });
  pts.sort((a, b) => (a.status !== b.status ? (a.status === 'نشط' ? -1 : 1) : b.age - a.age || b.split - a.split || (a.ts < b.ts ? 1 : -1)));
  return { at: new Date().toISOString(), cats: CL.CATS, statuses: CL.STATUS, logTypes: CL.LOG_TYPES, splitDays: CL.SPLIT_DAYS,
           apptsLoadedAt: loaded, patients: pts };
}

function clValidate_(req) {
  const v = {
    name: opsClean_(req.name, 120), nid: opsDigits_(req.nid), mobile: opsMobile_(req.mobile), fileNo: opsDigits_(req.fileNo),
    dob: opsClean_(String(req.dob == null ? '' : req.dob).replace(/[٠-٩]/g, ch => String('٠١٢٣٤٥٦٧٨٩'.indexOf(ch))), 20),
    cats: clCats_(req.cats), city: opsClean_(req.city, 60), note: opsClean_(req.note, 500)
  };
  if (v.name.split(' ').filter(Boolean).length < 3) throw new Error('اكتب الاسم ثلاثياً على الأقل');
  if (!/^[12]\d{9}$/.test(v.nid)) throw new Error('رقم الهوية غير صحيح');
  if (v.mobile && !/^05\d{8}$/.test(v.mobile)) throw new Error('رقم الجوال غير صحيح');
  if (v.fileNo && (v.fileNo.length < 3 || v.fileNo.length > 12)) throw new Error('رقم الملف غير صحيح');
  if (!v.cats.length) throw new Error('اختر الفئة');
  if ([v.name, v.city, v.note].some(s => s.charAt(0) === '=')) throw new Error('نص غير صحيح');
  return v;
}

function clAdd_(req) {
  const actor = portalActor_(req.actor), v = clValidate_(req);
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const p = clPatients_().filter(x => x.nid === v.nid)[0];
    if (p) throw new Error('المريض مسجّل برقم ' + p.ref + ' (' + p.status + ')');
    const sh = clReg_(), headers = getHeaders_(sh), row = new Array(headers.length).fill('');
    const ref = 'P' + (sh.getLastRow() + 1);
    const vals = { 'رقم السجل': ref, 'طابع زمني': new Date().toISOString(), 'الاسم': v.name, 'رقم الهوية': v.nid, 'رقم الجوال': v.mobile,
      'رقم الملف': v.fileNo, 'تاريخ الميلاد': v.dob, 'الفئات': v.cats.join('، '), 'المدينة': v.city, 'ملاحظة': v.note, 'الحالة': 'نشط', 'أُضيف بواسطة': actor };
    Object.keys(vals).forEach(k => { const c = opsCol_(headers, k); if (c) row[c - 1] = vals[k]; });
    sh.appendRow(row);
    return { ref: ref };
  } finally { lock.releaseLock(); }
}

function clEdit_(req) {
  const actor = portalActor_(req.actor), v = clValidate_(req);
  const ref = opsClean_(req.ref, 20), status = opsClean_(req.status, 20) || 'نشط';
  if (CL.STATUS.indexOf(status) === -1) throw new Error('الحالة غير صحيحة');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const all = clPatients_(), p = all.filter(x => x.ref === ref)[0];
    if (!p) throw new Error('المريض غير موجود، حدّث الصفحة');
    if (v.nid !== p.nid && all.some(x => x.nid === v.nid)) throw new Error('رقم الهوية مسجّل لمريض ثاني');
    const sh = clReg_(), h = getHeaders_(sh), c = n => opsCol_(h, n);
    if (String(sh.getRange(p.row, c('رقم السجل')).getValue()) !== ref) throw new Error('تغيّر الشيت، حدّث الصفحة');
    const before = { 'الاسم': p.name, 'الهوية': p.nid, 'الجوال': p.mobile, 'الملف': p.fileNo, 'الميلاد': p.dob, 'الفئات': p.cats.join('، '),
      'المدينة': p.city, 'ملاحظة': p.note, 'الحالة': p.status };
    const after = { 'الاسم': v.name, 'الهوية': v.nid, 'الجوال': v.mobile, 'الملف': v.fileNo, 'الميلاد': v.dob, 'الفئات': v.cats.join('، '),
      'المدينة': v.city, 'ملاحظة': v.note, 'الحالة': status };
    const changed = Object.keys(after).filter(k => String(before[k] || '') !== String(after[k] || ''));
    if (!changed.length) throw new Error('لا يوجد تغيير');
    [['الاسم', v.name], ['رقم الهوية', v.nid], ['رقم الجوال', v.mobile], ['رقم الملف', v.fileNo], ['تاريخ الميلاد', v.dob],
     ['الفئات', v.cats.join('، ')], ['المدينة', v.city], ['ملاحظة', v.note], ['الحالة', status]].forEach(([k, val]) => sh.getRange(p.row, c(k)).setValue(val));
    const lc = sh.getRange(p.row, c('سجل التعديل')), old = String(lc.getValue() || '');
    lc.setValue((old ? old + '\n' : '') + new Date().toISOString() + ' ' + actor + ': ' +
      changed.map(k => k + ' «' + (before[k] || '-') + '» ← «' + (after[k] || '-') + '»').join('، '));
    return { ref: ref, changed: changed };
  } finally { lock.releaseLock(); }
}

function clLog_(req) {
  const actor = portalActor_(req.actor);
  const ref = opsClean_(req.ref, 20), type = opsClean_(req.type, 40), details = opsClean_(req.details, 500);
  const date = req.date ? clDate_(req.date) : '';
  if (CL.LOG_TYPES.indexOf(type) === -1) throw new Error('اختر نوع المتابعة');
  if (details.length < 3) throw new Error('اكتب التفاصيل');
  if (details.charAt(0) === '=') throw new Error('نص غير صحيح');
  if (type === 'توحيد مواعيد' && !date) throw new Error('حدد اليوم الموحّد');
  const p = clPatients_().filter(x => x.ref === ref)[0];
  if (!p) throw new Error('المريض غير موجود، حدّث الصفحة');
  clLogSh_().appendRow([new Date().toISOString(), ref, p.nid, type, details, date, actor]);
  return { ref: ref };
}

/* بصمات هويات المسجلين (sha256)، يقارن بها سكربت جهاز البيت بدون ما تطلع الهويات نفسها */
function clKeys_() {
  return { keys: clPatients_().filter(p => p.status === 'نشط').map(p =>
    Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, p.nid).map(b => ('0' + (b & 255).toString(16)).slice(-2)).join('')) };
}

/* استيراد: file = { source, patients:[{nid,name,mobile,dob}], appts:[{id,nid,date,time,clinic,doctor}], removed:[id], full:{from,to}? } */
function clImport_(req) {
  const f = req.file || {}, now = new Date().toISOString(), today = clToday_();
  const source = opsClean_(f.source, 30) || 'موعد';
  const noF = s => (String(s).charAt(0) === '=' ? '' : s);
  const pts = (Array.isArray(f.patients) ? f.patients : []).map(p => ({ nid: opsDigits_(p.nid), name: noF(opsClean_(p.name, 120)), mobile: opsMobile_(p.mobile), dob: opsClean_(p.dob, 20) }))
    .filter(p => /^[1-9]\d{9}$/.test(p.nid) && p.name);
  const appts = (Array.isArray(f.appts) ? f.appts : []).map(a => ({ id: opsDigits_(a.id), nid: opsDigits_(a.nid), date: clDate_(a.date), time: opsClean_(a.time, 20),
    clinic: noF(opsClean_(a.clinic, 80)), doctor: noF(opsClean_(a.doctor, 80)) })).filter(a => a.id && a.nid && a.date >= today);
  if (pts.length > 5000 || appts.length > 20000) throw new Error('عدد كبير غير متوقع');
  const full = f.full && clDate_(f.full.from) && clDate_(f.full.to) ? { from: clDate_(f.full.from), to: clDate_(f.full.to) } : null;
  if (full && !appts.length) throw new Error('لقطة كاملة بدون مواعيد، ما انحفظ شي');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    // 1) السجل: الجديد ينضاف، والمسجّل تنضاف له الفئة والجوال والميلاد إذا ناقصة (ما يتغير اسمه ولا حالته)
    const sh = clReg_(), h = getHeaders_(sh), c = n => opsCol_(h, n), map = {}, rows = [];
    clPatients_().forEach(p => { map[p.nid] = p; });
    let next = sh.getLastRow() + 1, tagged = 0;
    pts.forEach(p => {
      const e = map[p.nid];
      if (e) {
        if (!e.row) return;
        if (e.cats.indexOf(CL.ELDER) === -1) { sh.getRange(e.row, c('الفئات')).setValue([CL.ELDER].concat(e.cats).join('، ')); tagged++; }
        if (!e.mobile && p.mobile) sh.getRange(e.row, c('رقم الجوال')).setValue(p.mobile);
        if (!e.dob && p.dob) sh.getRange(e.row, c('تاريخ الميلاد')).setValue(p.dob);
        return;
      }
      const row = new Array(h.length).fill(''), vals = { 'رقم السجل': 'P' + next, 'طابع زمني': now, 'الاسم': p.name, 'رقم الهوية': p.nid, 'رقم الجوال': p.mobile,
        'تاريخ الميلاد': p.dob, 'الفئات': CL.ELDER, 'الحالة': 'نشط', 'أُضيف بواسطة': 'تلقائي من ' + source };
      Object.keys(vals).forEach(k => { const x = c(k); if (x) row[x - 1] = vals[k]; });
      rows.push(row); map[p.nid] = { nid: p.nid }; next++;
    });
    if (rows.length) {
      const start = sh.getLastRow() + 1, need = start + rows.length - 1 - sh.getMaxRows();
      if (need > 0) sh.insertRowsAfter(sh.getMaxRows(), need);
      sh.getRange(start, 1, rows.length, h.length).setNumberFormat('@').setValues(rows);
    }
    // 2) المواعيد: تحديث برقم الموعد، وحذف الملغي والمنتهي
    const as = clApptSh_(), ah = getHeaders_(as), W = CL.APPT_HEAD.length;
    if (opsCol_(ah, 'رقم الموعد') !== 8) throw new Error('أعمدة «' + CL.APPT + '» غير متوقعة');
    const drop = {}; (Array.isArray(f.removed) ? f.removed : []).forEach(x => { drop[opsDigits_(x)] = 1; }); appts.forEach(a => { drop[a.id] = 1; });
    const n0 = as.getLastRow() - 1;
    const old = n0 > 0 ? as.getRange(2, 1, n0, W).getValues() : [];
    const keep = old.map(r => r.map((v, i) => (i === 1 ? clDate_(v) : String(v)))).filter(r => r[1] >= today && !drop[opsDigits_(r[7])] &&
      !(full && r[5] === source && r[1] >= full.from && r[1] <= full.to));
    const add = appts.filter(a => map[a.nid]).map(a => [a.nid, a.date, a.time, a.clinic, a.doctor, source, now, a.id]);
    const all = keep.concat(add).sort((x, y) => (x[1] < y[1] ? -1 : x[1] > y[1] ? 1 : 0));
    all.forEach(r => { r[6] = now; });
    const lack = all.length + 1 - as.getMaxRows();
    if (lack > 0) as.insertRowsAfter(as.getMaxRows(), lack);
    if (all.length) as.getRange(2, 1, all.length, W).setNumberFormat('@').setValues(all);
    if (n0 > all.length) as.getRange(2 + all.length, 1, n0 - all.length, W).clearContent();
    return { added: rows.length, tagged: tagged, appts: all.length, loaded: add.length, at: now };
  } finally { lock.releaseLock(); }
}
