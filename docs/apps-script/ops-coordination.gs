/*******************************************************
// ملاحظة: معرّفا شيتي الردود القديمين محذوفان من نسخة المستودع (تُضبط في المحرر فقط).
 * تنسيق العمليات — ملف OpsCoord.gs في سكربت شيت «OPD Services Responses»
 * (إضافة فقط — لا يغيّر منطق الخدمات الإلكترونية الحالية)
 *
 * - صفحة المرضى: طلب تأجيل/إلغاء موعد العملية، وحجز موعد جديد في البرامج الأربعة.
 *   تُكتب الطلبات مباشرة في تبويبين مستقلين (بدل نماذج Google).
 * - المنصة: قسم «تنسيق العمليات» عبر دالة Supabase الوسيطة opscoord بنفس المفتاح السري.
 * - سجل رسائل خاص بالعمليات (رقم التواصل مختلف عن العيادات).
 * - قائمة الملاحظات الجاهزة يعدّلها مشرف تنسيق العمليات من المنصة (تُحفظ في خصائص السكربت).
 * - لا يمر بأي مشغّل onEdit ولا بإخفاء الصفوف في الشيت: الإخفاء بعد 24 ساعة يتم في المنصة فقط.
 ********************************************************/
const OPS = {
  SHEET_SURG: 'تأجيل وإلغاء العمليات',
  SHEET_PROG: 'حجز البرامج',
  SHEET_MSG: 'سجل رسائل العمليات',
  KINDS: ['تأجيل موعد العملية', 'إلغاء موعد العملية'],
  PROGRAMS: ['برنامج السمنة والبدانة', 'برنامج الخلوع الولادية', 'برنامج استبدال المفاصل', 'عمليات الجراحة العامة بالليزر', 'عمليات شفط الدهون'],
  STATUSES: ['تم', 'لم يتم'],
  PHONE: '0163336932',
  HIDE_H: 24, GREEN_H: 8, RED_H: 24,
  TAIL_ROWS: 1500,
  CACHE_LIST: 'ops_list_v1', CACHE_SEC: 60, STATS_SEC: 300,
  NOTES_PROP: 'OPS_NOTES_V1',
  SRC_PATIENT: 'صفحة المرضى', SRC_MIGRATED: 'نموذج Google (منقول)',
  NO_MSG_NOTES: ['الطلب مكرر.'],
  MIGRATED_PROP: 'OPS_MIGRATED_V1',
  OLD_SURG: { id: 'OLD_POSTPONE_SHEET_ID', gid: 528049735 },
  OLD_PROG: { id: 'OLD_OBESITY_SHEET_ID', gid: 1104396931 }
};

const OPS_HEAD = {
  SURG: ['رقم الطلب', 'طابع زمني', 'نوع الطلب', 'الاسم', 'رقم الملف / الهوية', 'رقم الجوال', 'التخصص', 'الطبيب المعالج',
         'السبب', 'ملاحظات المراجع', 'حالة الطلب', 'ملاحظة التنسيق', 'اسم الموظف', 'تاريخ تغيير الحالة', 'المصدر'],
  PROG: ['رقم الطلب', 'طابع زمني', 'البرنامج', 'الاسم', 'رقم الهوية', 'رقم الجوال', 'تاريخ الميلاد', 'رقم الملف', 'العمر', 'الجنس',
         'حالة الطلب', 'ملاحظة التنسيق', 'اسم الموظف', 'تاريخ تغيير الحالة', 'المصدر'],
  MSG: ['رقم الطلب', 'تاريخ الدخول', 'الخدمة', 'الاسم', 'رقم الجوال', 'نص الرسالة', 'حالة الرسالة', 'اسم الموظف', 'وقت الإرسال']
};

/* الملاحظات الجاهزة المعتمدة (الافتراضية) */
const OPS_DEFAULT_NOTES = {
  prog: {
    'تم': ['تم حجز موعدكم في البرنامج، وستصلكم رسالة نصية بالتاريخ والوقت.', 'تم التواصل معكم وتحديد الموعد.'],
    'لم يتم': ['لا تنطبق شروط البرنامج حالياً، نأمل مراجعة الطبيب المعالج.',
               'البيانات غير مكتملة، نأمل إعادة الطلب بالاسم الثلاثي ورقم الهوية الصحيحين.']
  },
  surg: {
    'تم': ['تم تأجيل موعد العملية، وستصلكم رسالة بالموعد الجديد.', 'تم إلغاء موعد العملية حسب طلبكم.',
           'تم تحديد موعد عيادة لاستكمال اللازم قبل العملية.'],
    'لم يتم': ['يلزم مراجعة الطبيب المعالج قبل التأجيل.']
  },
  general: {
    'تم': ['تم التواصل معكم وإكمال اللازم.'],
    'لم يتم': ['تعذّر التواصل معكم على الرقم المسجل، نأمل التواصل مع تنسيق العمليات على 0163336932.', 'الطلب مكرر.']
  }
};

