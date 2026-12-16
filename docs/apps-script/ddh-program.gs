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
  VISIT_HEAD: ['طابع زمني', 'تاريخ الزيارة', 'رقم الهوية', 'الاسم', 'نتيجة الزيارة', 'ملاحظة', 'موثّق بواسطة', 'رقم الطلب']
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
    return { ok: false, error: 'unknown_action' };
  } catch (err) {
    console.log('ddh ' + req.action + ': ' + (err && err.stack || err));
    return { ok: false, error: String(err && err.message || err) };
  }
}

function ddhEnsureCols_(sh) {
  [DDH.COL.status, DDH.COL.note, DDH.COL.by, DDH.COL.at].forEach(n => opsEnsureCol_(sh, n));
}

/* يقرأ طلبات برنامج الخلوع ويجمعها حسب رقم الهوية (قراءة فقط) */
function ddhPatients_() {
  const sh = opsSheet_(OPS.SHEET_PROG);
  const t = opsRead_(sh, true);
  const c = n => opsCol_(t.headers, n);
  const col = {
    ref: c('رقم الطلب'), ts: c('طابع زمني'), program: c('البرنامج'), name: c('الاسم'), nid: c('رقم الهوية'),
    mobile: c('رقم الجوال'), dob: c('تاريخ الميلاد'), fileNo: c('رقم الملف'), status: c('حالة الطلب'),
    note: c('ملاحظة التنسيق'), source: c('المصدر'),
    cStatus: c(DDH.COL.status), cNote: c(DDH.COL.note), cBy: c(DDH.COL.by), cAt: c(DDH.COL.at)
  };
  const map = {};
  t.data.forEach((r, i) => {
    const g = k => (col[k] ? r[col[k] - 1] : '');
    if (opsClean_(g('program'), 80) !== DDH.PROGRAM) return;
    const nid = opsDigits_(g('nid'));
    if (!nid || !hasValue_(g('ref'))) return;
    if (opsClean_(g('cStatus'), 40) === DDH.DELETED) return; // محذوف من القائمة (إدخال خاطئ)
    const req = {
      row: t.start + i, ref: String(g('ref')), ts: opsIso_(g('ts')), source: opsClean_(g('source'), 40),
      status: opsClean_(g('status'), 20), note: opsClean_(g('note'), 300)
    };
    let p = map[nid];
    if (!p) p = map[nid] = { nid: nid, name: '', mobile: '', dob: '', fileNo: '', requests: [],
                             caseStatus: '', caseNote: '', caseBy: '', caseAt: '', caseRow: 0 };
    p.requests.push(req);
    p.name = opsClean_(g('name'), 120) || p.name;
    p.mobile = opsMobile_(g('mobile')) || p.mobile;
    p.dob = opsClean_(g('dob'), 20) || p.dob;
    p.fileNo = opsDigits_(g('fileNo')) || p.fileNo;
    const cs = opsClean_(g('cStatus'), 40), ca = opsIso_(g('cAt'));
    if (cs && (!p.caseAt || (ca && ca >= p.caseAt))) {
      p.caseStatus = cs; p.caseNote = opsClean_(g('cNote'), 300); p.caseBy = opsClean_(g('cBy'), 80); p.caseAt = ca;
    }
  });
  return Object.keys(map).map(k => {
    const p = map[k];
    p.requests.sort((a, b) => (a.ts < b.ts ? -1 : a.ts > b.ts ? 1 : a.row - b.row));
    p.firstTs = p.requests[0].ts;
    p.lastRow = p.requests[p.requests.length - 1].row;
    p.caseStatus = p.caseStatus || DDH.REGISTERED;
    p.closed = p.caseStatus === DDH.CLOSED;
    p.pendingDup = p.requests.filter((r, i) => i > 0 && !r.status).map(r => r.ref);
    return p;
  });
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
  const list = ddhPatients_().sort((a, b) => (a.firstTs < b.firstTs ? 1 : -1));
  const visits = ddhVisits_();
  list.forEach(p => {
    p.similar = ddhSimilar_(list, p.nid, p.name, p.mobile, p.dob);
    p.visits = (visits[p.nid] || []).map(v => ({ date: v.date, outcome: v.outcome, note: v.note, by: v.by, at: v.at }));
  });
  return { at: new Date().toISOString(), program: DDH.PROGRAM, statuses: DDH.STATUSES, closed: DDH.CLOSED, patients: list };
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
    const sh = opsSheet_(OPS.SHEET_PROG);
    opsEnsureCol_(sh, 'تاريخ الميلاد');
    ddhEnsureCols_(sh);
    const caseNote = [reason ? 'إعادة تسجيل: ' + reason : '', note].filter(Boolean).join(' | ');
    const ref = opsAppend_(sh, 'B', {
      'طابع زمني': new Date(), 'البرنامج': DDH.PROGRAM, 'الاسم': name, 'رقم الهوية': "'" + nid, 'رقم الجوال': "'" + mobile,
      'تاريخ الميلاد': "'" + dob, 'رقم الملف': fileNo ? "'" + fileNo : '', 'المصدر': DDH.SRC,
      [DDH.COL.status]: DDH.REGISTERED, [DDH.COL.note]: caseNote, [DDH.COL.by]: actor, [DDH.COL.at]: new Date().toISOString()
    });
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
    const sh = opsSheet_(OPS.SHEET_PROG);
    ddhEnsureCols_(sh);
    const h = getHeaders_(sh), c = n => opsCol_(h, n);
    const row = p.lastRow;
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
      vsh.appendRow([now, "'" + visitDate, "'" + nid, p.name, status, note, actor, p.requests[p.requests.length - 1].ref]);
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
    return { nid: nid, caseStatus: latest ? status : p.caseStatus, caseBy: actor, visitDate: visitDate };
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
    const sh = opsSheet_(OPS.SHEET_PROG);
    opsEnsureCol_(sh, 'تاريخ الميلاد');
    const h = getHeaders_(sh), c = n => opsCol_(h, n);
    const rows = p.requests.map(r => r.row);
    rows.forEach(r => {
      if (opsDigits_(sh.getRange(r, c('رقم الهوية')).getValue()) !== nid) throw new Error('تغيّر الشيت، حدّث الصفحة وحاول مرة ثانية');
    });
    rows.forEach(r => {
      sh.getRange(r, c('الاسم')).setValue(name);
      sh.getRange(r, c('رقم الهوية')).setValue("'" + newNid);
      sh.getRange(r, c('رقم الجوال')).setValue("'" + mobile);
      sh.getRange(r, c('تاريخ الميلاد')).setValue("'" + dob);
      if (c('رقم الملف')) sh.getRange(r, c('رقم الملف')).setValue(fileNo ? "'" + fileNo : '');
    });
    const vs = SpreadsheetApp.getActiveSpreadsheet().getSheetByName(DDH.VISITS);
    if (vs && vs.getLastRow() >= 2) {
      (ddhVisits_()[nid] || []).forEach(v => {
        vs.getRange(v.row, 3).setValue("'" + newNid);
        vs.getRange(v.row, 4).setValue(name);
      });
    }
    ddhLog_(sh, rows, new Date().toISOString() + ' تعديل بيانات بواسطة ' + actor + ': ' +
      changed.map(k => k + ' «' + (before[k] || '-') + '» ← «' + (after[k] || '-') + '»').join('، ') + (reason ? ' | السبب: ' + reason : ''));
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
    const sh = opsSheet_(OPS.SHEET_PROG);
    ddhEnsureCols_(sh);
    const h = getHeaders_(sh), c = n => opsCol_(h, n);
    const rows = p.requests.map(r => r.row);
    rows.forEach(r => {
      if (opsDigits_(sh.getRange(r, c('رقم الهوية')).getValue()) !== nid) throw new Error('تغيّر الشيت، حدّث الصفحة وحاول مرة ثانية');
    });
    const now = new Date().toISOString();
    rows.forEach(r => {
      sh.getRange(r, c(DDH.COL.status)).setValue(DDH.DELETED);
      sh.getRange(r, c(DDH.COL.note)).setValue('حذف: ' + reason);
      sh.getRange(r, c(DDH.COL.by)).setValue(actor);
      sh.getRange(r, c(DDH.COL.at)).setValue(now);
      // الطلب المعلق في «تنسيق العمليات» يُقفل بدون رسالة للمراجع
      if (c('حالة الطلب') && !hasValue_(sh.getRange(r, c('حالة الطلب')).getValue())) {
        sh.getRange(r, c('حالة الطلب')).setValue('لم يتم');
        if (c('ملاحظة التنسيق')) sh.getRange(r, c('ملاحظة التنسيق')).setValue('حذف من قائمة برنامج الخلوع: ' + reason);
      }
    });
    ddhLog_(sh, rows, now + ' حذف من القائمة بواسطة ' + actor + ': ' + reason);
    opsDropCache_();
    return { nid: nid, deleted: rows.length };
  } finally {
    lock.releaseLock();
  }
}
