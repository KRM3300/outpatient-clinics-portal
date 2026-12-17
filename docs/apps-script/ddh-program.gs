/*******************************************************
 * برنامج الخلوع الولادية — ملف DdhProgram.gs (ملف جديد) في سكربت شيت «OPD Services Responses»
 * (إضافة فقط — لا يغيّر أي دالة موجودة، ويستخدم أدوات OpsCoord.gs كما هي)
 *
 * - المنصة: صفحة «برنامج الخلوع الولادية» (/ddh/) عبر دالة Supabase «opscoord» (الإجراءات ddh*).
 *   الصلاحية: prog_register (الطبيب والممرض والفريق الطبي) أو ops_handle / ops_supervisor (المنسق).
 * - التخزين: تبويب «حجز البرامج» نفسه. يُضاف في آخره أربعة أعمدة فقط عند أول كتابة:
 *   «حالة البرنامج»، «ملاحظة حالة البرنامج»، «موثّق حالة البرنامج»، «تاريخ حالة البرنامج».
 * - القائمة تُبنى بالقراءة فقط: كل مريض (رقم الهوية) سطر واحد مهما تكررت طلباته.
 * - تسجيل الطبيب/الممرض يضيف صفاً عادياً في «حجز البرامج» فيظهر للمنسق في تنسيق العمليات للجدولة والرسالة.
 * - لا يُسجَّل مريض موجود في القائمة مرة ثانية؛ ومن حالته «انتهاء العلاج» لا يُعاد تسجيله إلا بسبب مكتوب.
 * - «تاريخ حالة البرنامج» يُحفظ نصاً بصيغة ISO (العمود نصي) حتى تصح المقارنة بين الطلبات.
 * - التوجيه في doPost: سطر واحد يحوّل أي إجراء يبدأ بـ ddh إلى ddhPortal_.
 * - (15 ديسمبر 2026) تعديل بيانات المريض وحذفه لمنسق العمليات فقط (ddhEdit / ddhDelete، الصلاحية تُفحص في دالة opscoord).
 *   الحذف لا يمسح الصف: «حالة البرنامج» = «محذوف» مع السبب، فيختفي من القائمة، وطلبه المعلق يُقفل «لم يتم».
 *   كل تعديل أو حذف يُكتب في عمود «سجل تعديل البيانات» بالاسم والتاريخ والقيم السابقة.
 * - (16 ديسمبر 2026) نتائج زيارة العيادة (Clinic Outcomes): كل توثيق يُحفظ كسطر زيارة مستقل في تبويب «زيارات برنامج الخلوع»
 *   (تاريخ الزيارة، النتيجة، الملاحظة، الموثّق). حالة المريض الحالية = نتيجة أحدث زيارة. القائمة ترجع سجل زيارات كل مريض.
 * - تنبيه الاسم المكرر: نفس الاسم (أو نفس الجوال والميلاد) برقم هوية مختلف يحتاج تأكيداً عند التسجيل، ويظهر في القائمة.
 * - (17 ديسمبر 2026) فصل القائمة عن «حجز البرامج»: القائمة في تبويب مستقل «قائمة برنامج الخلوع» (سطر لكل مريض).
 *   «حجز البرامج» للحجز فقط: تسجيل العيادة يضيف للقائمة + طلب حجز للمنسق (كما كان)، ونتيجة «متابعة مع الاستشاري»
 *   تضيف طلب حجز متابعة فيه الخطة («ملاحظات المراجع») إذا ما فيه طلب معلق. طلبات المرضى من صفحة المرضى تبقى في البرامج
 *   ولا تدخل القائمة إلا بزر «إضافة لقائمة الخلوع» من المنسق (ddhAdd). الطلبات القديمة تبقى في البرامج كسجل،
 *   ونُسخت للقائمة مرة وحدة بـ ddhMigrateList (تشغيل يدوي من المحرر، ولا يكرر).
 ********************************************************/
const DDH = {
  PROGRAM: 'برنامج الخلوع الولادية',
  STATUSES: ['مسجّل في القائمة', 'متابعة مع الاستشاري', 'عملية جراحية', 'علاج طبيعي', 'مركز متقدم', 'انتهاء العلاج'],
  REGISTERED: 'مسجّل في القائمة',
  CLOSED: 'انتهاء العلاج',
  DELETED: 'محذوف',
  LOG: 'سجل تعديل البيانات',
  COL: { status: 'حالة البرنامج', note: 'ملاحظة حالة البرنامج', by: 'موثّق حالة البرنامج', at: 'تاريخ حالة البرنامج' },
  SRC: 'تسجيل عيادة الخلوع',
  VISITS: 'زيارات برنامج الخلوع',
  VISIT_HEAD: ['طابع زمني', 'تاريخ الزيارة', 'رقم الهوية', 'الاسم', 'نتيجة الزيارة', 'ملاحظة', 'موثّق بواسطة', 'رقم الطلب'],
  LIST: 'قائمة برنامج الخلوع',
  LIST_HEAD: ['رقم القائمة', 'طابع زمني', 'الاسم', 'رقم الهوية', 'رقم الجوال', 'تاريخ الميلاد', 'رقم الملف', 'المصدر', 'رقم طلب البرامج',
              'أُضيف بواسطة', 'حالة البرنامج', 'ملاحظة حالة البرنامج', 'موثّق حالة البرنامج', 'تاريخ حالة البرنامج', 'سجل تعديل البيانات'],
  FOLLOW: 'متابعة مع الاستشاري',
  SRC_FOLLOW: 'متابعة عيادة الخلوع',
  SRC_ADD: 'إضافة من طلبات البرامج',
  MIGRATED_PROP: 'DDH_LIST_MIGRATED_V1'
};