/* ================= أدوات مشتركة ================= */
function opsClean_(v, max) {
  return String(v === null || v === undefined ? '' : v).replace(/\s+/g, ' ').trim().slice(0, max || 500);
}
function opsDigits_(v) {
  return String(v === null || v === undefined ? '' : v)
    .replace(/[٠-٩]/g, ch => String('٠١٢٣٤٥٦٧٨٩'.indexOf(ch)))
    .replace(/[۰-۹]/g, ch => String('۰۱۲۳۴۵۶۷۸۹'.indexOf(ch)))
    .replace(/\D/g, '');
}
/* الجوال يُحفظ نصاً بصيغة 05XXXXXXXX إن أمكن */
function opsMobile_(v) {
  let d = opsDigits_(v);
  if (d.indexOf('00966') === 0) d = d.slice(5); else if (d.indexOf('966') === 0) d = d.slice(3);
  if (/^5\d{8}$/.test(d)) d = '0' + d;
  return d;
}
function opsIso_(v) {
  if (v instanceof Date) return isNaN(v.getTime()) ? '' : v.toISOString();
  return v === null || v === undefined ? '' : String(v);
}
function opsTime_(v) {
  if (v instanceof Date) return v.getTime();
  const t = new Date(v).getTime();
  return isNaN(t) ? 0 : t;
}
function opsSheet_(name) {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(name);
  if (sh) return sh;
  const head = name === OPS.SHEET_SURG ? OPS_HEAD.SURG : name === OPS.SHEET_PROG ? OPS_HEAD.PROG : OPS_HEAD.MSG;
  sh = ss.insertSheet(name);
  sh.getRange(1, 1, 1, head.length).setValues([head]).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
  sh.setFrozenRows(1);
  sh.setRightToLeft(true);
  // أعمدة نصية حتى لا تضيع الأصفار في الجوال والهوية
  ['رقم الجوال', 'رقم الهوية', 'رقم الملف / الهوية', 'رقم الملف'].forEach(h => {
    const c = head.indexOf(h) + 1;
    if (c) sh.getRange(2, c, sh.getMaxRows() - 1, 1).setNumberFormat('@');
  });
  return sh;
}
function opsCol_(headers, name) {
  const want = portalNormH_(name);
  for (let i = 0; i < headers.length; i++) if (portalNormH_(headers[i]) === want) return i + 1;
  return 0;
}
function opsDropCache_() {
  try { CacheService.getScriptCache().remove(OPS.CACHE_LIST); } catch (e) {}
}

/* إلحاق صف حسب أسماء الأعمدة، ويرجع رقم الطلب */
function opsAppend_(sh, prefix, values) {
  const headers = getHeaders_(sh);
  const row = new Array(headers.length).fill('');
  const ref = prefix + (sh.getLastRow() + 1);
  values['رقم الطلب'] = ref;
  Object.keys(values).forEach(k => { const c = opsCol_(headers, k); if (c) row[c - 1] = values[k]; });
  sh.appendRow(row);
  return ref;
}

/* ================= صفحة المرضى ================= */
function submitOpsRequest(d) {
  d = d || {};
  const kind = opsClean_(d.kind, 40);
  const name = opsClean_(d.name, 120);
  const fileNo = opsDigits_(d.fileNo);
  const mobile = opsMobile_(d.mobile);
  if (OPS.KINDS.indexOf(kind) === -1) throw new Error('اختر نوع الطلب');
  if (name.split(' ').length < 3) throw new Error('اكتب الاسم ثلاثياً على الأقل');
  if (fileNo.length < 5 || fileNo.length > 12) throw new Error('رقم الملف أو الهوية غير صحيح');
  if (!/^05\d{8}$/.test(mobile)) throw new Error('رقم الجوال غير صحيح');
  if (!opsClean_(d.specialty)) throw new Error('اختر التخصص');
  const lock = LockService.getScriptLock();
  lock.waitLock(25000);
  try {
    const ref = opsAppend_(opsSheet_(OPS.SHEET_SURG), 'S', {
      'طابع زمني': new Date(), 'نوع الطلب': kind, 'الاسم': name, 'رقم الملف / الهوية': "'" + fileNo, 'رقم الجوال': "'" + mobile,
      'التخصص': opsClean_(d.specialty, 80), 'الطبيب المعالج': opsClean_(d.doctor, 120), 'السبب': opsClean_(d.reason, 300),
      'ملاحظات المراجع': opsClean_(d.notes, 500), 'المصدر': OPS.SRC_PATIENT
    });
    opsDropCache_();
    return { ref: ref };
  } finally {
    lock.releaseLock();
  }
}

function submitProgramBooking(d) {
  d = d || {};
  const program = opsClean_(d.program, 80);
  const name = opsClean_(d.name, 120);
  const nid = opsDigits_(d.nid);
  const mobile = opsMobile_(d.mobile);
  const dob = opsClean_(String(d.dob == null ? '' : d.dob).replace(/[٠-٩]/g, ch => String('٠١٢٣٤٥٦٧٨٩'.indexOf(ch))), 20);
  if (OPS.PROGRAMS.indexOf(program) === -1) throw new Error('اختر البرنامج');
  if (name.split(' ').length < 3) throw new Error('اكتب الاسم ثلاثياً على الأقل');
  if (!/^[12]\d{9}$/.test(nid)) throw new Error('رقم الهوية غير صحيح');
  if (!/^05\d{8}$/.test(mobile)) throw new Error('رقم الجوال غير صحيح');
  if (!/\d{4}/.test(dob)) throw new Error('تاريخ الميلاد غير صحيح');
  const lock = LockService.getScriptLock();
  lock.waitLock(25000);
  try {
    const sh = opsSheet_(OPS.SHEET_PROG);
    opsEnsureCol_(sh, 'تاريخ الميلاد');
    const ref = opsAppend_(sh, 'B', {
      'طابع زمني': new Date(), 'البرنامج': program, 'الاسم': name, 'رقم الهوية': "'" + nid, 'رقم الجوال': "'" + mobile,
      'تاريخ الميلاد': "'" + dob, 'المصدر': OPS.SRC_PATIENT
    });
    opsDropCache_();
    return { ref: ref };
  } finally {
    lock.releaseLock();
  }
}

