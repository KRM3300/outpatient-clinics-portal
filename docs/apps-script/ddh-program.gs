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
 ********************************************************/
const DDH = {
  PROGRAM: 'برنامج الخلوع الولادية',
  STATUSES: ['مسجّل في القائمة', 'متابعة مع الاستشاري', 'عملية جراحية', 'علاج طبيعي', 'مركز متقدم', 'انتهاء العلاج'],
  REGISTERED: 'مسجّل في القائمة',
  CLOSED: 'انتهاء العلاج',
  COL: { status: 'حالة البرنامج', note: 'ملاحظة حالة البرنامج', by: 'موثّق حالة البرنامج', at: 'تاريخ حالة البرنامج' },
  SRC: 'تسجيل عيادة الخلوع'
};

function ddhPortal_(req) {
  try {
    const a = String(req.action || '');
    if (a === 'ddhList') return { ok: true, data: ddhList_() };
    if (a === 'ddhCheck') return { ok: true, data: ddhCheck_(req) };
    if (a === 'ddhRegister') return { ok: true, data: ddhRegister_(req) };
    if (a === 'ddhCase') return { ok: true, data: ddhCase_(req) };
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

function ddhList_() {
  const list = ddhPatients_().sort((a, b) => (a.firstTs < b.firstTs ? 1 : -1));
  return { at: new Date().toISOString(), program: DDH.PROGRAM, statuses: DDH.STATUSES, closed: DDH.CLOSED, patients: list };
}

function ddhFind_(nid) {
  return ddhPatients_().filter(p => p.nid === nid)[0] || null;
}

function ddhCheck_(req) {
  const nid = opsDigits_(req.nid);
  if (!/^[12]\d{9}$/.test(nid)) throw new Error('رقم الهوية غير صحيح');
  const p = ddhFind_(nid);
  if (!p) return { found: false };
  return { found: true, name: p.name, firstRef: p.requests[0].ref, firstTs: p.firstTs, count: p.requests.length,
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
  if (!/^[12]\d{9}$/.test(nid)) throw new Error('رقم الهوية غير صحيح');
  if (DDH.STATUSES.indexOf(status) === -1) throw new Error('اختر حالة البرنامج');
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
    sh.getRange(row, c(DDH.COL.status)).setValue(status);
    sh.getRange(row, c(DDH.COL.note)).setValue(note);
    sh.getRange(row, c(DDH.COL.by)).setValue(actor);
    sh.getRange(row, c(DDH.COL.at)).setValue(new Date().toISOString());
    return { nid: nid, caseStatus: status, caseBy: actor };
  } finally {
    lock.releaseLock();
  }
}