function ddhPortal_(req) {
  try {
    const a = String(req.action || '');
    if (a === 'ddhList') return { ok: true, data: ddhList_() };
    if (a === 'ddhCheck') return { ok: true, data: ddhCheck_(req) };
    if (a === 'ddhRegister') return { ok: true, data: ddhRegister_(req) };
    if (a === 'ddhCase') return { ok: true, data: ddhCase_(req) };
    if (a === 'ddhEdit') return { ok: true, data: ddhEdit_(req) };
    if (a === 'ddhDelete') return { ok: true, data: ddhDelete_(req) };
    if (a === 'ddhAdd') return { ok: true, data: ddhAdd_(req) };
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('ddh ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function ddhEnsureCols_(sh) {
  [DDH.COL.status, DDH.COL.note, DDH.COL.by, DDH.COL.at].forEach(n => opsEnsureCol_(sh, n));
}

/* تبويب القائمة (يُنشأ أول مرة) */
function ddhListSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(DDH.LIST);
  if (sh) return sh;
  sh = ss.insertSheet(DDH.LIST);
  sh.getRange(1, 1, 1, DDH.LIST_HEAD.length).setValues([DDH.LIST_HEAD]).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
  sh.setFrozenRows(1);
  sh.setRightToLeft(true);
  sh.getRange(2, 4, sh.getMaxRows() - 1, 4).setNumberFormat('@'); // الهوية والجوال والميلاد والملف نصاً
  return sh;
}

/* طلبات «حجز البرامج» لبرنامج الخلوع حسب رقم الهوية (قراءة فقط) — للعرض وللإضافة من طلبات المرضى */
function ddhProgRequests_() {
  const sh = opsSheet_(OPS.SHEET_PROG);
  const t = opsRead_(sh, true);
  const c = n => opsCol_(t.headers, n);
  const col = { ref: c('رقم الطلب'), ts: c('طابع زمني'), program: c('البرنامج'), name: c('الاسم'), nid: c('رقم الهوية'),
    mobile: c('رقم الجوال'), dob: c('تاريخ الميلاد'), fileNo: c('رقم الملف'), status: c('حالة الطلب'), note: c('ملاحظة التنسيق'), source: c('المصدر') };
  const map = {};
  t.data.forEach((r, i) => {
    const g = k => (col[k] ? r[col[k] - 1] : '');
    if (opsClean_(g('program'), 80) !== DDH.PROGRAM) return;
    const nid = opsDigits_(g('nid'));
    if (!nid || !hasValue_(g('ref'))) return;
    (map[nid] = map[nid] || []).push({ row: t.start + i, ref: String(g('ref')), ts: opsIso_(g('ts')), source: opsClean_(g('source'), 40),
      status: opsClean_(g('status'), 20), note: opsClean_(g('note'), 300), name: opsClean_(g('name'), 120),
      mobile: opsMobile_(g('mobile')), dob: opsClean_(g('dob'), 20), fileNo: opsDigits_(g('fileNo')) });
  });
  Object.keys(map).forEach(k => map[k].sort((a, b) => (a.ts < b.ts ? -1 : a.ts > b.ts ? 1 : a.row - b.row)));
  return map;
}

/* مرضى القائمة من تبويبها المستقل (سطر لكل مريض)، مع طلبات الحجز المرتبطة من «حجز البرامج» */
function ddhPatients_(progMap) {
  const sh = ddhListSheet_();
  const prog = progMap || ddhProgRequests_();
  if (sh.getLastRow() < 2) return [];
  const t = opsRead_(sh, true);
  const c = n => opsCol_(t.headers, n);
  const col = { ref: c('رقم القائمة'), ts: c('طابع زمني'), name: c('الاسم'), nid: c('رقم الهوية'), mobile: c('رقم الجوال'), dob: c('تاريخ الميلاد'),
    fileNo: c('رقم الملف'), source: c('المصدر'), progRef: c('رقم طلب البرامج'),
    cStatus: c(DDH.COL.status), cNote: c(DDH.COL.note), cBy: c(DDH.COL.by), cAt: c(DDH.COL.at) };
  const out = [];
  t.data.forEach((r, i) => {
    const g = k => (col[k] ? r[col[k] - 1] : '');
    const nid = opsDigits_(g('nid'));
    if (!nid || !hasValue_(g('ref'))) return;
    const cs = opsClean_(g('cStatus'), 40) || DDH.REGISTERED;
    if (cs === DDH.DELETED) return; // محذوف من القائمة (إدخال خاطئ)
    const listReq = { row: t.start + i, ref: String(g('ref')), ts: opsIso_(g('ts')), source: opsClean_(g('source'), 40), status: '', note: '' };
    const bookings = (prog[nid] || []).map(x => ({ ref: x.ref, ts: x.ts, source: x.source, status: x.status, note: x.note }));
    out.push({ nid: nid, name: opsClean_(g('name'), 120), mobile: opsMobile_(g('mobile')), dob: opsClean_(g('dob'), 20), fileNo: opsDigits_(g('fileNo')),
      listRow: t.start + i, listRef: listReq.ref, progRef: opsClean_(g('progRef'), 20),
      requests: [listReq].concat(bookings.filter(b => b.ref !== listReq.ref)),
      firstTs: listReq.ts, caseStatus: cs, caseNote: opsClean_(g('cNote'), 300), caseBy: opsClean_(g('cBy'), 80), caseAt: opsIso_(g('cAt')),
      closed: cs === DDH.CLOSED,
      pendingDup: bookings.filter(b => !b.status).length > 1 ? bookings.filter(b => !b.status).slice(1).map(b => b.ref) : [] });
  });
  return out;
}

/* طلبات المرضى (من صفحة المرضى أو غيرها) لبرنامج الخلوع اللي أصحابها مو في القائمة — للمنسق يضيفهم */
function ddhOutside_(list, prog) {
  const inList = {};
  list.forEach(p => (inList[p.nid] = 1));
  const out = [];
  Object.keys(prog).forEach(nid => {
    if (inList[nid]) return;
    const reqs = prog[nid].filter(x => x.source !== DDH.SRC && x.source !== DDH.SRC_FOLLOW);
    if (!reqs.length) return;
    const x = reqs[reqs.length - 1];
    out.push({ nid: nid, ref: x.ref, ts: x.ts, name: x.name, mobile: x.mobile, dob: x.dob, status: x.status, source: x.source });
  });
  return out.sort((a, b) => (a.ts < b.ts ? 1 : -1));
}

/* سطر قائمة جديد برقم L-xxx */
function ddhListAppend_(values) {
  const sh = ddhListSheet_();
  const headers = getHeaders_(sh);
  const row = new Array(headers.length).fill('');
  const ref = 'L' + (sh.getLastRow() + 1);
  values['رقم القائمة'] = ref;
  Object.keys(values).forEach(k => { const c = opsCol_(headers, k); if (c) row[c - 1] = values[k]; });
  sh.appendRow(row);
  return ref;
}

/* مفتاح مقارنة الاسم: بدون تشكيل، وتوحيد الألف والتاء المربوطة والياء والمسافات */
function ddhNameKey_(s) {
  return String(s || '').replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا').replace(/ة/g, 'ه').replace(/ى/g, 'ي')
    .replace(/\s+/g, ' ').trim().toLowerCase();
}

/* مرضى آخرون (رقم هوية مختلف) بنفس الاسم، أو بنفس الجوال وتاريخ الميلاد */
function ddhSimilar_(list, nid, name, mobile, dob) {
  const k = ddhNameKey_(name), d = String(dob || '').replace(/\D/g, '');
  return list.filter(p => p.nid !== nid && (
    (k && ddhNameKey_(p.name) === k) || (mobile && d && p.mobile === mobile && String(p.dob).replace(/\D/g, '') === d)
  )).map(p => ({ nid: p.nid, name: p.name, ref: p.requests[0].ref, sameName: !!k && ddhNameKey_(p.name) === k }));
}

/* تبويب زيارات البرنامج (يُنشأ أول مرة) */
function ddhVisitSheet_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  let sh = ss.getSheetByName(DDH.VISITS);
  if (sh) return sh;
  sh = ss.insertSheet(DDH.VISITS);
  sh.getRange(1, 1, 1, DDH.VISIT_HEAD.length).setValues([DDH.VISIT_HEAD]).setFontWeight('bold').setBackground('#0f3a57').setFontColor('#ffffff');
  sh.setFrozenRows(1);
  sh.setRightToLeft(true);
  sh.getRange(2, 2, sh.getMaxRows() - 1, 2).setNumberFormat('@'); // تاريخ الزيارة ورقم الهوية نصاً
  return sh;
}