/* يضيف عموداً في آخر التبويب إن لم يكن موجوداً (للتبويبات المنشأة قبل إضافته) */
function opsEnsureCol_(sh, name) {
  const h = getHeaders_(sh);
  if (opsCol_(h, name)) return;
  const c = h.length + 1;
  sh.getRange(1, c).setValue(name).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
  sh.getRange(2, c, Math.max(1, sh.getMaxRows() - 1), 1).setNumberFormat('@');
}

/* ================= الملاحظات الجاهزة ================= */
function opsNotes_() {
  const raw = PropertiesService.getScriptProperties().getProperty(OPS.NOTES_PROP);
  if (raw) { try { const n = JSON.parse(raw); if (n && n.prog && n.surg && n.general) return n; } catch (e) {} }
  return JSON.parse(JSON.stringify(OPS_DEFAULT_NOTES));
}
function opsNotesSave_(req) {
  const src = req.notes || {};
  const out = {};
  ['prog', 'surg', 'general'].forEach(g => {
    out[g] = {};
    OPS.STATUSES.forEach(s => {
      const list = ((src[g] || {})[s] || []).map(x => opsClean_(x, 300)).filter(Boolean);
      list.forEach(x => { if (x.charAt(0) === '=' || x.length < 3) throw new Error('صيغة غير صحيحة: ' + x); });
      out[g][s] = list.filter((x, i) => list.indexOf(x) === i).slice(0, 20);
    });
  });
  PropertiesService.getScriptProperties().setProperty(OPS.NOTES_PROP, JSON.stringify(out));
  opsDropCache_();
  return { notes: out };
}

/* ================= نص رسالة واتساب ================= */
function opsWaText_(service, detail, note) {
  let n = opsClean_(note, 400);
  if (n && !/[.!؟?]$/.test(n)) n += '.';
  const what = service === 'prog' ? 'حجز موعد في ' + detail : detail;
  return 'السلام عليكم، معكم تنسيق العمليات بمستشفى الرس العام. بخصوص طلبكم ' + what + '، ' + n +
    ' للاستفسار: ' + OPS.PHONE + '. نتمنى لكم دوام الصحة والعافية.';
}

/* ================= قراءة التبويبات ================= */
function opsRead_(sh, all) {
  const last = sh.getLastRow(), lastCol = sh.getLastColumn();
  const headers = sh.getRange(1, 1, 1, lastCol).getValues()[0];
  if (last < 2) return { headers: headers, start: 2, data: [] };
  const start = all ? 2 : Math.max(2, last - OPS.TAIL_ROWS + 1);
  return { headers: headers, start: start, data: sh.getRange(start, 1, last - start + 1, lastCol).getValues() };
}
function opsRows_(service, all) {
  const sh = opsSheet_(service === 'prog' ? OPS.SHEET_PROG : OPS.SHEET_SURG);
  const t = opsRead_(sh, all);
  const c = n => opsCol_(t.headers, n);
  const col = {
    ref: c('رقم الطلب'), ts: c('طابع زمني'), kind: c('نوع الطلب'), program: c('البرنامج'), name: c('الاسم'),
    nid: c('رقم الهوية'), fileNo: service === 'prog' ? c('رقم الملف') : c('رقم الملف / الهوية'), mobile: c('رقم الجوال'),
    specialty: c('التخصص'), doctor: c('الطبيب المعالج'), reason: c('السبب'), notes: c('ملاحظات المراجع'),
    age: c('العمر'), gender: c('الجنس'), dob: c('تاريخ الميلاد'), status: c('حالة الطلب'), note: c('ملاحظة التنسيق'), employee: c('اسم الموظف'),
    changed: c('تاريخ تغيير الحالة'), source: c('المصدر')
  };
  const out = [];
  t.data.forEach((r, i) => {
    const g = k => (col[k] ? r[col[k] - 1] : '');
    if (!hasValue_(g('ref')) || !hasValue_(g('ts'))) return;
    const status = opsClean_(g('status'), 20), note = opsClean_(g('note'), 500);
    out.push({
      service: service, row: t.start + i, ref: String(g('ref')), ts: opsIso_(g('ts')),
      detail: service === 'prog' ? opsClean_(g('program'), 80) : opsClean_(g('kind'), 40),
      name: opsClean_(g('name'), 120), nid: opsDigits_(g('nid')), fileNo: opsDigits_(g('fileNo')), mobile: opsMobile_(g('mobile')),
      specialty: opsClean_(g('specialty'), 80), doctor: opsClean_(g('doctor'), 120), reason: opsClean_(g('reason'), 300),
      notes: opsClean_(g('notes'), 500), dob: opsClean_(g('dob'), 20), age: opsClean_(g('age'), 10), gender: opsClean_(g('gender'), 10),
      status: status, note: note, employee: opsClean_(g('employee'), 80), changed: opsIso_(g('changed')),
      source: opsClean_(g('source'), 40), final: opsIsFinal_(status, note)
    });
  });
  return out;
}
/* نهائي = «تم»، أو «لم يتم» مع ملاحظة */
function opsIsFinal_(status, note) {
  return status === 'تم' || (status === 'لم يتم' && !!note);
}
function opsMsgs_(all) {
  const sh = opsSheet_(OPS.SHEET_MSG);
  const t = opsRead_(sh, all);
  const c = n => opsCol_(t.headers, n);
  const col = { ref: c('رقم الطلب'), at: c('تاريخ الدخول'), service: c('الخدمة'), name: c('الاسم'), mobile: c('رقم الجوال'),
                text: c('نص الرسالة'), status: c('حالة الرسالة'), employee: c('اسم الموظف'), sentAt: c('وقت الإرسال') };
  const out = [];
  t.data.forEach((r, i) => {
    const g = k => (col[k] ? r[col[k] - 1] : '');
    if (!hasValue_(g('ref'))) return;
    const mobile = opsMobile_(g('mobile'));
    out.push({ row: t.start + i, ref: String(g('ref')), at: opsIso_(g('at')), service: opsClean_(g('service'), 80),
               name: opsClean_(g('name'), 120), mobile: mobile, phone: normalizeSaMobile_(mobile),
               text: String(g('text') || ''), status: opsClean_(g('status'), 60), employee: opsClean_(g('employee'), 80),
               sentAt: opsIso_(g('sentAt')) });
  });
  return out;
}

/* ================= واجهة المنصة ================= */
function opsPortal_(req) {
  try {
    const a = String(req.action || '');
    if (a === 'opsList') { const d = opsList_(); d.me = req.actor ? portalActor_(req.actor) : ''; return { ok: true, data: d }; }
    if (a === 'opsUpdate') return { ok: true, data: opsUpdate_(req) };
    if (a === 'opsMsg') return { ok: true, data: opsMsg_(req) };
    if (a === 'opsSearch') return { ok: true, data: opsSearch_(req) };
    if (a === 'opsStats') return { ok: true, data: opsStats_(req) };
    if (a === 'opsNotesSave') return { ok: true, data: opsNotesSave_(req) };
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('ops ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function opsList_() {
  const cache = CacheService.getScriptCache();
  const hit = cache.get(OPS.CACHE_LIST);
  if (hit) { try { return JSON.parse(portalUnzip_(hit)); } catch (e) {} }
  const now = Date.now(), hideMs = OPS.HIDE_H * 36e5;
  const visible = r => !r.final || (r.source !== OPS.SRC_MIGRATED && opsTime_(r.changed) && now - opsTime_(r.changed) < hideMs);
  const res = {
    at: new Date().toISOString(), statuses: OPS.STATUSES, msgStatuses: OPD.MESSAGE_STATUS_LIST,
    kinds: OPS.KINDS, programs: OPS.PROGRAMS, phone: OPS.PHONE, notes: opsNotes_(), noMsgNotes: OPS.NO_MSG_NOTES,
    surg: opsRows_('surg').filter(visible), prog: opsRows_('prog').filter(visible),
    messages: opsMsgs_().filter(m => m.status !== 'تم' || !opsTime_(m.sentAt) || now - opsTime_(m.sentAt) < hideMs)
  };
  const packed = portalZip_(JSON.stringify(res));
  if (packed.length < 95000) cache.put(OPS.CACHE_LIST, packed, OPS.CACHE_SEC);
  return res;
}

function opsUpdate_(req) {
  const service = req.service === 'prog' ? 'prog' : req.service === 'surg' ? 'surg' : '';
  if (!service) throw new Error('خدمة غير معروفة');
  const status = opsClean_(req.status, 20);
  if (OPS.STATUSES.indexOf(status) === -1) throw new Error('اختر الحالة: تم أو لم يتم');
  const note = opsClean_(req.note, 400);
  if (!note) throw new Error('اختر الملاحظة أو اكتبها في «أخرى»');
  if (note.charAt(0) === '=') throw new Error('ملاحظة غير صحيحة');
  const employee = portalActor_(req.actor);
  const row = Number(req.row);
  if (!(row >= 2)) throw new Error('رقم الصف غير صحيح');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const sh = opsSheet_(service === 'prog' ? OPS.SHEET_PROG : OPS.SHEET_SURG);
    if (row > sh.getLastRow()) throw new Error('الطلب غير موجود');
    const h = getHeaders_(sh);
    const c = n => opsCol_(h, n);
    const vals = sh.getRange(row, 1, 1, h.length).getValues()[0];
    if (String(vals[c('رقم الطلب') - 1]).trim() !== String(req.ref || '').trim()) throw new Error('تغيّر ترتيب الصفوف، حدّث الصفحة ثم أعد المحاولة');
    const now = new Date();
    sh.getRange(row, c('حالة الطلب')).setValue(status);
    sh.getRange(row, c('ملاحظة التنسيق')).setValue(note);
    sh.getRange(row, c('اسم الموظف')).setValue(employee);
    sh.getRange(row, c('تاريخ تغيير الحالة')).setValue(now);
    const detail = opsClean_(vals[c(service === 'prog' ? 'البرنامج' : 'نوع الطلب') - 1], 80);
    let toMsg = OPS.NO_MSG_NOTES.indexOf(note) === -1;
    if (toMsg) opsQueueMsg_(String(req.ref), service, detail, opsClean_(vals[c('الاسم') - 1], 120), opsMobile_(vals[c('رقم الجوال') - 1]), note, now);
    SpreadsheetApp.flush();
    opsDropCache_();
    return { saved: true, message: toMsg };
  } finally {
    lock.releaseLock();
  }
}

/* رسالة لكل طلب: إن وُجدت رسالة غير مرسلة لنفس الطلب يُحدَّث نصها، وإلا تُضاف رسالة جديدة */
function opsQueueMsg_(ref, service, detail, name, mobile, note, now) {
  const sh = opsSheet_(OPS.SHEET_MSG);
  const text = opsWaText_(service, detail, note);
  const svcName = service === 'prog' ? detail : detail;
  const last = sh.getLastRow();
  if (last >= 2) {
    const h = getHeaders_(sh);
    const rC = opsCol_(h, 'رقم الطلب'), sC = opsCol_(h, 'حالة الرسالة');
    const from = Math.max(2, last - 300);
    const data = sh.getRange(from, 1, last - from + 1, h.length).getValues();
    for (let i = data.length - 1; i >= 0; i--) {
      if (String(data[i][rC - 1]).trim() === ref && !opsClean_(data[i][sC - 1])) {
        sh.getRange(from + i, opsCol_(h, 'نص الرسالة')).setValue(text);
        sh.getRange(from + i, opsCol_(h, 'تاريخ الدخول')).setValue(now);
        return;
      }
    }
  }
  opsAppendMsg_(sh, { 'رقم الطلب': ref, 'تاريخ الدخول': now, 'الخدمة': svcName, 'الاسم': name, 'رقم الجوال': "'" + mobile, 'نص الرسالة': text });
}
function opsAppendMsg_(sh, values) {
  const headers = getHeaders_(sh);
  const row = new Array(headers.length).fill('');
  Object.keys(values).forEach(k => { const c = opsCol_(headers, k); if (c) row[c - 1] = values[k]; });
  sh.appendRow(row);
}

function opsMsg_(req) {
  const status = opsClean_(req.status, 80);
  if (status && OPD.MESSAGE_STATUS_LIST.indexOf(status) === -1) throw new Error('حالة غير صحيحة');
  const employee = portalActor_(req.actor);
  const row = Number(req.row);
  if (!(row >= 2)) throw new Error('رقم الصف غير صحيح');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const sh = opsSheet_(OPS.SHEET_MSG);
    if (row > sh.getLastRow()) throw new Error('الرسالة غير موجودة');
    const h = getHeaders_(sh);
    if (String(sh.getRange(row, opsCol_(h, 'رقم الطلب')).getValue()).trim() !== String(req.ref || '').trim()) {
      throw new Error('تغيّر ترتيب الصفوف، حدّث الصفحة ثم أعد المحاولة');
    }
    sh.getRange(row, opsCol_(h, 'حالة الرسالة')).setValue(status);
    sh.getRange(row, opsCol_(h, 'اسم الموظف')).setValue(employee);
    sh.getRange(row, opsCol_(h, 'وقت الإرسال')).setValue(status ? new Date() : '');
    SpreadsheetApp.flush();
    opsDropCache_();
    return { saved: true };
  } finally {
    lock.releaseLock();
  }
}