/* زيارات كل مريض حسب رقم الهوية، الأحدث أولاً */
function ddhVisits_() {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const sh = ss.getSheetByName(DDH.VISITS);
  const map = {};
  if (!sh || sh.getLastRow() < 2) return map;
  const t = opsRead_(sh, true), c = n => opsCol_(t.headers, n);
  const col = { ts: c('طابع زمني'), date: c('تاريخ الزيارة'), nid: c('رقم الهوية'), outcome: c('نتيجة الزيارة'), note: c('ملاحظة'), by: c('موثّق بواسطة') };
  t.data.forEach((r, i) => {
    const g = k => (col[k] ? r[col[k] - 1] : '');
    const nid = opsDigits_(g('nid'));
    if (!nid) return;
    const d = g('date') instanceof Date ? Utilities.formatDate(g('date'), 'Asia/Riyadh', 'yyyy-MM-dd') : opsClean_(g('date'), 10);
    (map[nid] = map[nid] || []).push({ date: d, outcome: opsClean_(g('outcome'), 40), note: opsClean_(g('note'), 300),
      by: opsClean_(g('by'), 80), at: opsIso_(g('ts')), row: t.start + i });
  });
  Object.keys(map).forEach(k => map[k].sort((a, b) => (a.date + a.at < b.date + b.at ? 1 : -1)));
  return map;
}

function ddhList_() {
  const prog = ddhProgRequests_();
  const list = ddhPatients_(prog).sort((a, b) => (a.firstTs < b.firstTs ? 1 : -1));
  const visits = ddhVisits_();
  list.forEach(p => {
    p.similar = ddhSimilar_(list, p.nid, p.name, p.mobile, p.dob);
    p.visits = (visits[p.nid] || []).map(v => ({ date: v.date, outcome: v.outcome, note: v.note, by: v.by, at: v.at }));
  });
  return { at: new Date().toISOString(), program: DDH.PROGRAM, statuses: DDH.STATUSES, closed: DDH.CLOSED, patients: list,
           outside: ddhOutside_(list, prog) };
}

function ddhFind_(nid) {
  return ddhPatients_().filter(p => p.nid === nid)[0] || null;
}

function ddhCheck_(req) {
  const nid = opsDigits_(req.nid);
  if (!/^[12]\d{9}$/.test(nid)) throw new Error('رقم الهوية غير صحيح');
  const all = ddhPatients_();
  const p = all.filter(x => x.nid === nid)[0] || null;
  const similar = ddhSimilar_(all, nid, opsClean_(req.name, 120), opsMobile_(req.mobile), opsClean_(req.dob, 20));
  if (!p) return { found: false, similar: similar };
  return { found: true, similar: similar, name: p.name, firstRef: p.requests[0].ref, firstTs: p.firstTs, count: p.requests.length,
           caseStatus: p.caseStatus, caseAt: p.caseAt, caseBy: p.caseBy, closed: p.closed };
}

function ddhRegister_(req) {
  const actor = portalActor_(req.actor);
  const name = opsClean_(req.name, 120);
  const nid = opsDigits_(req.nid);
  const mobile = opsMobile_(req.mobile);
  const dob = opsClean_(String(req.dob == null ? '' : req.dob).replace(/[٠-٩]/g, ch => String('٠١٢٣٤٥٦٧٨٩'.indexOf(ch))), 20);
  const fileNo = opsDigits_(req.fileNo);
  const note = opsClean_(req.note, 300);
  const reason = opsClean_(req.reason, 300);
  if (name.split(' ').filter(Boolean).length < 3) throw new Error('اكتب الاسم ثلاثياً على الأقل');
  if (!/^[12]\d{9}$/.test(nid)) throw new Error('رقم الهوية غير صحيح');
  if (!/^05\d{8}$/.test(mobile)) throw new Error('رقم الجوال غير صحيح');
  if (!/\d{4}/.test(dob)) throw new Error('تاريخ الميلاد غير صحيح');
  if (fileNo && (fileNo.length < 3 || fileNo.length > 12)) throw new Error('رقم الملف غير صحيح');
  if ([name, note, reason].some(s => s.charAt(0) === '=')) throw new Error('نص غير صحيح');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const p = ddhFind_(nid);
    if (p && !p.closed) throw new Error('المريض مسجّل في القائمة برقم ' + p.requests[0].ref + ' (حالته: ' + p.caseStatus + ')، ولا يُسجَّل مرة ثانية');
    if (p && p.closed && !reason) throw new Error('المريض حالته «انتهاء العلاج». اكتب سبب إعادة التسجيل');
    if (!p && req.confirmSimilar === false) { // الصفحة الجديدة ترسل false أول مرة، وtrue بعد تأكيد المستخدم
      const sim = ddhSimilar_(ddhPatients_(), nid, name, mobile, dob);
      if (sim.length) throw new Error('يوجد في القائمة ' + sim.map(x => x.name + ' برقم هوية ' + x.nid).join('، ') +
        '. إذا هو نفس المريض لا تسجّله، واطلب من منسق العمليات تعديل بياناته. وإذا مريض مختلف أكّد التسجيل');
    }
    const caseNote = [reason ? 'إعادة تسجيل: ' + reason : '', note].filter(Boolean).join(' | ');
    const now = new Date().toISOString();
    // طلب حجز للمنسق في «حجز البرامج» (يحجز ويرسل للأهل كما كان)
    const sh = opsSheet_(OPS.SHEET_PROG);
    opsEnsureCol_(sh, 'تاريخ الميلاد');
    const ref = opsAppend_(sh, 'B', {
      'طابع زمني': new Date(), 'البرنامج': DDH.PROGRAM, 'الاسم': name, 'رقم الهوية': "'" + nid, 'رقم الجوال': "'" + mobile,
      'تاريخ الميلاد': "'" + dob, 'رقم الملف': fileNo ? "'" + fileNo : '', 'المصدر': DDH.SRC
    });
    // القائمة: سطر المريض (إعادة التسجيل تعيد نفس السطر لـ«مسجّل في القائمة»)
    const ls = ddhListSheet_();
    if (p) {
      const h = getHeaders_(ls), c = n => opsCol_(h, n);
      ls.getRange(p.listRow, c(DDH.COL.status), 1, 4).setValues([[DDH.REGISTERED, caseNote, actor, now]]);
      ls.getRange(p.listRow, c('رقم طلب البرامج')).setValue(ref);
      ddhLog_(ls, [p.listRow], now + ' إعادة تسجيل بواسطة ' + actor + ': ' + reason);
    } else {
      ddhListAppend_({ 'طابع زمني': new Date(), 'الاسم': name, 'رقم الهوية': "'" + nid, 'رقم الجوال': "'" + mobile, 'تاريخ الميلاد': "'" + dob,
        'رقم الملف': fileNo ? "'" + fileNo : '', 'المصدر': DDH.SRC, 'رقم طلب البرامج': ref, 'أُضيف بواسطة': actor,
        [DDH.COL.status]: DDH.REGISTERED, [DDH.COL.note]: caseNote, [DDH.COL.by]: actor, [DDH.COL.at]: now });
    }
    opsDropCache_();
    return { ref: ref, reopened: !!p };
  } finally {
    lock.releaseLock();
  }
}