/* البحث برقم الهوية أو الملف أو الجوال أو الاسم — يشمل الطلبات القديمة المخفية */
function opsSearch_(req) {
  const q = opsClean_(req.q, 60);
  const digits = opsDigits_(q);
  if (digits ? digits.length < 5 : q.length < 3) throw new Error('اكتب رقم الهوية أو الملف أو الجوال، أو 3 أحرف من الاسم');
  const norm = s => normalize_(String(s || ''));
  const words = digits ? [] : norm(q).split(' ').filter(Boolean);
  const m = r => digits ? [r.nid, r.fileNo, r.mobile].some(x => x && (x.indexOf(digits) !== -1 || (digits.length >= 9 && x.slice(-9) === digits.slice(-9))))
                        : words.every(w => norm(r.name).indexOf(w) !== -1);
  return opsRows_('surg', true).concat(opsRows_('prog', true)).filter(m)
    .sort((a, b) => opsTime_(b.ts) - opsTime_(a.ts)).slice(0, 100);
}

/* الإحصائية والمؤشرات والإنتاجية لفترة (حسب تاريخ الطلب؛ والإنتاجية حسب تاريخ الإجراء) */
function opsStats_(req) {
  const parse = (s, end) => {
    const x = String(s || '').match(/^(\d{4})-(\d{2})-(\d{2})$/);
    return x ? new Date(Number(x[1]), Number(x[2]) - 1, Number(x[3]) + (end ? 1 : 0)).getTime() : 0;
  };
  const from = parse(req.from), to = parse(req.to, true);
  const key = 'ops_stats_' + (req.from || '') + '_' + (req.to || '');
  const cache = CacheService.getScriptCache();
  const hit = cache.get(key);
  if (hit) return JSON.parse(hit);
  const inRange = t => !!t && (!from || t >= from) && (!to || t < to);
  const now = Date.now();
  const rows = opsRows_('surg', true).concat(opsRows_('prog', true));
  const blank = () => ({ total: 0, done: 0, notDone: 0, pending: 0, overdue: 0, closeH: [] });
  const by = {}, tot = blank(), notes = {}, emp = {};
  const getEmp = n => emp[n] || (emp[n] = { handled: 0, done: 0, notDone: 0, sent: 0, noWa: 0, closeH: [] });
  const add = (b, r) => {
    b.total++;
    if (r.status === 'تم') b.done++;
    else if (r.final) b.notDone++;
    else { b.pending++; if (now - opsTime_(r.ts) > OPS.RED_H * 36e5) b.overdue++; }
    if (r.final && r.source !== OPS.SRC_MIGRATED && opsTime_(r.changed) && opsTime_(r.ts)) {
      b.closeH.push((opsTime_(r.changed) - opsTime_(r.ts)) / 36e5);
    }
  };
  rows.forEach(r => {
    if (inRange(opsTime_(r.ts))) {
      const k = (r.service === 'prog' ? 'prog|' : 'surg|') + (r.detail || 'غير محدد');
      add(by[k] || (by[k] = blank()), r);
      add(tot, r);
      if (r.final && r.note) notes[r.note] = (notes[r.note] || 0) + 1;
    }
    // الإنتاجية: الإجراءات التي تمت داخل الفترة (الطلبات المنقولة بدون تاريخ تُحسب بتاريخ الطلب)
    const actT = opsTime_(r.changed) || (r.source === OPS.SRC_MIGRATED ? opsTime_(r.ts) : 0);
    if (r.final && r.employee && inRange(actT)) {
      const e = getEmp(r.employee);
      e.handled++;
      if (r.status === 'تم') e.done++; else e.notDone++;
      if (opsTime_(r.changed) && r.source !== OPS.SRC_MIGRATED) e.closeH.push((opsTime_(r.changed) - opsTime_(r.ts)) / 36e5);
    }
  });
  let msgSent = 0, msgFail = 0, msgPending = 0;
  opsMsgs_(true).forEach(m => {
    if (!inRange(opsTime_(m.at))) return;
    if (m.status === 'تم') msgSent++; else if (m.status) msgFail++; else msgPending++;
    if (m.employee && m.status) {
      const e = getEmp(m.employee);
      if (m.status === 'تم') e.sent++; else if (m.status.indexOf('لا يوجد واتساب') === 0) e.noWa++;
    }
  });
  const avg = a => (a.length ? Math.round(a.reduce((x, y) => x + y, 0) / a.length * 10) / 10 : null);
  const pack = (k, b) => ({ key: k, total: b.total, done: b.done, notDone: b.notDone, pending: b.pending, overdue: b.overdue,
                            rate: b.total ? Math.round((b.done + b.notDone) / b.total * 1000) / 10 : null, avgCloseHours: avg(b.closeH) });
  const res = {
    from: req.from || '', to: req.to || '', at: new Date().toISOString(),
    total: pack('all', tot),
    services: Object.keys(by).sort().map(k => pack(k, by[k])),
    notes: Object.keys(notes).map(k => [k, notes[k]]).sort((a, b) => b[1] - a[1]).slice(0, 30),
    msgSent: msgSent, msgFail: msgFail, msgPending: msgPending,
    employees: Object.keys(emp).map(k => { const e = emp[k]; return [k, e.handled, e.done, e.notDone, e.sent, e.noWa, e.handled + e.sent + e.noWa, avg(e.closeH)]; })
      .sort((a, b) => b[6] - a[6])
  };
  const json = JSON.stringify(res);
  if (json.length < 95000) cache.put(key, json, OPS.STATS_SEC);
  return res;
}