function ddhCase_(req) {
  const actor = portalActor_(req.actor);
  const nid = opsDigits_(req.nid);
  const status = opsClean_(req.status, 40);
  const note = opsClean_(req.note, 300);
  const today = Utilities.formatDate(new Date(), 'Asia/Riyadh', 'yyyy-MM-dd');
  const visitDate = opsClean_(req.visitDate || today, 10);
  if (!/^[12]\d{9}$/.test(nid)) throw new Error('رقم الهوية غير صحيح');
  if (DDH.STATUSES.indexOf(status) === -1 || status === DDH.REGISTERED) throw new Error('اختر نتيجة الزيارة');
  if (!/^\d{4}-\d{2}-\d{2}$/.test(visitDate) || visitDate > today) throw new Error('تاريخ الزيارة غير صحيح');
  if ((new Date(today) - new Date(visitDate)) / 86400000 > 90) throw new Error('تاريخ الزيارة أقدم من 90 يوماً');
  if (note.charAt(0) === '=') throw new Error('ملاحظة غير صحيحة');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const p = ddhFind_(nid);
    if (!p) throw new Error('المريض غير مسجّل في قائمة البرنامج');
    const sh = ddhListSheet_();
    const h = getHeaders_(sh), c = n => opsCol_(h, n);
    const row = p.listRow;
    if (opsDigits_(sh.getRange(row, c('رقم الهوية')).getValue()) !== nid) throw new Error('تغيّر الشيت، حدّث الصفحة وحاول مرة ثانية');
    const now = new Date().toISOString();
    const prev = ddhVisits_()[nid] || [];
    const vsh = ddhVisitSheet_();
    const same = prev.filter(v => v.date === visitDate)[0];
    if (same) {
      // نفس اليوم: تصحيح نتيجة الزيارة نفسها بدل سطر ثاني
      vsh.getRange(same.row, 1).setValue(now);
      vsh.getRange(same.row, 5, 1, 3).setValues([[status, note, actor]]);
    } else {
      vsh.appendRow([now, "'" + visitDate, "'" + nid, p.name, status, note, actor, p.listRef]);
    }
    // متابعة مع الاستشاري: طلب حجز متابعة للمنسق بالخطة، إذا ما فيه طلب حجز معلق لنفس المريض
    let follow = '';
    if (status === DDH.FOLLOW && !same) {
      const pend = (ddhProgRequests_()[nid] || []).filter(x => !x.status)[0];
      if (!pend) {
        const ps = opsSheet_(OPS.SHEET_PROG);
        opsEnsureCol_(ps, 'ملاحظات المراجع');
        follow = opsAppend_(ps, 'B', {
          'طابع زمني': new Date(), 'البرنامج': DDH.PROGRAM, 'الاسم': p.name, 'رقم الهوية': "'" + nid, 'رقم الجوال': p.mobile ? "'" + p.mobile : '',
          'تاريخ الميلاد': p.dob ? "'" + p.dob : '', 'رقم الملف': p.fileNo ? "'" + p.fileNo : '', 'المصدر': DDH.SRC_FOLLOW,
          'ملاحظات المراجع': 'متابعة بعد زيارة ' + visitDate + (note ? ': ' + note : '')
        });
      } else follow = pend.ref;
    }
    // الحالة الحالية = نتيجة أحدث زيارة (توثيق زيارة قديمة لا يغيّرها)
    const latest = !prev.length || visitDate >= prev[0].date;
    if (latest) {
      sh.getRange(row, c(DDH.COL.status)).setValue(status);
      sh.getRange(row, c(DDH.COL.note)).setValue(note);
      sh.getRange(row, c(DDH.COL.by)).setValue(actor);
      sh.getRange(row, c(DDH.COL.at)).setValue(now);
    }
    opsDropCache_();
    return { nid: nid, caseStatus: latest ? status : p.caseStatus, caseBy: actor, visitDate: visitDate, followRef: follow };
  } finally {
    lock.releaseLock();
  }
}

/* ===== تعديل بيانات المريض وحذفه: منسق العمليات فقط (يُفحص في opscoord) ===== */
function ddhLog_(sh, rows, line) {
  opsEnsureCol_(sh, DDH.LOG);
  const c = opsCol_(getHeaders_(sh), DDH.LOG);
  rows.forEach(r => {
    const cell = sh.getRange(r, c), old = String(cell.getValue() || '');
    cell.setValue((old ? old + '\n' : '') + line);
  });
}

function ddhEdit_(req) {
  const actor = portalActor_(req.actor);
  const nid = opsDigits_(req.nid);
  const newNid = opsDigits_(req.newNid || req.nid);
  const name = opsClean_(req.name, 120);
  const mobile = opsMobile_(req.mobile);
  const dob = opsClean_(String(req.dob == null ? '' : req.dob).replace(/[٠-٩]/g, ch => String('٠١٢٣٤٥٦٧٨٩'.indexOf(ch))), 20);
  const fileNo = opsDigits_(req.fileNo);
  const reason = opsClean_(req.reason, 200);
  if (!/^[12]\d{9}$/.test(nid) || !/^[12]\d{9}$/.test(newNid)) throw new Error('رقم الهوية غير صحيح');
  if (name.split(' ').filter(Boolean).length < 3) throw new Error('اكتب الاسم ثلاثياً على الأقل');
  if (!/^05\d{8}$/.test(mobile)) throw new Error('رقم الجوال غير صحيح');
  if (!/\d{4}/.test(dob)) throw new Error('تاريخ الميلاد غير صحيح');
  if (fileNo && (fileNo.length < 3 || fileNo.length > 12)) throw new Error('رقم الملف غير صحيح');
  if ([name, reason].some(x => x.charAt(0) === '=')) throw new Error('نص غير صحيح');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const all = ddhPatients_();
    const p = all.filter(x => x.nid === nid)[0];
    if (!p) throw new Error('المريض غير موجود في القائمة، حدّث الصفحة');
    if (newNid !== nid) {
      const other = all.filter(x => x.nid === newNid)[0];
      if (other) throw new Error('رقم الهوية ' + newNid + ' مسجّل لـ ' + other.name + ' في القائمة. احذف السجل الخاطئ بدل التعديل');
    }
    const before = { 'الاسم': p.name, 'الهوية': p.nid, 'الجوال': p.mobile, 'الميلاد': p.dob, 'الملف': p.fileNo };
    const after = { 'الاسم': name, 'الهوية': newNid, 'الجوال': mobile, 'الميلاد': dob, 'الملف': fileNo };
    const changed = Object.keys(after).filter(k => String(before[k] || '') !== String(after[k] || ''));
    if (!changed.length) throw new Error('لا يوجد تغيير في البيانات');
    const put = (sh, rows) => {
      const h = getHeaders_(sh), c = n => opsCol_(h, n);
      rows.forEach(r => {
        if (opsDigits_(sh.getRange(r, c('رقم الهوية')).getValue()) !== nid) throw new Error('تغيّر الشيت، حدّث الصفحة وحاول مرة ثانية');
      });
      rows.forEach(r => {
        sh.getRange(r, c('الاسم')).setValue(name);
        sh.getRange(r, c('رقم الهوية')).setValue("'" + newNid);
        sh.getRange(r, c('رقم الجوال')).setValue("'" + mobile);
        if (c('تاريخ الميلاد')) sh.getRange(r, c('تاريخ الميلاد')).setValue("'" + dob);
        if (c('رقم الملف')) sh.getRange(r, c('رقم الملف')).setValue(fileNo ? "'" + fileNo : '');
      });
    };
    const ls = ddhListSheet_();
    put(ls, [p.listRow]);
    const sh = opsSheet_(OPS.SHEET_PROG);
    opsEnsureCol_(sh, 'تاريخ الميلاد');
    const rows = (ddhProgRequests_()[nid] || []).map(r => r.row);
    put(sh, rows);
    const vs = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(DDH.VISITS);
    if (vs && vs.getLastRow() >= 2) {
      (ddhVisits_()[nid] || []).forEach(v => {
        vs.getRange(v.row, 3).setValue("'" + newNid);
        vs.getRange(v.row, 4).setValue(name);
      });
    }
    const line = new Date().toISOString() + ' تعديل بيانات بواسطة ' + actor + ': ' +
      changed.map(k => k + ' «' + (before[k] || '-') + '» ← «' + (after[k] || '-') + '»').join('، ') + (reason ? ' | السبب: ' + reason : '');
    ddhLog_(ls, [p.listRow], line);
    if (rows.length) ddhLog_(sh, rows, line);
    opsDropCache_();
    return { nid: newNid, changed: changed };
  } finally {
    lock.releaseLock();
  }
}