/* ================= تجهيز التبويبات ونقل الطلبات القديمة ================= */
/* تشغيل من المحرر مرة واحدة: ينشئ التبويبات الثلاثة (إن لم تكن موجودة) */
function setupOps() {
  [OPS.SHEET_SURG, OPS.SHEET_PROG, OPS.SHEET_MSG].forEach(opsSheet_);
  opsEnsureCol_(opsSheet_(OPS.SHEET_PROG), 'تاريخ الميلاد');
  return 'ok';
}

/* تشغيل من المحرر مرة واحدة: ينقل ردود نموذجي Google القديمين إلى التبويبين (لا يكرر النقل) */
function opsMigrateOld() {
  const props = PropertiesService.getScriptProperties();
  if (props.getProperty(OPS.MIGRATED_PROP)) return 'سبق النقل: ' + props.getProperty(OPS.MIGRATED_PROP);
  const open = src => {
    const sh = SpreadsheetApp.openById(src.id).getSheets().filter(s => s.getSheetId() === src.gid)[0];
    if (!sh) throw new Error('لم أجد تبويب الردود ' + src.gid);
    const v = sh.getDataRange().getValues();
    return { h: v[0], rows: v.slice(1).filter(r => r[0] instanceof Date) };
  };
  const pick = (h, r, name) => { const c = opsCol_(h, name); return c ? r[c - 1] : ''; };
  const lock = LockService.getScriptLock();
  lock.waitLock(25000);
  try {
    const s = open(OPS.OLD_SURG), p = open(OPS.OLD_PROG);
    const surg = opsSheet_(OPS.SHEET_SURG), prog = opsSheet_(OPS.SHEET_PROG);
    s.rows.sort((a, b) => a[0] - b[0]).forEach(r => {
      let reason = opsClean_(pick(s.h, r, 'ما هو السبب'), 300);
      let kind = OPS.KINDS[0];
      OPS.KINDS.forEach(k => { if (reason.indexOf(k) === 0) { kind = k; reason = reason.slice(k.length).replace(/^\s*-\s*/, ''); } });
      const action = opsClean_(pick(s.h, r, 'الإجراء'), 400);
      opsAppend_(surg, 'S', {
        'طابع زمني': r[0], 'نوع الطلب': kind, 'الاسم': opsClean_(pick(s.h, r, 'الاسم رباعي'), 120),
        'رقم الملف / الهوية': "'" + opsDigits_(pick(s.h, r, 'رقم الملف الطبي / رقم الهوية')),
        'رقم الجوال': "'" + opsMobile_(pick(s.h, r, 'رقم الجوال')), 'التخصص': opsClean_(pick(s.h, r, 'التخصص'), 80),
        'الطبيب المعالج': opsClean_(pick(s.h, r, 'إسم الطبيب المعالج'), 120), 'السبب': reason,
        'ملاحظات المراجع': opsClean_(pick(s.h, r, 'ملاحظات إضافية'), 500),
        'حالة الطلب': action ? 'تم' : '', 'ملاحظة التنسيق': action,
        'اسم الموظف': opsClean_(pick(s.h, r, 'موظف تنسيق العمليات'), 80), 'المصدر': OPS.SRC_MIGRATED
      });
    });
    p.rows.sort((a, b) => a[0] - b[0]).forEach(r => {
      const pr = opsClean_(pick(p.h, r, 'PROCEDURES'), 20).toUpperCase();
      const status = pr === 'DONE' ? 'تم' : pr === 'NOT DONE' ? 'لم يتم' : '';
      opsAppend_(prog, 'B', {
        'طابع زمني': r[0], 'البرنامج': OPS.PROGRAMS[0], 'الاسم': opsClean_(pick(p.h, r, 'الإسم الثلاثي'), 120),
        'رقم الهوية': "'" + opsDigits_(pick(p.h, r, 'السجل المدني')), 'رقم الجوال': "'" + opsMobile_(pick(p.h, r, 'الجوال')),
        'رقم الملف': "'" + opsDigits_(pick(p.h, r, 'رقم الملف الطبي')), 'العمر': opsClean_(pick(p.h, r, 'العمر'), 10),
        'الجنس': opsClean_(pick(p.h, r, 'الجنس'), 10), 'حالة الطلب': status, 'المصدر': OPS.SRC_MIGRATED
      });
    });
    const done = new Date().toISOString() + ' surg=' + s.rows.length + ' prog=' + p.rows.length;
    props.setProperty(OPS.MIGRATED_PROP, done);
    opsDropCache_();
    return done;
  } finally {
    lock.releaseLock();
  }
}