function ddhDelete_(req) {
  const actor = portalActor_(req.actor);
  const nid = opsDigits_(req.nid);
  const reason = opsClean_(req.reason, 200);
  if (!/^[12]\d{9}$/.test(nid)) throw new Error('رقم الهوية غير صحيح');
  if (reason.length < 3) throw new Error('اكتب سبب الحذف');
  if (reason.charAt(0) === '=') throw new Error('نص غير صحيح');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const p = ddhFind_(nid);
    if (!p) throw new Error('المريض غير موجود في القائمة، حدّث الصفحة');
    const now = new Date().toISOString();
    const ls = ddhListSheet_(), lh = getHeaders_(ls), lc = n => opsCol_(lh, n);
    if (opsDigits_(ls.getRange(p.listRow, lc('رقم الهوية')).getValue()) !== nid) throw new Error('تغيّر الشيت، حدّث الصفحة وحاول مرة ثانية');
    ls.getRange(p.listRow, lc(DDH.COL.status), 1, 4).setValues([[DDH.DELETED, 'حذف: ' + reason, actor, now]]);
    ddhLog_(ls, [p.listRow], now + ' حذف من القائمة بواسطة ' + actor + ': ' + reason);
    const sh = opsSheet_(OPS.SHEET_PROG);
    const h = getHeaders_(sh), c = n => opsCol_(h, n);
    const rows = (ddhProgRequests_()[nid] || []).map(r => r.row);
    rows.forEach(r => {
      // الطلب المعلق في «تنسيق العمليات» يُقفل بدون رسالة للمراجع
      if (c('حالة الطلب') && !hasValue_(sh.getRange(r, c('حالة الطلب')).getValue())) {
        sh.getRange(r, c('حالة الطلب')).setValue('لم يتم');
        if (c('ملاحظة التنسيق')) sh.getRange(r, c('ملاحظة التنسيق')).setValue('حذف من قائمة برنامج الخلوع: ' + reason);
      }
    });
    opsDropCache_();
    return { nid: nid, deleted: 1 };
  } finally {
    lock.releaseLock();
  }
}

/* ===== إضافة مريض للقائمة من طلبه في «حجز البرامج» (المنسق فقط، يُفحص في opscoord) ===== */
function ddhAdd_(req) {
  const actor = portalActor_(req.actor);
  const ref = opsClean_(req.ref, 20);
  if (!/^B\d+$/.test(ref)) throw new Error('رقم الطلب غير صحيح');
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(25000)) throw new Error('الشيت مشغول، حاول بعد لحظات');
  try {
    const prog = ddhProgRequests_();
    let x = null;
    Object.keys(prog).some(n => (x = prog[n].filter(r => r.ref === ref)[0] || null));
    if (!x) throw new Error('الطلب غير موجود أو مو لبرنامج الخلوع');
    const nid = opsDigits_(Object.keys(prog).filter(n => prog[n].some(r => r.ref === ref))[0]);
    const all = ddhPatients_(prog);
    const p = all.filter(q => q.nid === nid)[0];
    if (p) throw new Error('المريض موجود في القائمة برقم ' + p.listRef + ' (حالته: ' + p.caseStatus + ')');
    const now = new Date().toISOString();
    const lref = ddhListAppend_({ 'طابع زمني': new Date(), 'الاسم': x.name, 'رقم الهوية': "'" + nid, 'رقم الجوال': x.mobile ? "'" + x.mobile : '',
      'تاريخ الميلاد': x.dob ? "'" + x.dob : '', 'رقم الملف': x.fileNo ? "'" + x.fileNo : '', 'المصدر': DDH.SRC_ADD, 'رقم طلب البرامج': ref,
      'أُضيف بواسطة': actor, [DDH.COL.status]: DDH.REGISTERED, [DDH.COL.note]: 'أُضيف من طلب ' + ref, [DDH.COL.by]: actor, [DDH.COL.at]: now });
    opsDropCache_();
    return { ref: lref, nid: nid };
  } finally {
    lock.releaseLock();
  }
}

/* ===== نسخ القائمة الحالية من «حجز البرامج» إلى تبويبها (مرة وحدة، من المحرر) =====
   ddhMigrateListDry: يعرض العدد فقط. ddhMigrateList: ينسخ (سطر لكل مريض: أول طلب، وحالته من أحدث توثيق، والمحذوف يُنسخ محذوفاً).
   الطلبات تبقى في «حجز البرامج» كما هي كسجل. */
function ddhMigrateListDry() { return ddhMigrate_(true); }
function ddhMigrateList() { return ddhMigrate_(false); }
function ddhMigrate_(dry) {
  const props = PropertiesService.getScriptProperties();
  if (!dry && props.getProperty(DDH.MIGRATED_PROP)) throw new Error('النسخ تم سابقاً ' + props.getProperty(DDH.MIGRATED_PROP));
  const sh = opsSheet_(OPS.SHEET_PROG);
  const t = opsRead_(sh, true), c = n => opsCol_(t.headers, n);
  const map = {}, order = [];
  t.data.forEach(r => {
    const g = n => (c(n) ? r[c(n) - 1] : '');
    if (opsClean_(g('البرنامج'), 80) !== DDH.PROGRAM || !hasValue_(g('رقم الطلب'))) return;
    // القائمة القديمة = كل طلبات البرنامج مجمّعة بالهوية، والسطر «محذوف» ما يُحسب
    const src = opsClean_(g('المصدر'), 40), cs = opsClean_(g(DDH.COL.status), 40);
    const nid = opsDigits_(g('رقم الهوية'));
    if (!nid) return;
    let m = map[nid];
    if (!m) { m = map[nid] = { nid: nid, first: null, cs: '', cn: '', cb: '', ca: '', log: [], del: null }; order.push(nid); }
    const lg0 = opsClean_(g(DDH.LOG), 2000);
    if (lg0) m.log.push(lg0);
    if (cs === DDH.DELETED) { m.del = m.del || { cn: opsClean_(g(DDH.COL.note), 300), cb: opsClean_(g(DDH.COL.by), 80), ca: opsIso_(g(DDH.COL.at)),
      ref: String(g('رقم الطلب')), ts: g('طابع زمني'), name: opsClean_(g('الاسم'), 120), mobile: opsMobile_(g('رقم الجوال')),
      dob: opsClean_(g('تاريخ الميلاد'), 20), fileNo: opsDigits_(g('رقم الملف')), src: src }; return; }
    const rec = { ref: String(g('رقم الطلب')), ts: g('طابع زمني'), name: opsClean_(g('الاسم'), 120), mobile: opsMobile_(g('رقم الجوال')),
      dob: opsClean_(g('تاريخ الميلاد'), 20), fileNo: opsDigits_(g('رقم الملف')), src: src };
    if (!m.first) m.first = rec;
    m.last = rec;
    const ca = opsIso_(g(DDH.COL.at));
    if (cs && (!m.ca || (ca && ca >= m.ca))) { m.cs = cs; m.cn = opsClean_(g(DDH.COL.note), 300); m.cb = opsClean_(g(DDH.COL.by), 80); m.ca = ca; }
  });
  // مريض كل طلباته محذوفة: يُنسخ «محذوف» (سجل فقط، ما يظهر في القائمة)
  order.forEach(n => { const m = map[n]; if (!m.first && m.del) { m.first = m.last = m.del; m.cs = DDH.DELETED; m.cn = m.del.cn; m.cb = m.del.cb; m.ca = m.del.ca; } });
  const rows = order.map(n => map[n]).filter(m => m.first);
  const summary = { patients: rows.length, deleted: rows.filter(m => m.cs === DDH.DELETED).length,
    active: rows.filter(m => m.cs !== DDH.DELETED).length };
  if (dry) { console.log(JSON.stringify(summary)); return summary; }
  const ls = ddhListSheet_();
  if (ls.getLastRow() > 1) throw new Error('تبويب القائمة فيه بيانات، النسخ يوقف');
  rows.forEach(m => {
    const f = m.first, l = m.last;
    ddhListAppend_({ 'طابع زمني': f.ts, 'الاسم': l.name || f.name, 'رقم الهوية': "'" + m.nid, 'رقم الجوال': (l.mobile || f.mobile) ? "'" + (l.mobile || f.mobile) : '',
      'تاريخ الميلاد': (l.dob || f.dob) ? "'" + (l.dob || f.dob) : '', 'رقم الملف': (l.fileNo || f.fileNo) ? "'" + (l.fileNo || f.fileNo) : '',
      'المصدر': f.src || DDH.SRC, 'رقم طلب البرامج': f.ref, 'أُضيف بواسطة': m.cb || '',
      [DDH.COL.status]: m.cs || DDH.REGISTERED, [DDH.COL.note]: m.cn, [DDH.COL.by]: m.cb, [DDH.COL.at]: m.ca || new Date().toISOString(),
      [DDH.LOG]: m.log.join('\n') });
  });
  props.setProperty(DDH.MIGRATED_PROP, new Date().toISOString() + ' ' + rows.length);
  opsDropCache_();
  console.log(JSON.stringify(summary));
  return summary;
}