/* اختبار شامل من المحرر (يكتب طلبات «اختبار» ثم يحذفها، ولا يرسل شيئاً لأحد) */
function opsSelfTest() {
  const out = [];
  const ok = (name, cond) => out.push((cond ? 'PASS ' : 'FAIL ') + name);
  const err = (name, fn) => { try { fn(); out.push('FAIL ' + name + ' (accepted)'); } catch (e) { out.push('PASS ' + name + ': ' + e.message); } };
  setupOps();
  const before = { s: opsSheet_(OPS.SHEET_SURG).getLastRow(), p: opsSheet_(OPS.SHEET_PROG).getLastRow(), m: opsSheet_(OPS.SHEET_MSG).getLastRow() };
  try {
    err('ops bad mobile', () => submitOpsRequest({ kind: OPS.KINDS[0], name: 'اختبار اختبار اختبار', fileNo: '123456', mobile: '0612', specialty: 'العيون' }));
    err('ops bad kind', () => submitOpsRequest({ kind: 'x', name: 'اختبار اختبار اختبار', fileNo: '123456', mobile: '0500000000', specialty: 'العيون' }));
    err('prog bad nid', () => submitProgramBooking({ program: OPS.PROGRAMS[1], name: 'اختبار اختبار اختبار', nid: '3123', mobile: '0500000000' }));
    err('prog bad program', () => submitProgramBooking({ program: 'برنامج آخر', name: 'اختبار اختبار اختبار', nid: '1000000000', mobile: '0500000000' }));
    err('prog two names', () => submitProgramBooking({ program: OPS.PROGRAMS[1], name: 'اختبار اختبار', nid: '1000000000', mobile: '0500000000' }));
    const s = submitOpsRequest({ kind: OPS.KINDS[1], name: 'اختبار تنسيق العمليات تجربة', fileNo: '١٢٣٤٥٦', mobile: '0500000000', specialty: 'العيون', doctor: 'د. اختبار', reason: 'سفر', notes: 'اختبار' });
    const p = submitProgramBooking({ program: OPS.PROGRAMS[2], name: 'اختبار حجز البرامج تجربة', nid: '1000000000', mobile: '0500000001', dob: '١٤١٠/٠٥/١٢' });
    err('prog no dob', () => submitProgramBooking({ program: OPS.PROGRAMS[2], name: 'اختبار حجز البرامج تجربة', nid: '1000000000', mobile: '0500000001', dob: '' }));
    ok('refs ' + s.ref + ' ' + p.ref, /^S\d+$/.test(s.ref) && /^B\d+$/.test(p.ref));
    let L = opsList_();
    const rs = L.surg.filter(r => r.ref === s.ref)[0], rp = L.prog.filter(r => r.ref === p.ref)[0];
    ok('list has both', !!rs && !!rp);
    ok('digits+mobile kept', rs && rs.fileNo === '123456' && rs.mobile === '0500000000' && rp.nid === '1000000000');
    ok('kind/program', rs && rs.detail === OPS.KINDS[1] && rp.detail === OPS.PROGRAMS[2]);
    ok('dob saved ' + (rp && rp.dob), rp && rp.dob === '1410/05/12');
    ok('notes default', L.notes.prog['تم'].length === 2 && L.notes.general['لم يتم'].length === 2);
    err('update no note', () => opsUpdate_({ service: 'surg', row: rs.row, ref: rs.ref, status: 'تم', note: '', actor: 'موظف اختبار' }));
    err('update wrong ref', () => opsUpdate_({ service: 'surg', row: rs.row, ref: 'S1', status: 'تم', note: 'x', actor: 'موظف اختبار' }));
    const u1 = opsUpdate_({ service: 'surg', row: rs.row, ref: rs.ref, status: 'تم', note: OPS_DEFAULT_NOTES.surg['تم'][1], actor: 'موظف اختبار' });
    const u2 = opsUpdate_({ service: 'prog', row: rp.row, ref: rp.ref, status: 'لم يتم', note: 'الطلب مكرر.', actor: 'موظف اختبار' });
    ok('update msg flags', u1.message === true && u2.message === false);
    L = opsList_();
    const ms = L.messages.filter(m => m.ref === s.ref);
    ok('message queued once', ms.length === 1 && ms[0].phone === '966500000000' && ms[0].text.indexOf(OPS.PHONE) !== -1);
    ok('no message for duplicate', L.messages.filter(m => m.ref === p.ref).length === 0);
    const again = opsUpdate_({ service: 'surg', row: rs.row, ref: rs.ref, status: 'تم', note: 'أخرى: نص حر للاختبار', actor: 'موظف اختبار' });
    L = opsList_();
    ok('message updated not duplicated', again.message && L.messages.filter(m => m.ref === s.ref).length === 1 && L.messages.filter(m => m.ref === s.ref)[0].text.indexOf('نص حر') !== -1);
    const m0 = L.messages.filter(m => m.ref === s.ref)[0];
    opsMsg_({ row: m0.row, ref: m0.ref, status: 'تم', actor: 'موظف اختبار' });
    L = opsList_();
    ok('sent message still visible <24h', L.messages.filter(m => m.ref === s.ref && m.status === 'تم').length === 1);
    ok('final rows visible <24h', L.surg.some(r => r.ref === s.ref && r.final) && L.prog.some(r => r.ref === p.ref && r.final));
    ok('search by digits', opsSearch_({ q: '123456' }).some(r => r.ref === s.ref));
    ok('search by name', opsSearch_({ q: 'حجز البرامج' }).some(r => r.ref === p.ref));
    err('search too short', () => opsSearch_({ q: 'اب' }));
    CacheService.getScriptCache().remove('ops_stats__');
    const st = opsStats_({});
    const e = st.employees.filter(x => x[0] === 'موظف اختبار')[0];
    ok('stats employee ' + JSON.stringify(e), e && e[1] === 2 && e[2] === 1 && e[3] === 1 && e[4] === 1);
    ok('stats services', st.services.some(x => x.key === 'surg|' + OPS.KINDS[1]) && st.services.some(x => x.key === 'prog|' + OPS.PROGRAMS[2]));
    const saved = opsNotesSave_({ notes: OPS_DEFAULT_NOTES });
    ok('notes save roundtrip', JSON.stringify(saved.notes) === JSON.stringify(OPS_DEFAULT_NOTES));
    err('notes formula blocked', () => opsNotesSave_({ notes: { prog: { 'تم': ['=1+1'] }, surg: {}, general: {} } }));
    ok('portal dispatch', opsPortal_({ action: 'opsList', actor: 'موظف اختبار' }).ok === true && opsPortal_({ action: 'opsX' }).ok === false);
  } catch (e) {
    out.push('ERROR ' + (e && e.stack || e));
  } finally {
    // حذف صفوف الاختبار فقط (أي صف أُضيف بعد بداية الاختبار)
    [[OPS.SHEET_MSG, before.m], [OPS.SHEET_SURG, before.s], [OPS.SHEET_PROG, before.p]].forEach(([n, b]) => {
      const sh = opsSheet_(n), last = sh.getLastRow();
      if (last > b) sh.deleteRows(b + 1, last - b);
    });
    PropertiesService.getScriptProperties().deleteProperty(OPS.NOTES_PROP);
    opsDropCache_();
    CacheService.getScriptCache().remove('ops_stats__');
  }
  const txt = out.join('\n');
  console.log(txt);
  return txt;
}

/* حذف طلبات الاختبار فقط (الاسم يبدأ بـ «اختبار») من التبويبات الثلاثة — يُشغَّل قبل نقل الطلبات القديمة */
function opsClearTests() {
  const out = [];
  [OPS.SHEET_MSG, OPS.SHEET_SURG, OPS.SHEET_PROG].forEach(n => {
    const sh = opsSheet_(n), h = getHeaders_(sh), c = opsCol_(h, 'الاسم');
    for (let r = sh.getLastRow(); r >= 2; r--) {
      if (String(sh.getRange(r, c).getValue()).indexOf('اختبار') === 0) { sh.deleteRow(r); out.push(n + ' ' + r); }
    }
  });
  opsDropCache_();
  CacheService.getScriptCache().removeAll(['ops_stats__']);
  console.log(out.join(' | ') || 'none');
  return out.length;
}
